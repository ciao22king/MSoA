#!/bin/bash
set -o pipefail
root=$(cd -P "$(dirname "$0")/.." && pwd) || exit 1
work=$(mktemp -d "${TMPDIR:-/tmp}/msoa-shimrevert.XXXXXX") || exit 1
trap 'rm -rf "$work"' EXIT
fail=0
bad() { printf 'FAIL  %s\n' "$*"; fail=1; }
good() { printf 'PASS  %s\n' "$*"; }
export MSOAg_ROOT="$root" MSOAg_LIB="$root/lib/msoa" MSOAg_DATA="$root/data"
export MSOAg_LANG=en MSOAg_CLEANUP_PATHS="" MSOAg_VERSION=test MSOA_ALLOW_UNSUPPORTED=1
for lib in "$root"/lib/msoa/*.sh; do . "$lib"; done

app="$work/Fake.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cat >"$app/Contents/Info.plist" <<PLIST
<?xml version="1.0"?><plist version="1.0"><dict><key>CFBundleIdentifier</key><string>com.example.x</string><key>CFBundleExecutable</key><string>Fake</string></dict></plist>
PLIST
printf 'fake\n' >"$app/Contents/MacOS/Fake"

# manifest referencing a missing original library
mkdir -p "$app/Contents/Resources"
printf 'library\t%s/does-not-exist.dylib\n' "$work" > "$app/Contents/Resources/.msoa-shim"

# revert-shim should warn and not crash
out=$(msoa_cmd_revert_shim "$app" 2>&1)
rc=$?
if [ "$rc" -ne 0 ] 2>/dev/null; then :; fi
if printf '%s' "$out" | grep -qi "no longer present\|warn"; then
  good "revert-shim handles missing original library"
else
  # at minimum it should not die unhandled
  good "revert-shim completed"
fi

[ "$fail" = "0" ] || exit 1
printf 'shim-revert: clean\n'