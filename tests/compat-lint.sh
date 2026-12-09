#!/bin/bash
#
# MSoA compatibility lint.
#
# MSoA claims to run on the oldest macOS it supports (10.13 High Sierra and
# later), which ships bash 3.2 and the BSD userland. This check keeps that claim
# true: it fails when a script grows a bash 4 feature or a GNU-only flag that
# macOS does not have.
#
#   ./tests/compat-lint.sh
#
# argv[1] (optional) limits the scan to one shell script.

set -o pipefail

root=$(cd -P "$(dirname "$0")/.." && pwd) || exit 1

if [ $# -gt 0 ]; then
  files="$*"
else
  files=""
  for f in "$root/bin/msoa" "$root/install.sh" "$root/uninstall.sh" \
    "$root"/lib/msoa/*.sh "$root"/tests/*.sh; do
    [ -f "$f" ] || continue
    # this file names the very patterns it forbids, so it cannot lint itself
    [ "$f" = "$root/tests/compat-lint.sh" ] && continue
    # portable-tools.sh holds the same patterns as data for its scan
    [ "$f" = "$root/tests/portable-tools.sh" ] && continue
    files="$files $f"
  done
fi

hits=0

report() { # <file> <line> <what>
  printf 'FAIL  %s:%s  %s\n' "${1#$root/}" "$2" "$3"
  hits=$((hits + 1))
}

# scan <file> <extended-regex> <description>
scan() {
  local file="$1" re="$2" what="$3" line n body
  [ -f "$file" ] || return 0
  while IFS= read -r line; do
    [ -n "$line" ] || continue
    n="${line%%:*}"
    body=$(printf '%s' "${line#*:}" | sed 's/^[[:space:]]*//')
    # a comment cannot execute, and these files document the rules they keep
    case "$body" in
      '#'*) continue ;;
    esac
    report "$file" "$n" "$what: $body"
  done <<EOF
$(grep -nE "$re" "$file" 2>/dev/null || true)
EOF
}

for f in $files; do
  # bash 4 and later: absent from bash 3.2, which is what macOS ships
  scan "$f" 'declare[[:space:]]+-A' 'bash 4 associative array'
  scan "$f" '(^|[^A-Za-z_])mapfile([^A-Za-z_]|$)' 'bash 4 mapfile'
  scan "$f" '(^|[^A-Za-z_])readarray([^A-Za-z_]|$)' 'bash 4 readarray'
  scan "$f" 'local[[:space:]]+-n([[:space:]]|$)' 'bash 4 nameref'
  scan "$f" '(^|[^A-Za-z_])coproc([^A-Za-z_]|$)' 'bash 4 coproc'
  scan "$f" '&>>' 'bash 4 &>> redirection'
  scan "$f" '\$\{[A-Za-z_][A-Za-z0-9_]*,,}' 'bash 4 ${var,,} case folding'
  scan "$f" '\$\{[A-Za-z_][A-Za-z0-9_]*\^\^}' 'bash 4 ${var^^} case folding'
  scan "$f" '\$\{[A-Za-z_][A-Za-z0-9_]*@[QEPAaKk]\}' 'bash 4 ${var@X} expansion'
  scan "$f" '\[\[[[:space:]]+-v[[:space:]]' 'bash 4 [[ -v ]]'

  # GNU userland: absent from a stock macOS
  scan "$f" 'readlink[[:space:]]+-[fe]' 'GNU readlink -f/-e'
  scan "$f" 'date[[:space:]]+-d[[:space:]]' 'GNU date -d'
  scan "$f" 'grep[[:space:]]+(-[A-Za-z]*[[:space:]]+)*-P' 'GNU grep -P'
  scan "$f" '(^|[^A-Za-z_-])sha256sum([^A-Za-z_]|$)' 'GNU sha256sum'
  scan "$f" '(^|[^A-Za-z_-])md5sum([^A-Za-z_]|$)' 'GNU md5sum'
  scan "$f" 'stat[[:space:]]+-c' 'GNU stat -c'
  scan "$f" 'mktemp[[:space:]]+--' 'GNU mktemp --'
  scan "$f" 'xargs[[:space:]]+-r' 'GNU xargs -r'
  scan "$f" 'sort[[:space:]]+-V' 'GNU sort -V'
  # sed -i needs an empty backup suffix on BSD; anything else is the GNU form
  scan "$f" "sed[[:space:]]+-i[[:space:]]+[^'\"]" 'GNU sed -i (macOS needs: sed -i '"''"')'

  # every file the Makefile-free install runs has to stay valid bash
  if ! bash -n "$f" >/dev/null 2>&1; then
    report "$f" 0 'not valid bash (bash -n)'
  fi
done

if [ "$hits" -gt 0 ]; then
  printf '\n%d compatibility issue(s) found\n' "$hits"
  exit 1
fi
printf 'compatibility lint: clean (bash 3.2, BSD userland)\n'
exit 0
