#!/bin/bash
# msoa CLI option parsing basics.
#   ./tests/cli-opts.sh
set -o pipefail
root=$(cd -P "$(dirname "$0")/.." && pwd) || exit 1
work=$(mktemp -d "${TMPDIR:-/tmp}/msoa-cliopts.XXXXXX") || exit 1
trap 'rm -rf "$work"' EXIT
fail=0
bad() { printf 'FAIL  %s\n' "$*"; fail=1; }
good() { printf 'PASS  %s\n' "$*"; }

# --help / -h
"$root/bin/msoa" --help >/dev/null 2>&1
[ $? = 0 ] && good "--help returns 0" || bad "--help non-zero"
"$root/bin/msoa" -h >/dev/null 2>&1
[ $? = 0 ] && good "-h returns 0" || bad "-h non-zero"

# translate refuses an option-like value for --output
app="$work/Foo.app"
mkdir -p "$app/Contents/MacOS"
cat >"$app/Contents/Info.plist" <<PLIST
<?xml version="1.0"?><plist version="1.0"><dict><key>CFBundleIdentifier</key><string>com.example.foo</string><key>CFBundleExecutable</key><string>Fake</string></dict></plist>
PLIST
printf 'fake\n' >"$app/Contents/MacOS/Fake"
MSOA_ALLOW_UNSUPPORTED=1 "$root/bin/msoa" translate "$app" --output --json >/dev/null 2>&1
rc=$?
if [ "$rc" != "0" ]; then good "translate --output --json is refused (rc=$rc)"; else bad "translate --output --json accepted"; fi

[ "$fail" = "0" ] || exit 1
printf 'cli-opts: clean\n'
