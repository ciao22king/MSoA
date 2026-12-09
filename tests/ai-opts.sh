#!/bin/bash
# msoa_cmd_ai takes values with "$2" + shift 2. When the option is the LAST
# argument, $2 is empty and `shift 2` with one argument left fails silently
# (no set -e in bin/msoa), so the while loop never advances: an infinite loop
# at 100% CPU. The parser must refuse a missing value, like convert/translate.
#   ./tests/ai-opts.sh
set -o pipefail
root=$(cd -P "$(dirname "$0")/.." && pwd) || exit 1
. "$root/tests/lib-timeout.sh"
fail=0
check_refused() { # <label> <args...>
  local label="$1"; shift
  msoa_timeout 5 "$root/bin/msoa" ai "$@" >/dev/null 2>&1
  local rc=$?
  if [ "$rc" = "124" ]; then
    printf 'FAIL  %s: hangs (killed by the watchdog)\n' "$label"; fail=1
  elif [ "$rc" = "127" ]; then
    printf 'FAIL  %s: tool missing, not a refusal (rc=127)\n' "$label"; fail=1
  elif [ "$rc" != "0" ]; then
    printf 'PASS  %s (refused, rc=%s)\n' "$label" "$rc"
  else
    printf 'FAIL  %s: accepted without a value (rc=0)\n' "$label"; fail=1
  fi
}
check_refused "ai --goal with no value" --goal
check_refused "ai --learn with no value" --learn
check_refused "ai --research with no value" --research
check_refused "ai -o with no value" -o
check_refused "ai --output with no value" --output
# a well-formed call must still parse (dry-run over a real file, offline-safe
# because --dry-run only profiles and prints the plan)
msoa_timeout 10 "$root/bin/msoa" ai "$root/README.md" --goal speed --dry-run >/dev/null 2>&1
rc=$?
if [ "$rc" = "124" ]; then printf 'FAIL  valid ai call hangs\n'; fail=1
elif [ "$rc" = "127" ]; then printf 'FAIL  valid ai call: tool missing, not a refusal (rc=127)\n'; fail=1
elif [ "$rc" != "0" ]; then printf 'FAIL  valid ai call refused (rc=%s)\n' "$rc"; fail=1
else printf 'PASS  valid ai call parses and runs (rc=0)\n'; fi
[ "$fail" = "0" ] || exit 1
printf 'ai-opts: clean\n'
