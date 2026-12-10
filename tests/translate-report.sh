#!/bin/bash
# msoa_write_translation_report leaves msoa-translation.json inside the app:
# schema 1, counters for patched plists and binaries, payload count, and the
# catalogue profile (or null). Validated with python3 when it is there.
#   ./tests/translate-report.sh
set -o pipefail
root=$(cd -P "$(dirname "$0")/.." && pwd) || exit 1
work=$(mktemp -d "${TMPDIR:-/tmp}/msoa-report.XXXXXX") || exit 1
trap 'rm -rf "$work"' EXIT

fail=0
bad() { printf 'FAIL  %s\n' "$*"; fail=1; }
good() { printf 'PASS  %s\n' "$*"; }

make_app() { # <dir> <bundle-id>
  mkdir -p "$1/Contents/MacOS" "$1/Contents/Resources" || return 1
  cat >"$1/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0">
<dict>
	<key>CFBundleIdentifier</key>
	<string>$2</string>
	<key>CFBundleExecutable</key>
	<string>Fake</string>
	<key>LSMinimumSystemVersion</key>
	<string>12.0</string>
</dict>
</plist>
PLIST
  printf 'fake\n' >"$1/Contents/MacOS/Fake"
}

# A PlistBuddy stub that answers only the two Print keys the report reads.
# The command is the argument after -c, so match the whole argument list.
make_stub() { # <path> <bundle-id>
  cat >"$1" <<STUB
#!/bin/sh
case "\$*" in
  *"Print :CFBundleIdentifier"*) printf '%s\n' "$2" ;;
  *"Print :LSMinimumSystemVersion"*) printf '12.0\n' ;;
  *) printf '12.0\n' ;;
esac
STUB
  chmod +x "$1"
}

load_libs() { # <stub-or-empty>
  export MSOAg_ROOT="$root" MSOAg_LIB="$root/lib/msoa" MSOAg_DATA="$root/data"
  export MSOAg_LANG=en MSOAg_CLEANUP_PATHS=""
  export MSOAg_VERSION="test"
  if [ -n "$1" ]; then
    export MSOA_PLISTBUDDY="$1"
  elif [ ! -x /usr/libexec/PlistBuddy ]; then
    export MSOA_PLISTBUDDY="$root/tests/stubs/PlistBuddy"
  fi
  for lib in "$root"/lib/msoa/*.sh; do . "$lib"; done
}

check_report() { # <app> <label>
  local app="$1" label="$2" f="$1/Contents/Resources/msoa-translation.json"
  if [ ! -f "$f" ]; then
    bad "$label: report file missing"
    return 0
  fi
  good "$label: report file exists"
  grep -q '"schema": 1' "$f" && good "$label: schema 1" || bad "$label: schema 1 missing"
  grep -q '"plists"' "$f" && good "$label: plists counter present" || bad "$label: plists counter missing"
  grep -q '"binaries"' "$f" && good "$label: binaries counter present" || bad "$label: binaries counter missing"
  grep -q '"frameworks"' "$f" && good "$label: frameworks key present" || bad "$label: frameworks key missing"
}

# --- an id that is not in the catalogue -----------------------------------

app1="$work/Fake.app"
make_app "$app1" com.example.NotInTheCatalogue || exit 1
stub1="$work/stub1"
make_stub "$stub1" com.example.NotInTheCatalogue
(
  load_libs "$stub1"
  msoa_write_translation_report "$app1" "10.15.7" >/dev/null 2>&1
)
check_report "$app1" "unknown id"
f1="$app1/Contents/Resources/msoa-translation.json"
if [ -f "$f1" ]; then
  grep -q '"profile": null' "$f1" && good "unknown id: profile is null" || bad "unknown id: profile should be null"
  if command -v python3 >/dev/null 2>&1; then
    python3 -m json.tool "$f1" >/dev/null 2>&1 && good "unknown id: JSON is valid" || bad "unknown id: JSON is invalid"
  else
    printf 'SKIP  python3 not available: JSON validity not checked\n'
  fi
fi

# --- Google Chrome ---------------------------------------------------------

app2="$work/Google Chrome.app"
make_app "$app2" com.google.Chrome || exit 1
stub2="$work/stub2"
make_stub "$stub2" com.google.Chrome
(
  load_libs "$stub2"
  msoa_write_translation_report "$app2" "10.15.7" >/dev/null 2>&1
)
check_report "$app2" "Chrome"
f2="$app2/Contents/Resources/msoa-translation.json"
if [ -f "$f2" ]; then
  grep -q '"profile": {"class": "electron"' "$f2" && good "Chrome: profile class is electron" || bad "Chrome: profile class electron missing"
  if command -v python3 >/dev/null 2>&1; then
    python3 -m json.tool "$f2" >/dev/null 2>&1 && good "Chrome: JSON is valid" || bad "Chrome: JSON is invalid"
  else
    printf 'SKIP  python3 not available: JSON validity not checked\n'
  fi
fi

[ "$fail" = "0" ] || exit 1
printf 'translate-report: clean\n'
