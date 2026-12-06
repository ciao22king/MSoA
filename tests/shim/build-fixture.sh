#!/bin/bash
# Build the compat-layer fixture: an app that links two system frameworks this
# Mac does not have, and uses the UTType API from one of them.
#
#   tests/shim/build-fixture.sh <out.app>
#
# The two libraries are real dylibs at build time, with install names under
# /System/Library/PrivateFrameworks and /System/Library/Frameworks pointing at
# paths that exist on no macOS. That is what a gated app looks like to dyld: the
# link succeeds, the launch does not.
#
# Charts is there to exercise the other half of the story — a framework MSoA has
# no implementation for, which stays a NULL stub and must be reported as such.
set -euo pipefail

out="${1:?usage: build-fixture.sh <out.app>}"
work=$(mktemp -d "${TMPDIR:-/tmp}/msoa-fixture.XXXXXX") || exit 1
trap 'rm -rf "$work"' EXIT

uti_install=/System/Library/PrivateFrameworks/UniformTypeIdentifiers.framework/Versions/A/UniformTypeIdentifiers
charts_install=/System/Library/Frameworks/Charts.framework/Versions/A/Charts

# The stand-ins only have to satisfy the linker; the shim replaces them.
cat >"$work/uti.c" <<'SRC'
typedef const void *CFStringRef;
typedef const void *CFDictionaryRef;
typedef signed char Boolean;
const CFStringRef UTTypePNG = 0;
const CFStringRef UTTypeImage = 0;
Boolean UTTypeConformsTo(CFStringRef a, CFStringRef b) { (void)a; (void)b; return 0; }
Boolean UTTypeIsDeclared(CFStringRef a) { (void)a; return 0; }
Boolean UTTypeIsDynamic(CFStringRef a) { (void)a; return 0; }
CFStringRef UTTypeCreatePreferredIdentifierForTag(CFStringRef c, CFStringRef t, CFStringRef f) {
  (void)c; (void)t; (void)f; return 0;
}
CFStringRef UTTypeCopyPreferredTagWithClass(CFStringRef u, CFStringRef c) {
  (void)u; (void)c; return 0;
}
CFDictionaryRef UTTypeCopyDeclaration(CFStringRef u) { (void)u; return 0; }
void msoa_fixture_uti(void) {}
SRC
clang -dynamiclib -install_name "$uti_install" "$work/uti.c" -o "$work/libUTI.dylib"

cat >"$work/charts.c" <<'SRC'
void msoa_fixture_charts(void) {}
SRC
clang -dynamiclib -install_name "$charts_install" "$work/charts.c" -o "$work/libCharts.dylib"

cat >"$work/main.c" <<'SRC'
#include <CoreFoundation/CoreFoundation.h>
#include <stdio.h>
#include <string.h>

extern const CFStringRef UTTypePNG;
extern const CFStringRef UTTypeImage;
extern Boolean UTTypeConformsTo(CFStringRef, CFStringRef);
extern Boolean UTTypeIsDeclared(CFStringRef);
extern Boolean UTTypeIsDynamic(CFStringRef);
extern CFStringRef UTTypeCreatePreferredIdentifierForTag(CFStringRef, CFStringRef, CFStringRef);
extern CFStringRef UTTypeCopyPreferredTagWithClass(CFStringRef, CFStringRef);
extern CFDictionaryRef UTTypeCopyDeclaration(CFStringRef);
extern void msoa_fixture_charts(void);

static void show(const char *label, CFStringRef value) {
  char buffer[256];
  if (value == NULL) {
    printf("%s=NULL\n", label);
    return;
  }
  if (!CFStringGetCString(value, buffer, sizeof buffer, kCFStringEncodingUTF8)) {
    printf("%s=?\n", label);
    return;
  }
  printf("%s=%s\n", label, buffer);
}

int main(void) {
  CFStringRef value;
  CFDictionaryRef declaration;

  printf("fixture: started\n");
  show("png", UTTypePNG);
  printf("conforms=%d\n", UTTypeConformsTo(UTTypePNG, UTTypeImage) ? 1 : 0);
  printf("declared=%d\n", UTTypeIsDeclared(UTTypePNG) ? 1 : 0);

  value = UTTypeCreatePreferredIdentifierForTag(CFSTR("public.filename-extension"),
                                                CFSTR("jpg"), NULL);
  show("preferred", value);
  if (value != NULL) {
    CFRelease(value);
  }

  value = UTTypeCopyPreferredTagWithClass(UTTypePNG, CFSTR("public.mime-type"));
  show("tag", value);
  if (value != NULL) {
    CFRelease(value);
  }

  value = UTTypeCreatePreferredIdentifierForTag(CFSTR("public.filename-extension"),
                                                CFSTR("msoa-no-such-extension"), NULL);
  printf("dynamic=%s\n", value != NULL && UTTypeIsDynamic(value) ? "yes" : "no");
  if (value != NULL) {
    CFRelease(value);
  }

  declaration = UTTypeCopyDeclaration(UTTypePNG);
  printf("declaration=%s\n", declaration != NULL ? "yes" : "no");
  if (declaration != NULL) {
    CFRelease(declaration);
  }

  msoa_fixture_charts();
  printf("fixture: finished\n");
  return 0;
}
SRC

rm -rf "$out"
mkdir -p "$out/Contents/MacOS"
clang -mmacosx-version-min=11.0 "$work/main.c" \
  -L"$work" -lUTI -lCharts \
  -o "$out/Contents/MacOS/UTTypeProbe"

cat >"$out/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleExecutable</key><string>UTTypeProbe</string>
  <key>CFBundleIdentifier</key><string>com.example.msoa-fixture</string>
  <key>CFBundleName</key><string>UTTypeProbe</string>
  <key>CFBundleVersion</key><string>1.0</string>
  <key>LSMinimumSystemVersion</key><string>11.0</string>
</dict>
</plist>
PLIST

printf 'BUILT: %s\n' "$out"
