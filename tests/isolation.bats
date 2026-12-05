#!/usr/bin/env bats
#
# Workspace isolation (ISSUE-133). The source repo is read-only input: the engine clones
# it, works in the clone, and hands the result back as a git bundle; the host runner
# imports that bundle. These tests drive the two scripts the way their callers do and
# check what the caller can observe — the source repo, the archive, the host branch.

setup() {
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  FL="$REPO_ROOT/bin/feature-loop"
  TMP="$(mktemp -d)"
  SRC="$TMP/src"
  ARC="$TMP/archive"

  # A source repo with a remote, a config and a plan — what a user would run against.
  (
    cd "$TMP" || exit 1
    git init --bare -q upstream.git
    git init -q -b main src
    cd src || exit 1
    echo 'FL_GATES=true' > .featureloop
    mkdir tasks
    echo 'todo' > tasks/plan.md
    echo x > README.md
    git add -A
    git -c user.email=t@t -c user.name=t commit -qm init
    git remote add origin ../upstream.git
    git push -q origin main
  ) > /dev/null 2>&1

  # A stand-in for the agent: the build phase commits one file in the tree it is run in;
  # every other phase (gates, simplify) does nothing, so the gates pass. STUB_DIRTY=1
  # also leaves uncommitted work behind; STUB_IDENT= commits with no identity of its own.
  STUB="$TMP/stub"
  mkdir "$STUB"
  cat > "$STUB/claude" << 'EOF'
#!/usr/bin/env bash
case "$*" in
  *incremental-implementation*)
    n="$(git rev-list --count HEAD)"
    echo "built $n" > "built-$n.txt"
    git add "built-$n.txt"
    # shellcheck disable=SC2086  # deliberate split into `-c k=v` words
    git ${STUB_IDENT--c user.email=a@a -c user.name=agent} commit -qm "feat: built $n"
    if [ -n "${STUB_DIRTY:-}" ]; then
      echo wip >> README.md
      echo new > untracked.txt
    fi
    ;;
esac
exit 0
EOF
  chmod +x "$STUB/claude"
}

teardown() {
  chmod -R u+w "$TMP" 2> /dev/null || true
  rm -rf "$TMP"
}

# A fingerprint of every file and directory under <dir>, .git included: any write shows.
_digest() {
  (cd "$1" && {
    find . | sort
    find . -type f -print0 | sort -z | xargs -0 shasum
  } | shasum)
}

# Run the engine in isolated mode against $SRC from outside it, as the container does.
# Its temp files go to $TMP/scratch so a test can see what a run leaves behind.
_run_isolated() { # <run-id> [engine options...]
  local id="$1"
  shift
  mkdir -p "$TMP/scratch"
  cd "$TMP" || return 1
  PATH="$STUB:$PATH" FL_SRC_DIR="$SRC" FL_RUN_ID="$id" FL_ARCHIVE_DIR="$ARC" \
    TMPDIR="$TMP/scratch" FL_MAX_ITERS=1 FL_RETROSPECTIVE=0 FL_NO_SPINNER=1 \
    FL_HEARTBEAT_SECS=0 \
    run "$FL" "$@" TKT slug
}

# What the host runner does with a bundle: bring the branch into the source repo.
_import() { # <run-id>
  git -C "$SRC" fetch -q "$ARC/runs/$1/branch.bundle" \
    refs/heads/feature/TKT-slug:refs/heads/feature/TKT-slug
}

@test "FL_SRC_DIR: the engine never writes to the source and exports the branch as a bundle" {
  before="$(_digest "$SRC")"
  chmod -R a-w "$SRC" # a write attempt must fail loudly, not just go unnoticed

  _run_isolated TKT-run1

  chmod -R u+w "$SRC"
  [ "$status" -eq 0 ]
  [ "$(_digest "$SRC")" = "$before" ]

  bundle="$ARC/runs/TKT-run1/branch.bundle"
  [ -f "$bundle" ]
  git -C "$SRC" bundle verify "$bundle"
  # The bundle carries the feature branch: the base plus the agent's one commit.
  git -C "$SRC" fetch -q "$bundle" refs/heads/feature/TKT-slug:refs/heads/imported
  [ "$(git -C "$SRC" rev-list --count main..imported)" -eq 1 ]
  [ "$(git -C "$SRC" show imported:built-1.txt)" = "built 1" ]
  # The clone was scratch: nothing of it is left once the run has exited, and the
  # archived status board does not send the reader to it.
  [[ "$output" == *"STATUS.md in the run archive"* ]]
  [ -z "$(ls -A "$TMP/scratch")" ]
  run grep -q "$TMP/scratch" "$ARC/runs/TKT-run1/STATUS.md"
  [ "$status" -ne 0 ]
}

@test "FL_SRC_DIR: a second run continues from the branch the source already has" {
  _run_isolated TKT-run1
  [ "$status" -eq 0 ]
  _import TKT-run1

  _run_isolated TKT-run2
  [ "$status" -eq 0 ]
  _import TKT-run2

  # Two agent commits in a line on top of the base — the second run built on the first.
  [ "$(git -C "$SRC" rev-list --count main..feature/TKT-slug)" -eq 2 ]
  [ "$(git -C "$SRC" show feature/TKT-slug:built-2.txt)" = "built 2" ]
  # The second bundle holds only the new commit: a repo without the first cannot use it.
  # (--no-local: a plain local clone would hardlink every object, wanted or not.)
  git clone -q --no-local --single-branch --branch main "$SRC" "$TMP/other"
  run git -C "$TMP/other" bundle verify "$ARC/runs/TKT-run2/branch.bundle"
  [ "$status" -ne 0 ]
}

@test "FL_SRC_DIR: a run that commits nothing leaves no bundle" {
  _run_isolated TKT-run1 --dry-run
  [ "$status" -eq 0 ]
  [ -f "$ARC/runs/TKT-run1/summary.json" ]
  [ ! -e "$ARC/runs/TKT-run1/branch.bundle" ]
}

@test "FL_SRC_DIR: work a failed run left uncommitted is archived as a patch" {
  echo 'FL_GATES=false' > "$SRC/.featureloop"

  STUB_DIRTY=1 _run_isolated TKT-run1
  [ "$status" -ne 0 ]

  # The committed part still travels as the bundle; the rest applies on top of it.
  _import TKT-run1
  git -C "$SRC" worktree add -q "$TMP/wt" feature/TKT-slug
  git -C "$TMP/wt" apply "$ARC/runs/TKT-run1/uncommitted.patch"
  [ "$(tail -n 1 "$TMP/wt/README.md")" = "wip" ]
  [ "$(cat "$TMP/wt/untracked.txt")" = "new" ]
  # Run artefacts are not source: they stay out of the patch.
  run grep -q 'tasks/' "$ARC/runs/TKT-run1/uncommitted.patch"
  [ "$status" -ne 0 ]
}

@test "FL_SRC_DIR: a clean run archives no patch" {
  # An untracked SPEC.md is copied into the workspace by the engine; it is not the run's work.
  echo spec > "$SRC/SPEC.md"

  _run_isolated TKT-run1
  [ "$status" -eq 0 ]
  [ ! -e "$ARC/runs/TKT-run1/uncommitted.patch" ]
}

@test "FL_SRC_DIR: commits made in the clone carry the source repo's own identity" {
  git -C "$SRC" config user.name 'Source Dev'
  git -C "$SRC" config user.email 'dev@source.test'

  # No global or system identity to fall back on: only what the engine carried over.
  STUB_IDENT='' GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 _run_isolated TKT-run1
  [ "$status" -eq 0 ]

  _import TKT-run1
  [ "$(git -C "$SRC" log -1 --format='%an <%ae>' feature/TKT-slug)" = "Source Dev <dev@source.test>" ]
}

@test "FL_SRC_DIR: a source without origin/<base> is refused with the fix" {
  git -C "$SRC" update-ref -d refs/remotes/origin/main

  _run_isolated TKT-run1
  [ "$status" -ne 0 ]
  [[ "$output" == *"cannot read origin/main"* ]]
  [[ "$output" == *"git fetch origin main"* ]]
}

@test "FL_RUN_ID cannot point outside the archive's runs directory" {
  _run_isolated ../escape
  [ "$status" -ne 0 ]
  [[ "$output" == *"FL_RUN_ID must match"* ]]
  [ ! -e "$ARC/escape" ]
}

@test "FL_SRC_DIR: commits survive the engine being killed mid-run" {
  # The project gate kills the engine outright — SIGKILL, so no exit handler runs.
  # (\$\$ is the engine's own pid even inside the subshell that evaluates the gate.)
  echo "FL_GATES='kill -9 \$\$'" > "$SRC/.featureloop"

  _run_isolated TKT-run1
  [ "$status" -ne 0 ]
  [ ! -e "$ARC/runs/TKT-run1/summary.json" ] # it really died before archiving

  _import TKT-run1
  [ "$(git -C "$SRC" show feature/TKT-slug:built-1.txt)" = "built 1" ]
}

@test "FL_SRC_DIR: the status board can be read from the archive while the run is going" {
  # The gate passes only if, mid-run, the archive already shows the build as finished.
  cat > "$SRC/.featureloop" << EOF
FL_GATES='grep -q "done (it.1)" "$ARC/runs/TKT-run1/STATUS.md"'
EOF

  _run_isolated TKT-run1
  [ "$status" -eq 0 ]
}

@test "FL_SRC_DIR: an archive that cannot be written stops the run before any work" {
  mkdir "$TMP/locked"
  chmod a-w "$TMP/locked"
  ARC="$TMP/locked/archive"

  _run_isolated TKT-run1
  chmod u+w "$TMP/locked"
  [ "$status" -ne 0 ]
  [[ "$output" == *"cannot write the run archive"* ]]
  [[ "$output" != *"Build (writer)"* ]]
}

@test "FL_SRC_DIR: a failing run points at the archive, not at a tasks/ dir that is gone" {
  echo 'FL_GATES=false' > "$SRC/.featureloop"

  _run_isolated TKT-run1
  [ "$status" -ne 0 ]
  [[ "$output" == *"See failures/ and logs/ in the run archive."* ]]
  [ -f "$ARC/runs/TKT-run1/failures/pipeline.md" ]
}
