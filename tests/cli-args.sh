#!/bin/bash
# The translate option parser must refuse missing/empty values, accept a path
# that starts with "-" after "--", and reject a wrong number of positional
# inputs instead of leaving an empty path.
#   ./tests/cli-args.sh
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

check_rc "-- accepts a path starting with -" 0 -- -weird.app
check_rc "empty --target= is refused" 1 SomeApp.app --target=
check_rc "empty --output= is refused" 1 SomeApp.app --output=
check_rc "empty --frameworks= is refused" 1 SomeApp.app --frameworks=
check_rc "empty --jobs= is refused" 1 SomeApp.app --jobs=
check_rc "missing input is refused" 1 --target 10.15
check_rc "two positional inputs are refused" 1 A.app B.app
check_rc "value option without value at end is refused" 1 SomeApp.app --target

[ "$fail" = "0" ] || exit 1
printf 'cli-args: clean\n'