#!/bin/bash
# The GUI probe (msoa --version, sw_vers) must have a deadline: a file that
# prints and then sleeps must not hang the window. Fails while system.rs
# waits with a bare .output() and no cap.
#
#   ./tests/probe-timeout.sh
set -o pipefail
root=$(cd -P "$(dirname "$0")/.." && pwd) || exit 1
file="$root/gui/src-tauri/src/system.rs"
fail=0
check() { if [ "$1" = "1" ]; then printf 'PASS  %s\n' "$2"; else printf 'FAIL  %s\n' "$2"; fail=1; fi; }
grep -q 'PROBE_TIMEOUT' "$file" && has=1 || has=0
check "$has" "system.rs caps probe time (PROBE_TIMEOUT)"
if grep -n '\.output()' "$file" >/dev/null 2>&1; then bare=0; else bare=1; fi
check "$bare" "system.rs has no bare .output() probe left"
grep -q 'fn run_capped' "$file" && has=1 || has=0
check "$has" "system.rs runs probes through run_capped"
[ "$fail" = "0" ] || exit 1
printf 'probe-timeout: clean\n'
