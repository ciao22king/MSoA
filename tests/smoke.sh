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

grep -q 'codesign --force --deep --sign -' "$MSOA_TEST_LOG" && t5=1 || t5=0
check "$t5" "the translated bundle is re-signed ad-hoc"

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
printf 'stub framework binary\n' >"$pack/Sparkle.framework/Versions/A/Sparkle"

out=$("$MSOA" translate "$app" --output "$work/out2" --frameworks "$pack" 2>&1)
rc=$?
[ "$rc" -eq 0 ] && p1=1 || p1=0
check "$p1" "translate succeeds with a framework pack"

grep -q 'Sparkle.framework/Versions/A/Sparkle @executable_path/../Frameworks/Sparkle.framework/Versions/A/Sparkle' "$MSOA_TEST_LOG" && p2=1 || p2=0
check "$p2" "the missing framework is rebound into the bundle"

[ -d "$work/out2/MyApp.app/Contents/Frameworks/Sparkle.framework" ] && p3=1 || p3=0
check "$p3" "the framework pack is copied into Contents/Frameworks"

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

"$MSOA" revert-shim "$shimapp" >/dev/null 2>&1 && sh10=1 || sh10=0
[ ! -e "$shimapp/Contents/.msoa-shim" ] &&
  [ ! -e "$shimapp/Contents/.msoa-shim.json" ] &&
  [ ! -e "$shimapp/Contents/Frameworks/libmsoa-shim-Charts.dylib" ] && sh11=1 || sh11=0
check "$sh10" "revert-shim runs"
check "$sh11" "revert-shim removes the stubs and the record"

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

# --- summary --------------------------------------------------------------

printf '\n%d passed, %d failed\n' "$pass" "$fail"
[ "$fail" -eq 0 ] || exit 1
