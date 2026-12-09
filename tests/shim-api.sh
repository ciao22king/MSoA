#!/bin/bash
#
# MSoA compat layer test: the rebuilt UTType API, from the table to the launch.
#
# Three layers, each one testable where it can be:
#   1. the type database and its logic — plain C, any host with a compiler;
#   2. the CoreFoundation face — macOS only (it needs real CFString);
#   3. the generated dylib and a launch — the CLI with stubbed tools everywhere,
#      and a real fixture app on macOS.
#
#   ./tests/shim-api.sh
#
# On Linux it runs 1 and 3 (through tests/stubs); on macOS all three.

set -o pipefail

root=$(cd -P "$(dirname "$0")/.." && pwd) || exit 1
work=$(mktemp -d "${TMPDIR:-/tmp}/msoa-shim-api.XXXXXX") || exit 1
trap 'rm -rf "$work"' EXIT

MSOA="$root/bin/msoa"
CC=${CC:-cc}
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

skip() {
  printf 'SKIP  %s\n' "$1"
}

# --- 1. the type database, on any host ------------------------------------

if "$CC" -std=c99 -Wall -Wextra -Werror -I"$root/lib/msoa/shim" \
  "$root/lib/msoa/shim/uttype_logic.c" \
  "$root/lib/msoa/shim/uttype_declarations.c" \
  "$root/tests/shim/uttype_logic_test.c" \
  -o "$work/uttype_logic" 2>"$work/cc.log"; then
  check 1 "the UTType logic compiles warning-free"
  if "$work/uttype_logic" >"$work/logic.out" 2>&1; then
    check 1 "the UTType logic holds: $(cat "$work/logic.out")"
  else
    check 0 "the UTType logic holds"
    sed -n '1,10p' "$work/logic.out" >&2
  fi
else
  check 0 "the UTType logic compiles: $(head -n 1 "$work/cc.log")"
fi

# --- 2. and 3. on macOS: real CoreFoundation, and a real launch ------------

if [ "$(uname -s)" = "Darwin" ] && command -v clang >/dev/null 2>&1; then
  if clang -dynamiclib -Wall -Wextra -Werror \
    -I"$root/lib/msoa/shim" -mmacosx-version-min=10.13 \
    -install_name "@rpath/libmsoa-uttype.dylib" \
    "$root/lib/msoa/shim/uttype.c" "$root/lib/msoa/shim/uttype_logic.c" \
    "$root/lib/msoa/shim/uttype_declarations.c" \
    -framework CoreFoundation -o "$work/libmsoa-uttype.dylib" 2>"$work/cf-build.log"; then
    check 1 "the CoreFoundation face compiles against the 10.13 deployment target"
    if clang -mmacosx-version-min=10.13 \
      "$root/tests/shim/uttype_cf_test.c" -L"$work" -lmsoa-uttype \
      -framework CoreFoundation \
      -Wl,-rpath,"$work" -o "$work/cf_test" 2>"$work/cf-link.log" &&
      "$work/cf_test" >"$work/cf.out" 2>&1; then
      check 1 "the CoreFoundation face holds: $(cat "$work/cf.out")"
    else
      check 0 "the CoreFoundation face holds"
      { sed -n '1,20p' "$work/cf.out" 2>/dev/null; sed -n '1,20p' "$work/cf-link.log" 2>/dev/null; } >&2
    fi
  else
    check 0 "the CoreFoundation face compiles: $(head -n 2 "$work/cf-build.log" | tr '\n' ' ')"
  fi

  # The whole story: an app that links a framework this Mac does not have.
  fixture="$work/UTTypeApp.app"
  if bash "$root/tests/shim/build-fixture.sh" "$fixture" >"$work/fixture.log" 2>&1; then
    check 1 "the gated fixture app builds"
    pre=$("$fixture/Contents/MacOS/UTTypeProbe" 2>&1)
    if "$fixture/Contents/MacOS/UTTypeProbe" >/dev/null 2>&1; then
      check 0 "the fixture cannot launch before the shim"
    else
      check 1 "the fixture cannot launch before the shim"
      { echo '--- the unshimmed launch said ---'; printf '%s\n' "$pre"; } >&2
    fi

    out=$("$MSOA" scan "$fixture" 2>&1)
    contains "$out" "Gate open, API rebuilt: UniformTypeIdentifiers" && api1=1 || api1=0
    contains "$out" "Gate open, API absent: Charts" && api2=1 || api2=0
    contains "$out" "Gate open, API rebuilt: ScreenCaptureKit" && api3=1 || api3=0
    check "$api1" "scan says the UTType API is rebuilt, before the launch"
    check "$api2" "scan says Charts has no implementation"
    check "$api3" "scan says the ScreenCaptureKit class is rebuilt"
    if [ "$api1$api2$api3" != "111" ]; then
      { echo '--- msoa scan said ---'; printf '%s\n' "$out";
        echo '--- its symbol table, as the shim reads it ---';
        printf 'undefined: %s\n' "$(nm -u "$fixture/Contents/MacOS/UTTypeProbe" 2>/dev/null | grep -c .)";
        nm -u "$fixture/Contents/MacOS/UTTypeProbe" 2>/dev/null | sed -n '1,15p';
        printf 'defined: %s\n' "$(nm -g "$fixture/Contents/MacOS/UTTypeProbe" 2>/dev/null | grep -c .)"; } >&2
    fi

    # The corpus numbers are only worth what this proves: the reader attributes
    # every symbol the same way nm -m does, on a real binary built here.
    if python3 "$root/tools/shim-corpus.py" --compare "$fixture/Contents/MacOS/UTTypeProbe" \
      >"$work/compare.out" 2>&1; then
      cm=1
    else
      cm=0
    fi
    check "$cm" "the corpus reader agrees with nm -m: $(head -n 1 "$work/compare.out")"
    if [ "$cm" != "1" ]; then
      sed -n '1,10p' "$work/compare.out" >&2
    fi

    out=$("$MSOA" shim "$fixture" 2>&1)
    rc=$?
    shim_out="$out"
    [ "$rc" -eq 0 ] && sh1=1 || sh1=0
    contains "$out" "rebuilt APIs" && sh2=1 || sh2=0
    check "$sh1" "msoa shim stands in for both frameworks"
    check "$sh2" "the shim reports how many symbols it rebuilt"
    case "$shim_out" in
      *"codesign failed"*) sh3=0 ;;
      *) sh3=1 ;;
    esac
    check "$sh3" "the shim signs every payload without a failure line"
    if [ "$sh1$sh2$sh3" != "111" ]; then
      { echo '--- msoa shim said ---'; printf '%s\n' "$out"; } >&2
    fi

    # DYLD_PRINT_LIBRARIES goes to a log, not to the output the checks read: when
    # the launch fails, the dump below shows which libraries dyld actually bound.
    if DYLD_PRINT_LIBRARIES=1 "$fixture/Contents/MacOS/UTTypeProbe" \
      >"$work/run.out" 2>"$work/run.dyld"; then
      run_ok=1
    else
      run_ok=0
    fi
    run=$(cat "$work/run.out")
    check "$run_ok" "the shimmed app launches and exits cleanly"
    contains "$run" "png=public.png" && r1=1 || r1=0
    contains "$run" "conforms=1" && r2=1 || r2=0
    contains "$run" "declared=1" && r3=1 || r3=0
    contains "$run" "preferred=public.jpeg" && r4=1 || r4=0
    contains "$run" "tag=image/png" && r5=1 || r5=0
    contains "$run" "dynamic=yes" && r6=1 || r6=0
    contains "$run" "declaration=yes" && r7=1 || r7=0
    contains "$run" "sck: called=1 displays=0 windows=0 error=0" && r9=1 || r9=0
    contains "$run" "un: granted=0 error=1 status=1 add=1 add_error=1" && r10=1 || r10=0
    contains "$run" "id=com.apple.UNNotificationDefaultActionIdentifier" && r11=1 || r11=0
    contains "$run" "sysdecl=1" && r12=1 || r12=0
    contains "$run" "sysid=com.apple.icns" && r13=1 || r13=0
    contains "$run" "sysurl=1" && r14=1 || r14=0
    contains "$run" "sysurlbundle=1" && r16=1 || r16=0
    contains "$run" "sysdict=1" && r15=1 || r15=0
    contains "$run" "fixture: finished" && r8=1 || r8=0
    check "$r1" "the app reads UTTypePNG as a CFString, not a code address"
    check "$r2" "UTTypeConformsTo answers through the rebuilt API"
    check "$r3" "UTTypeIsDeclared answers through the rebuilt API"
    check "$r4" "an extension names a type at run time"
    check "$r5" "a type prefers its MIME tag at run time"
    check "$r6" "an unknown tag becomes a dynamic identifier at run time"
    check "$r7" "a declaration comes back as a CFDictionary at run time"
    check "$r9" "the ScreenCaptureKit query calls back with an empty content set"
    check "$r10" "UserNotifications refuses with a typed error instead of crashing"
    check "$r11" "the notification identifier is the documented string, not a code address"
    check "$r12" "a type only the system declares is declared at run time"
    check "$r13" "its extension resolves to the system's own identifier"
    check "$r14" "the declaring bundle URL names the bundle that declares it"
    check "$r16" "and it is the bundle, not the plist inside it"
    check "$r15" "and its declaration comes back as a dictionary"
    check "$r8" "the app reached the end: nothing aborted"
    if [ "$run_ok$r1$r2$r3$r4$r5$r6$r7$r8$r9$r10$r11" != "111111111111" ]; then
      { echo '--- the shimmed run said ---'; printf '%s\n' "$run";
        echo '--- msoa shim said ---'; printf '%s\n' "$shim_out";
        echo '--- the load commands it left behind ---';
        otool -L "$fixture/Contents/MacOS/UTTypeProbe" 2>&1 | sed -n '1,10p';
        echo '--- the libraries dyld bound ---'; tail -n 20 "$work/run.dyld"; } >&2
    fi
  else
    check 0 "the gated fixture app builds: $(head -n 2 "$work/fixture.log" | tr '\n' ' ')"
  fi
else
  skip "the CoreFoundation face (macOS only)"
  skip "the gated fixture launch (macOS only)"
fi

# --- 3. the generator, through the CLI with stubbed macOS tools ------------

stubapp="$work/StubApp.app"
mkdir -p "$stubapp/Contents/MacOS"
cat >"$stubapp/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleExecutable</key><string>StubApp</string>
  <key>CFBundleIdentifier</key><string>com.example.stubapp</string>
  <key>CFBundleName</key><string>StubApp</string>
  <key>CFBundleVersion</key><string>1.0</string>
  <key>LSMinimumSystemVersion</key><string>11.0</string>
</dict>
</plist>
PLIST

python3 - "$stubapp/Contents/MacOS/StubApp" <<'PY' || exit 1
import struct, sys

# A Mach-O 64-bit image: enough for `file`, otool and nm (stubbed) to agree.
header = struct.pack("<IiiIIIII", 0xFEEDFACF, 0x01000007, 3, 2, 1, 24, 0, 0)
load = struct.pack("<IIIIII", 0x32, 24, 1, (11 << 16), (13 << 16) | (3 << 8), 0)
with open(sys.argv[1], "wb") as handle:
    handle.write(header + load + b"\0" * 32)
PY
chmod +x "$stubapp/Contents/MacOS/StubApp"

# Each line is "symbol<TAB>library": that is what `nm -m` reports, and the library
# is how the shim tells its own symbols from the ones the runtime provides.
cat >"$stubapp/Contents/MacOS/StubApp.msoa-undef" <<'EOF'
_UTTypePNG	UniformTypeIdentifiers
_UTTypeConformsTo	UniformTypeIdentifiers
_UTTypeNoSuchType	UniformTypeIdentifiers
_OBJC_CLASS_$_SCShareableContent	ScreenCaptureKit
_SCStreamCreate	ScreenCaptureKit
_NSLog	Foundation
EOF
printf '_main\n' >"$stubapp/Contents/MacOS/StubApp.msoa-def"
# The C runtime is always there: those symbols must never become stubs.
printf '_printf\tlibSystem\n' >>"$stubapp/Contents/MacOS/StubApp.msoa-undef"
printf '_memcpy\tlibSystem\n' >>"$stubapp/Contents/MacOS/StubApp.msoa-undef"

missing_uti=/System/Library/PrivateFrameworks/UniformTypeIdentifiers.framework/Versions/A/UniformTypeIdentifiers
missing_sck=/System/Library/PrivateFrameworks/ScreenCaptureKit.framework/Versions/A/ScreenCaptureKit
export PATH="$root/tests/stubs:$PATH"
export MSOA_ALLOW_UNSUPPORTED=1
# The assertions are English: pin the language rather than trust the runner.
export MSOA_LANG=en
export MSOA_OS_VERSION=10.15.7
export MSOA_ARCH=x86_64
export MSOA_STATE_DIR="$work/state"
export MSOAg_STATE_DIR="$work/state"
export MSOA_TEST_LOG="$work/toolcalls.log"
: >"$MSOA_TEST_LOG"
chmod +x "$root"/tests/stubs/* 2>/dev/null || true

out=$(MSOA_TEST_MISSING_LIB="$missing_uti $missing_sck" "$MSOA" shim "$stubapp" \
  --emit-source "$work/src" 2>&1)
rc=$?
[ "$rc" -eq 0 ] && g1=1 || g1=0
contains "$out" "rebuilt APIs" && g2=1 || g2=0
check "$g1" "the shim builds a dylib for a rebuilt framework"
check "$g2" "it reports the APIs it rebuilt"

stub_c="$work/src/libmsoa-shim-UniformTypeIdentifiers.dylib.c"
grep -q 'void \*msoa_stub_[0-9]*(void) __asm__("_UTTypePNG")' "$stub_c" 2>/dev/null && g3=0 || g3=1
check "$g3" "a rebuilt function is not emitted as a NULL stub"
grep -q 'msoa_data_[0-9]* __asm__("_UTTypeNoSuchType")' "$stub_c" 2>/dev/null && g4=1 || g4=0
check "$g4" "an unknown constant becomes zeroed data, not a function"
grep -q 'void \*msoa_stub_[0-9]*(void) __asm__("_SCStreamCreate")' "$stub_c" 2>/dev/null && g5=1 || g5=0
check "$g5" "a symbol with no implementation stays a NULL stub"
grep -q '__asm__("_printf")' "$stub_c" 2>/dev/null && g12=0 || g12=1
check "$g12" "a symbol the C runtime provides is never stubbed"
grep -q '__asm__("_memcpy")' "$stub_c" 2>/dev/null && g13=0 || g13=1
check "$g13" "and neither is a memory routine"
stub_objc="$work/src/libmsoa-shim-ScreenCaptureKit.dylib.c"
[ -f "$stub_objc" ] || stub_objc="$stub_c"
grep -q '@implementation SCShareableContent' "$stub_objc" 2>/dev/null && g10=0 || g10=1
check "$g10" "a rebuilt class is not emitted as an empty root class"
grep -q -- '-framework Foundation' "$MSOA_TEST_LOG" && g11=1 || g11=0
check "$g11" "an Objective-C compat source links Foundation"
grep -q 'uttype.c' "$MSOA_TEST_LOG" && g6=1 || g6=0
check "$g6" "the compat source goes into the clang invocation"
grep -q -- '-framework CoreFoundation' "$MSOA_TEST_LOG" && g7=1 || g7=0
check "$g7" "the compat source links CoreFoundation"

python3 - "$stubapp/Contents/Resources/.msoa-shim.json" <<'PY' && g8=1 || g8=0
import json, sys
plan = json.load(open(sys.argv[1]))
assert plan["schema"] == 1, plan
assert plan["fallback"] is False, plan
lib = plan["libraries"][0]
compat = lib["compat"] or ""
assert "uttype" in compat, lib
assert "screencapturekit" in compat, lib
assert "_UTTypePNG" in lib["implemented"], lib
assert "_UTTypeConformsTo" in lib["implemented"], lib
assert "_OBJC_CLASS_$_SCShareableContent" in lib["implemented"], lib
assert "_UTTypeNoSuchType" in lib["stubbed"], lib
assert "_SCStreamCreate" in lib["stubbed"], lib
assert "_printf" not in lib["stubbed"], lib
assert "_memcpy" not in lib["stubbed"], lib
assert "_UTTypeNoSuchType" not in lib["implemented"], lib
assert "_UTTypePNG" in plan["symbols"], plan
PY
check "$g8" "the manifest separates rebuilt, zeroed and NULL-stub symbols"

out=$("$MSOA" inspect "$stubapp" 2>&1)
contains "$out" "rebuilt symbols" && g9=1 || g9=0
check "$g9" "inspect reports the rebuilt symbols"

# --- 4. signing: a note is not a failure, a failure is not a note ----------

# Put the stub bundle back the way it was, so the shim has work to do again.
"$MSOA" revert-shim "$stubapp" >/dev/null 2>&1 || { printf 'FAIL  revert-shim could not restore the bundle before the codesign cases\n' >&2; exit 1; }

out=$(MSOA_TEST_MISSING_LIB="$missing_uti $missing_sck" MSOA_STUB_CODESIGN_NOTE=1 \
  "$MSOA" shim "$stubapp" 2>&1)
rc=$?
[ "$rc" -eq 0 ] && s1=1 || s1=0
contains "$out" "codesign said" && s2=1 || s2=0
case "$out" in *"codesign failed"*) s3=0 ;; *) s3=1 ;; esac
check "$s1" "a codesign warning that exits zero does not fail the shim"
check "$s2" "what codesign said is shown, not dropped"
check "$s3" "and it is not reported as a failure"
if [ "$s1$s2$s3" != "111" ]; then
  { echo '--- msoa shim said ---'; printf '%s\n' "$out"; } >&2
fi

"$MSOA" revert-shim "$stubapp" >/dev/null 2>&1 || { printf 'FAIL  revert-shim could not restore the bundle before the codesign cases\n' >&2; exit 1; }
out=$(MSOA_TEST_MISSING_LIB="$missing_uti $missing_sck" \
  MSOA_STUB_CODESIGN_FAIL='*/StubApp.app' MSOA_STUB_CODESIGN_VERIFY_FAIL=1 \
  "$MSOA" shim "$stubapp" 2>&1)
rc=$?
[ "$rc" -ne 0 ] && s4=1 || s4=0
# The bundle, not the main executable: the executable is signed by signing the
# bundle, so the payload a failing codesign is aimed at is the bundle itself.
contains "$out" "codesign failed: ." && s5=1 || s5=0
contains "$out" "stub-codesign: unable to sign" && s6=1 || s6=0
contains "$out" "does not verify" && s7=1 || s7=0
check "$s4" "a payload codesign cannot sign fails the shim"
check "$s5" "the failure names the payload"
check "$s6" "and carries what codesign said"
check "$s7" "a signature that does not verify fails the step"
if [ "$s4$s5$s6$s7" != "1111" ]; then
  { echo '--- msoa shim said ---'; printf '%s\n' "$out"; } >&2
fi

printf '\n%d passed, %d failed\n' "$pass" "$fail"
[ "$fail" -eq 0 ]
