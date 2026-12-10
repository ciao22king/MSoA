#!/bin/bash
# The profile lookup reads the bundle id of a fake app and finds its row in
# data/translate-profiles.tsv. Without /usr/libexec/PlistBuddy it uses the
# suite stub (tests/stubs/PlistBuddy), which answers Print :CFBundleIdentifier
# from a real plist.
#   ./tests/translate-profiles-lookup.sh
set -o pipefail
root=$(cd -P "$(dirname "$0")/.." && pwd) || exit 1
work=$(mktemp -d "${TMPDIR:-/tmp}/msoa-profiles.XXXXXX") || exit 1
trap 'rm -rf "$work"' EXIT

fail=0
bad() { printf 'FAIL  %s\n' "$*"; fail=1; }
good() { printf 'PASS  %s\n' "$*"; }

make_app() { # <dir> <bundle-id>
  mkdir -p "$1/Contents" || return 1
  cat >"$1/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0">
<dict>
	<key>CFBundleIdentifier</key>
	<string>$2</string>
	<key>CFBundleExecutable</key>
	<string>Fake</string>
</dict>
</plist>
PLIST
}

load_libs() {
  export MSOAg_ROOT="$root" MSOAg_LIB="$root/lib/msoa" MSOAg_DATA="$root/data"
  export MSOAg_LANG=en MSOAg_CLEANUP_PATHS=""
  if [ ! -x /usr/libexec/PlistBuddy ]; then
    export MSOA_PLISTBUDDY="$root/tests/stubs/PlistBuddy"
  fi
  for lib in "$root"/lib/msoa/*.sh; do . "$lib"; done
}

# --- a known app ---------------------------------------------------------

chrome="$work/Google Chrome.app"
make_app "$chrome" com.google.Chrome || exit 1
(
  load_libs
  row=$(msoa_profile_lookup "$chrome") || { bad "lookup for com.google.Chrome failed"; exit 1; }
  case "$row" in
    com.google.Chrome*) good "lookup prints the Chrome row" ;;
    *) bad "lookup row does not start with com.google.Chrome: $row" ;;
  esac
  case "$row" in
    *hardened-runtime*) good "the Chrome row lists hardened-runtime" ;;
    *) bad "the Chrome row lacks hardened-runtime: $row" ;;
  esac
)

# --- an unknown bundle id ------------------------------------------------

unknown="$work/Mystery.app"
make_app "$unknown" com.example.NotInTheCatalogue || exit 1
(
  load_libs
  if msoa_profile_lookup "$unknown" >/dev/null 2>&1; then
    bad "an unknown bundle id must return 1"
  else
    good "an unknown bundle id returns 1"
  fi
)

# --- msoa compat --json carries the profile -------------------------------

if [ "$(uname -s)" != "Darwin" ]; then
  printf 'SKIP  (compat runs on macOS only)\n'
else
  cout=$(bash "$root/bin/msoa" compat "$chrome" --json 2>&1) || cout=""
  case "$cout" in
    *'"profile"'*) good "compat --json prints a profile key" ;;
    *) bad "compat --json output has no profile key: $cout" ;;
  esac
fi

# --- a blocker that translation cannot fix -------------------------------

# Take the first catalogue row that lists kext-required, and use its id.
kext_id=$(awk -F'\t' '$4 ~ /(^|,)kext-required(,|$)/ { print $1; exit }' "$root/data/translate-profiles.tsv")
if [ -z "$kext_id" ]; then
  printf 'SKIP  no catalogue row lists kext-required\n'
else
  kext_app="$work/Kext.app"
  make_app "$kext_app" "$kext_id" || exit 1
  out=$(
    load_libs
    msoa_profile_summary "$kext_app" 2>&1
  )
  case "$out" in
    *"this app needs kext-required"*) good "summary warns about kext-required" ;;
    *) bad "summary did not warn about kext-required (id $kext_id): $out" ;;
  esac
fi

# --- a bundled framework is reported, not warned about -------------------

fw_dir=$(mktemp -d "${TMPDIR:-/tmp}/msoa-fw.XXXXXX") || exit 1
printf 'bundle_id\tname\tclass\tblockers\tstrategy\tnote\n' > "$fw_dir/translate-profiles.tsv"
printf 'com.example.frameworkapp\tFrameworkApp\tnative-appkit\tqt-framework\tre-sign helpers inside-out, drop runtime flag\tmay still crash: Qt uses newer APIs\n' >> "$fw_dir/translate-profiles.tsv"
fw_app="$work/Framework.app"
make_app "$fw_app" com.example.frameworkapp || exit 1
out=$(
  export MSOAg_ROOT="$root" MSOAg_LIB="$root/lib/msoa" MSOAg_DATA="$fw_dir"
  export MSOAg_LANG=en MSOAg_CLEANUP_PATHS=""
  if [ ! -x /usr/libexec/PlistBuddy ]; then
    export MSOA_PLISTBUDDY="$root/tests/stubs/PlistBuddy"
  fi
  for lib in "$root"/lib/msoa/*.sh; do . "$lib"; done
  msoa_profile_summary "$fw_app" 2>&1
)
rm -rf "$fw_dir"
case "$out" in
  *"framework: qt-framework"*) good "summary reports framework: qt-framework" ;;
  *) bad "summary did not report the framework: $out" ;;
esac

[ "$fail" = "0" ] || exit 1
printf 'translate-profiles-lookup: clean\n'
