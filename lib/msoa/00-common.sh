# shellcheck shell=bash
#
# MSoA — shared helpers.
#
# Everything in this file must run on the /bin/bash 3.2 that ships with macOS.
# That means: no associative arrays, no ${var,,}, no mapfile, no [[ -v ]].

MSOAg_VERSION="${MSOAg_VERSION:-dev}"
MSOAg_STATE_DIR="${MSOAg_STATE_DIR:-$HOME/Library/Application Support/MSoA}"
MSOAg_DEFAULT_OUTPUT="${MSOAg_DEFAULT_OUTPUT:-$HOME/Applications/MSoA}"
MSOAg_FW_DIRS="${MSOAg_FW_DIRS:-$HOME/.msoa/frameworks:$MSOAg_ROOT/frameworks}"
MSOAg_FW_BASE="$MSOAg_FW_DIRS"
MSOAg_REPORT=""
MSOAg_LAST_REPORT=""
MSOAg_MOUNTED=""
MSOAg_CLEANUP_PATHS=""
MSOAg_TMPLIST="${MSOAg_TMPLIST:-${TMPDIR:-/tmp}/msoa-cleanup.$$}"

# ---------------------------------------------------------------------------
# output
# ---------------------------------------------------------------------------

msoa_paint() { # msoa_paint <color> <text...>
  local color="$1"
  shift
  if [ -t 1 ] && [ -z "${NO_COLOR:-}" ] && [ "${TERM:-dumb}" != "dumb" ]; then
    case "$color" in
      red) printf '\033[31m%s\033[0m' "$*" ;;
      green) printf '\033[32m%s\033[0m' "$*" ;;
      yellow) printf '\033[33m%s\033[0m' "$*" ;;
      blue) printf '\033[34m%s\033[0m' "$*" ;;
      dim) printf '\033[2m%s\033[0m' "$*" ;;
      bold) printf '\033[1m%s\033[0m' "$*" ;;
      *) printf '%s' "$*" ;;
    esac
  else
    printf '%s' "$*"
  fi
}

# Append a line to the open translation report (no-op when none is open).
msoa_log() {
  [ -n "$MSOAg_REPORT" ] || return 0
  printf '%s\n' "$*" >>"$MSOAg_REPORT" 2>/dev/null || true
}

# --- localization ----------------------------------------------------------
# English is the source language. A catalogue maps a complete English line to
# its translation; a line the catalogue does not hold stays English. That is
# the whole contract, and it is why no sentence is ever half translated: the
# dynamic parts (a path, a version) live in the lines that stay English until
# somebody writes their translation on purpose.

msoa_lang() {
  local tag
  tag="${MSOAg_LANG:-${MSOA_LANG:-${LC_ALL:-${LC_MESSAGES:-${LANG:-}}}}}"
  case "$tag" in
    it | it_* | it-* | IT | IT_* | IT-*) printf 'it' ;;
    ja | ja_* | ja-* | JA | JA_* | JA-*) printf 'ja' ;;
    *) printf 'en' ;;
  esac
}

# msoa_translate_message <line> — the same line in the current language.
msoa_translate_message() {
  local line="$1" lang file translated
  lang=$(msoa_lang)
  [ "$lang" = "en" ] && { printf '%s' "$line"; return 0; }
  file="${MSOAg_DATA:-$MSOAg_ROOT/data}/i18n/$lang.tsv"
  if [ -f "$file" ]; then
    if translated=$(awk -F'\t' -v key="$line" '$1 == key { print $2; found = 1 } END { exit found ? 0 : 1 }' "$file" 2>/dev/null); then
      printf '%s' "$translated"
      return 0
    fi
  fi
  printf '%s' "$line"
}

msoa_say() {
  local line
  line=$(msoa_translate_message "$*")
  printf '%s\n' "$line"
  msoa_log "$line"
}

msoa_ok() {
  local line
  line=$(msoa_translate_message "$*")
  printf '  %s %s\n' "$(msoa_paint green '[ok]')" "$line"
  msoa_log "  [ok] $line"
}

msoa_note() {
  local line
  line=$(msoa_translate_message "$*")
  printf '  %s %s\n' "$(msoa_paint dim '[--]')" "$line"
  msoa_log "  [--] $line"
}

msoa_warn() {
  local line
  line=$(msoa_translate_message "$*")
  printf '  %s %s\n' "$(msoa_paint yellow '[!]')" "$line" >&2
  msoa_log "  [!] $line"
}

msoa_err() {
  local line
  line=$(msoa_translate_message "$*")
  printf '%s %s\n' "$(msoa_paint red 'msoa:')" "$line" >&2
  msoa_log "msoa: $line"
}

msoa_die() { msoa_err "$*"; exit 1; }

msoa_heading() {
  local line
  line=$(msoa_translate_message "$*")
  printf '\n%s\n' "$(msoa_paint bold "$line")"
  msoa_log ""
  msoa_log "== $line =="
}

msoa_step() {
  printf '\n%s\n' "$(msoa_paint blue "$*")"
  msoa_log ""
  msoa_log "$*"
}

msoa_have() { command -v "$1" >/dev/null 2>&1; }

# msoa_json_escape <text> — safe inside a JSON string literal.
msoa_json_escape() {
  local s="$1"
  s=${s//\\/\\\\}
  s=${s//\"/\\\"}
  s=${s//$'\n'/\\n}
  s=${s//$'\r'/\\r}
  s=${s//$'\t'/\\t}
  s=$(printf '%s' "$s" | tr -d '\000-\010\013\014\016-\037')
  printf '%s' "$s"
}

# msoa_shell_quote <text> — safe to paste into a shell command line.
msoa_shell_quote() {
  local s="$1"
  case "$s" in
    *"'"*)
      s=${s//\"/\\\"}
      printf '"%s"\n' "$s"
      ;;
    *) printf "'%s'\n" "$s" ;;
  esac
}

msoa_require_macos() {
  if [ "$(uname -s)" != "Darwin" ] && [ "${MSOA_ALLOW_UNSUPPORTED:-0}" != "1" ]; then
    msoa_die "MSoA needs macOS; this host is $(uname -s). (Set MSOA_ALLOW_UNSUPPORTED=1 only for development.)"
  fi
}

# ---------------------------------------------------------------------------
# versions
# ---------------------------------------------------------------------------

# msoa_vercmp <a> <b> — prints -1, 0 or 1.
msoa_vercmp() {
  local IFS='.'
  local -a av bv
  local i a b
  # shellcheck disable=SC2206
  av=(${1:-0})
  # shellcheck disable=SC2206
  bv=(${2:-0})
  i=0
  while [ "$i" -lt 5 ]; do
    a="${av[$i]:-0}"
    b="${bv[$i]:-0}"
    a="${a%%[!0-9]*}"
    b="${b%%[!0-9]*}"
    [ -n "$a" ] || a=0
    [ -n "$b" ] || b=0
    a=$((10#$a))
    b=$((10#$b))
    if [ "$a" -gt "$b" ]; then
      printf '1\n'
      return 0
    fi
    if [ "$a" -lt "$b" ]; then
      printf -- '-1\n'
      return 0
    fi
    i=$((i + 1))
  done
  printf '0\n'
}

# msoa_version_ge <a> <b> — true when a >= b.
msoa_version_ge() { [ "$(msoa_vercmp "$1" "$2")" != "-1" ]; }

# msoa_version_max <a> <b> — prints the higher of the two.
msoa_version_max() {
  if [ "$(msoa_vercmp "$1" "$2")" = "1" ]; then
    printf '%s\n' "$1"
  else
    printf '%s\n' "$2"
  fi
}

# msoa_normalize_version <v> — "12" becomes "12.0".
msoa_normalize_version() {
  local v="$1"
  case "$v" in
    *.*) printf '%s\n' "$v" ;;
    "") printf '%s\n' "" ;;
    *) printf '%s.0\n' "$v" ;;
  esac
}

# ---------------------------------------------------------------------------
# paths
# ---------------------------------------------------------------------------

msoa_abspath() {
  local p="$1" d b
  if [ -d "$p" ]; then
    (cd "$p" >/dev/null 2>&1 && pwd)
    return 0
  fi
  d=$(dirname "$p")
  b=$(basename "$p")
  (cd "$d" >/dev/null 2>&1 && printf '%s/%s\n' "$(pwd)" "$b")
}

# msoa_relpath <from-dir> <to-dir> — relative path from one directory to another.
msoa_relpath() {
  local from="${1%/}" to="${2%/}"
  local IFS='/'
  local -a f t
  local i=0 common=0 out=""
  set -f
  # shellcheck disable=SC2206
  f=($from)
  # shellcheck disable=SC2206
  t=($to)
  set +f
  while [ "$i" -lt "${#f[@]}" ] && [ "$i" -lt "${#t[@]}" ]; do
    [ "${f[$i]}" = "${t[$i]}" ] || break
    i=$((i + 1))
  done
  common=$i
  while [ "$i" -lt "${#f[@]}" ]; do
    out="../$out"
    i=$((i + 1))
  done
  i=$common
  while [ "$i" -lt "${#t[@]}" ]; do
    out="$out${t[$i]}/"
    i=$((i + 1))
  done
  out="${out%/}"
  [ -n "$out" ] || out="."
  printf '%s\n' "$out"
}

# ---------------------------------------------------------------------------
# temporary files
# ---------------------------------------------------------------------------

msoa_tmpdir() {
  local d
  d=$(mktemp -d "${TMPDIR:-/tmp}/msoa.XXXXXX") || msoa_die "cannot create a temporary directory"
  printf '%s\n' "$d" >>"$MSOAg_TMPLIST" 2>/dev/null || true
  printf '%s\n' "$d"
}

msoa_cleanup_run() {
  local p
  # shellcheck source=/dev/null
  type msoa_dmg_detach >/dev/null 2>&1 && msoa_dmg_detach
  if [ -f "$MSOAg_TMPLIST" ]; then
    while IFS= read -r p; do
      if [ -n "$p" ] && [ -d "$p" ]; then
        rm -rf "$p" 2>/dev/null || true
      fi
    done <"$MSOAg_TMPLIST"
    rm -f "$MSOAg_TMPLIST" 2>/dev/null || true
  fi
  if [ -n "$MSOAg_CLEANUP_PATHS" ]; then
    printf '%s' "$MSOAg_CLEANUP_PATHS" | while IFS= read -r p; do
      if [ -n "$p" ] && [ -d "$p" ]; then
        rm -rf "$p" 2>/dev/null || true
      fi
    done
  fi
  MSOAg_CLEANUP_PATHS=""
}
