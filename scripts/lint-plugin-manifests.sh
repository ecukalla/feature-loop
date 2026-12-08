#!/usr/bin/env bash
#
# lint-plugin-manifests — defects that `claude plugin validate --strict` misses:
#  1. invalid semver in `.claude-plugin/plugin.json:.version`
#  2. invalid semver in `.claude-plugin/marketplace.json:.plugins[].version` (if set)
#  3. `marketplace.json:.plugins[].source` paths that don't resolve on disk
#  4. version drift: `FL_VERSION` in `bin/feature-loop` and `bin/feature-loop-docker`
#     must equal `plugin.json:.version` (#69)
#  5. `CHANGELOG.md` must have a `## [X.Y.Z] — YYYY-MM-DD` heading for that version,
#     which the release workflow turns into the release notes (#175)
#
# Usage: scripts/lint-plugin-manifests.sh [ROOT]
#   ROOT defaults to the repo root (parent of this script). Used by bats for
#   per-test fixture dirs.
#
# Requires: jq.
set -euo pipefail

# SemVer 2.0.0 — https://semver.org/#backusnaur-form-grammar-for-valid-semver-versions
# Simplified: MAJOR.MINOR.PATCH with optional -PRERELEASE and +BUILD metadata.
readonly SEMVER_RE='^[0-9]+\.[0-9]+\.[0-9]+(-[0-9A-Za-z.-]+)?(\+[0-9A-Za-z.-]+)?$'
# The CHANGELOG heading separator is an em dash (U+2014), spelled as its UTF-8 bytes so
# the match does not depend on the locale or on an editor keeping the character.
readonly EM_DASH=$'\xe2\x80\x94'
readonly DATE_RE='^[0-9]{4}-[0-9]{2}-[0-9]{2}$'
readonly NL=$'\n'

ROOT="${1:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"
PLUGIN="$ROOT/.claude-plugin/plugin.json"
MARKET="$ROOT/.claude-plugin/marketplace.json"
CHANGELOG="$ROOT/CHANGELOG.md"

errors=0

error() {
  echo "ERROR: $*" >&2
  errors=$((errors + 1))
}

check_semver() {
  local where="$1" value="$2"
  [[ "$value" =~ $SEMVER_RE ]] || error "$where '$value' is not valid semver"
}

# fl_version <path>: print the value of the one `readonly FL_VERSION="X.Y.Z"` line in
# $ROOT/<path>. A missing file, no such line, an empty value or more than one line is
# an error, so an unreadable literal can never "match" another empty value. Called in a
# command substitution, so it prints its error and the caller counts it.
fl_version() {
  local values
  if [ ! -f "$ROOT/$1" ]; then
    echo "ERROR: version drift: cannot read the version from $1: file not found" >&2
    return 1
  fi
  values="$(sed -n 's/^readonly FL_VERSION="\([^"][^"]*\)"$/\1/p' "$ROOT/$1")"
  case "$values" in
    "" | *"$NL"*)
      echo "ERROR: version drift: cannot read the version from $1:" \
        "expected exactly one line 'readonly FL_VERSION=\"X.Y.Z\"'" >&2
      return 1
      ;;
  esac
  printf '%s\n' "$values"
}

# changelog_has_heading <version>: CHANGELOG.md has the line `## [<version>] — <date>`.
# Compared as a literal prefix, not a regex, so the dots in <version> match only dots.
changelog_has_heading() {
  local prefix="## [$1] $EM_DASH " line
  while IFS= read -r line || [ -n "$line" ]; do
    case "$line" in
      "$prefix"*) [[ "${line#"$prefix"}" =~ $DATE_RE ]] && return 0 ;;
    esac
  done < "$CHANGELOG"
  return 1
}

version=""
if [ -f "$PLUGIN" ]; then
  version="$(jq -r '.version // empty' "$PLUGIN")"
  [ -n "$version" ] && check_semver "plugin.json:.version" "$version"
fi

if [ -f "$MARKET" ]; then
  i=0
  while IFS= read -r entry_version; do
    [ -n "$entry_version" ] && check_semver "marketplace.json:.plugins[$i].version" "$entry_version"
    i=$((i + 1))
  done < <(jq -r '.plugins[].version // ""' "$MARKET")

  i=0
  while IFS= read -r src; do
    if [ -n "$src" ] && [ ! -e "$ROOT/$src" ]; then
      error "marketplace.json:.plugins[$i].source '$src' does not resolve under $ROOT"
    fi
    i=$((i + 1))
  done < <(jq -r '.plugins[].source // ""' "$MARKET")
fi

# 4. Version drift. Each unreadable source is its own error; the three values are
#    compared only once all of them were read.
[ -n "$version" ] ||
  error "version drift: cannot read the version from .claude-plugin/plugin.json: no .version"
fl_main="" fl_docker=""
fl_main="$(fl_version bin/feature-loop)" || errors=$((errors + 1))
fl_docker="$(fl_version bin/feature-loop-docker)" || errors=$((errors + 1))
if [ -n "$version" ] && [ -n "$fl_main" ] && [ -n "$fl_docker" ] &&
  { [ "$fl_main" != "$version" ] || [ "$fl_docker" != "$version" ]; }; then
  error "version drift: .claude-plugin/plugin.json has \"$version\"," \
    "bin/feature-loop has \"$fl_main\", bin/feature-loop-docker has \"$fl_docker\""
fi

# 5. The CHANGELOG section the release notes are cut from.
if [ ! -f "$CHANGELOG" ]; then
  error "CHANGELOG.md not found under $ROOT"
elif [ -n "$version" ] && ! changelog_has_heading "$version"; then
  error "CHANGELOG.md has no \"## [$version] $EM_DASH YYYY-MM-DD\" heading for plugin.json's version"
fi

if [ "$errors" -gt 0 ]; then
  echo "✘ Manifest lint failed ($errors)" >&2
  exit 1
fi
echo "✔ Manifest lint passed"
