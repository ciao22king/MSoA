#!/bin/bash
# msoa ai --json must emit valid JSON even when the app path has quotes/newlines.
#   ./tests/ai-json.sh
set -o pipefail
root=$(cd -P "$(dirname "$0")/.." && pwd) || exit 1
work=$(mktemp -d "${TMPDIR:-/tmp}/msoa-aijson.XXXXXX") || exit 1
trap 'rm -rf "$work"' EXIT
fail=0
bad() { printf 'FAIL  %s\n' "$*"; fail=1; }
good() { printf 'PASS  %s\n' "$*"; }

mkdir -p "$work/bin"
printf '#!/bin/sh\nexit 0\n' > "$work/bin/curl"
chmod +x "$work/bin/curl"
export PATH="$work/bin:$PATH"

export MSOAg_ROOT="$root" MSOAg_LIB="$root/lib/msoa" MSOAg_DATA="$root/data"
export MSOAg_LANG=en MSOAg_CLEANUP_PATHS="" MSOAg_VERSION="test"
export MSOA_ALLOW_UNSUPPORTED=1

app="$work/Foo'Bar
Baz.app"
mkdir -p "$app/Contents/MacOS"
cat >"$app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0"?><plist version="1.0"><dict><key>CFBundleIdentifier</key><string>com.example.foo</string><key>CFBundleExecutable</key><string>Fake</string></dict></plist>
PLIST
printf 'fake\n' >"$app/Contents/MacOS/Fake"

for lib in "$root"/lib/msoa/*.sh; do . "$lib"; done

# dry-run --json writes the plan record to stdout (fd 3)
"$root/bin/msoa" ai "$app" --dry-run --json >"$work/out.json" 2>"$work/err.txt"
rc=$?
if [ "$rc" = "0" ]; then good "ai --json returns 0"; else bad "ai --json rc=$rc"; cat "$work/err.txt"; fi

if python3 - "$work/out.json" <<'PY' >/dev/null 2>&1
import json, sys
d = json.load(open(sys.argv[1]))
assert "target" in d
PY
then good "ai --json is valid JSON"; else bad "ai --json invalid JSON"; cat "$work/out.json"; fi

[ "$fail" = "0" ] || exit 1
printf 'ai-json: clean\n'
