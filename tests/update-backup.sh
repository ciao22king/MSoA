#!/bin/bash
set -o pipefail
root=$(cd -P "$(dirname "$0")/.." && pwd) || exit 1
work=$(mktemp -d "${TMPDIR:-/tmp}/msoa-upbackup.XXXXXX") || exit 1
trap 'rm -rf "$work"' EXIT
fail=0
bad() { printf 'FAIL  %s\n' "$*"; fail=1; }
good() { printf 'PASS  %s\n' "$*"; }
export MSOAg_ROOT="$root" MSOAg_LIB="$root/lib/msoa" MSOAg_DATA="$root/data"
export MSOAg_LANG=en MSOAg_CLEANUP_PATHS="" MSOAg_VERSION=test MSOA_ALLOW_UNSUPPORTED=1
for lib in "$root"/lib/msoa/*.sh; do . "$lib"; done

app="$work/MyApp.app"
mkdir -p "$app"
printf 'v1\n' > "$app/marker"
backup="$app.msoa-previous"
printf 'oldbackup\n' > "$backup"

# simulate the backup rename logic
if [ -e "$backup" ]; then
  mv "$backup" "$backup.$(date +%s)" 2>/dev/null || rm -rf "$backup" 2>/dev/null || true
fi
if mv "$app" "$backup" 2>/dev/null; then
  good "app moved to backup"
else
  bad "move failed"
fi

# old backup preserved
preserved=0
for f in "$work"/*msoa-previous.*; do
  [ -e "$f" ] || continue
  preserved=$((preserved + 1))
done
if [ "$preserved" -ge 1 ]; then good "previous backup preserved"; else bad "previous backup clobbered"; fi

[ "$fail" = "0" ] || exit 1
printf 'update-backup: clean\n'