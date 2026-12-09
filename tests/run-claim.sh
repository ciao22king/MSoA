#!/bin/bash
# msoa_run must claim a run id atomically after spawning: the old
# check-then-insert let two calls with the same id both spawn, and the
# second insert overwrote the first run (un-stoppable, racing done events).
#   ./tests/run-claim.sh
set -o pipefail
root=$(cd -P "$(dirname "$0")/.." && pwd) || exit 1
file="$root/gui/src-tauri/src/cli.rs"
fail=0
check() { if [ "$1" = "1" ]; then printf 'PASS  %s\n' "$2"; else printf 'FAIL  %s\n' "$2"; fail=1; fi; }
grep -q 'fn claim_run' "$file" && has=1 || has=0
check "$has" "cli.rs claims run ids through claim_run"
if grep -n '\.insert(run_id' "$file" >/dev/null 2>&1; then bad=0; else bad=1; fi
check "$bad" "cli.rs no longer inserts run ids unconditionally"
grep -q 'Entry::Vacant' "$file" && has=1 || has=0
check "$has" "cli.rs uses the vacant-entry claim"
[ "$fail" = "0" ] || exit 1
printf 'run-claim: clean\n'
