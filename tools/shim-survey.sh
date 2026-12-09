#!/bin/bash
#
# Rank the APIs an app needs and a Mac does not have, from real binaries.
#
#   tools/shim-survey.sh [--target 10.13] <app-or-directory>...
#
# For every Mach-O in the input this reads the three things the ranking needs:
#
#   otool -L    the libraries the binary links
#   nm -m       which library each undefined symbol comes from
#               ("(undefined) external _UTTypePNG (from UniformTypeIdentifiers)")
#   otool -l    the binary's own deployment target
#
# `nm -u` alone cannot do this: it prints the names and drops the library, so
# there is no way to say which API an app is missing. `nm -m` is the same
# Command Line Tools and keeps the attribution.
#
# A framework is gated when this Mac does not have it at all, or when it first
# shipped after --target (data/shim/frameworks.tsv). The output is TSV, sorted by
# how many references the framework takes:
#
#   references  undefined symbols bound to it, over every binary
#   distinct    distinct symbol names
#   apps        how many bundles reach it
#
# Nothing here writes to the binaries.

set -o pipefail

# Inputs are collected one argument at a time: a path with a space in it
# ("My App.app") is a single argument and must stay one. Joining them into a
# string and letting the for loop split it silently dropped every such app.
inputs=()
while [ $# -gt 0 ]; do
  case "$1" in
    --target)
      [ $# -ge 2 ] || { printf 'shim-survey: --target needs a version\n' >&2; exit 1; }
      target="$2"
      shift
      ;;
    -h | --help)
      sed -n '2,24p' "$0" | sed 's/^# \{0,1\}//'
      exit 0
      ;;
    -*)
      printf 'shim-survey: unknown option %s\n' "$1" >&2
      exit 1
      ;;
    *) inputs+=("$1") ;;
  esac
  shift
done

[ "${#inputs[@]}" -gt 0 ] || { printf 'usage: shim-survey.sh [--target VERSION] <app-or-directory>...\n' >&2; exit 1; }
command -v otool >/dev/null 2>&1 || { printf 'shim-survey: otool not found (xcode-select --install)\n' >&2; exit 1; }
command -v nm >/dev/null 2>&1 || { printf 'shim-survey: nm not found (xcode-select --install)\n' >&2; exit 1; }

root=$(cd -P "$(dirname "$0")/.." && pwd) || exit 1
introduced="$root/data/shim/frameworks.tsv"
work=$(mktemp -d "${TMPDIR:-/tmp}/msoa-survey.XXXXXX") || exit 1
trap 'rm -rf "$work"' EXIT

if [ -z "$target" ]; then
  target=$(sw_vers -productVersion 2>/dev/null) || target=0
fi

# version_gt <a> <b> — true when a is greater than b.
version_gt() {
  awk -v a="$1" -v b="$2" 'BEGIN {
    n = split(a, x, "."); m = split(b, y, ".")
    for (i = 1; i <= 3; i++) {
      xv = (i <= n) ? x[i] + 0 : 0
      yv = (i <= m) ? y[i] + 0 : 0
      if (xv > yv) exit 0
      if (xv < yv) exit 1
    }
    exit 1
  }'
}

# present <library> — does this Mac have it?
present() {
  local name="$1"
  [ -e "/System/Library/Frameworks/$name.framework" ] && return 0
  [ -e "/System/Library/PrivateFrameworks/$name.framework" ] && return 0
  [ -e "/usr/lib/$name.dylib" ] && return 0
  [ -e "/usr/lib/lib$name.dylib" ] && return 0
  return 1
}

# gated <library> — absent, or first shipped after the target.
gated() {
  local name="$1" since
  if ! present "$name"; then
    return 0
  fi
  [ -f "$introduced" ] || return 1
  since=$(awk -F'\t' -v n="$name" '$1 == n { print $2 }' "$introduced")
  [ -n "$since" ] || return 1
  version_gt "$since" "$target"
}

# One row per (app, framework, symbol): the raw material for the ranking.
: >"$work/refs"

for input in "${inputs[@]}"; do
  [ -e "$input" ] || continue
  app=$(basename "$input" .app)
  find "$input" -type f -perm -u+x 2>/dev/null | while IFS= read -r candidate; do
    case "$(file -b "$candidate" 2>/dev/null)" in
      *Mach-O*) printf '%s\n' "$candidate" ;;
    esac
  done >"$work/binaries"

  while IFS= read -r binary; do
    [ -n "$binary" ] || continue
    nm -m "$binary" 2>/dev/null |
      sed -n 's/.*(undefined) external \(.*\) (from \([^)]*\)).*/\1\t\2/p' |
      while IFS=$'\t' read -r symbol library; do
        [ -n "$symbol" ] && [ -n "$library" ] || continue
        gated "$library" || continue
        case "$symbol" in
          _\$s* | _\$S*) kind=swift ;;
          _OBJC_CLASS_\$_* | _OBJC_METACLASS_\$_*) kind=objc-class ;;
          *) kind=c ;;
        esac
        printf '%s\t%s\t%s\t%s\n' "$app" "$library" "$symbol" "$kind" >>"$work/refs"
      done
  done <"$work/binaries"
done

if [ ! -s "$work/refs" ]; then
  printf '# nothing gated found for target %s\n' "$target"
  exit 0
fi

printf '# target %s\n' "$target"
printf 'framework\treferences\tdistinct\tapps\tkind\n'
# shellcheck disable=SC2016
awk -F'\t' '
  {
    key = $2 SUBSEP $3
    if (!(key in seen)) { seen[key] = 1; distinct[$2]++; symbol_kind[key] = $4 }
    refs[$2]++
    if (!(($2 SUBSEP $1) in app)) { app[$2 SUBSEP $1] = 1; apps[$2]++ }
    kinds[$2 SUBSEP $4] = 1
  }
  END {
    for (framework in refs) {
      kind = "c"
      if ((framework SUBSEP "swift") in kinds) kind = "swift"
      else if ((framework SUBSEP "objc-class") in kinds) kind = "objc-class"
      printf "%s\t%d\t%d\t%d\t%s\n", framework, refs[framework], distinct[framework], apps[framework], kind
    }
  }
' "$work/refs" | sort -t "$(printf '\t')" -k2,2nr
