#!/usr/bin/env bash
#
# Build the MSoA end-to-end test app.
#
# Produces a universal (arm64 + x86_64) .app gated at macOS 26.0 that links a
# library which is then deleted, so MSoA sees it as a missing system library
# and can exercise the shim on a real Mac. Prints the app path on stdout.
#
# Usage:  build.sh [output.app]
set -euo pipefail
trap 'echo "::error file=tests/testapp/build.sh,line=$LINENO::Build failed at line $LINENO"; echo "BUILD FAILED at line $LINENO" >&2' ERR

OUT="${1:-/tmp/FutureApp.app}"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/msoa-testapp.XXXXXX")"
trap 'rm -rf "$WORK"' EXIT

MISSING_DIR="$WORK/missing"
mkdir -p "$MISSING_DIR"

# The library MSoA will have to stand in for. It is deleted before the app is
# handed to MSoA, so its load command dangles on purpose.
cat > "$WORK/missing.c" <<'EOF'
#include <stdio.h>
void msoa_missing_probe(void) { (void)0; }
EOF
clang -dynamiclib -mmacosx-version-min=26.0 \
  "$WORK/missing.c" -o "$MISSING_DIR/libmissing.dylib"

cat > "$WORK/main.c" <<'EOF'
#include <stdio.h>
extern void msoa_missing_probe(void);
int main(void) {
    printf("MSoA test app: hello from a macOS 26-gated binary\n");
    printf("pointer size: %zu bits\n", sizeof(void *) * 8);
    msoa_missing_probe();
    printf("MSoA test app: completed (missing-lib stub returned)\n");
    return 0;
}
EOF

rm -rf "$OUT"
mkdir -p "$OUT/Contents/MacOS"
clang -mmacosx-version-min=26.0 \
  "$WORK/main.c" -L"$MISSING_DIR" -lmissing \
  -o "$OUT/Contents/MacOS/FutureApp"

cat > "$OUT/Contents/Info.plist" <<'EOF'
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
EOF
codesign --force --deep --sign - "$OUT" || echo "codesign warning (non-fatal)"

# Remove the library so MSoA observes a dangling, absent dependency.
rm -rf "$MISSING_DIR"

echo "BUILT: $OUT"
EOF