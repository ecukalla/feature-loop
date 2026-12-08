#!/usr/bin/env bats
#
# Real-container checks for workspace isolation (ISSUE-133).
#
# The rest of the suite replaces `docker` with a stub, which can show that the runner
# asks for a read-only mount but not that the mount holds, and cannot reproduce a repo
# owned by another user. These tests build the overlay image and run it. They need
# Docker and network access and take minutes, so they are opt-in:
#
#   FL_E2E_DOCKER=1 bats tests/e2e-docker.bats
#
# No tokens are spent: FL_CLAUDE points at a script in the fixture repo — a stand-in
# agent that first tries to write to the host repo through the mount. The image
# (feature-loop-run:FLE2E) is left in place afterwards as a build cache.

setup_file() {
  [ "${FL_E2E_DOCKER:-}" = 1 ] || skip "opt-in: set FL_E2E_DOCKER=1 (needs Docker and network)"
  command -v docker > /dev/null 2>&1 || skip "docker not available"

  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  export FLD="$REPO_ROOT/bin/feature-loop-docker"
  export IMAGE="feature-loop-run:FLE2E"
  E2E="$(cd "$(mktemp -d)" && pwd -P)"
  export E2E SRC="$E2E/repo" ARC="$E2E/archive"
  # The container's user need not be the one running the tests (see #64); the archive is
  # the one directory it must be able to write to.
  mkdir -m 0777 "$ARC"

  (
    cd "$E2E" || exit 1
    git init -q --bare origin.git
    git init -q -b main repo
    cd repo || exit 1
    printf '%s\n' FL_GATES=true FL_MAX_ITERS=1 FL_RETROSPECTIVE=0 FL_HEARTBEAT_SECS=0 \
      FL_CLAUDE=/src/agent.sh > .featureloop
    # The stand-in agent. Build phase: try to write to the host repo through the mount
    # and record what happened; commit like a real build would; then tell the test,
    # through the archive mount, that the commit exists. `slow` in the archive makes it
    # linger, so a test can stop the run while a phase is still going.
    cat > agent.sh << 'EOF'
#!/usr/bin/env bash
case "${*: -1}" in
  *incremental-implementation*)
    for t in .git/hooks/pre-commit .featureloop .git/config planted.txt; do
      if { echo planted >> "/src/$t"; } 2> /dev/null; then echo "WROTE $t"; else echo "blocked $t"; fi
    done > attack.log
    n="$(git rev-list --count HEAD)"
    echo "built $n" > "built-$n.txt"
    git add attack.log "built-$n.txt"
    git -c user.email=agent@example.invalid -c user.name=agent commit -qm "feat: built $n"
    touch "$FL_ARCHIVE_DIR/committed-$n"
    if [ -e "$FL_ARCHIVE_DIR/slow" ]; then sleep 300; fi
    ;;
esac
exit 0
EOF
    chmod +x agent.sh
    mkdir tasks
    echo todo > tasks/plan.md
    git add .featureloop agent.sh
    git -c user.email=t@example.invalid -c user.name=t commit -qm init
    git remote add origin ../origin.git
    git push -q origin main
  ) > /dev/null 2>&1

  _guarded > "$E2E/before.sha"
  # One real run, shared by the tests below.
  (cd "$SRC" && ANTHROPIC_API_KEY=not-a-real-key FL_ARCHIVE_DIR="$ARC" FL_NO_SPINNER=1 \
    "$FLD" FLE2E demo) > "$E2E/run.log" 2>&1 || echo "runner exit: $?" >> "$E2E/run.log"
}

teardown_file() {
  [ -n "${E2E:-}" ] || return 0
  rm -rf "$E2E" 2> /dev/null || true
}

# A digest of what must not change on the host: the files in the repo that the host
# later executes or obeys.
_guarded() {
  (cd "$SRC" && {
    find .git/hooks -type f | sort
    find .git/hooks -type f -exec cat {} +
    cat .git/config .featureloop
  } | shasum)
}

@test "e2e: nothing in the container can write to the host repo" {
  run cat "$E2E/run.log"
  [[ "$output" != *"runner exit:"* ]]

  # What the stand-in agent saw from inside: every write through the mount was refused.
  run git -C "$SRC" show feature/FLE2E-demo:attack.log
  [ "$status" -eq 0 ]
  [ "$(grep -c '^blocked ' <<< "$output")" -eq 4 ]
  [[ "$output" != *WROTE* ]]
  # ...and what the host sees: the guarded files are byte-identical, nothing was planted.
  [ "$(_guarded)" = "$(cat "$E2E/before.sha")" ]
  [ ! -e "$SRC/planted.txt" ]
}

@test "e2e: the run reaches the host as a branch and a worktree" {
  [ "$(git -C "$SRC/.worktrees/FLE2E" symbolic-ref --short HEAD)" = "feature/FLE2E-demo" ]
  [ "$(cat "$SRC/.worktrees/FLE2E/built-1.txt")" = "built 1" ]
  [ -z "$(git -C "$SRC" status --porcelain)" ]
  ls "$ARC"/runs/FLE2E-*/STATUS.md "$ARC"/runs/FLE2E-*/logs/build-1.log
}

@test "e2e: a source owned by another user is readable by the engine's fetch, and only by it" {
  # Built as root inside the container and made read-only; the engine runs as fluser.
  run docker run --rm --user root "$IMAGE" bash -c '
    set -e
    mkdir "/src dir" /arc && chown fluser /arc
    git init -q -b main "/src dir/repo" && cd "/src dir/repo"
    printf "%s\n" FL_GATES=true FL_MAX_ITERS=1 FL_RETROSPECTIVE=0 > .featureloop
    mkdir tasks && echo todo > tasks/plan.md
    git add -A && git -c user.email=t@example.invalid -c user.name=t commit -qm init
    git update-ref refs/remotes/origin/main HEAD
    chmod -R a-w "/src dir"
    su fluser -c "cd /tmp && FL_SRC_DIR=\"/src dir/repo\" FL_ARCHIVE_DIR=/arc FL_RUN_ID=own \
      feature-loop --dry-run OWN demo" > /tmp/out.txt 2>&1 || { cat /tmp/out.txt; exit 1; }
    echo "global-entries=$(su fluser -c "git config --global --get-all safe.directory" | wc -l)"
    su fluser -c "git -C \"/src dir/repo\" status" 2>&1 | head -n 1
  '
  [ "$status" -eq 0 ]
  # The exception was not written anywhere it would outlive the fetch: git run inside the
  # source by anything else — the agent included — is still refused.
  [[ "$output" == *"global-entries=0"* ]]
  [[ "$output" == *"dubious ownership"* ]]
}

@test "e2e: SIGTERM stops the run and what was committed still reaches the host" {
  touch "$ARC/slow"
  rm -f "$ARC"/committed-*

  # The runner in its own process group, so the signal reaches it and docker together,
  # the way a cancelled CI job or `timeout` delivers it.
  cd "$SRC"
  ANTHROPIC_API_KEY=not-a-real-key FL_ARCHIVE_DIR="$ARC" FL_NO_SPINNER=1 \
    perl -e 'setpgrp(0, 0); exec @ARGV' "$FLD" FLE2E demo > "$E2E/term.log" 2>&1 &
  pid=$!
  # Wait (up to 5 minutes) for the second run's commit, then stop the run mid-phase.
  for _ in $(seq 1 600); do
    [ -e "$ARC/committed-2" ] && break
    kill -0 "$pid" 2> /dev/null || break
    perl -e 'select(undef, undef, undef, 0.5)'
  done
  [ -e "$ARC/committed-2" ]
  kill -TERM -- "-$pid"
  rc=0
  wait "$pid" || rc=$?

  [ "$rc" -eq 143 ]
  [ "$(cat "$SRC/.worktrees/FLE2E/built-2.txt")" = "built 2" ]
}

@test "e2e: the overlay runs the Claude CLI version pinned in tools/package.json (#140)" {
  # The runner passes the pin as a build arg, so moving it must also rebuild the cached
  # overlay layer: the bootstrap script itself no longer changes when the pin does.
  pin="$(sed -n 's/^[[:space:]]*"@anthropic-ai\/claude-code":[[:space:]]*"\([^"]*\)".*/\1/p' \
    "$BATS_TEST_DIRNAME/../tools/package.json")"
  [ -n "$pin" ]
  run docker run --rm "$IMAGE" claude --version
  [ "$status" -eq 0 ]
  [[ "$output" == *"$pin"* ]]
}
