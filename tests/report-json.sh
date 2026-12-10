#!/bin/bash
# msoa_write_translation_report must always emit valid JSON, even when the app
# name contains characters that need escaping.
#   ./tests/report-json.sh
set -o pipefail
root=$(cd -P "$(dirname "$0")/.." && pwd) || exit 1
work=$(mktemp -d "${TMPDIR:-/tmp}/msoa-reportjson.XXXXXX") || exit 1
trap 'rm -rf "$work"' EXIT
fail=0
bad() { printf 'FAIL  %s\n' "$*"; fail=1; }
good() { printf 'PASS  %s\n' "$*"; }

export MSOAg_ROOT="$root" MSOAg_LIB="$root/lib/msoa" MSOAg_DATA="$root/data"
export MSOAg_LANG=en MSOAg_CLEANUP_PATHS="" MSOAg_VERSION="test" MSOA_ALLOW_UNSUPPORTED=1
export MSOAg_PATCHED_PLISTS=2 MSOAg_PATCHED_BINARIES=3

# PlistBuddy stub
stub="$work/pb"
cat > "$stub" <<'STUB'
#!/bin/sh
case "$*" in
  *"Print :CFBundleIdentifier"*) printf '%s\n' "com.example.weird" ;;
  *"Print :LSMinimumSystemVersion"*) printf '12.0\n' ;;
  *) printf '12.0\n' ;;
esac
STUB
chmod +x "$stub"
export MSOA_PLISTBUDDY="$stub"

for lib in "$root"/lib/msoa/*.sh; do . "$lib"; done

app="$work/My \"Quoted\" App.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cat > "$app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>com.example.weird</string>
<key>CFBundleExecutable</key><string>Fake</string>
<key>LSMinimumSystemVersion</key><string>12.0</string>
</dict></plist>
PLIST
printf 'fake\n' > "$app/Contents/MacOS/Fake"

msoa_write_translation_report "$app" "10.15" >/dev/null 2>&1
f="$app/Contents/Resources/msoa-translation.json"
if [ -f "$f" ]; then good "report written"; else bad "no report"; fi

# must be valid JSON
if python3 - "$f" <<'PY' >/dev/null 2>&1
import json, sys
d = json.load(open(sys.argv[1]))
assert d["app"] == 'My "Quoted" App.app'
assert d["payloads"] is not None
PY
then good "report is valid JSON with escaped name"; else bad "invalid JSON or wrong name"; fi

[ "$fail" = "0" ] || exit 1
printf 'report-json: clean\n'