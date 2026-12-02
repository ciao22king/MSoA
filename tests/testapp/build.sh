#!/usr/bin/env bash
set -euo pipefail
trap 'echo "BUILD FAILED at line $LINENO" >&2' ERR

OUT="${1:-/tmp/FutureApp.app}"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/msoa-testapp.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT

MISSING_DIR="$WORK/missing"
mkdir -p "$MISSING_DIR"

cat > "$WORK/missing.c" <<'SRC'
#include <stdio.h>
void msoa_missing_probe(void) { (void)0; }
SRC
echo "building dylib..."
clang -dynamiclib -mmacosx-version-min=26.0 \
  "$WORK/missing.c" -o "$MISSING_DIR/libmissing.dylib"
echo "dylib built OK"

rm -rf "$OUT"
mkdir -p "$OUT/Contents/MacOS"

cat > "$WORK/main.c" <<'SRC'
#include <stdio.h>
extern void msoa_missing_probe(void);
int main(void) {
    printf("MSoA test app: hello from a macOS 26-gated binary\n");
    msoa_missing_probe();
    printf("MSoA test app: completed (missing-lib stub returned)\n");
    return 0;
}
SRC
echo "building app..."
clang -mmacosx-version-min=26.0 \
  "$WORK/main.c" -L"$MISSING_DIR" -lmissing \
  -o "$OUT/Contents/MacOS/FutureApp"
echo "app built OK"

cat > "$OUT/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleExecutable</key><string>FutureApp</string>
  <key>CFBundleIdentifier</key><string>com.test.futureapp</string>
  <key>CFBundleName</key><string>FutureApp</string>
  <key>CFBundleVersion</key><string>1.0</string>
  <key>LSMinimumSystemVersion</key><string>26.0</string>
</dict>
</plist>
PLIST

echo "BUILT: $OUT"
