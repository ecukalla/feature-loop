#!/usr/bin/env bash
#
# release-notes — print the GitHub release notes for one version, cut from CHANGELOG.md:
#  - the version's section without its `## [X.Y.Z] — YYYY-MM-DD` heading. The section
#    ends at the next `## [` heading or at the link references at the bottom of the
#    file, whichever comes first;
#  - hard-wrapped lines joined onto their bullet or paragraph, because GitHub renders a
#    line break in release notes as a break. Nested bullets keep their indentation;
#    headings, blank lines and fenced code blocks are kept as they are;
#  - then `**Full changelog:** <repo>/compare/v<prev>...v<version>`, where <prev> is the
#    next version heading below the section ([Unreleased] is skipped). The oldest
#    version has no previous one and gets no link.
#
# Usage: scripts/release-notes.sh <version> [CHANGELOG]
#   CHANGELOG defaults to CHANGELOG.md at the repo root (parent of this script).
#
# Exit status: 0 printed; 1 the CHANGELOG has no section for <version>, or an empty
# one; 2 usage error. Used by .github/workflows/release.yml (#175).
set -euo pipefail

readonly REPO_URL="https://github.com/ecukalla/feature-loop"
# Same simplified SemVer 2.0.0 as scripts/lint-plugin-manifests.sh.
readonly SEMVER_RE='^[0-9]+\.[0-9]+\.[0-9]+(-[0-9A-Za-z.-]+)?(\+[0-9A-Za-z.-]+)?$'

usage() {
  echo "Usage: scripts/release-notes.sh <version> [CHANGELOG]" >&2
  exit 2
}

if [ "$#" -lt 1 ] || [ "$#" -gt 2 ]; then usage; fi
version="$1"
changelog="${2:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/CHANGELOG.md}"
if ! [[ "$version" =~ $SEMVER_RE ]]; then
  echo "error: '$version' is not a version (X.Y.Z)" >&2
  usage
fi
if [ ! -f "$changelog" ]; then
  echo "error: $changelog not found" >&2
  exit 2
fi

# POSIX awk only (BSD awk on macOS, gawk and mawk on Linux). The program compares the
# heading as a literal prefix, never as a regex, so the dots in a version match only
# dots and 1.0.1 does not match [1.0.10]. awk exits 3 for no section, 4 for an empty one.
rc=0
awk -v version="$version" -v repo="$REPO_URL" '
  # End the bullet or paragraph being joined.
  function flush() {
    if (cur != "") { out[++n] = cur; cur = "" }
  }
  # Keep a line as it is; nothing is ever joined onto it.
  function put(line) { flush(); out[++n] = line }
  # The text between the brackets of a "## [...]" heading.
  function bracket(s) { sub(/^## \[/, "", s); sub(/\].*/, "", s); return s }

  BEGIN { head = "## [" version "]"; state = "before" }

  state == "before" {
    if (index($0, head) == 1 && (length($0) == length(head) || substr($0, length(head) + 1, 1) == " "))
      state = "in"
    next
  }

  # The link references ("[x.y.z]: https://...") end the section and the search.
  /^\[[^]]*\]:/ { exit }

  state == "in" && /^## \[/ { state = "after" }

  state == "after" {
    if (/^## \[/ && bracket($0) ~ /^[0-9]+\.[0-9]+\.[0-9]+/) { prev = bracket($0); exit }
    next
  }

  # state == "in": the section body.
  {
    line = $0
    if (fence) { put(line); if (line ~ /^[ \t]*(```|~~~)/) fence = 0; next }
    if (line ~ /^[ \t]*(```|~~~)/) { put(line); fence = 1; next }
    if (line ~ /^[ \t]*$/) { put(""); next }
    if (line ~ /^#/) { put(line); next }
    # A bullet or numbered item starts a new line, keeping its indentation.
    if (line ~ /^[ \t]*([-*+]|[0-9]+[.)])[ \t]/) { flush(); cur = line; next }
    # Any other line continues the current bullet or paragraph, or starts a paragraph.
    if (cur != "") { sub(/^[ \t]+/, "", line); cur = cur " " line; next }
    cur = line
  }

  END {
    if (state == "before") exit 3
    flush()
    first = 1
    while (first <= n && out[first] == "") first++
    last = n
    while (last >= first && out[last] == "") last--
    if (first > last) exit 4
    for (i = first; i <= last; i++) print out[i]
    if (prev != "") printf "\n**Full changelog:** %s/compare/v%s...v%s\n", repo, prev, version
  }
' "$changelog" || rc=$?

case "$rc" in
  0) ;;
  3)
    echo "error: $changelog has no section for $version (no \"## [$version]\" heading)" >&2
    exit 1
    ;;
  4)
    echo "error: the section for $version in $changelog is empty" >&2
    exit 1
    ;;
  *) exit "$rc" ;;
esac
