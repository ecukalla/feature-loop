#!/usr/bin/env bats
#
# Tests for scripts/release-notes.sh — the GitHub release notes for one version, cut
# from CHANGELOG.md by .github/workflows/release.yml (#175). Each test reads a fixture
# CHANGELOG that has the shapes the real one uses: hard-wrapped bullets, nested
# bullets, a blank line inside a list, a paragraph, the oldest version with no previous
# one, and the link references at the bottom.

setup() {
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  NOTES="$REPO_ROOT/scripts/release-notes.sh"
  FIX="$(mktemp -d)"
  cat > "$FIX/CHANGELOG.md" << 'EOF'
# Changelog

All notable changes are documented here. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/).

## [Unreleased]

- Not released yet.

## [1.1.0] — 2026-03-04

### Added

- A bullet that is wrapped
  over two lines.
- A parent bullet that is
  wrapped too:
  - a nested bullet, also
    wrapped;
  - a second nested bullet.

- A bullet after a blank line inside the list.

### Fixed

A paragraph that is
wrapped.

## [1.0.10] — 2026-02-10

### Fixed

- The tenth fix.

## [1.0.1] — 2026-02-03

### Fixed

- One fix.

## [1.0.0] — 2026-01-02

Initial release.

### Added

- Everything.

[Unreleased]: https://github.com/ecukalla/feature-loop/compare/v1.1.0...HEAD
[1.1.0]: https://github.com/ecukalla/feature-loop/releases/tag/v1.1.0
[1.0.10]: https://github.com/ecukalla/feature-loop/releases/tag/v1.0.10
[1.0.1]: https://github.com/ecukalla/feature-loop/releases/tag/v1.0.1
[1.0.0]: https://github.com/ecukalla/feature-loop/releases/tag/v1.0.0
EOF
}

teardown() {
  rm -rf "$FIX"
}

@test "release-notes prints the section without its heading, wrapped lines joined, nested bullets kept" {
  cat > "$FIX/expected" << 'EOF'
### Added

- A bullet that is wrapped over two lines.
- A parent bullet that is wrapped too:
  - a nested bullet, also wrapped;
  - a second nested bullet.

- A bullet after a blank line inside the list.

### Fixed

A paragraph that is wrapped.

**Full changelog:** https://github.com/ecukalla/feature-loop/compare/v1.0.10...v1.1.0
EOF
  run "$NOTES" 1.1.0 "$FIX/CHANGELOG.md"
  [ "$status" -eq 0 ]
  printf '%s\n' "$output" > "$FIX/actual"
  diff -u "$FIX/expected" "$FIX/actual"
}

@test "release-notes ends with a compare link to the next version heading below" {
  # 1.0.1 must not pick up 1.0.10's section, which comes first and shares its prefix.
  run "$NOTES" 1.0.1 "$FIX/CHANGELOG.md"
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "### Fixed" ]
  [ "${lines[1]}" = "- One fix." ]
  [ "${lines[2]}" = "**Full changelog:** https://github.com/ecukalla/feature-loop/compare/v1.0.0...v1.0.1" ]
  [ "${#lines[@]}" -eq 3 ]

  run "$NOTES" 1.0.10 "$FIX/CHANGELOG.md"
  [ "$status" -eq 0 ]
  [ "${lines[${#lines[@]} - 1]}" = "**Full changelog:** https://github.com/ecukalla/feature-loop/compare/v1.0.1...v1.0.10" ]
}

@test "release-notes prints the oldest version without a compare link or the link references" {
  run "$NOTES" 1.0.0 "$FIX/CHANGELOG.md"
  [ "$status" -eq 0 ]
  [ "$output" = "$(printf 'Initial release.\n\n### Added\n\n- Everything.')" ]
}

@test "release-notes never treats [Unreleased] as a version" {
  run "$NOTES" Unreleased "$FIX/CHANGELOG.md"
  [ "$status" -ne 0 ]
  [[ "$output" != *"Not released yet"* ]]

  # Nor as the previous version, even where it sits below a release.
  cat > "$FIX/odd.md" << 'EOF'
## [2.0.0] — 2026-05-06

- Two.

## [Unreleased]

## [1.9.0] — 2026-04-05

- One.
EOF
  run "$NOTES" 2.0.0 "$FIX/odd.md"
  [ "$status" -eq 0 ]
  [ "${lines[1]}" = "**Full changelog:** https://github.com/ecukalla/feature-loop/compare/v1.9.0...v2.0.0" ]
}

@test "release-notes fails with a clear message for a version with no section" {
  run "$NOTES" 9.9.9 "$FIX/CHANGELOG.md"
  [ "$status" -eq 1 ]
  [[ "$output" == *"no section for 9.9.9"* ]]
}

@test "release-notes fails for a section with no notes rather than publish an empty release" {
  printf '## [2.0.0] — 2026-05-06\n\n## [1.9.0] — 2026-04-05\n\n- One.\n' > "$FIX/empty.md"
  run "$NOTES" 2.0.0 "$FIX/empty.md"
  [ "$status" -eq 1 ]
  [[ "$output" == *"section for 2.0.0"*"is empty"* ]]
}

@test "release-notes rejects an argument that is not a version" {
  run "$NOTES" 1.0 "$FIX/CHANGELOG.md"
  [ "$status" -eq 2 ]
  run "$NOTES"
  [ "$status" -eq 2 ]
  [[ "$output" == *"Usage"* ]]
}

@test "release-notes reads the repo's CHANGELOG.md by default" {
  run "$NOTES" 0.6.0
  [ "$status" -eq 0 ]
  [ "${lines[0]}" = "### Security" ]
  [ "${lines[${#lines[@]} - 1]}" = "**Full changelog:** https://github.com/ecukalla/feature-loop/compare/v0.5.4...v0.6.0" ]
}

@test "release-notes runs under the system bash (3.2 on macOS)" {
  [ -x /bin/bash ] || skip "no /bin/bash"
  run /bin/bash "$NOTES" 1.0.1 "$FIX/CHANGELOG.md"
  [ "$status" -eq 0 ]
  [ "${lines[1]}" = "- One fix." ]
}
