#!/usr/bin/env bats
#
# Tests for scripts/lint-docs.sh — the docs-drift linter. Each test builds a small
# fixture repo (the linter takes ROOT as its argument and treats "exists" as "tracked
# by git"), breaks one thing, and asserts the `file:line: message` diagnostic.

setup() {
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  LINT_DOCS="$REPO_ROOT/scripts/lint-docs.sh"
  FIX="$(mktemp -d)"
  (
    cd "$FIX" || exit 1
    git init -q
    mkdir -p bin docs scripts examples
    cat > bin/feature-loop << 'EOF'
#!/usr/bin/env bash
# A comment mentioning ${FL_COMMENTED:-x} must not count as a read.
FL_GATES="${FL_GATES:-}"
FL_MAX_ITERS="${FL_MAX_ITERS:-5}"
[ "${FL_NO_SPINNER:-0}" = 1 ] || true
EOF
    cat > bin/feature-loop-docker << 'EOF'
#!/usr/bin/env bash
FL_IMAGE="${FL_IMAGE:-}"
FL_ARCHIVE_DIR="${FL_ARCHIVE_DIR:-$HOME/.feature-loop}"
EOF
    cat > docs/featureloop-config.md << 'EOF'
# Config

| Variable | Default | Purpose |
|----------|---------|---------|
| `FL_GATES` | *(required)* | The gate. |
| `FL_MAX_ITERS` | `5` | Iterations. |
| `FL_NO_SPINNER` | *(unset)* | Inline read with a `0` fallback; not a real default. |
| `FL_IMAGE` | *(unset)* | Base image. |
| `FL_ARCHIVE_DIR` | `$HOME/.feature-loop` | Computed default; not compared. |
EOF
    cat > README.md << 'EOF'
# Fixture

See `bin/feature-loop`, the [config](docs/featureloop-config.md) and `examples/`.
EOF
    echo 'FL_GATES=true' > examples/.featureloop
    git add -A
  ) > /dev/null 2>&1
}

teardown() {
  rm -rf "$FIX"
}

# Append stdin to a tracked doc in the fixture (creating and staging it if new).
_doc() {
  cat >> "$FIX/$1"
  git -C "$FIX" add "$1"
}

@test "lint-docs passes a clean fixture and prints nothing" {
  run "$LINT_DOCS" "$FIX"
  [ "$status" -eq 0 ]
  [ -z "$output" ]
}

@test "lint-docs passes on this repository" {
  run "$LINT_DOCS"
  [ "$status" -eq 0 ]
}

@test "lint-docs runs under the system bash (3.2 on macOS)" {
  [ -x /bin/bash ] || skip "no /bin/bash"
  run /bin/bash "$LINT_DOCS" "$FIX"
  [ "$status" -eq 0 ]
}

@test "lint-docs rejects a ROOT that is not a git work tree" {
  plain="$(mktemp -d)"
  run "$LINT_DOCS" "$plain"
  rm -rf "$plain"
  [ "$status" -eq 2 ]
  [[ "$output" == *"not a git work tree"* ]]
}

@test "lint-docs flags an inline path that does not exist" {
  _doc README.md <<< 'Build it from `docs/missing.md`.'
  run "$LINT_DOCS" "$FIX"
  [ "$status" -eq 1 ]
  [[ "$output" == *"README.md:4: path does not exist in the repo: docs/missing.md"* ]]
}

@test "lint-docs treats a file that exists on disk but is untracked as missing" {
  echo x > "$FIX/docs/untracked.md"
  _doc README.md <<< 'See `docs/untracked.md`.'
  run "$LINT_DOCS" "$FIX"
  [ "$status" -eq 1 ]
  [[ "$output" == *"path does not exist in the repo: docs/untracked.md"* ]]
}

@test "lint-docs flags a path inside a fenced block, but not placeholders, globs or absolute paths" {
  _doc docs/guide.md << 'EOF'
# Guide

```sh
FL_DOCKERFILE=docker/base.Dockerfile
./bin/feature-loop --help
cat bin/nope.sh "docs/$NAME.md" docs/*.md /docs/abs.md ../docs/up.md
```
EOF
  run "$LINT_DOCS" "$FIX"
  [ "$status" -eq 1 ]
  # `docker/` is not a tracked top-level directory in the fixture, so it is not a repo
  # path here; `bin/nope.sh` is, and is the only finding.
  [[ "$output" == *"docs/guide.md:6: path does not exist in the repo: bin/nope.sh"* ]]
  [[ "$output" == *"1 problem(s)"* ]]
}

@test "lint-docs ignores paths under untracked top-level directories" {
  _doc README.md <<< 'The plan is `tasks/plan.md`; logs land in `tasks/logs/build-1.log`.'
  run "$LINT_DOCS" "$FIX"
  [ "$status" -eq 0 ]
}

@test "lint-docs resolves relative links from the doc's own directory" {
  _doc docs/guide.md << 'EOF'
# Guide

Good: [readme](../README.md), [example](../examples/.featureloop), [config](featureloop-config.md#variables).
Bad: [gone](../examples/gone.md).
Skipped: [site](https://example.com/docs/x.md), [anchor](#guide).
EOF
  run "$LINT_DOCS" "$FIX"
  [ "$status" -eq 1 ]
  [[ "$output" == *"docs/guide.md:4: link target does not exist in the repo: ../examples/gone.md"* ]]
  [[ "$output" == *"1 problem(s)"* ]]
}

@test "lint-docs flags a line-number citation of a repo file, not image tags or ports" {
  _doc README.md << 'EOF'
The call is at `bin/feature-loop:186,271` and in feature-loop-docker:40.
Use python:3.14-slim or node:22, on localhost:8080, at 12:30.
EOF
  run "$LINT_DOCS" "$FIX"
  [ "$status" -eq 1 ]
  [[ "$output" == *"README.md:4: line-number citation 'bin/feature-loop:186'"* ]]
  [[ "$output" == *"README.md:4: line-number citation 'feature-loop-docker:40'"* ]]
  [[ "$output" == *"2 problem(s)"* ]]
}

@test "lint-docs flags an FL_ variable the code reads but the table omits" {
  echo 'FL_NEW_KNOB="${FL_NEW_KNOB:-on}"' >> "$FIX/bin/feature-loop"
  run "$LINT_DOCS" "$FIX"
  [ "$status" -eq 1 ]
  [[ "$output" == *"bin/feature-loop:6: FL_NEW_KNOB is read from the environment but is not in the table"* ]]
  # The variable named only in a comment is not reported.
  [[ "$output" != *"FL_COMMENTED"* ]]
}

@test "lint-docs flags a documented FL_ variable that neither script reads" {
  _doc docs/featureloop-config.md <<< '| `FL_GONE` | *(unset)* | Removed long ago. |'
  run "$LINT_DOCS" "$FIX"
  [ "$status" -eq 1 ]
  [[ "$output" == *"docs/featureloop-config.md:10: FL_GONE is documented but neither bin/ script reads it"* ]]
}

@test "lint-docs flags a documented default that differs from the code's literal default" {
  sed -i.bak 's/| `FL_MAX_ITERS` | `5` |/| `FL_MAX_ITERS` | `7` |/' "$FIX/docs/featureloop-config.md"
  run "$LINT_DOCS" "$FIX"
  [ "$status" -eq 1 ]
  [[ "$output" == *"docs/featureloop-config.md:6: FL_MAX_ITERS default is documented as \`7\` but the code's default is \`5\`"* ]]
}

@test "lint-docs flags a documented literal default when the code's default is empty" {
  # The FL_DOCKERFILE case: the table promised a value the runner never applies.
  sed -i.bak 's/| `FL_IMAGE` | \*(unset)\* |/| `FL_IMAGE` | `python:3.14-slim` |/' "$FIX/docs/featureloop-config.md"
  run "$LINT_DOCS" "$FIX"
  [ "$status" -eq 1 ]
  [[ "$output" == *"docs/featureloop-config.md:8: FL_IMAGE default is documented as \`python:3.14-slim\` but the code's default is empty"* ]]
}

@test "lint-docs does not compare a default for a row that names several variables" {
  cat >> "$FIX/bin/feature-loop" << 'EOF'
FL_A_PROMPT="${FL_A_PROMPT:-alpha}"
FL_B_PROMPT="${FL_B_PROMPT:-beta}"
EOF
  _doc docs/featureloop-config.md <<< '| `FL_A_PROMPT` / `FL_B_PROMPT` | sensible defaults | Prompts. |'
  run "$LINT_DOCS" "$FIX"
  [ "$status" -eq 0 ]
}

@test "lint-docs honours scripts/lint-docs.allow for a path and for a variable" {
  echo 'FL_SECRET_SEAM="${FL_SECRET_SEAM:-}"' >> "$FIX/bin/feature-loop"
  _doc README.md <<< 'Create `docs/your-notes.md` yourself.'
  run "$LINT_DOCS" "$FIX"
  [ "$status" -eq 1 ]
  [[ "$output" == *"2 problem(s)"* ]]

  cat > "$FIX/scripts/lint-docs.allow" << 'EOF'
# a file the reader is told to create
docs/your-notes.md

FL_SECRET_SEAM
EOF
  run "$LINT_DOCS" "$FIX"
  [ "$status" -eq 0 ]
}
