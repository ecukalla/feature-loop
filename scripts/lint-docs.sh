#!/usr/bin/env bash
#
# lint-docs — fail when the docs drift from the code. Deterministic, zero tokens.
#  1. paths:     a repo path named in a doc (inline code, a relative link, or a token
#                inside a fenced block) must be tracked by git
#  2. line refs: docs must not cite `path:<line>` — line numbers go stale; cite a
#                function or section name instead
#  3. config:    every FL_* variable the bin/ scripts read from the environment is in
#                the table in docs/featureloop-config.md and vice versa, and simple
#                literal defaults agree
#
# Usage: scripts/lint-docs.sh [ROOT]
#   ROOT defaults to the repo root (parent of this script). Used by bats for
#   per-test fixture repos. ROOT must be a git work tree: "exists" means tracked.
#
# Exemptions: scripts/lint-docs.allow — one repo path or FL_* name per line.
#
# Only strings that look like repo paths are checked: they must contain a `/`, use
# plain path characters, and start with a tracked top-level directory. Globs,
# placeholders (`$VAR`, `<name>`), absolute paths and URLs are skipped.
set -euo pipefail
set -f # no globbing: doc text is split into tokens and must never be expanded

ROOT="${1:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"
cd "$ROOT"
git rev-parse --is-inside-work-tree > /dev/null 2>&1 || {
  echo "ERROR: $ROOT is not a git work tree" >&2
  exit 2
}

readonly ALLOW_FILE="scripts/lint-docs.allow"
readonly CONFIG_DOC="docs/featureloop-config.md"
readonly CODE_FILES="bin/feature-loop bin/feature-loop-docker"
readonly NL='
'
readonly TAB='	'

errors=0
report() {
  printf '%s:%s: %s\n' "$1" "$2" "$3" >&2
  errors=$((errors + 1))
}

# in_list <needle> <newline-separated list>
in_list() {
  case "$NL$2$NL" in *"$NL$1$NL"*) return 0 ;; esac
  return 1
}

TRACKED="$(git ls-files)"
TOPDIRS="$(printf '%s\n' "$TRACKED" | grep / | cut -d/ -f1 | sort -u || true)"
BASENAMES="$(printf '%s\n' "$TRACKED" | sed 's|.*/||' | sort -u)"
ALLOW=""
if [ -f "$ALLOW_FILE" ]; then
  ALLOW="$(grep -vE '^[[:space:]]*(#|$)' "$ALLOW_FILE" || true)"
fi

# True when <path> is a tracked file, or a directory holding tracked files.
is_tracked() {
  local p="${1%/}"
  in_list "$p" "$TRACKED" && return 0
  case "$NL$TRACKED" in *"$NL$p/"*) return 0 ;; esac
  return 1
}

# Resolve `.` and `..` segments so a relative link can be compared with git's paths.
normalize() {
  local IFS=/ part out=""
  # shellcheck disable=SC2086  # deliberate split on `/`; globbing is off (set -f)
  for part in $1; do
    case "$part" in
      '' | .) ;;
      ..)
        case "$out" in
          */*) out="${out%/*}" ;;
          *) out="" ;;
        esac
        ;;
      *) out="${out:+$out/}$part" ;;
    esac
  done
  printf '%s\n' "$out"
}

# check_path <doc> <line> <candidate> — report a repo-looking path that is not tracked.
check_path() {
  local doc="$1" n="$2" c="$3"
  c="${c#./}"
  c="${c%%:*}" # a `:line` suffix is reported by the line-ref check, not here
  while :; do
    case "$c" in
      *[.,\;\)]) c="${c%?}" ;; # trailing sentence punctuation
      *) break ;;
    esac
  done
  [[ "$c" =~ ^[A-Za-z0-9._/-]+$ ]] || return 0
  case "$c" in
    */*) ;;
    *) return 0 ;;
  esac
  in_list "${c%%/*}" "$TOPDIRS" || return 0
  in_list "$c" "$ALLOW" && return 0
  is_tracked "$c" || report "$doc" "$n" "path does not exist in the repo: $c"
}

# check_link <doc> <line> <target> — a relative markdown link must resolve.
check_link() {
  local doc="$1" n="$2" t="$3" resolved
  case "$t" in
    '#'* | /* | *://* | mailto:*) return 0 ;;
  esac
  t="${t%%#*}"
  [ -n "$t" ] || return 0
  resolved="$(normalize "$(dirname "$doc")/$t")"
  [ -n "$resolved" ] || return 0
  in_list "$resolved" "$ALLOW" && return 0
  is_tracked "$resolved" || report "$doc" "$n" "link target does not exist in the repo: $t"
}

readonly RE_SPAN='`([^`]+)`'
readonly RE_LINK='\]\(([^) ]+)\)'
readonly RE_LINEREF='([A-Za-z0-9_./-]+):([0-9]+)'

lint_doc() {
  local doc="$1" n=0 fence=0 line trimmed rest tok p whole inner
  while IFS= read -r line || [ -n "$line" ]; do
    n=$((n + 1))
    trimmed="${line#"${line%%[![:space:]]*}"}"
    case "$trimmed" in
      '```'* | '~~~'*)
        fence=$((1 - fence))
        continue
        ;;
    esac

    if [ "$fence" -eq 1 ]; then
      # Inside a fenced block: check each shell-ish token.
      local IFS=" $TAB\"'=()<>|;,\`"
      # shellcheck disable=SC2086  # deliberate split into tokens; globbing is off
      for tok in $line; do
        check_path "$doc" "$n" "$tok"
      done
      unset IFS
      continue
    fi

    # Copy each match out of BASH_REMATCH before calling a helper: the helpers run
    # their own regex tests, which overwrite it.
    rest="$line"
    while [[ "$rest" =~ $RE_SPAN ]]; do
      whole="${BASH_REMATCH[0]}"
      inner="${BASH_REMATCH[1]}"
      rest="${rest#*"$whole"}"
      check_path "$doc" "$n" "$inner"
    done

    rest="$line"
    while [[ "$rest" =~ $RE_LINK ]]; do
      whole="${BASH_REMATCH[0]}"
      inner="${BASH_REMATCH[1]}"
      rest="${rest#*"$whole"}"
      check_link "$doc" "$n" "$inner"
    done

    rest="$line"
    while [[ "$rest" =~ $RE_LINEREF ]]; do
      whole="${BASH_REMATCH[0]}"
      p="${BASH_REMATCH[1]#./}"
      rest="${rest#*"$whole"}"
      case "$p" in
        */*) in_list "$p" "$TRACKED" || continue ;;
        *) in_list "$p" "$BASENAMES" || continue ;;
      esac
      report "$doc" "$n" "line-number citation '$whole' will go stale; cite a function or section name"
    done
  done < "$doc"
}

# ---- check 3: the FL_* table in docs/featureloop-config.md vs the bin/ scripts ----

readonly RE_READ='\$\{(FL_[A-Z0-9_]+):[-?+=]'
readonly RE_ASSIGN='^[[:space:]]*(FL_[A-Z0-9_]+)="\$\{(FL_[A-Z0-9_]+):-([^}]*)\}"[[:space:]]*$'
readonly RE_SIMPLE='^[A-Za-z0-9._/:-]*$'
readonly RE_VAR='(FL_[A-Z0-9_]+)'

CODE_VARS=""     # "VAR<TAB>file<TAB>line" — first place each variable is read
CODE_DEFAULTS="" # "VAR<TAB>file<TAB>line<TAB>default" — simple literal self-assignments
DOC_VARS=""      # "VAR<TAB>line<TAB>default-cell<TAB>vars-in-row"

scan_code() {
  local f="$1" n=0 line rest v default
  while IFS= read -r line || [ -n "$line" ]; do
    n=$((n + 1))
    case "${line#"${line%%[![:space:]]*}"}" in '#'*) continue ;; esac
    if [[ "$line" =~ $RE_ASSIGN ]] && [ "${BASH_REMATCH[1]}" = "${BASH_REMATCH[2]}" ]; then
      v="${BASH_REMATCH[1]}"
      default="${BASH_REMATCH[3]}"
      if [[ "$default" =~ $RE_SIMPLE ]]; then
        CODE_DEFAULTS="$CODE_DEFAULTS$v$TAB$f$TAB$n$TAB$default$NL"
      fi
    fi
    rest="$line"
    while [[ "$rest" =~ $RE_READ ]]; do
      v="${BASH_REMATCH[1]}"
      rest="${rest#*"${BASH_REMATCH[0]}"}"
      case "$NL$CODE_VARS" in *"$NL$v$TAB"*) continue ;; esac
      CODE_VARS="$CODE_VARS$v$TAB$f$TAB$n$NL"
    done
  done < "$f"
}

scan_config_doc() {
  local n=0 line c1 c2 rest v count
  while IFS= read -r line || [ -n "$line" ]; do
    n=$((n + 1))
    case "$line" in '|'*) ;; *) continue ;; esac
    IFS='|' read -r _ c1 c2 _ <<< "$line"
    case "$c1" in *FL_*) ;; *) continue ;; esac
    c2="${c2#"${c2%%[![:space:]]*}"}"
    c2="${c2%"${c2##*[![:space:]]}"}"
    count=0
    rest="$c1"
    while [[ "$rest" =~ $RE_VAR ]]; do
      count=$((count + 1))
      rest="${rest#*"${BASH_REMATCH[1]}"}"
    done
    rest="$c1"
    while [[ "$rest" =~ $RE_VAR ]]; do
      v="${BASH_REMATCH[1]}"
      rest="${rest#*"$v"}"
      DOC_VARS="$DOC_VARS$v$TAB$n$TAB$c2$TAB$count$NL"
    done
  done < "$CONFIG_DOC"
}

lint_config() {
  local f v file n default dn cell count
  [ -f "$CONFIG_DOC" ] || return 0
  for f in $CODE_FILES; do
    [ -f "$f" ] && scan_code "$f"
  done
  scan_config_doc

  # Read by the code but missing from the table.
  while IFS="$TAB" read -r v file n; do
    [ -n "$v" ] || continue
    case "$NL$DOC_VARS" in *"$NL$v$TAB"*) continue ;; esac
    in_list "$v" "$ALLOW" && continue
    report "$file" "$n" "$v is read from the environment but is not in the table in $CONFIG_DOC"
  done <<< "$CODE_VARS"

  # In the table but read by neither script.
  while IFS="$TAB" read -r v dn cell count; do
    [ -n "$v" ] || continue
    case "$NL$CODE_VARS" in *"$NL$v$TAB"*) continue ;; esac
    in_list "$v" "$ALLOW" && continue
    report "$CONFIG_DOC" "$dn" "$v is documented but neither bin/ script reads it"
  done <<< "$DOC_VARS"

  # Simple literal defaults must agree with the table's Default cell.
  while IFS="$TAB" read -r v file n default; do
    [ -n "$v" ] || continue
    while IFS="$TAB" read -r dv dn cell count; do
      [ "$dv" = "$v" ] || continue
      [ "$count" -eq 1 ] || continue # a row naming several variables has no single default
      if [ -z "$default" ]; then
        case "$cell" in
          '`'*) report "$CONFIG_DOC" "$dn" "$v default is documented as $cell but the code's default is empty ($file, line $n)" ;;
        esac
      elif [ "$cell" != "\`$default\`" ]; then
        report "$CONFIG_DOC" "$dn" "$v default is documented as $cell but the code's default is \`$default\` ($file, line $n)"
      fi
    done <<< "$DOC_VARS"
  done <<< "$CODE_DEFAULTS"
}

# ---- run ----

DOCS="$(git ls-files -- README.md SECURITY.md CONTRIBUTING.md ROADMAP.md 'docs/*.md' 'commands/*.md')"
while IFS= read -r doc; do
  [ -n "$doc" ] && [ -f "$doc" ] && lint_doc "$doc"
done <<< "$DOCS"
lint_config

if [ "$errors" -gt 0 ]; then
  echo "lint-docs: $errors problem(s). Fix the doc, or list a deliberate exception in $ALLOW_FILE." >&2
  exit 1
fi
