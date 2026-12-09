#!/bin/bash
# The translate option parser must refuse a missing value for --format, like it
# does for --target/--output/--frameworks/--jobs. Before the fix, "--format"
# at the end of the command line silently became "auto" (rc=0) so a mistyped
# command line did something different from what the user asked.
#   ./tests/translate-opts.sh
set -o pipefail
root=$(cd -P "$(dirname "$0")/.." && pwd) || exit 1
msoa_die() { printf 'DIE: %s\n' "$*" >&2; exit 1; }
eval "$(awk '/^msoa_parse_translate_opts\(\)/,/^}/' "$root/lib/msoa/50-translate.sh")"

fail=0
check_rc() { # <label> <want-rc> <args...>
  local label="$1" want="$2"; shift 2
  ( msoa_parse_translate_opts "$@" ) >/dev/null 2>&1
  local got=$?
  if [ "$got" = "127" ]; then
    printf 'FAIL  %s: tool missing, not a refusal (rc=127)\n' "$label"; fail=1
  elif [ "$got" = "$want" ]; then
    printf 'PASS  %s (rc=%s)\n' "$label" "$got"
  else
    printf 'FAIL  %s: got rc=%s want rc=%s\n' "$label" "$got" "$want"
    fail=1
  fi
}
check_rc "--format with no value at end is refused" 1 SomeApp.app --format
check_rc "--format with its value still works" 0 SomeApp.app --format dmg
check_rc "--format= with an empty value is refused (validation)" 1 SomeApp.app --format=
check_rc "--target with no value is refused" 1 SomeApp.app --target
check_rc "missing input is refused" 1 --format dmg
[ "$fail" = "0" ] || exit 1
printf 'translate-opts: clean\n'
