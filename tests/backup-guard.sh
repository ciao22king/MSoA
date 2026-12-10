#!/bin/bash
# msoa_patch_min_os must not lower a plist whose backup could not be written:
# losing the backup means the original macOS gate is gone forever.
#   ./tests/backup-guard.sh
set -o pipefail
root=$(cd -P "$(dirname "$0")/.." && pwd) || exit 1
file="$root/lib/msoa/50-translate.sh"
fail=0
check() { if [ "$1" = "1" ]; then printf 'PASS  %s\n' "$2"; else printf 'FAIL  %s\n' "$2"; fail=1; fi; }

# The backup attempt is followed by a guard that skips the plist on failure.
if grep -n 'could not back up' "$file" >/dev/null 2>&1; then has=1; else has=0; fi
check "$has" "patch_min_os warns and skips when the backup is missing"

# The guard must use continue, not fall through to msoa_plist_set.
if awk '/could not back up/{getline; if ($0 ~ /continue/) ok=1} END{exit ok?0:1}' "$file"; then has=1; else has=0; fi
check "$has" "guard skips the plist with continue"

[ "$fail" = "0" ] || exit 1
printf 'backup-guard: clean\n'
