#!/bin/bash
# msoa_cmd_bench reads $2 + shift 2 for --keep. As the last argument, shift 2
# fails (no set -e in bin/msoa) and the parse loop never advances: an infinite
# loop at 100% CPU. The parser must refuse a missing value.
#   ./tests/bench-opts.sh
set -o pipefail
root=$(cd -P "$(dirname "$0")/.." && pwd) || exit 1
. "$root/tests/lib-timeout.sh"
fail=0
msoa_timeout 5 "$root/bin/msoa" bench --keep >/dev/null 2>&1
rc=$?
if [ "$rc" = "124" ] || [ "$rc" = "137" ]; then
  printf 'FAIL  bench --keep with no value: hangs (killed by the watchdog)\n'; fail=1
elif [ "$rc" = "127" ]; then
  printf 'FAIL  bench --keep with no value: tool missing, not a refusal (rc=127)\n'; fail=1
elif [ "$rc" != "0" ]; then
  printf 'PASS  bench --keep with no value is refused (rc=%s)\n' "$rc"
else
  printf 'FAIL  bench --keep with no value: accepted (rc=0)\n'; fail=1
fi
[ "$fail" = "0" ] || exit 1
printf 'bench-opts: clean\n'
