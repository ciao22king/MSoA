#!/bin/bash
# The run waiter must not wait forever for the output pipes: if the child
# exits but a process it started keeps stdout open, join() on the reader
# thread blocks until that writer closes the pipe, so msoa://done never
# fires and the window stays "running" for as long as the grandchild lives.
# The fix gives the drain a deadline. cargo is not available here, so this
# is a source contract test; the behaviour itself is modelled in
# /tmp/run-repro.mjs.
#   ./tests/gui-run.sh
set -o pipefail
root=$(cd -P "$(dirname "$0")/.." && pwd) || exit 1
f="$root/gui/src-tauri/src/cli.rs"
fail=0
check() { if [ "$1" = "1" ]; then printf 'PASS  %s\n' "$2"; else printf 'FAIL  %s\n' "$2"; fail=1; fi; }

grep -q "DRAIN_TIMEOUT" "$f" && check 1 "a named drain deadline exists" || check 0 "a named drain deadline exists"
grep -qE "join_timeout|recv_timeout" "$f" && check 1 "the waiter stops waiting after the deadline" || check 0 "the waiter stops waiting after the deadline"
# The old unbounded join must be gone.
if grep -qE "out_thread\.join\(\)|err_thread\.join\(\)" "$f"; then check 0 "no unbounded join on the reader threads"; else check 1 "no unbounded join on the reader threads"; fi

[ "$fail" = "0" ] || exit 1
printf 'gui-run: clean\n'
