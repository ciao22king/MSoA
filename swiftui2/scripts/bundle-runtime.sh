#!/bin/bash
set -e
if [ $# -lt 1 ]; then echo "usage: $0 <app.app or executable>" >&2; exit 1; fi
BUNDLE="${1%/}"
if [ -d "$BUNDLE/Contents/MacOS" ]; then
  EXECUTABLE="$BUNDLE/Contents/MacOS/$(basename "$BUNDLE" .app)"
  FRAMEWORKS="$BUNDLE/Contents/Frameworks"
else
  EXECUTABLE="$BUNDLE"
  FRAMEWORKS="$(dirname "$EXECUTABLE")"
fi
TOOLCHAIN_DIR="${MSOA_SWIFT_TOOLCHAIN:-/Applications/Xcode.app/Contents/Developer/Toolchains/XcodeDefault.xctoolchain}"
LIBDIR="$TOOLCHAIN_DIR/usr/lib/swift-5.0/macosx"
if [ ! -d "$LIBDIR" ]; then
  echo "error: Swift runtime dylibs not found at $LIBDIR" >&2
  echo "set MSOA_SWIFT_TOOLCHAIN to the Xcode that has the toolchain" >&2
  exit 1
fi
mkdir -p "$FRAMEWORKS" 2>/dev/null || true
COPIED=0
for f in libswiftCore.dylib libswiftDemangle.dylib libswiftGlibc.dylib libswiftObjectiveC.dylib; do
  if [ -f "$LIBDIR/$f" ]; then
    cp "$LIBDIR/$f" "$FRAMEWORKS/$f"
    echo "copied $FRAMEWORKS/$f"
    COPIED=$((COPIED + 1))
  fi
done
if [ "$COPIED" -eq 0 ]; then
  echo "error: no Swift dylibs were copied (no Swift runtime libs in $LIBDIR?)" >&2
  exit 1
fi
install_name_tool -add_rpath "@executable_path/../Frameworks" "$EXECUTABLE" 2>/dev/null || true
install_name_tool -id "@rpath/libswiftCore.dylib" "$FRAMEWORKS/libswiftCore.dylib" 2>/dev/null || true
for f in libswiftDemangle.dylib libswiftGlibc.dylib libswiftObjectiveC.dylib; do
  install_name_tool -id "@rpath/$f" "$FRAMEWORKS/$f" 2>/dev/null || true
done
echo "Swift runtime embedded: $FRAMEWORKS"
