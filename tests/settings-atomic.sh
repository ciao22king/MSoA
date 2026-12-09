#!/bin/bash
# settings_save must write settings.json through a temp file + rename, like
# plugins_save: a direct fs::write truncates first, so an interrupted save
# left invalid JSON that read() then replaced with defaults.
#   ./tests/settings-atomic.sh
set -o pipefail
root=$(cd -P "$(dirname "$0")/.." && pwd) || exit 1
file="$root/gui/src-tauri/src/settings.rs"
fail=0
check() { if [ "$1" = "1" ]; then printf 'PASS  %s\n' "$2"; else printf 'FAIL  %s\n' "$2"; fail=1; fi; }
grep -q 'json.new' "$file" && has=1 || has=0
check "$has" "settings.rs stages the write in a .json.new sibling"
grep -q 'fs::rename' "$file" && has=1 || has=0
check "$has" "settings.rs replaces via rename"
if grep -n 'fs::write(&path' "$file" >/dev/null 2>&1; then bad=0; else bad=1; fi
check "$bad" "settings.rs no longer writes the destination directly"
[ "$fail" = "0" ] || exit 1
printf 'settings-atomic: clean\n'
