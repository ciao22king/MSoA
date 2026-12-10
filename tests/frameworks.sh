#!/bin/bash
# msoa_detect_frameworks must find bundled frameworks inside an app and print
# one token per framework, and report none on an empty tree.
#   ./tests/frameworks.sh
set -o pipefail
root=$(cd -P "$(dirname "$0")/.." && pwd) || exit 1
work=$(mktemp -d "${TMPDIR:-/tmp}/msoa-frameworks.XXXXXX") || exit 1
trap 'rm -rf "$work"' EXIT

fail=0
bad() { printf 'FAIL  %s\n' "$*"; fail=1; }
good() { printf 'PASS  %s\n' "$*"; }

export MSOAg_ROOT="$root" MSOAg_LIB="$root/lib/msoa" MSOAg_DATA="$root/data"
export MSOAg_LANG=en MSOAg_CLEANUP_PATHS=""
for lib in "$root"/lib/msoa/*.sh; do . "$lib"; done

# --- a fake app carrying four frameworks -------------------------------

app="$work/Fake.app"
mkdir -p "$app/Contents/Frameworks/Chromium Embedded Framework.framework"
mkdir -p "$app/Contents/Frameworks/QtCore.framework"
mkdir -p "$app/Contents/Frameworks/MonoBundle"
mkdir -p "$app/Contents/Frameworks"
printf 'x\n' > "$app/Contents/Frameworks/Chromium Embedded Framework.framework/x"
printf 'y\n' > "$app/Contents/Frameworks/QtCore.framework/y"
printf 'z\n' > "$app/Contents/Frameworks/MonoBundle/z"
printf 'u\n' > "$app/Contents/Frameworks/UnityPlayer.dylib"

out=$(msoa_detect_frameworks "$app")
tokens=$(printf '%s\n' "$out" | cut -f1 | sort -u)
expected="cef-bundle
dotnet-runtime
qt-framework
unity-engine"
if [ "$tokens" = "$expected" ]; then
  good "detects exactly cef-bundle, qt-framework, dotnet-runtime, unity-engine"
else
  bad "unexpected tokens: $(printf '%s' "$tokens" | tr '\n' ' ')"
fi

# --- an empty tree prints nothing --------------------------------------

empty="$work/Empty.app"
mkdir -p "$empty/Contents"
out2=$(msoa_detect_frameworks "$empty")
if [ -z "$out2" ]; then
  good "empty tree prints nothing"
else
  bad "empty tree printed: $out2"
fi

# --- a missing path returns 1 ------------------------------------------

if msoa_detect_frameworks "$work/does-not-exist" >/dev/null 2>&1; then
  bad "missing path did not return 1"
else
  good "missing path returns 1"
fi

[ "$fail" = "0" ] || exit 1
printf 'frameworks: clean\n'
# --- msoa_frameworks_json --------------------------------------------------

empty2="$work/Empty2.app"
mkdir -p "$empty2/Contents"
json_empty=$(msoa_frameworks_json "$empty2")
if [ "$json_empty" = "[]" ]; then
  good "frameworks_json on empty prints []"
else
  bad "frameworks_json on empty printed: $json_empty"
fi

qtapp="$work/Qt.app"
mkdir -p "$qtapp/Contents/Frameworks/QtCore.framework"
printf 'y\n' > "$qtapp/Contents/Frameworks/QtCore.framework/y"
json_qt=$(msoa_frameworks_json "$qtapp")
if [ "$json_qt" = '["qt-framework"]' ]; then
  good "frameworks_json prints [\"qt-framework\"]"
else
  bad "frameworks_json printed: $json_qt"
fi

# --- a second fake app carrying electron, flutter, moltenvk ---------------

app2="$work/Fake2.app"
mkdir -p "$app2/Contents/Frameworks/Electron Framework.framework"
mkdir -p "$app2/Contents/Frameworks/FlutterMacOS.framework"
mkdir -p "$app2/Contents/Frameworks/MoltenVK.framework"
printf 'x\n' > "$app2/Contents/Frameworks/Electron Framework.framework/x"
printf 'y\n' > "$app2/Contents/Frameworks/FlutterMacOS.framework/y"
printf 'z\n' > "$app2/Contents/Frameworks/MoltenVK.framework/z"

out2=$(msoa_detect_frameworks "$app2")
tokens2=$(printf '%s\n' "$out2" | cut -f1 | sort -u)
expected2="electron
flutter
moltenvk"
if [ "$tokens2" = "$expected2" ]; then
  good "detects exactly electron, flutter, moltenvk"
else
  bad "unexpected tokens: $(printf '%s' "$tokens2" | tr '\n' ' ')"
fi

# --- msoa frameworks <app> --json --------------------------------------

fq="$work/FakeQt.app"
mkdir -p "$fq/Contents/Frameworks/QtCore.framework"
printf 'y\n' > "$fq/Contents/Frameworks/QtCore.framework/y"

"$root/bin/msoa" frameworks "$fq" --json > "$work/out.json" 2>"$work/err.txt"
rc=$?
if [ "$rc" -eq 0 ]; then
  good "msoa frameworks --json returns 0"
else
  bad "msoa frameworks --json returned $rc"
fi
if grep -q '"qt-framework"' "$work/out.json"; then
  good "msoa frameworks --json contains qt-framework"
else
  bad "msoa frameworks --json missing qt-framework"
fi
if command -v python3 >/dev/null 2>&1; then
  if python3 -m json.tool "$work/out.json" >/dev/null 2>&1; then
    good "msoa frameworks --json is valid JSON"
  else
    bad "msoa frameworks --json is not valid JSON"
  fi
else
  printf 'SKIP  python3 not found\n'
fi

# --- msoa frameworks (no args) lists the packs -----------------------

out=$("$root/bin/msoa" frameworks 2>&1)
rc=$?
if [ "$rc" -eq 0 ]; then
  good "msoa frameworks with no args returns 0"
else
  bad "msoa frameworks with no args returned $rc"
fi
if printf '%s\n' "$out" | grep -q 'framework packs'; then
  good "msoa frameworks with no args prints framework packs"
else
  bad "msoa frameworks with no args missing framework packs"
fi

# --- scan shows the frameworks found in the app -----------------------------

scanapp="$work/ScanQt.app"
mkdir -p "$scanapp/Contents/MacOS" "$scanapp/Contents/Frameworks/QtCore.framework"
printf 'y\n' > "$scanapp/Contents/Frameworks/QtCore.framework/y"
cat >"$scanapp/Contents/Info.plist" <<'PLIST'
<?xml version="1.0"?><plist version="1.0"><dict><key>CFBundleIdentifier</key><string>com.example.qt</string><key>CFBundleExecutable</key><string>Fake</string><key>LSMinimumSystemVersion</key><string>12.0</string></dict></plist>
PLIST
printf 'fake\n' > "$scanapp/Contents/MacOS/Fake"

MSOA_ALLOW_UNSUPPORTED=1 "$root/bin/msoa" scan "$scanapp" > "$work/scan.out" 2>&1
if grep -q 'qt-framework' "$work/scan.out"; then
  good "scan shows qt-framework"
else
  bad "scan missing qt-framework"
  cat "$work/scan.out"
fi
