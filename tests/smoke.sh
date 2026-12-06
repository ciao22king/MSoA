#!/bin/bash
#
# MSoA smoke test.
#
# Runs the real CLI against stubbed macOS tools, so it works on any machine.
# It covers: detection, scan, inspect, translate (with and without a framework
# pack), strict mode, dry run, overwrite protection, revert, run, install,
# history, doctor, the installer and the uninstaller.
#
#   ./tests/smoke.sh

set -o pipefail

root=$(cd -P "$(dirname "$0")/.." && pwd) || exit 1
work=$(mktemp -d "${TMPDIR:-/tmp}/msoa-smoke.XXXXXX") || exit 1
trap 'rm -rf "$work"' EXIT

export PATH="$root/tests/stubs:$PATH"
export MSOA_PLISTBUDDY="$root/tests/stubs/PlistBuddy"
export MSOA_ALLOW_UNSUPPORTED=1
export MSOA_OS_VERSION="10.15.7"
export MSOA_ARCH="x86_64"
export MSOA_STATE_DIR="$work/state"
export MSOAg_STATE_DIR="$work/state"
export MSOA_TEST_LOG="$work/toolcalls.log"
export MSOA_HW_MODEL="MacBookPro18,3"
export MSOA_HW_CHIP="Apple M1 Pro"
export MSOA_HW_CORES="8"
export MSOA_HW_RAM_BYTES="17179869184"
export MSOA_HW_GPU="Apple M1 Pro"
export MSOA_HW_METAL="Supported"
export MSOA_HW_AVX2="0"
export MSOA_HW_DISK_FREE_KB="104857600"
# The suite asserts English output, so it pins the language instead of trusting
# the runner's locale; the localization tests override it per call.
export MSOA_LANG=en
: >"$MSOA_TEST_LOG"

chmod +x "$root"/tests/stubs/* 2>/dev/null || true

MSOA="$root/bin/msoa"
pass=0
fail=0

check() { # <0|1> <description>
  if [ "$1" = "1" ]; then
    printf 'PASS  %s\n' "$2"
    pass=$((pass + 1))
  else
    printf 'FAIL  %s\n' "$2"
    fail=$((fail + 1))
  fi
}

contains() {
  case "$1" in
    *"$2"*) return 0 ;;
  esac
  return 1
}

# --- fake app -------------------------------------------------------------

app="$work/MyApp.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Frameworks"
cat >"$app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>CFBundleExecutable</key>
	<string>MyApp</string>
	<key>CFBundleIdentifier</key>
	<string>com.example.myapp</string>
	<key>CFBundleName</key>
	<string>MyApp</string>
	<key>CFBundleShortVersionString</key>
	<string>2.4</string>
	<key>CFBundleVersion</key>
	<string>240</string>
	<key>LSMinimumSystemVersion</key>
	<string>12.0</string>
</dict>
</plist>
PLIST

python3 - "$app/Contents/MacOS/MyApp" <<'PY' || exit 1
import struct, sys

# Mach-O 64-bit x86_64 executable with one LC_BUILD_VERSION (minos 12.0, sdk 13.3).
# The minos field sits 44 bytes into the file, which is what translate patches.
header = struct.pack("<IiiIIIII", 0xFEEDFACF, 0x01000007, 3, 2, 1, 24, 0, 0)
load = struct.pack("<IIIIII", 0x32, 24, 1, (12 << 16), (13 << 16) | (3 << 8), 0)
with open(sys.argv[1], "wb") as handle:
    handle.write(header + load + b"\0" * 32)
PY
chmod +x "$app/Contents/MacOS/MyApp"

# --- syntax ---------------------------------------------------------------

syntax=1
for script in "$root/bin/msoa" "$root"/lib/msoa/*.sh "$root/install.sh" "$root/uninstall.sh" "$root/tests/smoke.sh" "$root"/tests/stubs/*; do
  case "$(head -n 1 "$script")" in
    *bash*) bash -n "$script" || syntax=0 ;;
    *python*) python3 -c 'import sys; compile(open(sys.argv[1]).read(), sys.argv[1], "exec")' "$script" || syntax=0 ;;
  esac
done
check "$syntax" "every script parses"

case "$(file -b "$app/Contents/MacOS/MyApp")" in
  *Mach-O*) macho=1 ;;
  *) macho=0 ;;
esac
check "$macho" "the fixture is detected as Mach-O"

# --- the Mach-O minos patcher, on its own ---------------------------------

printf 'x' >"$work/notmacho"
perl "$root/lib/msoa/macho-minos.pl" "$work/notmacho" 10.15.7 >/dev/null 2>&1 && nm=0 || nm=1
check "$nm" "the minos patcher rejects a file that is not Mach-O"

cp "$app/Contents/MacOS/MyApp" "$work/standalone"
perl "$root/lib/msoa/macho-minos.pl" "$work/standalone" 10.15.7 >/dev/null 2>&1
one=$(python3 -c 'import struct,sys; print(struct.unpack("<I", open(sys.argv[1],"rb").read()[44:48])[0])' "$work/standalone")
[ "$one" = "$(( (10 << 16) | (15 << 8) | 7 ))" ] && pm1=1 || pm1=0
check "$pm1" "the minos patcher lowers 12.0 to 10.15.7"

perl "$root/lib/msoa/macho-minos.pl" "$work/standalone" 14.0 --set >/dev/null 2>&1
two=$(python3 -c 'import struct,sys; print(struct.unpack("<I", open(sys.argv[1],"rb").read()[44:48])[0])' "$work/standalone")
[ "$two" = "$((14 << 16))" ] && pm2=1 || pm2=0
check "$pm2" "--set can raise the minos again (needed by revert)"

perl "$root/lib/msoa/macho-minos.pl" "$work/standalone" 12.0 --set >/dev/null 2>&1
three=$(python3 -c 'import struct,sys; print(struct.unpack("<I", open(sys.argv[1],"rb").read()[44:48])[0])' "$work/standalone")
[ "$three" = "$((12 << 16))" ] && pm3=1 || pm3=0
check "$pm3" "--set restores the original minos"

# --- version / detect / doctor -------------------------------------------

out=$("$MSOA" version 2>&1)
contains "$out" "msoa " && v=1 || v=0
check "$v" "msoa version"

out=$(MSOA_VERSION=9.9.9 "$MSOA" version 2>&1)
contains "$out" "msoa 9.9.9" && v2=1 || v2=0
check "$v2" "the version can be supplied from outside the CLI"

out=$("$MSOA" detect 2>&1)
contains "$out" "10.15.7 (Catalina)" && d=1 || d=0
check "$d" "detect reports the host as Catalina"

"$MSOA" doctor >/dev/null 2>&1 && doc=1 || doc=0
check "$doc" "doctor passes with all tools present"

out=$("$MSOA" hardware 2>&1)
contains "$out" "Apple M1 Pro" && hw1=1 || hw1=0
check "$hw1" "hardware reports the detected chip"
contains "$out" "parallel jobs" && hw2=1 || hw2=0
check "$hw2" "hardware reports the tuning"
contains "$out" "ULFO" && hw3=1 || hw3=0
check "$hw3" "packaging defaults are derived from the machine"

# --- scan / inspect -------------------------------------------------------

out=$("$MSOA" scan "$app" 2>&1)
contains "$out" "needs-translation" && s1=1 || s1=0
check "$s1" "scan sees the version gate"
contains "$out" "macOS 12.0" && s2=1 || s2=0
check "$s2" "scan reports the required macOS"
contains "$out" "Sparkle.framework" && s3=1 || s3=0
check "$s3" "scan lists the missing third-party framework"

out=$("$MSOA" inspect "$app" 2>&1)
contains "$out" "Mach-O payloads" && i1=1 || i1=0
check "$i1" "inspect lists Mach-O payloads"

# --- translate ------------------------------------------------------------

out=$("$MSOA" translate "$app" --output "$work/out1" 2>&1)
rc=$?
[ "$rc" -eq 0 ] && t1=1 || t1=0
check "$t1" "translate succeeds (exit 0)"

dest="$work/out1/MyApp.app"
min=$("$MSOA_PLISTBUDDY" -c "Print :LSMinimumSystemVersion" "$dest/Contents/Info.plist" 2>/dev/null)
[ "$min" = "10.15.7" ] && t2=1 || t2=0
check "$t2" "LSMinimumSystemVersion lowered to 10.15.7 (got: ${min:-none})"

[ -f "$dest/Contents/Info.plist.msoa-orig" ] && t3=1 || t3=0
check "$t3" "a backup of the original Info.plist is kept"

grep -q "minos" "$dest/Contents/.msoa-manifest" 2>/dev/null && t7=1 || t7=0
check "$t7" "the original Mach-O minos is recorded for revert"

patched=$(python3 -c 'import struct,sys; print(struct.unpack("<I", open(sys.argv[1],"rb").read()[44:48])[0])' "$dest/Contents/MacOS/MyApp" 2>/dev/null)
[ "$patched" = "$(( (10 << 16) | (15 << 8) | 7 ))" ] && t8=1 || t8=0
check "$t8" "the Mach-O minos was lowered to 10.15.7 (got: ${patched:-none})"

contains "$out" "unresolved" || contains "$out" "still missing" && t4=1 || t4=0
check "$t4" "translate reports the unresolved Sparkle dependency"

# Inside-out signing signs nested code, then the bundle; the bundle's own
# signature covers its main executable, and signing that one on its own makes
# codesign inspect the still-unsigned bundle around it ("In subcomponent: …").
grep -q 'codesign --force --sign - .*MyApp.app/Contents/MacOS/MyApp$' "$MSOA_TEST_LOG" && t5=0 || t5=1
check "$t5" "the main executable is not signed on its own, only through its bundle"
grep -q 'codesign --force --sign - .*MyApp.app$' "$MSOA_TEST_LOG" && t5b=1 || t5b=0
check "$t5b" "and the bundle itself is signed last"
grep -q 'codesign --force --deep' "$MSOA_TEST_LOG" && t5c=0 || t5c=1
check "$t5c" "--deep is not used: it signs nested code in an order of its own"

"$MSOA" translate "$app" --output "$work/out1" >/dev/null 2>&1 && t6=0 || t6=1
check "$t6" "an existing output is not overwritten without --force"

"$MSOA" translate "$app" --output "$(dirname "$app")" >/dev/null 2>&1 && t9=0 || t9=1
[ -f "$app/Contents/Info.plist" ] && t9b=1 || t9b=0
check "$t9" "translate refuses to overwrite its own input"
check "$t9b" "the input survives a refused translation"

# --- dry run --------------------------------------------------------------

"$MSOA" translate "$app" --output "$work/dry" --dry-run >/dev/null 2>&1 && dr=1 || dr=0
[ -e "$work/dry" ] && dr=0
check "$dr" "dry run writes nothing"

# --- strict mode ----------------------------------------------------------

"$MSOA" translate "$app" --output "$work/strict" --strict >/dev/null 2>&1 && st=0 || st=1
check "$st" "strict mode fails on an unresolved dependency"

# --- framework pack -------------------------------------------------------

pack="$work/pack"
mkdir -p "$pack/Sparkle.framework/Versions/A"
cp "$app/Contents/MacOS/MyApp" "$pack/Sparkle.framework/Versions/A/Sparkle"

out=$("$MSOA" translate "$app" --output "$work/out2" --frameworks "$pack" 2>&1)
rc=$?
[ "$rc" -eq 0 ] && p1=1 || p1=0
check "$p1" "translate succeeds with a framework pack"

grep -q 'Sparkle.framework/Versions/A/Sparkle @executable_path/../Frameworks/Sparkle.framework/Versions/A/Sparkle' "$MSOA_TEST_LOG" && p2=1 || p2=0
check "$p2" "the missing framework is rebound into the bundle"

[ -d "$work/out2/MyApp.app/Contents/Frameworks/Sparkle.framework" ] && p3=1 || p3=0
check "$p3" "the framework pack is copied into Contents/Frameworks"

grep -q 'install_name_tool -id @rpath/Sparkle.framework/Versions/A/Sparkle' "$MSOA_TEST_LOG" && p4=1 || p4=0
check "$p4" "a copied framework is pointed at itself, not at its build machine"

# --- a library that is already on this Mac --------------------------------

local_lib="$work/local-libs"
mkdir -p "$local_lib/Sparkle.framework/Versions/A"
cp "$app/Contents/MacOS/MyApp" "$local_lib/Sparkle.framework/Versions/A/Sparkle"
# install drops the installer by default, so it gets a copy of the fixture.
mkdir -p "$work/auto-src"
cp -R "$app" "$work/auto-src/MyApp.app"

out=$(HOME="$work/home-local" MSOA_OFFLINE=1 MSOA_LIBRARY_PATH="$local_lib" \
  "$MSOA" install "$work/auto-src/MyApp.app" --output "$work/inst-local" --no-desktop 2>&1)
rc=$?
[ "$rc" -eq 0 ] && fl1=1 || fl1=0
check "$fl1" "install works offline when the library is already on this Mac"
contains "$out" "found Sparkle.framework on this Mac" && fl2=1 || fl2=0
check "$fl2" "a library already on this Mac is used without a download"
[ -d "$work/inst-local/MyApp.app/Contents/Frameworks/Sparkle.framework" ] && fl3=1 || fl3=0
check "$fl3" "the found library is copied into the bundle"

# --- nothing to download: name the open-source way in ---------------------

mkdir -p "$work/none-src"
cp -R "$app" "$work/none-src/MyApp.app"
out=$(HOME="$work/home-none" MSOA_OFFLINE=1 "$MSOA" install "$work/none-src/MyApp.app" \
  --output "$work/inst-none" --no-desktop 2>&1)
contains "$out" "vendor-only" && fl4=1 || fl4=0
check "$fl4" "a vendor-only library is named as such instead of failing silently"

# --- revert ---------------------------------------------------------------

"$MSOA" revert "$dest" >/dev/null 2>&1 && r1=1 || r1=0
check "$r1" "revert runs"
min=$("$MSOA_PLISTBUDDY" -c "Print :LSMinimumSystemVersion" "$dest/Contents/Info.plist" 2>/dev/null)
[ "$min" = "12.0" ] && r2=1 || r2=0
check "$r2" "revert restores the original gate (got: ${min:-none})"
[ -f "$dest/Contents/Info.plist.msoa-orig" ] && r3=0 || r3=1
check "$r3" "the backup is removed after a revert"

back=$(python3 -c 'import struct,sys; print(struct.unpack("<I", open(sys.argv[1],"rb").read()[44:48])[0])' "$dest/Contents/MacOS/MyApp" 2>/dev/null)
[ "$back" = "$((12 << 16))" ] && r4=1 || r4=0
check "$r4" "revert restores the Mach-O minos (got: ${back:-none})"
[ -f "$dest/Contents/.msoa-manifest" ] && r5=0 || r5=1
check "$r5" "revert removes the minos manifest"

# --- hardware-aware optimisation ------------------------------------------

mkdir -p "$work/optsrc"
cp -R "$app" "$work/optsrc/Opt.app"
out=$(MSOA_TEST_ARCHS="x86_64 arm64" "$MSOA" translate "$work/optsrc/Opt.app" \
  --output "$work/optout" --optimize --jobs 2 2>&1)
rc=$?
[ "$rc" -eq 0 ] && o1=1 || o1=0
check "$o1" "translate --optimize succeeds"

grep -q 'lipo -thin x86_64' "$MSOA_TEST_LOG" && o2=1 || o2=0
check "$o2" "universal payloads are thinned to the host architecture"

contains "$out" "thinned to x86_64" && o3=1 || o3=0
check "$o3" "the thinning is reported"

contains "$out" "workers" && o4=1 || o4=0
check "$o4" "the worker count is shown"

"$MSOA" translate "$app" --output "$work/badjobs" --jobs nope >/dev/null 2>&1 && o5=0 || o5=1
check "$o5" "an invalid --jobs value is rejected"

# --- run / install --------------------------------------------------------

"$MSOA" run "$app" --output "$work/run" >/dev/null 2>&1 && ru=1 || ru=0
check "$ru" "run translates and opens the app"
grep -q '^open ' "$MSOA_TEST_LOG" && ru2=1 || ru2=0
check "$ru2" "run actually calls open"

# install works on a copy, because it removes the source by default
mkdir -p "$work/install-src"
cp -R "$app" "$work/install-src/MyApp.app"
"$MSOA" install "$work/install-src/MyApp.app" --output "$work/install" >/dev/null 2>&1 && in1=1 || in1=0
[ -d "$work/install/MyApp.app" ] && in2=1 || in2=0
check "$in1" "install succeeds"
check "$in2" "install places the app in the target directory"
[ -e "$work/install-src/MyApp.app" ] && in3=0 || in3=1
check "$in3" "install removes the original app by default"

# install is the whole job in one command: gates, optimisation, placement, cleanup
: >"$MSOA_TEST_LOG"
mkdir -p "$work/opt-install-src"
cp -R "$app" "$work/opt-install-src/OptInstall.app"
MSOA_TEST_ARCHS="x86_64 arm64" "$MSOA" install "$work/opt-install-src/OptInstall.app" \
  --output "$work/opt-install" >/dev/null 2>&1 && io1=1 || io1=0
check "$io1" "install succeeds with no options at all"
grep -q 'lipo -thin x86_64' "$MSOA_TEST_LOG" && io2=1 || io2=0
check "$io2" "install optimises for this Mac without --optimize"
[ -d "$work/opt-install/OptInstall.app" ] && io3=1 || io3=0
check "$io3" "the optimised app is installed"
[ -e "$work/opt-install-src/OptInstall.app" ] && io4=0 || io4=1
check "$io4" "the installer is dropped by the same command"

: >"$MSOA_TEST_LOG"
mkdir -p "$work/noopt-src"
cp -R "$app" "$work/noopt-src/Keep.app"
MSOA_TEST_ARCHS="x86_64 arm64" "$MSOA" install "$work/noopt-src/Keep.app" \
  --output "$work/noopt" --no-optimize >/dev/null 2>&1 && io5=1 || io5=0
grep -q 'lipo -thin' "$MSOA_TEST_LOG" && io6=0 || io6=1
check "$io5" "--no-optimize still installs"
check "$io6" "--no-optimize keeps universal payloads"

# --- desktop icon ---------------------------------------------------------
mkdir -p "$work/home/Desktop" "$work/desk-src"
cp -R "$app" "$work/desk-src/DeskApp.app"
HOME="$work/home" "$MSOA" install "$work/desk-src/DeskApp.app" \
  --output "$work/desk-out" --no-fetch >/dev/null 2>&1 && dk1=1 || dk1=0
check "$dk1" "install succeeds and drops the installer"
[ -L "$work/home/Desktop/DeskApp (MSoA).app" ] && dk2=1 || dk2=0
check "$dk2" "install puts an icon on the Desktop"
[ "$(readlink "$work/home/Desktop/DeskApp (MSoA).app" 2>/dev/null)" = "$work/desk-out/DeskApp.app" ] && dk3=1 || dk3=0
check "$dk3" "the desktop icon points at the installed app"

mkdir -p "$work/desk2-src"
cp -R "$app" "$work/desk2-src/NoIcon.app"
HOME="$work/home" "$MSOA" install "$work/desk2-src/NoIcon.app" \
  --output "$work/desk2-out" --no-desktop --no-fetch >/dev/null 2>&1 && dk4=1 || dk4=0
check "$dk4" "install succeeds with --no-desktop"
[ -e "$work/home/Desktop/NoIcon (MSoA).app" ] && dk5=0 || dk5=1
check "$dk5" "--no-desktop leaves the Desktop alone"

# --- history --------------------------------------------------------------

out=$("$MSOA" history 2>&1)
contains "$out" "translated" && h=1 || h=0
check "$h" "history lists the translation reports"

# --- installer / uninstaller ---------------------------------------------

prefix="$work/prefix"
out=$("$root/install.sh" --prefix "$prefix" 2>&1)
rc=$?
contains "$out" "msoa " && ins1=1 || ins1=0
[ "$rc" -eq 0 ] && ins2=1 || ins2=0
check "$ins1" "install.sh verifies the installation"
check "$ins2" "install.sh exits 0"
[ -x "$prefix/bin/msoa" ] && ins3=1 || ins3=0
check "$ins3" "install.sh links the msoa binary"

out=$("$prefix/bin/msoa" scan "$app" 2>&1)
contains "$out" "needs-translation" && ins4=1 || ins4=0
check "$ins4" "the installed copy works"

# the curl | bash path: no checkout next to the script, source comes from a
# tarball, exactly as the GitHub download lays it out (<Repo>-<ref>/bin/msoa)
tarball="$work/msoa.tar.gz"
mkdir -p "$work/tarball-src/MSoA-main" "$work/no-checkout"
cp -R "$root/bin" "$root/lib" "$work/tarball-src/MSoA-main/"
tar -czf "$tarball" -C "$work/tarball-src" MSoA-main || exit 1
cp "$root/install.sh" "$work/no-checkout/install.sh"
( cd "$work/no-checkout" && MSOA_TARBALL="$tarball" ./install.sh --prefix "$work/prefix2" ) \
  >"$work/tarball.log" 2>&1 && tb1=1 || tb1=0
check "$tb1" "install.sh installs from a downloaded tarball"
[ -x "$work/prefix2/bin/msoa" ] && tb2=1 || tb2=0
check "$tb2" "the tarball install links the binary"
out=$("$work/prefix2/bin/msoa" version 2>&1)
contains "$out" "msoa " && tb3=1 || tb3=0
check "$tb3" "the tarball install runs"

# the release tag is the version: installing a tag records it, a branch does not
( cd "$work/no-checkout" && MSOA_REF=v1.2.3 MSOA_TARBALL="$tarball" ./install.sh \
  --prefix "$work/prefix3" ) >/dev/null 2>&1 && tb4=1 || tb4=0
out=$("$work/prefix3/bin/msoa" version 2>&1)
contains "$out" "msoa 1.2.3" && tb5=1 || tb5=0
check "$tb4" "install.sh accepts a release tag"
check "$tb5" "the version comes from the release tag (got: $(printf '%s' "$out" | head -n 1))"

out=$("$work/prefix2/bin/msoa" version 2>&1)
contains "$out" "msoa dev" && tb6=1 || tb6=0
check "$tb6" "a branch install reports dev"

"$prefix/bin/msoa" uninstall >/dev/null 2>&1 && un1=1 || un1=0
[ -e "$prefix/bin/msoa" ] && un2=0 || un2=1
check "$un1" "uninstall runs"
check "$un2" "uninstall removes the binary"

# --- .dmg input: rebuild a versioned image, replace the original ----------

payload="$work/volume"
mkdir -p "$payload/MyApp.app/Contents/MacOS"
ditto "$app" "$payload/MyApp.app"
export MSOA_TEST_DMG_PAYLOAD="$payload"

dmg_src="$work/MyApp-12.dmg"
printf 'fake dmg\n' >"$dmg_src"
out=$("$MSOA" translate "$dmg_src" --output "$work/dmgout" --replace 2>&1)
rc=$?
[ "$rc" -eq 0 ] && d1=1 || d1=0
check "$d1" "translate a .dmg and rebuild a .dmg"

[ -f "$work/dmgout/MyApp-macOS-10.15.7.dmg" ] && d2=1 || d2=0
check "$d2" "the rebuilt image is named for the target macOS"

[ -f "$dmg_src" ] && d3=0 || d3=1
check "$d3" "--replace deletes the original higher-version image"

grep -q 'hdiutil create' "$MSOA_TEST_LOG" && d4=1 || d4=0
check "$d4" "packaging uses hdiutil create"

grep -q -- '-format ULFO' "$MSOA_TEST_LOG" && d10=1 || d10=0
check "$d10" "the image is built with LZFSE (ULFO) first"

contains "$out" "signature verifies" && d5=1 || d5=0
check "$d5" "the result is verified before packaging"

printf '%s' "$out" | grep -qE 'format[[:space:]]+dmg' && d11=1 || d11=0
check "$d11" "the result reports the dmg format, not the compression"

# --keep-source leaves the original alone
dmg_keep="$work/MyApp-12-keep.dmg"
printf 'fake dmg\n' >"$dmg_keep"
"$MSOA" translate "$dmg_keep" --output "$work/dmgout2" --keep-source >/dev/null 2>&1
[ -f "$dmg_keep" ] && d6=1 || d6=0
check "$d6" "--keep-source keeps the original image"

# --format app turns a dmg into a translated .app
dmg_app="$work/MyApp-12-app.dmg"
printf 'fake dmg\n' >"$dmg_app"
"$MSOA" translate "$dmg_app" --output "$work/appout" --format app >/dev/null 2>&1
[ -d "$work/appout/MyApp.app" ] && d7=1 || d7=0
check "$d7" "--format app rebuilds an .app from a .dmg"

# install drops the installer by default
dmg_inst="$work/MyApp-12-inst.dmg"
printf 'fake dmg\n' >"$dmg_inst"
"$MSOA" install "$dmg_inst" --output "$work/instout" >/dev/null 2>&1
if [ -d "$work/instout/MyApp.app" ] && [ ! -f "$dmg_inst" ]; then d8=1; else d8=0; fi
check "$d8" "install installs the app and drops the installer"

# an unsigned copy must never cost the original
dmg_nosign="$work/MyApp-12-nosign.dmg"
printf 'fake dmg\n' >"$dmg_nosign"
"$MSOA" translate "$dmg_nosign" --output "$work/nosign" --no-sign --replace >/dev/null 2>&1
[ -f "$dmg_nosign" ] && d9=1 || d9=0
check "$d9" "--no-sign refuses to delete the original"

# --- update / update-all / sysupdate --------------------------------------

http="$work/http"
mkdir -p "$http" "$work/upd-src" "$work/upd-payload"
cp -R "$app" "$work/upd-src/MyApp.app"
"$MSOA_PLISTBUDDY" -c "Add :SUFeedURL string https://example.com/appcast.xml" \
  "$work/upd-src/MyApp.app/Contents/Info.plist" >/dev/null 2>&1

"$MSOA" install "$work/upd-src/MyApp.app" --output "$work/upd" --no-optimize >/dev/null 2>&1
installed="$work/upd/MyApp.app"
msoa_installed_ok=0
[ -f "$installed/Contents/Info.plist" ] && msoa_installed_ok=1
check "$msoa_installed_ok" "the app to update is installed"

# a newer build this Mac can run, and a newer one that needs macOS 26
cat >"$http/appcast.xml" <<'XML'
<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
  <channel>
    <item>
      <title>Version 3.0</title>
      <sparkle:shortVersionString>3.0</sparkle:shortVersionString>
      <sparkle:version>300</sparkle:version>
      <sparkle:minimumSystemVersion>10.13</sparkle:minimumSystemVersion>
      <enclosure url="https://example.com/MyApp-3.0.dmg" length="1024"
                 type="application/octet-stream"/>
    </item>
    <item>
      <title>Version 9.0</title>
      <sparkle:shortVersionString>9.0</sparkle:shortVersionString>
      <sparkle:version>900</sparkle:version>
      <sparkle:minimumSystemVersion>26.0</sparkle:minimumSystemVersion>
      <enclosure url="https://example.com/MyApp-9.0.dmg" length="1024"
                 type="application/octet-stream"/>
    </item>
  </channel>
</rss>
XML

cp -R "$app" "$work/upd-payload/MyApp.app"
"$MSOA_PLISTBUDDY" -c "Add :SUFeedURL string https://example.com/appcast.xml" \
  "$work/upd-payload/MyApp.app/Contents/Info.plist" >/dev/null 2>&1
"$MSOA_PLISTBUDDY" -c "Set :CFBundleShortVersionString 3.0" \
  "$work/upd-payload/MyApp.app/Contents/Info.plist" >/dev/null 2>&1
"$MSOA_PLISTBUDDY" -c "Set :CFBundleVersion 300" \
  "$work/upd-payload/MyApp.app/Contents/Info.plist" >/dev/null 2>&1
printf 'fake dmg\n' >"$http/MyApp-3.0.dmg"

out=$(MSOA_TEST_HTTP="$http" MSOA_TEST_DMG_PAYLOAD="$work/upd-payload" \
  "$MSOA" --update "$installed" 2>&1)
rc=$?
[ "$rc" -eq 0 ] && u1=1 || u1=0
check "$u1" "--update runs"

contains "$out" "3.0" && u2=1 || u2=0
check "$u2" "--update reports the version it installed"

upnew=$("$MSOA_PLISTBUDDY" -c "Print :CFBundleShortVersionString" \
  "$installed/Contents/Info.plist" 2>/dev/null)
[ "$upnew" = "3.0" ] && u3=1 || u3=0
check "$u3" "the installed app is replaced by the new version (got: ${upnew:-none})"

[ -e "$installed.msoa-previous" ] && u4=0 || u4=1
check "$u4" "the previous build is cleaned up after the swap"

grep -q 'MyApp-9.0.dmg' "$MSOA_TEST_LOG" && u5=0 || u5=1
check "$u5" "a release that needs a newer macOS is not downloaded"

out=$(MSOA_TEST_HTTP="$http" MSOA_TEST_DMG_PAYLOAD="$work/upd-payload" \
  "$MSOA" --update "$installed" 2>&1)
rc=$?
contains "$out" "already up to date" && u6=1 || u6=0
[ "$rc" -eq 0 ] && u7=1 || u7=0
check "$u6" "a second update reports it is already current"
check "$u7" "being current is not an error"

out=$(MSOA_TEST_HTTP="$http" "$MSOA" --update MyApp 2>&1)
contains "$out" "up to date" && u8=1 || u8=0
check "$u8" "--update also accepts the app's name"

out=$(MSOA_TEST_HTTP="$http" "$MSOA" "$installed" --update 2>&1)
contains "$out" "up to date" && u9=1 || u9=0
check "$u9" "the trailing form (msoa App.app --update) works"

mkdir -p "$work/nofeed"
cp -R "$app" "$work/nofeed/NoFeed.app"
out=$(MSOA_TEST_HTTP="$http" "$MSOA" --update "$work/nofeed/NoFeed.app" 2>&1)
rc=$?
contains "$out" "no update feed" && u10=1 || u10=0
[ "$rc" -ne 0 ] && u11=1 || u11=0
check "$u10" "an app without SUFeedURL is reported honestly"
check "$u11" "an app without a feed fails instead of pretending"

out=$(MSOA_TEST_HTTP="$http" MSOA_TEST_DMG_PAYLOAD="$work/upd-payload" \
  "$MSOA" --update-all 2>&1)
rc=$?
contains "$out" "up to date" && u12=1 || u12=0
[ "$rc" -eq 0 ] && u13=1 || u13=0
check "$u12" "--update-all checks every recorded app"
check "$u13" "--update-all succeeds when every app is current"

# a feed may advertise a build the payload does not carry: swapping it in would
# update forever, so the downloaded copy is compared before the swap
perl -pi -e 's{<sparkle:version>300<}{<sparkle:version>999<}' "$http/appcast.xml"
out=$(MSOA_TEST_HTTP="$http" MSOA_TEST_DMG_PAYLOAD="$work/upd-payload" \
  "$MSOA" --update "$installed" 2>&1)
contains "$out" "already up to date" && u14=1 || u14=0
upbuild=$("$MSOA_PLISTBUDDY" -c "Print :CFBundleVersion" \
  "$installed/Contents/Info.plist" 2>/dev/null)
[ "$upbuild" = "300" ] && u15=1 || u15=0
check "$u14" "a feed build higher than the payload does not loop the update"
check "$u15" "the ghost build is not installed over the real one (got: ${upbuild:-none})"

# sysupdate: refresh the table and lower the packs' deployment target
pack="$work/pack"
mkdir -p "$pack/Foo.framework/Versions/A"
cp "$app/Contents/MacOS/MyApp" "$pack/Foo.framework/Versions/A/Foo"
chmod +x "$pack/Foo.framework/Versions/A/Foo"
printf '# Framework\tMinimum macOS\tWhat it is\nFoo\t10.13\tA test framework\n' >"$http/frameworks.tsv"
: >"$MSOA_TEST_LOG"

out=$(MSOA_TEST_HTTP="$http" MSOAg_FW_DIRS="$pack" "$MSOA" --sysupdate 2>&1)
rc=$?
[ "$rc" -eq 0 ] && s1=1 || s1=0
check "$s1" "--sysupdate runs"

[ -f "$MSOA_STATE_DIR/frameworks.tsv" ] && s2=1 || s2=0
check "$s2" "the framework table is refreshed"

sminos=$(python3 -c 'import struct,sys; print(struct.unpack("<I", open(sys.argv[1],"rb").read()[44:48])[0])' \
  "$pack/Foo.framework/Versions/A/Foo" 2>/dev/null)
[ "$sminos" = "$((10 << 16))" ] && s3=0 || s3=1
check "$s3" "the pack library is adapted to this macOS (minos now: ${sminos:-none})"

[ -f "$pack/Foo.framework/Versions/A/Foo.msoa-orig" ] && s4=1 || s4=0
check "$s4" "the original pack library is kept as a backup"

grep -q 'Foo' "$MSOA_TEST_LOG" && s5=1 || s5=0
check "$s5" "the adapted pack library is re-signed"

# a release tag is downloaded from codeload as <ref>, not refs/heads/<ref>
tag_http="$work/http-tag"
mkdir -p "$tag_http"
cp "$tarball" "$tag_http/v9.9.9"
( cd "$work/no-checkout" && MSOA_TEST_HTTP="$tag_http" MSOA_REF=v9.9.9 ./install.sh \
  --prefix "$work/prefix4" ) >"$work/tag-install.log" 2>&1 && tg1=1 || tg1=0
out=$("$work/prefix4/bin/msoa" version 2>&1)
contains "$out" "msoa 9.9.9" && tg2=1 || tg2=0
check "$tg1" "install.sh downloads a release tag"
check "$tg2" "a tagged download installs with its tag as the version"

# --- shim -----------------------------------------------------------------

shimapp="$work/ShimApp.app"
mkdir -p "$shimapp/Contents/MacOS"
cp "$app/Contents/Info.plist" "$shimapp/Contents/Info.plist"
cp "$app/Contents/MacOS/MyApp" "$shimapp/Contents/MacOS/MyApp"
chmod +x "$shimapp/Contents/MacOS/MyApp"
missing_lib="/System/Library/Frameworks/Charts.framework/Versions/A/Charts"
cat >"$shimapp/Contents/MacOS/MyApp.msoa-undef" <<'EOF'
_main
_$s6Charts5ChartVMn
_OBJC_CLASS_$_NSObject
_SCStreamCreate
EOF
printf '_main\n' >"$shimapp/Contents/MacOS/MyApp.msoa-def"

out=$(MSOA_TEST_MISSING_LIB="$missing_lib" "$MSOA" shim "$shimapp" --dry-run 2>&1)
contains "$out" "Charts.framework" && sh1=1 || sh1=0
contains "$out" "dry run" && sh2=1 || sh2=0
check "$sh1" "shim finds the system library this macOS lacks"
check "$sh2" "shim --dry-run builds nothing"
[ ! -e "$shimapp/Contents/Frameworks/libmsoa-shim-Charts.dylib" ] && sh3=1 || sh3=0
check "$sh3" "the dry run left the bundle alone"

out=$(MSOA_TEST_MISSING_LIB="$missing_lib" "$MSOA" shim "$shimapp" 2>&1)
contains "$out" "built libmsoa-shim-Charts.dylib" && sh4=1 || sh4=0
check "$sh4" "shim builds the stub dylib"
[ -f "$shimapp/Contents/Frameworks/libmsoa-shim-Charts.dylib" ] && sh5=1 || sh5=0
check "$sh5" "the stub dylib lands in Contents/Frameworks"
grep -Fq "$(printf 'library\t/System/Library/Frameworks/Charts.framework')" "$shimapp/Contents/.msoa-shim" 2>/dev/null && sh6=1 || sh6=0
check "$sh6" "the bundle records what was stubbed"
grep -q 'NSObject' "$shimapp/Contents/.msoa-shim" 2>/dev/null && sh7=0 || sh7=1
check "$sh7" "runtime symbols (NSObject) are never stubbed"
grep -q '\-change' "$MSOA_TEST_LOG" && sh8=1 || sh8=0
check "$sh8" "the load commands are rebound to the stub"

out=$(MSOA_TEST_MISSING_LIB="$missing_lib" "$MSOA" translate "$shimapp" --shim --format app \
  --output "$work/shimmed" --force 2>&1)
contains "$out" "5b/8" && sh12=1 || sh12=0
[ -f "$work/shimmed/ShimApp.app/Contents/Frameworks/libmsoa-shim-Charts.dylib" ] && sh13=1 || sh13=0
check "$sh12" "translate --shim runs the shim inside the pipeline"
check "$sh13" "translate --shim ships the stub dylib in the translated copy"

# --- compat: the plan before the change -----------------------------------

out=$(MSOA_TEST_MISSING_LIB="$missing_lib" "$MSOA" compat "$shimapp" 2>&1)
rc=$?
contains "$out" "translatable-with-shim" && cp1=1 || cp1=0
contains "$out" "--shim" && cp2=1 || cp2=0
contains "$out" "Charts.framework" && cp3=1 || cp3=0
[ "$rc" -eq 0 ] && cp4=1 || cp4=0
check "$cp1" "compat gives a verdict for an app that needs stubs"
check "$cp2" "compat prints the command that carries the plan out"
check "$cp3" "compat names the missing framework"
check "$cp4" "compat exits 0"

out=$(MSOA_TEST_MISSING_LIB="$missing_lib" "$MSOA" compat "$shimapp" --json 2>/dev/null)
printf '%s' "$out" | python3 -c '
import json, sys
plan = json.load(sys.stdin)
assert plan["schema"] == 1, plan
assert plan["verdict"] == "translatable-with-shim", plan["verdict"]
assert plan["gate"]["needsPatch"] is True, plan["gate"]
assert any(f["name"] == "Charts" and f["shim"] is True for f in plan["frameworks"]), plan
assert "shim" in plan["plan"] and "--shim" in plan["command"], plan
' 2>/dev/null && cp5=1 || cp5=0
check "$cp5" "compat --json emits a valid schema-1 plan"

# --- shim --trace / --emit-source -----------------------------------------

traceapp="$work/TraceApp.app"
cp -R "$app" "$traceapp"
cat >"$traceapp/Contents/MacOS/MyApp.msoa-undef" <<'EOF'
_main
_SCStreamCreate
EOF
printf '_main\n' >"$traceapp/Contents/MacOS/MyApp.msoa-def"

out=$(MSOA_TEST_MISSING_LIB="$missing_lib" "$MSOA" shim "$traceapp" \
  --trace --emit-source "$work/trace-src" 2>&1)
rc=$?
[ "$rc" -eq 0 ] && tr1=1 || tr1=0
check "$tr1" "shim --trace --emit-source runs"

stub_c="$work/trace-src/libmsoa-shim-Charts.dylib.c"
grep -q 'msoa_shim_hit' "$stub_c" 2>/dev/null && tr2=1 || tr2=0
grep -q 'MSOA_SHIM_LOG' "$stub_c" 2>/dev/null && tr3=1 || tr3=0
check "$tr2" "a traced stub calls the reporter"
check "$tr3" "a traced stub is gated by MSOA_SHIM_LOG"

[ -s "$work/trace-src/index.tsv" ] && tr5=1 || tr5=0
check "$tr5" "--emit-source records the stub index"

python3 - "$traceapp/Contents/.msoa-shim.json" <<'PY' 2>/dev/null && tr6=1 || tr6=0
import json, sys
plan = json.load(open(sys.argv[1]))
assert plan["schema"] == 1, plan
assert plan["trace"] is True, plan
assert plan["libraries"], plan
assert any(s.startswith("_SC") for s in plan["symbols"]), plan
assert all("@" in lib["shim"] for lib in plan["libraries"]), plan
PY
check "$tr6" "the JSON manifest records the stubs and the trace build"

out=$("$MSOA" shim "$shimapp" 2>&1)
contains "$out" "every system library this app links exists" && sh9=1 || sh9=0
check "$sh9" "with the stub in place there is nothing left to shim"

out=$("$MSOA" inspect "$shimapp" 2>&1)
contains "$out" "Compatibility shim" && in1=1 || in1=0
contains "$out" "stub for /System/Library/Frameworks/Charts.framework" && in2=1 || in2=0
check "$in1" "inspect reports a bundle that carries a shim"
check "$in2" "inspect names the library the shim stands in for"

# revert is one undo for everything MSoA did, the shim included.
revapp="$work/RevertApp.app"
cp -R "$shimapp" "$revapp"
"$MSOA" revert "$revapp" >/dev/null 2>&1 && rv1=1 || rv1=0
[ ! -e "$revapp/Contents/.msoa-shim" ] &&
  [ ! -e "$revapp/Contents/.msoa-shim.json" ] &&
  [ ! -e "$revapp/Contents/Frameworks/libmsoa-shim-Charts.dylib" ] && rv2=1 || rv2=0
check "$rv1" "revert runs on a bundle that carries a shim"
check "$rv2" "revert removes the stub, the record and the manifest"

"$MSOA" revert-shim "$shimapp" >/dev/null 2>&1 && sh10=1 || sh10=0
[ ! -e "$shimapp/Contents/.msoa-shim" ] &&
  [ ! -e "$shimapp/Contents/.msoa-shim.json" ] &&
  [ ! -e "$shimapp/Contents/Frameworks/libmsoa-shim-Charts.dylib" ] && sh11=1 || sh11=0
check "$sh10" "revert-shim runs"
check "$sh11" "revert-shim removes the stubs and the record"

# --- compat layer: an API that is rebuilt, not stubbed ---------------------

utiapp="$work/UtTypeApp.app"
cp -R "$app" "$utiapp"
missing_uti="/System/Library/PrivateFrameworks/UniformTypeIdentifiers.framework/Versions/A/UniformTypeIdentifiers"
cat >"$utiapp/Contents/MacOS/MyApp.msoa-undef" <<'EOF'
_main
_UTTypePNG
_UTTypeConformsTo
_UTTypeNoSuchType
_SCStreamCreate
EOF
printf '_main\n' >"$utiapp/Contents/MacOS/MyApp.msoa-def"

out=$(MSOA_TEST_MISSING_LIB="$missing_uti" "$MSOA" scan "$utiapp" 2>&1)
contains "$out" "Gate open, API rebuilt: UniformTypeIdentifiers" && ut1=1 || ut1=0
check "$ut1" "scan says which API the shim rebuilds, before the launch"

: >"$MSOA_TEST_LOG"
out=$(MSOA_TEST_MISSING_LIB="$missing_uti" "$MSOA" shim "$utiapp" \
  --emit-source "$work/uti-src" 2>&1)
contains "$out" "rebuilt APIs" && ut2=1 || ut2=0
check "$ut2" "shim reports the APIs it rebuilt"

uti_c="$work/uti-src/libmsoa-shim-UniformTypeIdentifiers.dylib.c"
grep -q 'msoa_data_[0-9]* __asm__("_UTTypeNoSuchType")' "$uti_c" 2>/dev/null && ut3=1 || ut3=0
check "$ut3" "an unknown constant is zeroed data, not a function"

grep -q -- '-framework CoreFoundation' "$MSOA_TEST_LOG" && ut4=1 || ut4=0
check "$ut4" "the compat source is linked into the stub dylib"

python3 - "$utiapp/Contents/.msoa-shim.json" <<'PY' 2>/dev/null && ut5=1 || ut5=0
import json, sys
plan = json.load(open(sys.argv[1]))
lib = plan["libraries"][0]
assert lib["compat"] == "uttype", lib
assert "_UTTypePNG" in lib["implemented"], lib
assert "_SCStreamCreate" in lib["stubbed"], lib
PY
check "$ut5" "the manifest records which API was rebuilt"

# --- self-update ----------------------------------------------------------

cat >"$http/latest" <<'JSON'
{ "tag_name": "v2.0.0", "name": "MSoA 2.0.0" }
JSON

out=$(MSOA_TEST_HTTP="$http" "$MSOA" --selfupdate --dry-run 2>&1)
contains "$out" "v2.0.0" && su1=1 || su1=0
contains "$out" "dry run" && su2=1 || su2=0
check "$su1" "--selfupdate finds the latest release"
check "$su2" "--selfupdate --dry-run installs nothing"

out=$(MSOA_TEST_HTTP="$http" MSOA_VERSION=2.0.0 "$MSOA" --selfupdate 2>&1)
contains "$out" "already on the latest release" && su3=1 || su3=0
check "$su3" "an install already on the latest release says so"

out=$(MSOA_TEST_HTTP="$work/empty-http" "$MSOA" --selfupdate --dry-run 2>&1)
contains "$out" "no published release" && su4=1 || su4=0
check "$su4" "without a release it falls back to main and says so"

# --- network layer: online -------------------------------------------------

# an app that publishes a Sparkle feed, so online has a real one to probe
feed_src="$work/feed-src"
mkdir -p "$feed_src"
cp -R "$app" "$feed_src/FeedApp.app"
"$MSOA_PLISTBUDDY" -c "Set :CFBundleIdentifier com.example.feedapp" \
  "$feed_src/FeedApp.app/Contents/Info.plist" >/dev/null 2>&1
"$MSOA_PLISTBUDDY" -c "Add :SUFeedURL string https://example.com/appcast.xml" \
  "$feed_src/FeedApp.app/Contents/Info.plist" >/dev/null 2>&1
"$MSOA" install "$feed_src/FeedApp.app" --output "$work/feedout" --no-optimize \
  >/dev/null 2>&1

out=$(MSOA_OFFLINE=1 MSOA_TEST_HTTP="$http" "$MSOA" online 2>&1)
rc=$?
contains "$out" "offline" && on1=1 || on1=0
[ "$rc" -eq 0 ] && on2=1 || on2=0
check "$on1" "online reports offline mode"
check "$on2" "offline online is a report, not an error"

: >"$MSOA_TEST_LOG"
out=$(MSOA_TEST_HTTP="$http" "$MSOA" online 2>&1)
rc=$?
contains "$out" "github api" && on3=1 || on3=0
contains "$out" "compatibility table" && on4=1 || on4=0
contains "$out" "update feeds" && on5=1 || on5=0
grep -q 'User-Agent: msoa/' "$MSOA_TEST_LOG" && on6=1 || on6=0
[ "$rc" -eq 0 ] && on7=1 || on7=0
check "$on3" "online probes the GitHub release API"
check "$on4" "online probes the compatibility table"
check "$on5" "online has a section for app update feeds"
check "$on6" "requests carry a User-Agent"
check "$on7" "online exits 0 when every probe answers"

contains "$out" "appcast.xml" && on8=1 || on8=0
check "$on8" "online checks the feed of a translated app"

out=$(MSOA_TEST_HTTP="$http" "$MSOA" online --no-feeds 2>&1)
contains "$out" "appcast.xml" && on9=0 || on9=1
check "$on9" "--no-feeds skips the app feeds"

out=$(MSOA_TEST_HTTP="$http" "$MSOA" online --json 2>/dev/null)
printf '%s' "$out" | python3 -c '
import json, sys
d = json.load(sys.stdin)
assert d["schema"] == 1, d
assert d["offline"] is False, d
names = [e["name"] for e in d["endpoints"]]
assert "github api" in names and "compatibility table" in names, names
assert all(isinstance(e["ok"], bool) for e in d["endpoints"]), d
assert d["userAgent"].startswith("msoa/"), d
assert d["summary"]["failed"] == 0, d["summary"]
assert any(f["name"] == "FeedApp" and f["ok"] for f in d["feeds"]), d["feeds"]
' 2>/dev/null && on10=1 || on10=0
check "$on10" "online --json is valid schema-1 JSON"

out=$(MSOA_TEST_HTTP="$work/no-such-http" "$MSOA" online --strict 2>&1)
rc=$?
[ "$rc" -eq 1 ] && on11=1 || on11=0
check "$on11" "--strict fails when the endpoints are unreachable"

: >"$MSOA_TEST_LOG"
out=$(MSOA_GITHUB_TOKEN=test-token-not-a-real-one MSOA_TEST_HTTP="$http" "$MSOA" online 2>&1)
grep -q 'header: Authorization' "$MSOA_TEST_LOG" && on12=1 || on12=0
contains "$out" "test-token-not-a-real-one" && on13=0 || on13=1
contains "$out" "authenticated" && on14=1 || on14=0
check "$on12" "a GitHub token is sent as an Authorization header"
check "$on13" "the token is never printed"
check "$on14" "online reports that requests are authenticated"

out=$(MSOA_TEST_HTTP="$http" "$MSOA" doctor 2>&1)
contains "$out" "network" && on15=1 || on15=0
check "$on15" "doctor reports the network layer"

# --- network layer: cache, mirror, offline --------------------------------

cache_http="$work/http-cache"
mkdir -p "$cache_http"
cp "$http/frameworks.tsv" "$cache_http/frameworks.tsv"
cache_state="$work/state-cache"

: >"$MSOA_TEST_LOG"
MSOA_TEST_HTTP="$cache_http" MSOA_CACHE_TTL=3600 MSOAg_STATE_DIR="$cache_state" \
  "$MSOA" --sysupdate >/dev/null 2>&1
first=$(grep -c '^curl ' "$MSOA_TEST_LOG" 2>/dev/null)
: >"$MSOA_TEST_LOG"
out=$(MSOA_TEST_HTTP="$cache_http" MSOA_CACHE_TTL=3600 MSOAg_STATE_DIR="$cache_state" \
  "$MSOA" --sysupdate 2>&1)
second=$(grep -c '^curl ' "$MSOA_TEST_LOG" 2>/dev/null)
[ "$first" = "1" ] && [ "$second" = "0" ] && cc1=1 || cc1=0
check "$cc1" "a fresh cached table costs no request (first: ${first:-?}, second: ${second:-?})"
contains "$out" "cached" && cc2=1 || cc2=0
check "$cc2" "the cached table is reported as cached"

: >"$MSOA_TEST_LOG"
MSOA_TEST_HTTP="$cache_http" MSOA_TEST_HTTP_ETAG='W/"t1"' MSOA_CACHE_TTL=0 \
  MSOAg_STATE_DIR="$work/state-etag" "$MSOA" --sysupdate >/dev/null 2>&1
out=$(MSOA_TEST_HTTP="$cache_http" MSOA_TEST_HTTP_ETAG='W/"t1"' MSOA_CACHE_TTL=0 \
  MSOAg_STATE_DIR="$work/state-etag" "$MSOA" --sysupdate 2>&1)
contains "$out" "unchanged" && cc3=1 || cc3=0
check "$cc3" "a repeated sysupdate revalidates with If-None-Match (304)"

out=$(MSOA_TEST_HTTP="$cache_http" MSOA_TEST_HTTP_FAIL='raw.githubusercontent.com' \
  MSOAg_STATE_DIR="$work/state-mirror" "$MSOA" --sysupdate 2>&1)
[ -f "$work/state-mirror/frameworks.tsv" ] && cc4=1 || cc4=0
contains "$out" "cdn.jsdelivr.net" && cc5=1 || cc5=0
check "$cc4" "the table comes from the CDN mirror when raw github fails"
check "$cc5" "the mirror that answered is named"

out=$(MSOA_TEST_HTTP="$cache_http" MSOA_TEST_HTTP_FAIL='raw.githubusercontent.com' \
  MSOA_MIRROR=off MSOAg_STATE_DIR="$work/state-nomirror" "$MSOA" --sysupdate 2>&1)
contains "$out" "could not download" && cc6=1 || cc6=0
[ -f "$work/state-nomirror/frameworks.tsv" ] && cc7=0 || cc7=1
check "$cc6" "MSOA_MIRROR=off reports the download failure"
check "$cc7" "with no mirror and no network nothing is written"

out=$(MSOA_TEST_HTTP="$work/no-such-http" MSOA_CACHE_TTL=0 MSOAg_STATE_DIR="$cache_state" \
  "$MSOA" --sysupdate 2>&1)
contains "$out" "cached compatibility table" && cc8=1 || cc8=0
check "$cc8" "an unreachable table falls back to the cached copy"

out=$(MSOA_OFFLINE=1 MSOAg_STATE_DIR="$work/state-offline" "$MSOA" --sysupdate 2>&1)
contains "$out" "offline" && cc9=1 || cc9=0
[ -f "$work/state-offline/frameworks.tsv" ] && cc10=0 || cc10=1
check "$cc9" "sysupdate says it is offline instead of failing on a fetch"
check "$cc10" "offline sysupdate writes no table"

# --- update --check -------------------------------------------------------

check_http="$work/http-check"
mkdir -p "$check_http"
cat >"$check_http/appcast.xml" <<'XML'
<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
  <channel>
    <item>
      <sparkle:shortVersionString>4.0</sparkle:shortVersionString>
      <sparkle:version>400</sparkle:version>
      <sparkle:minimumSystemVersion>10.13</sparkle:minimumSystemVersion>
      <enclosure url="https://example.com/MyApp-4.0.dmg" length="1024"
                 type="application/octet-stream"/>
    </item>
  </channel>
</rss>
XML

: >"$MSOA_TEST_LOG"
out=$(MSOA_TEST_HTTP="$check_http" "$MSOA" --update "$installed" --check 2>&1)
rc=$?
contains "$out" "update available" && uc1=1 || uc1=0
contains "$out" "4.0" && uc2=1 || uc2=0
[ "$rc" -eq 0 ] && uc3=1 || uc3=0
grep -q 'MyApp-4.0.dmg' "$MSOA_TEST_LOG" && uc4=0 || uc4=1
upver=$("$MSOA_PLISTBUDDY" -c "Print :CFBundleShortVersionString" \
  "$installed/Contents/Info.plist" 2>/dev/null)
[ "$upver" = "3.0" ] && uc5=1 || uc5=0
check "$uc1" "--update --check reports the available version"
check "$uc2" "--update --check names the version it found (got: ${upver:-none})"
check "$uc3" "--update --check succeeds"
check "$uc4" "--update --check downloads no installer"
check "$uc5" "--update --check leaves the installed app alone"

out=$(MSOA_TEST_HTTP="$check_http" "$MSOA" --update-all --check 2>&1)
contains "$out" "updates available" && uc6=1 || uc6=0
check "$uc6" "--update-all --check summarises what is available"

current_http="$work/http-current"
mkdir -p "$current_http"
cat >"$current_http/appcast.xml" <<'XML'
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
  <channel>
    <item>
      <sparkle:shortVersionString>3.0</sparkle:shortVersionString>
      <sparkle:version>300</sparkle:version>
      <sparkle:minimumSystemVersion>10.13</sparkle:minimumSystemVersion>
      <enclosure url="https://example.com/MyApp-3.0.dmg" length="1024"
                 type="application/octet-stream"/>
    </item>
  </channel>
</rss>
XML

out=$(MSOA_TEST_HTTP="$current_http" "$MSOA" --update "$installed" --check 2>&1)
contains "$out" "up to date" && uc7=1 || uc7=0
check "$uc7" "--update --check is honest when there is nothing newer"

out=$(MSOA_OFFLINE=1 "$MSOA" --update "$installed" 2>&1)
rc=$?
contains "$out" "offline" && uc8=1 || uc8=0
[ "$rc" -ne 0 ] && uc9=1 || uc9=0
check "$uc8" "--update offline says so"
check "$uc9" "--update offline fails instead of claiming it is current"

out=$("$MSOA" help online 2>&1)
contains "$out" "msoa online" && uc10=1 || uc10=0
out=$("$MSOA" help 2>&1)
contains "$out" "online" && uc11=1 || uc11=0
check "$uc10" "help covers online"
check "$uc11" "the command list mentions online"

# --- convert --------------------------------------------------------------

capp="$work/ConvApp.app"
rm -rf "$capp"
mkdir -p "$capp/Contents/MacOS"
cp "$app/Contents/Info.plist" "$capp/Contents/Info.plist"
cp "$app/Contents/MacOS/MyApp" "$capp/Contents/MacOS/MyApp"
cout="$work/convout"
mkdir -p "$cout"

"$MSOA" convert "$capp" -e zip --output "$cout" >/dev/null 2>&1 && cv1=1 || cv1=0
[ -f "$cout/ConvApp.zip" ] && cv1="$cv1" || cv1=0
check "$cv1" "convert an .app to .zip"

"$MSOA" convert "$capp" -e iso --output "$cout" >/dev/null 2>&1 && cv2=1 || cv2=0
[ -f "$cout/ConvApp.iso" ] || cv2=0
perl "$root/lib/msoa/convert-iso.pl" is-iso "$cout/ConvApp.iso" >/dev/null 2>&1 && cv3=1 || cv3=0
check "$cv2" "convert an .app to .iso"
check "$cv3" "the .iso is a real ISO9660 image"

"$MSOA" convert "$capp" -e dmg --output "$cout" >/dev/null 2>&1 && cv4=1 || cv4=0
[ -f "$cout/ConvApp.dmg" ] || cv4=0
perl "$root/lib/msoa/convert-iso.pl" is-iso "$cout/ConvApp.dmg" >/dev/null 2>&1 && cv5=1 || cv5=0
check "$cv4" "convert an .app to .dmg on any host"
check "$cv5" "the .dmg carries ISO9660 content (mounts on a Mac)"

"$MSOA" convert "$capp" -e exe --output "$cout" >/dev/null 2>&1 && cv6=1 || cv6=0
[ -f "$cout/ConvApp.exe" ] || cv6=0
[ "$(head -c 2 "$cout/ConvApp.exe" 2>/dev/null)" = "MZ" ] && cv7=1 || cv7=0
python3 - "$cout/ConvApp.exe" <<'PY' 2>/dev/null && cv8=1 || cv8=0
import sys
data = open(sys.argv[1], "rb").read()
assert data[:2] == b"MZ"
assert data.find(b"PK\x03\x04") > 0
PY
check "$cv6" "convert an .app to .exe on any host"
check "$cv7" "the .exe starts with the MZ stub"
check "$cv8" "the .exe carries the payload as a zip overlay"

"$MSOA" convert "$cout/ConvApp.exe" -e zip --output "$work/convback" >/dev/null 2>&1 && cv9=1 || cv9=0
cmp -s "$cout/ConvApp.zip" "$work/convback/ConvApp.zip" && cv10=1 || cv10=0
check "$cv9" "convert the .exe back to .zip"
check "$cv10" "the overlay round-trips byte-identically"

"$MSOA" convert "$cout/ConvApp.iso" -e zip --output "$work/convback" --force >/dev/null 2>&1 && cv11=1 || cv11=0
cmp -s "$cout/ConvApp.zip" "$work/convback/ConvApp.zip" && cv12=1 || cv12=0
check "$cv11" "convert the .iso back to .zip"
check "$cv12" "the image round-trips byte-identically"

"$MSOA" convert "$cout/ConvApp.zip" -e app --output "$work/convapp" >/dev/null 2>&1 && cv13=1 || cv13=0
[ -f "$work/convapp/ConvApp.app/Contents/Info.plist" ] || cv13=0
check "$cv13" "convert the .zip back to an .app"

# a payload that is not a .app gets a real macOS bundle around it
mkdir -p "$work/winpayload"
printf 'MZ\001\002payload' >"$work/winpayload/Setup.exe"
"$MSOA" convert "$work/winpayload" -e app --output "$work/convnative" >/dev/null 2>&1 && cv20=1 || cv20=0
nb="$work/convnative/winpayload.app"
[ -f "$nb/Contents/Info.plist" ] || cv20=0
[ -f "$nb/Contents/PkgInfo" ] || cv20=0
[ -f "$nb/Contents/Resources/Payload.zip" ] || cv20=0
[ -x "$nb/Contents/MacOS/launcher" ] || cv20=0
check "$cv20" "convert wraps a foreign payload in a native .app bundle"
grep -q 'local.msoa.transport.winpayload' "$nb/Contents/Info.plist" 2>/dev/null && cv21=1 || cv21=0
bash -n "$nb/Contents/MacOS/launcher" 2>/dev/null && cv22=1 || cv22=0
check "$cv21" "the bundle carries a real bundle identifier"
check "$cv22" "the bundle launcher is valid shell"
[ "$(head -c 4 "$nb/Contents/Resources/AppIcon.icns" 2>/dev/null)" = "icns" ] && cv23=1 || cv23=0
check "$cv23" "the bundle carries a real .icns icon"

# a payload that already is a Windows .exe is carried unchanged
"$MSOA" convert "$work/winpayload/Setup.exe" -e exe --output "$work/convreal" >/dev/null 2>&1 && cv24=1 || cv24=0
cmp -s "$work/winpayload/Setup.exe" "$work/convreal/Setup.exe" && cv25=1 || cv25=0
check "$cv24" "convert a single .exe payload"
check "$cv25" "a real Windows .exe is carried unchanged (it runs natively)"

"$MSOA" convert "$capp" -e zip --output "$work/convdry" --dry-run >/dev/null 2>&1 && cv14=1 || cv14=0
[ -e "$work/convdry" ] && cv14=0
check "$cv14" "convert --dry-run writes nothing"

"$MSOA" convert "$capp" --output "$work/convnoext" >/dev/null 2>&1 && cv15=0 || cv15=1
check "$cv15" "convert without -e fails"

"$MSOA" convert "$capp" -e rar --output "$work/convbad" >/dev/null 2>&1 && cv16=0 || cv16=1
check "$cv16" "convert refuses an unknown format"

"$MSOA" convert "$capp" -e zip --output "$cout" >/dev/null 2>&1 && cv17=0 || cv17=1
check "$cv17" "convert refuses to overwrite without --force"
"$MSOA" convert "$capp" --to dmg --output "$cout" --force >/dev/null 2>&1 && cv18=1 || cv18=0
[ -f "$cout/ConvApp.dmg" ] || cv18=0
check "$cv18" "the --to alias works like -e"

out=$("$MSOA" help convert 2>&1)
contains "$out" "msoa convert" && cv19=1 || cv19=0
check "$cv19" "help covers convert"

# --- plugins ---------------------------------------------------------------

plug="$work/plugins.tsv"
printf 'marker\tpost-translate\ttouch "$MSOA_PLUGIN_APP/plugin-ran"\n' >"$plug"
out=$(MSOA_PLUGIN_FILE="$plug" "$MSOA" plugins 2>&1)
contains "$out" "post-translate" && contains "$out" "marker" && pl1=1 || pl1=0
check "$pl1" "plugins lists what a translation would run"

if MSOA_PLUGIN_FILE="$plug" "$MSOA" plugins check >/dev/null 2>&1; then pl2=1; else pl2=0; fi
check "$pl2" "plugins check accepts a well-formed file"

printf 'broken\tpost-translate\n' >"$work/plugins-bad.tsv"
out=$(MSOA_PLUGIN_FILE="$work/plugins-bad.tsv" "$MSOA" plugins check 2>&1) && pl3=0 || pl3=1
contains "$out" "expected name, stage and command" && pl4=1 || pl4=0
check "$pl3" "plugins check refuses a line without a command"
check "$pl4" "and says what the line should look like"

printf 'invented\tsomewhere\ttrue\n' >"$work/plugins-stage.tsv"
if MSOA_PLUGIN_FILE="$work/plugins-stage.tsv" "$MSOA" plugins check >/dev/null 2>&1; then pl5=0; else pl5=1; fi
check "$pl5" "plugins check refuses an unknown stage"

if MSOA_PLUGIN_FILE="$plug" "$MSOA" translate "$app" --output "$work/plugout" >/dev/null 2>&1 &&
  [ -f "$work/plugout/MyApp.app/plugin-ran" ]; then pl6=1; else pl6=0; fi
check "$pl6" "a post-translate plugin runs on the translated bundle"

printf 'slow\tpost-translate\tsleep 30\n' >"$work/plugins-slow.tsv"
out=$(MSOA_PLUGIN_FILE="$work/plugins-slow.tsv" MSOA_PLUGIN_TIMEOUT=1 "$MSOA" translate "$app" --output "$work/plugslow" 2>&1)
rc=$?
[ "$rc" -eq 0 ] && contains "$out" "timed out" && pl7=1 || pl7=0
check "$pl7" "a plugin that hangs is stopped, and the translation still stands"

# --- a .pkg's install scripts survive translation --------------------------

mkdir -p "$work/pkg/Scripts" "$work/pkgout"
printf '#!/bin/sh\nexit 0\n' >"$work/pkg/Scripts/postinstall"
chmod +x "$work/pkg/Scripts/postinstall"
out=$(bash -c '. "$1/lib/msoa/00-common.sh"; . "$1/lib/msoa/30-dmg.sh"; MSOAg_STAGE_SCRIPTS="$2/Scripts"; msoa_stage_pkg_scripts "$3/MyApp.app"' _ "$root" "$work/pkg" "$work/pkgout" 2>&1)
[ -x "$work/pkgout/MyApp-pkg-scripts/postinstall" ] && pk1=1 || pk1=0
check "$pk1" "a .pkg's install script is copied next to the output, executable"
contains "$out" "not run and not rewritten" && pk2=1 || pk2=0
check "$pk2" "and MSoA says it neither ran nor rewrote it"

mkdir -p "$work/nopkgout"
bash -c '. "$1/lib/msoa/00-common.sh"; . "$1/lib/msoa/30-dmg.sh"; MSOAg_STAGE_SCRIPTS=""; msoa_stage_pkg_scripts "$2/MyApp.app"' _ "$root" "$work/nopkgout" >/dev/null 2>&1
[ -e "$work/nopkgout/MyApp-pkg-scripts" ] && pk3=0 || pk3=1
check "$pk3" "an input without scripts copies nothing"

# --- localization ----------------------------------------------------------

out=$(MSOA_LANG=it MSOA_PLUGIN_FILE="$work/no-plugins.tsv" "$MSOA" plugins 2>&1)
contains "$out" "MSoA plugin" && it1=1 || it1=0
check "$it1" "MSOA_LANG=it prints the Italian heading"

out=$(MSOA_LANG=ja MSOA_PLUGIN_FILE="$work/no-plugins.tsv" "$MSOA" plugins 2>&1)
contains "$out" "MSoA プラグイン" && it2=1 || it2=0
check "$it2" "MSOA_LANG=ja prints the Japanese heading"

line=$(MSOA_LANG=it bash -c '. "$1/lib/msoa/00-common.sh"; MSOAg_DATA="$1/data"; msoa_say "a sentence nobody translated"' _ "$root")
[ "$line" = "a sentence nobody translated" ] && it3=1 || it3=0
check "$it3" "a line with no translation stays English"

line=$(unset MSOA_LANG MSOAg_LANG; LANG=en_US.UTF-8 bash -c '. "$1/lib/msoa/00-common.sh"; MSOAg_DATA="$1/data"; msoa_say "Result"' _ "$root")
[ "$line" = "Result" ] && it4=1 || it4=0
check "$it4" "an English locale prints English"

line=$(unset MSOA_LANG MSOAg_LANG; LANG=it_IT.UTF-8 bash -c '. "$1/lib/msoa/00-common.sh"; MSOAg_DATA="$1/data"; msoa_say "Result"' _ "$root")
[ "$line" = "Risultato" ] && it5=1 || it5=0
check "$it5" "an Italian locale is picked up without MSOA_LANG"

# --- the compatibility lint has to fail when it should ---------------------

# The sample is assembled at run time: a literal here would be linted too.
printf '#!/bin/bash\n%s -A table\n' 'declare' >"$work/lint-bash4.sh"
out=$("$root/tests/compat-lint.sh" "$work/lint-bash4.sh" 2>&1) && cl1=0 || cl1=1
contains "$out" "bash 4 associative array" && cl2=1 || cl2=0
check "$cl1" "compat lint fails on a bash 4 associative array"
check "$cl2" "and names the construct"

printf '#!/bin/bash\nstat %s %%s "$0"\n' '-c' >"$work/lint-gnu.sh"
out=$("$root/tests/compat-lint.sh" "$work/lint-gnu.sh" 2>&1) && cl3=0 || cl3=1
contains "$out" "GNU stat" && cl4=1 || cl4=0
check "$cl3" "compat lint fails on a GNU-only flag"
check "$cl4" "and names the flag"

printf '#!/bin/bash\necho ok\n' >"$work/lint-clean.sh"
"$root/tests/compat-lint.sh" "$work/lint-clean.sh" >/dev/null 2>&1 && cl5=1 || cl5=0
check "$cl5" "a clean script passes the lint"

# --- summary --------------------------------------------------------------

printf '\n%d passed, %d failed\n' "$pass" "$fail"
[ "$fail" -eq 0 ] || exit 1
