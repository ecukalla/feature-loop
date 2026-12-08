#!/usr/bin/env bats
#
# Workspace isolation (ISSUE-133). The source repo is read-only input: the engine clones
# it, works in the clone, and hands the result back as a git bundle; the host runner
# imports that bundle. These tests drive the two scripts the way their callers do and
# check what the caller can observe — the source repo, the archive, the host branch.

setup() {
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  FL="$REPO_ROOT/bin/feature-loop"
  FLD="$REPO_ROOT/bin/feature-loop-docker"
  TMP="$(cd "$(mktemp -d)" && pwd -P)"
  SRC="$TMP/src"
  ARC="$TMP/archive"
  # Everything a test starts gets this HOME, so nothing can reach the real one.
  FAKE_HOME="$TMP/home"
  mkdir "$FAKE_HOME"

  # A source repo with a remote, a config and a plan — what a user would run against.
  (
    cd "$TMP" || exit 1
    git init --bare -q upstream.git
    git init -q -b main src
    cd src || exit 1
    printf '%s\n' FL_GATES=true FL_MAX_ITERS=1 FL_RETROSPECTIVE=0 FL_HEARTBEAT_SECS=0 > .featureloop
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
  # also leaves uncommitted work behind; STUB_IDENT= commits with no identity of its own;
  # STUB_SIMPLIFY=1 makes the simplify phase edit a file (the engine commits that itself);
  # STUB_SIMPLIFY=junk also has it leave a new file behind.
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
  *code-simplification*)
    if [ -n "${STUB_SIMPLIFY:-}" ]; then echo simplified >> README.md; fi
    if [ "${STUB_SIMPLIFY:-}" = junk ]; then echo junk > junk.txt; fi
    ;;
esac
exit 0
EOF
  chmod +x "$STUB/claude"

  # A stand-in for docker. Every call is logged, one argument per line. `run` then does
  # what the container would: it runs the command with only the `-e` variables (plus
  # PATH/HOME/TMPDIR and the STUB_* switches above), translating each container path a
  # `-v` mount names back to its host path. FAKE_AFTER_RUN is evaluated once the command
  # has finished — the hook tests use to tamper with what the "container" left behind.
  cat > "$STUB/docker" << 'EOF'
#!/usr/bin/env bash
printf '%s\n' "$@" >> "$FAKE_DOCKER_LOG"
[ "${1:-}" = run ] || exit 0
shift
vars=()
mounts=()
while [ $# -gt 0 ]; do
  case "$1" in
    -e)
      vars+=("$2")
      shift 2
      ;;
    -v)
      mounts+=("$2")
      shift 2
      ;;
    -*) shift ;;
    *) break ;;
  esac
done
shift # the image

to_host() {
  local p="$1" m host rest ctr
  for m in "${mounts[@]}"; do
    host="${m%%:*}"
    rest="${m#*:}"
    ctr="${rest%%:*}"
    case "$p" in
      "$ctr" | "$ctr"/*)
        printf '%s\n' "$host${p#"$ctr"}"
        return
        ;;
    esac
  done
  printf '%s\n' "$p"
}

envs=("PATH=$PATH" "HOME=$HOME" "TMPDIR=${TMPDIR:-/tmp}") # HOME is the tests' fake one
for v in "${vars[@]}"; do
  case "$v" in
    *=*) envs+=("${v%%=*}=$(to_host "${v#*=}")") ;;
    *) if printenv "$v" > /dev/null; then envs+=("$v=$(printenv "$v")"); fi ;;
  esac
done
for v in $(compgen -v STUB_); do envs+=("$v=$(printenv "$v")"); done

rc=0
env -i "${envs[@]}" "$@" || rc=$?
if [ -n "${FAKE_AFTER_RUN:-}" ]; then eval "$FAKE_AFTER_RUN"; fi
exit "$rc"
EOF
  chmod +x "$STUB/docker"
  ln -s "$FL" "$STUB/feature-loop" # what the image has on its PATH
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
  PATH="$STUB:$PATH" HOME="$FAKE_HOME" FL_SRC_DIR="$SRC" FL_RUN_ID="$id" FL_ARCHIVE_DIR="$ARC" \
    TMPDIR="$TMP/scratch" FL_NO_SPINNER=1 \
    run "$FL" "$@" TKT slug
}

# Run the docker runner from the source repo, against the fake docker above.
_run_docker() {
  mkdir -p "$TMP/scratch"
  cd "$SRC" || return 1
  PATH="$STUB:$PATH" HOME="$FAKE_HOME" ANTHROPIC_API_KEY=sk-test FL_ARCHIVE_DIR="$ARC" \
    FL_NO_SPINNER=1 TMPDIR="$TMP/scratch" FAKE_DOCKER_LOG="$TMP/docker.log" \
    run "$FLD" TKT slug
}

# The bundle of the (only, or latest) run in the archive.
_bundle() {
  local b
  for b in "$ARC"/runs/TKT-*/branch.bundle; do :; done
  printf '%s\n' "$b"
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

@test "FL_SRC_DIR: the bundle includes the commit the engine makes after simplify" {
  STUB_SIMPLIFY=1 _run_isolated TKT-run1
  [ "$status" -eq 0 ]

  _import TKT-run1
  [ "$(git -C "$SRC" rev-list --count main..feature/TKT-slug)" -eq 2 ]
  [ "$(tail -n 1 <(git -C "$SRC" show feature/TKT-slug:README.md))" = "simplified" ]
}

@test "FL_SRC_DIR: a simplify that breaks a gate is reverted — the bundle ends at the green commit, no patch" {
  # The project gate rejects simplify's edit. The run ships green; what it hands back is
  # the build's commit, and nothing simplify left behind travels as uncommitted.patch.
  echo "FL_GATES='! grep -q simplified README.md'" >> "$SRC/.featureloop"

  STUB_SIMPLIFY=junk _run_isolated TKT-run1
  [ ! -e "$ARC/runs/TKT-run1/uncommitted.patch" ]
  [ "$status" -eq 0 ]
  grep -q '"outcome": *"green"' "$ARC/runs/TKT-run1/summary.json"
  grep -q '"simplify": *"reverted"' "$ARC/runs/TKT-run1/summary.json"
  [ -f "$ARC/runs/TKT-run1/simplify-failures/pipeline.md" ]

  _import TKT-run1
  [ "$(git -C "$SRC" rev-list --count main..feature/TKT-slug)" -eq 1 ]
  [ "$(git -C "$SRC" log -1 --format=%s feature/TKT-slug)" = "feat: built 1" ]
}

@test "FL_SRC_DIR: a run that commits nothing leaves no bundle" {
  _run_isolated TKT-run1 --dry-run
  [ "$status" -eq 0 ]
  [ -f "$ARC/runs/TKT-run1/summary.json" ]
  [ ! -e "$ARC/runs/TKT-run1/branch.bundle" ]
}

@test "FL_SRC_DIR: work a failed run left uncommitted is archived as a patch" {
  echo 'FL_GATES=false' >> "$SRC/.featureloop"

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
  echo "FL_GATES='kill -9 \$\$'" >> "$SRC/.featureloop"

  _run_isolated TKT-run1
  [ "$status" -ne 0 ]
  [ ! -e "$ARC/runs/TKT-run1/summary.json" ] # it really died before archiving

  _import TKT-run1
  [ "$(git -C "$SRC" show feature/TKT-slug:built-1.txt)" = "built 1" ]
}

@test "FL_SRC_DIR: status and phase logs can be followed from the archive during the run" {
  # The gate passes only if, mid-run, the archive already shows the build as finished
  # and already holds the build phase's log.
  cat >> "$SRC/.featureloop" << EOF
FL_GATES='grep -q "done (it.1)" "$ARC/runs/TKT-run1/STATUS.md" && test -f "$ARC/runs/TKT-run1/logs/build-1.log"'
EOF

  _run_isolated TKT-run1
  [ "$status" -eq 0 ]
  # ...and the logs are still there, as plain files, once the clone is gone.
  [ -f "$ARC/runs/TKT-run1/logs/build-1.log" ]
  [ ! -L "$ARC/runs/TKT-run1/logs" ]
  [ -f "$ARC/runs/TKT-run1/logs/simplify.log" ]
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
  echo 'FL_GATES=false' >> "$SRC/.featureloop"

  _run_isolated TKT-run1
  [ "$status" -ne 0 ]
  [[ "$output" == *"See failures/ and logs/ in the run archive."* ]]
  [ -f "$ARC/runs/TKT-run1/failures/pipeline.md" ]
}

# ---- the docker runner: read-only mount in, verified bundle out ----

@test "feature-loop-docker mounts the repo read-only and loosens nothing in the container" {
  _run_docker
  [ "$status" -eq 0 ]

  grep -qxF "$SRC:/src:ro" "$TMP/docker.log"
  # The repo is mounted exactly once, and no argument relaxes git's ownership check.
  [ "$(grep -c "^$SRC:" "$TMP/docker.log")" -eq 1 ]
  run grep -q 'safe\.directory' "$TMP/docker.log"
  [ "$status" -ne 0 ]
  # The container is told the run id under which the runner will look for the bundle.
  grep -qxF "FL_RUN_ID=$(basename "$(dirname "$(_bundle)")")" "$TMP/docker.log"
}

@test "feature-loop-docker lands a green run on the host as a branch and a worktree" {
  echo 'notes' > "$SRC/tasks/todo.md" # an untracked planning file, as /plan leaves them

  _run_docker
  [ "$status" -eq 0 ]

  tip="$(git -C "$SRC" bundle list-heads "$(_bundle)" | cut -d' ' -f1)"
  [ "$(git -C "$SRC" rev-parse feature/TKT-slug)" = "$tip" ]
  [ "$(git -C "$SRC/.worktrees/TKT" symbolic-ref --short HEAD)" = "feature/TKT-slug" ]
  [ "$(cat "$SRC/.worktrees/TKT/built-1.txt")" = "built 1" ]
  # The worktree dir and the plan do not show up as untracked files in the main checkout.
  [ -z "$(git -C "$SRC" status --porcelain)" ]
  [[ "$output" == *"$SRC/.worktrees/TKT"* ]]
  [[ "$output" == *"$ARC/runs/TKT-"* ]]
}

@test "feature-loop-docker fetches the base on the host before the run" {
  # The remote moves on after the source last fetched it.
  git clone -q --branch main "$TMP/upstream.git" "$TMP/teammate"
  echo more > "$TMP/teammate/more.txt"
  git -C "$TMP/teammate" add more.txt
  git -C "$TMP/teammate" -c user.email=t@t -c user.name=t commit -qm "feat: more"
  git -C "$TMP/teammate" push -q origin main

  _run_docker
  [ "$status" -eq 0 ]
  [ "$(cat "$SRC/.worktrees/TKT/more.txt")" = "more" ]
}

@test "feature-loop-docker run twice continues the branch and fast-forwards the worktree" {
  _run_docker
  [ "$status" -eq 0 ]
  _run_docker
  [ "$status" -eq 0 ]

  [ "$(git -C "$SRC" rev-list --count origin/main..feature/TKT-slug)" -eq 2 ]
  [ "$(cat "$SRC/.worktrees/TKT/built-2.txt")" = "built 2" ]
}

@test "feature-loop-docker brings a not-green run's commits to the host and still fails" {
  echo 'FL_GATES=false' >> "$SRC/.featureloop"

  _run_docker
  [ "$status" -ne 0 ]
  [ "$(cat "$SRC/.worktrees/TKT/built-1.txt")" = "built 1" ]
}

@test "feature-loop-docker does not import a bundle that fails verification" {
  export FAKE_AFTER_RUN='for b in "$FL_ARCHIVE_DIR"/runs/*/branch.bundle; do echo junk > "$b"; done'

  _run_docker
  [ "$status" -ne 0 ]
  [[ "$output" == *"not imported"* ]]
  run git -C "$SRC" rev-parse -q --verify refs/heads/feature/TKT-slug
  [ "$status" -ne 0 ]
  [ ! -e "$SRC/.worktrees/TKT" ]
}

@test "feature-loop-docker does not import a bundle that carries some other branch" {
  # A well-formed bundle, but of main — the runner asked for the feature branch.
  export SRC
  export FAKE_AFTER_RUN='for b in "$FL_ARCHIVE_DIR"/runs/*/branch.bundle; do git -C "$SRC" bundle create -q "$b" main; done'

  _run_docker
  [ "$status" -ne 0 ]
  [[ "$output" == *"not imported"* ]]
  run git -C "$SRC" rev-parse -q --verify refs/heads/feature/TKT-slug
  [ "$status" -ne 0 ]
}

@test "feature-loop-docker never overwrites a file the user left in the host worktree" {
  _run_docker
  [ "$status" -eq 0 ]
  before="$(git -C "$SRC" rev-parse feature/TKT-slug)"
  echo mine > "$SRC/.worktrees/TKT/built-2.txt" # the next run will want this path

  _run_docker
  [ "$status" -ne 0 ]
  [[ "$output" == *"not imported"* ]]
  [ "$(cat "$SRC/.worktrees/TKT/built-2.txt")" = "mine" ]
  [ "$(git -C "$SRC" rev-parse feature/TKT-slug)" = "$before" ]
  # The run's commits are not lost: the message says where they are and how to take them.
  [[ "$output" == *"$(_bundle)"* ]]
}

@test "feature-loop-docker keeps commits the user made on the branch during the run" {
  _run_docker
  [ "$status" -eq 0 ]
  # While the second run is going, the user commits to the branch in the host worktree.
  export WT="$SRC/.worktrees/TKT"
  export FAKE_AFTER_RUN='echo mine > "$WT/mine.txt"; git -C "$WT" add mine.txt; git -C "$WT" -c user.email=u@u -c user.name=u commit -qm "feat: mine"'

  _run_docker
  [ "$status" -ne 0 ]
  [[ "$output" == *"not imported"* ]]
  [ "$(git -C "$SRC" log -1 --format=%s feature/TKT-slug)" = "feat: mine" ]
}

@test "feature-loop-docker leaves the host worktree alone when it is on another branch" {
  _run_docker
  [ "$status" -eq 0 ]
  git -C "$SRC/.worktrees/TKT" switch -q -c elsewhere
  before="$(git -C "$SRC" rev-parse elsewhere)"

  _run_docker
  [ "$status" -ne 0 ]
  [[ "$output" == *"not imported"* ]]
  [ "$(git -C "$SRC" rev-parse elsewhere)" = "$before" ]
}

@test "feature-loop-docker refuses to run from a linked worktree" {
  git -C "$SRC" worktree add -q "$TMP/linked" -b side
  cd "$TMP/linked"
  PATH="$STUB:$PATH" HOME="$FAKE_HOME" ANTHROPIC_API_KEY=sk-test FL_ARCHIVE_DIR="$ARC" \
    FAKE_DOCKER_LOG="$TMP/docker.log" run "$FLD" TKT slug
  [ "$status" -ne 0 ]
  [[ "$output" == *"main checkout"* ]]
  [ ! -e "$TMP/docker.log" ]
}
