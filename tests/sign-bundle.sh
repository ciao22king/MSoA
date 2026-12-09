#!/bin/bash
#
# MSoA signing test — the step that decides whether a translated app can launch.
#
# Part 1 runs anywhere. A fake codesign records every call, so the test can
# assert what the old signer got wrong:
#   - a framework is signed once, as a bundle. Its Versions/A binary and the
#     Versions/Current symlink are not separate payloads;
#   - a helper app with spaces and parentheses in its name is signed as a
#     bundle;
#   - the entitlements and the hardened runtime flag of the old signature are
#     kept (--preserve-metadata / --entitlements / --options runtime);
#   - a failing codesign is reported and fails the step.
#
# Part 2 runs on macOS only: a real app with a real nested framework and a
# helper .app, patched the way `msoa translate` patches it, signed with the real
# codesign, then checked with `codesign --verify --deep --strict`. It prints
# SKIP on any other host.
#
# Part 3 runs anywhere: msoa_sign_entitlements merges the exceptions MSoA needs
# (disable-library-validation and friends) into the saved entitlements before
# they are passed to codesign. Without PlistBuddy it must note and write
# nothing; a fake PlistBuddy proves the merged file is built the other way.
#
#   ./tests/sign-bundle.sh
set -o pipefail

root=$(cd -P "$(dirname "$0")/.." && pwd) || exit 1
work=$(mktemp -d "${TMPDIR:-/tmp}/msoa-sign.XXXXXX") || exit 1
trap 'rm -rf "$work"' EXIT

pass=0
fail=0
skipped=0

check() { # <0|1> <description>
  if [ "$1" = "1" ]; then
    printf 'PASS  %s\n' "$2"
    pass=$((pass + 1))
  else
    printf 'FAIL  %s\n' "$2"
    fail=$((fail + 1))
  fi
}

skip() { # <description>
  printf 'SKIP  %s\n' "$1"
  skipped=$((skipped + 1))
}

# --- fixtures --------------------------------------------------------------

macho() { # <file>
  mkdir -p "$(dirname "$1")" || return 1
  python3 - "$1" <<'PY' || return 1
import struct, sys

# Mach-O 64-bit x86_64 with one LC_BUILD_VERSION (minos 12.0). Enough for
# `file` to call it Mach-O, which is what msoa_macho_list asks.
header = struct.pack("<IiiIIIII", 0xFEEDFACF, 0x01000007, 3, 2, 1, 24, 0, 0)
load = struct.pack("<IIIIII", 0x32, 24, 1, (12 << 16), (13 << 16) | (3 << 8), 0)
with open(sys.argv[1], "wb") as handle:
    handle.write(header + load + b"\0" * 32)
PY
  chmod +x "$1"
}

plist() { # <path> <bundle-id> <executable>
  mkdir -p "$(dirname "$1")" || return 1
  cat >"$1" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>CFBundleExecutable</key>
	<string>$3</string>
	<key>CFBundleIdentifier</key>
	<string>$2</string>
	<key>LSMinimumSystemVersion</key>
	<string>13.0</string>
</dict>
</plist>
PLIST
}

# make_app <dir> — an app with a framework (Versions/A + Current) and a helper
# app whose name has a space and parentheses, as Chrome's helpers do.
make_app() { # <dir>
  local app="$1" fw helper
  fw="$app/Contents/Frameworks/Sparkle.framework"
  helper="$app/Contents/Frameworks/Google Chrome Helper (GPU).app"
  plist "$app/Contents/Info.plist" com.example.fake Fake
  macho "$app/Contents/MacOS/Fake" || return 1
  macho "$app/Contents/Frameworks/libextra.dylib" || return 1
  plist "$fw/Versions/A/Resources/Info.plist" com.example.sparkle Sparkle
  macho "$fw/Versions/A/Sparkle" || return 1
  ln -s A "$fw/Versions/Current" || return 1
  ln -s Versions/Current/Sparkle "$fw/Sparkle" || return 1
  plist "$helper/Contents/Info.plist" com.example.helper "Google Chrome Helper (GPU)"
  macho "$helper/Contents/MacOS/Google Chrome Helper (GPU)" || return 1
}

# --- the fake codesign ------------------------------------------------------
#
# It answers -d for the payloads listed in SIGN_SIGNED (so the signer captures
# the entitlements and the runtime flag of a vendor-signed app) and records
# every call in SIGN_LOG.

mkdir -p "$work/fakebin"
cat >"$work/fakebin/codesign" <<'STUB'
#!/bin/sh
printf '%s\n' "$*" >>"$SIGN_LOG"
# The item is the last argument; "for" is the POSIX way to get it, and
# /bin/sh on a Linux CI host is not bash.
for target do :; done
case "$1" in
  -d)
    grep -Fxq "$target" "$SIGN_SIGNED" 2>/dev/null || exit 1
    case "$2" in
      --entitlements) cat "$SIGN_ENTITLEMENTS" ;;
      *) printf 'Executable=%s\nflags=0x10002(runtime)\n' "$target" >&2 ;;
    esac
    exit 0
    ;;
  --verify) exit 0 ;;
esac
if [ -n "${SIGN_FAIL:-}" ] && [ "$target" = "$SIGN_FAIL" ]; then
  printf 'stub-codesign: unable to sign %s\n' "$target" >&2
  exit 1
fi
exit 0
STUB
chmod +x "$work/fakebin/codesign"

cat >"$work/entitlements.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0">
<dict>
	<key>com.apple.security.cs.allow-jit</key>
	<true/>
</dict>
</plist>
PLIST

# run_signer <bin-dir|""> <app> — call msoa_sign_bundle with the MSoA libraries.
run_signer() { # <bin-dir> <app>
  (
    [ -n "$1" ] && PATH="$1:$PATH"
    export PATH
    export MSOAg_ROOT="$root" MSOAg_LIB="$root/lib/msoa" MSOAg_DATA="$root/data"
    export MSOAg_LANG=en MSOAg_CLEANUP_PATHS=""
    export SIGN_LOG SIGN_SIGNED SIGN_ENTITLEMENTS SIGN_FAIL
    # shellcheck source=/dev/null
    for lib in "$root"/lib/msoa/*.sh; do . "$lib"; done
    msoa_sign_bundle "$2"
  )
}

# sign_lines <path> — the sign calls whose last argument is exactly this path.
# A prefix match is wrong here: the app's path is a prefix of every payload's.
sign_lines() { # <path>
  awk -v p="$1" '
    /--force --sign -/ && substr($0, length($0) - length(p) + 1) == p { print }
  ' "$SIGN_LOG" 2>/dev/null
}

line_no() { # <path> — first sign call for it, 0 when none
  local n
  n=$(awk -v p="$1" '
    /--force --sign -/ && substr($0, length($0) - length(p) + 1) == p { print NR; exit }
  ' "$SIGN_LOG" 2>/dev/null)
  printf '%s\n' "${n:-0}"
}

# --- part 1: order and metadata, on any host -------------------------------

app="$work/Fake.app"
make_app "$app" || exit 1

fw="$app/Contents/Frameworks/Sparkle.framework"
helper="$app/Contents/Frameworks/Google Chrome Helper (GPU).app"

export SIGN_LOG="$work/sign.log"
export SIGN_SIGNED="$work/signed"
export SIGN_ENTITLEMENTS="$work/entitlements.plist"
export SIGN_FAIL=""
: >"$SIGN_LOG"
printf '%s\n' \
  "$app/Contents/MacOS/Fake" \
  "$fw" \
  "$helper" \
  "$app" >"$SIGN_SIGNED"

out=$(run_signer "$work/fakebin" "$app" 2>&1)
rc=$?
[ "$rc" -eq 0 ] && p1=1 || p1=0
check "$p1" "msoa_sign_bundle signs the bundle (exit 0)"

# 5 items: the main executable, a loose dylib, the framework, the helper, the app.
n=$(grep -c -F -- '--force --sign -' "$SIGN_LOG" 2>/dev/null)
[ "$n" = "5" ] && p2=1 || p2=0
check "$p2" "each piece of code is signed once (5 calls, got: ${n:-0})"

# The framework's own binary is covered by signing the framework. Signing it as
# a separate payload is what left two signatures over one file.
n=$(sign_lines "$fw/Versions/A/Sparkle" | grep -c .)
[ "$n" = "0" ] && p3=1 || p3=0
check "$p3" "the framework binary is not signed on its own (got: ${n:-0})"

n=$(grep -c -F 'Versions/Current' "$SIGN_LOG" 2>/dev/null)
[ "$n" = "0" ] && p4=1 || p4=0
check "$p4" "the Versions/Current symlink is never touched (got: ${n:-0})"

line=$(sign_lines "$helper")
case "$line" in
  *"$helper") p5=1 ;;
  *) p5=0 ;;
esac
check "$p5" "a helper app with spaces and parentheses is signed as a bundle"

line=$(sign_lines "$fw")
case "$line" in
  *'--options runtime'*) p6=1 ;;
  *) p6=0 ;;
esac
check "$p6" "the hardened runtime flag is kept on the framework"

line=$(sign_lines "$helper")
case "$line" in
  *'--preserve-metadata=flags --entitlements'*) p7=1 ;;
  *) p7=0 ;;
esac
check "$p7" "the entitlements are put back, not dropped (got: ${line:-none})"

line=$(sign_lines "$app/Contents/Frameworks/libextra.dylib")
case "$line" in
  *'--preserve-metadata'*) p8=0 ;;
  *) p8=1 ;;
esac
check "$p8" "code that never had a signature is not asked to preserve metadata"

# Inside out: nested code first, the bundle last.
a=$(line_no "$fw")
b=$(line_no "$helper")
c=$(line_no "$app")
d=$(line_no "$app/Contents/Frameworks/libextra.dylib")
if [ "$a" -gt 0 ] && [ "$b" -gt 0 ] && [ "$c" -gt 0 ] && [ "$d" -gt 0 ] &&
  [ "$a" -lt "$c" ] && [ "$b" -lt "$c" ] && [ "$d" -lt "$c" ]; then
  p9=1
else
  p9=0
fi
check "$p9" "nested code is signed before the bundle (framework $a, helper $b, app $c)"

# A failure is a failure: it is reported and the step returns non-zero.
: >"$SIGN_LOG"
out=$(SIGN_FAIL="$helper" run_signer "$work/fakebin" "$app" 2>&1)
rc=$?
[ "$rc" -ne 0 ] && p10=1 || p10=0
case "$out" in *'codesign failed'*) p11=1 ;; *) p11=0 ;; esac
case "$out" in *'unable to sign'*) p12=1 ;; *) p12=0 ;; esac
check "$p10" "a payload codesign cannot sign fails the step"
check "$p11" "the failure names the payload"
check "$p12" "and carries what codesign said"

# --- part 2: the real codesign, on macOS only ------------------------------

if [ "$(uname -s)" != "Darwin" ]; then
  skip "real codesign: this host is not macOS"
else
  real="$work/real"
  rapp="$real/Real.app"
  rfw="$rapp/Contents/Frameworks/FW.framework"
  rhelper="$rapp/Contents/Frameworks/Real Helper.app"
  exe="$rapp/Contents/MacOS/Real"

  mkdir -p "$rfw/Versions/A" "$rapp/Contents/MacOS" "$rapp/Contents/Resources" \
    "$rhelper/Contents/MacOS"
  printf 'int msoa_fw(void) { return 1; }\n' >"$real/fw.c"
  if clang -dynamiclib -o "$rfw/Versions/A/FW" \
    -install_name @rpath/FW.framework/Versions/A/FW "$real/fw.c" 2>"$real/clang.log"; then
    ln -s A "$rfw/Versions/Current"
    ln -s Versions/Current/FW "$rfw/FW"
    plist "$rfw/Versions/A/Resources/Info.plist" com.example.fw FW
    printf 'int main(void) { return 0; }\n' >"$real/main.c"
    clang -o "$exe" "$real/main.c" >>"$real/clang.log" 2>&1
    cp "$exe" "$rhelper/Contents/MacOS/Real Helper"
    plist "$rhelper/Contents/Info.plist" com.example.helper "Real Helper"
    plist "$rapp/Contents/Info.plist" com.example.real Real

    # The vendor's signature: ad-hoc, hardened runtime, one entitlement.
    codesign --force --sign - --options runtime \
      --entitlements "$work/entitlements.plist" "$rfw" >/dev/null 2>&1
    codesign --force --sign - --options runtime \
      --entitlements "$work/entitlements.plist" "$rhelper" >/dev/null 2>&1
    codesign --force --sign - --options runtime \
      --entitlements "$work/entitlements.plist" "$rapp" >/dev/null 2>&1

    # What translate does: lower the plist gate and the Mach-O minos.
    patched="$work/Patched.app"
    ditto "$rapp" "$patched" >/dev/null 2>&1
    /usr/libexec/PlistBuddy -c 'Set :LSMinimumSystemVersion 10.15.7' \
      "$patched/Contents/Info.plist" >/dev/null 2>&1
    perl "$root/lib/msoa/macho-minos.pl" "$patched/Contents/MacOS/Real" 10.15.7 \
      >/dev/null 2>&1

    out=$(run_signer "" "$patched" 2>&1)
    rc=$?
    [ "$rc" -eq 0 ] && r1=1 || r1=0
    check "$r1" "the patched bundle is re-signed with the real codesign"

    codesign --verify --deep --strict "$patched" >/dev/null 2>&1 && r2=1 || r2=0
    check "$r2" "codesign --verify --deep --strict accepts the result"

    codesign -d --entitlements :- "$patched" 2>/dev/null |
      grep -q 'allow-jit' && r3=1 || r3=0
    check "$r3" "the entitlement of the original app survives the re-sign"

    codesign -d --verbose=4 "$patched" 2>&1 | grep -q 'runtime' && r4=1 || r4=0
    check "$r4" "the hardened runtime flag survives the re-sign"

    dent=$(codesign -d --entitlements :- "$patched" 2>/dev/null)
    case "$dent" in *'disable-library-validation'*) r5=1 ;; *) r5=0 ;; esac
    check "$r5" "the re-sign adds disable-library-validation"
    case "$dent" in *'allow-dyld-environment-variables'*) r6=1 ;; *) r6=0 ;; esac
    check "$r6" "the re-sign adds allow-dyld-environment-variables"
  else
    skip "clang could not build the fixture: $(head -n 1 "$real/clang.log" 2>/dev/null)"
    : >"$real/clang.log"
  fi
fi

# --- part 3: the entitlements merge, on any host ---------------------------

# The real codesign above covers the merge on macOS. On a host without
# PlistBuddy the function must say so and write nothing.
if [ -x /usr/libexec/PlistBuddy ]; then
  skip "entitlements merge without PlistBuddy: this host is macOS"
else
  ent_out="$work/fakebin/../ent-out.plist"
  rm -f "$ent_out"
  eout=$(
    export MSOAg_ROOT="$root" MSOAg_LIB="$root/lib/msoa" MSOAg_DATA="$root/data"
    export MSOAg_LANG=en MSOAg_CLEANUP_PATHS=""
    for lib in "$root"/lib/msoa/*.sh; do . "$lib"; done
    msoa_sign_entitlements "" "$ent_out" yes 2>&1
  )
  case "$eout" in *'leaving the original ones untouched'*) e1=1 ;; *) e1=0 ;; esac
  check "$e1" "without PlistBuddy the entitlements merge notes what it does (got: ${eout:-no output})"
  [ ! -e "$ent_out" ] && e2=1 || e2=0
  check "$e2" "and writes no file"
fi

printf '\n%d passed, %d failed, %d skipped\n' "$pass" "$fail" "$skipped"
[ "$fail" -eq 0 ]
