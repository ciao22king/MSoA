#!/bin/bash
# msoa revert must not report success when there is nothing to restore: a shim
# marker whose revert_shim fails (or a missing backup) must not increment the
# restored counter and must not re-sign the bundle.
#   ./tests/revert-noop.sh
set -o pipefail
root=$(cd -P "$(dirname "$0")/.." && pwd) || exit 1
work=$(mktemp -d "${TMPDIR:-/tmp}/msoa-revertnoop.XXXXXX") || exit 1
trap 'rm -rf "$work"' EXIT
fail=0
bad() { printf 'FAIL  %s\n' "$*"; fail=1; }
good() { printf 'PASS  %s\n' "$*"; }

export MSOAg_ROOT="$root" MSOAg_LIB="$root/lib/msoa" MSOAg_DATA="$root/data"
export MSOAg_LANG=en MSOAg_CLEANUP_PATHS="" MSOAg_VERSION=test MSOA_ALLOW_UNSUPPORTED=1
for lib in "$root"/lib/msoa/*.sh; do . "$lib"; done

app="$work/My App.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
printf '<?xml version="1.0"?><plist version="1.0"><dict><key>CFBundleIdentifier</key><string>x</string><key>CFBundleExecutable</key><string>F</string></dict></plist>' > "$app/Contents/Info.plist"
printf 'x\n' > "$app/Contents/MacOS/F"
# A shim marker with no real shim behind it: revert_shim will fail.
touch "$app/Contents/Resources/.msoa-shim"

out=$(msoa_cmd_revert "$app" 2>&1)
rc=$?
if printf '%s\n' "$out" | grep -q "re-signed after restore"; then
  bad "revert reported success with no real changes"; printf '%s\n' "$out"
else
  good "revert did not re-sign without real changes"
fi
if [ "$rc" = "0" ]; then good "revert exited 0"; else bad "rc=$rc"; fi

[ "$fail" = "0" ] || exit 1
printf 'revert-noop: clean\n'