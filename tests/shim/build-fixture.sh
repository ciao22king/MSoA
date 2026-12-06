#!/bin/bash
# Build the compat-layer fixture: an app that links three system frameworks this
# Mac does not have, and uses two APIs the compat layer rebuilds.
#
#   tests/shim/build-fixture.sh <out.app>
#
# The libraries are real dylibs at build time, with install names under
# /System/Library/PrivateFrameworks pointing at paths that exist on no macOS —
# including the ones that do ship Charts or ScreenCaptureKit in the dyld cache.
# That is what a gated app looks like to dyld: the link succeeds, the launch does
# not, and the shim has something to stand in for.
#
# Charts is there to exercise the other half of the story — a framework MSoA has
# no implementation for, which stays a NULL stub and must be reported as such.
#
# What the app prints is the contract:
#   png=public.png conforms=1 declared=1 preferred=public.jpeg tag=image/png
#   dynamic=yes declaration=yes        — the UTType C API, rebuilt
#   sysdecl=1 sysid=com.apple.icns     — a type only CoreTypes.bundle declares
#   sck: called=1 displays=0 windows=0 — the ScreenCaptureKit class, rebuilt
set -euo pipefail

out="${1:?usage: build-fixture.sh <out.app>}"
work=$(mktemp -d "${TMPDIR:-/tmp}/msoa-fixture.XXXXXX") || exit 1
trap 'rm -rf "$work"' EXIT

# Version Z: a path no macOS has, not even one that ships the framework in the
# dyld shared cache. The basename is what the shim and the registry look at.
uti_install=/System/Library/PrivateFrameworks/UniformTypeIdentifiers.framework/Versions/Z/UniformTypeIdentifiers
charts_install=/System/Library/PrivateFrameworks/Charts.framework/Versions/Z/Charts
sck_install=/System/Library/PrivateFrameworks/ScreenCaptureKit.framework/Versions/Z/ScreenCaptureKit
# Versions/Z for the same reason as the others: the fixture must look like an
# app built for a macOS that has the framework, and must stay missing on every
# runner, or the real framework answers and the shim is never exercised.
un_install=/System/Library/Frameworks/UserNotifications.framework/Versions/Z/UserNotifications

# The stand-ins only have to satisfy the linker; the shim replaces them.
cat >"$work/uti.c" <<'SRC'
typedef const void *CFStringRef;
typedef const void *CFDictionaryRef;
typedef const void *CFURLRef;
typedef signed char Boolean;
const CFStringRef UTTypePNG = 0;
const CFStringRef UTTypeImage = 0;
Boolean UTTypeConformsTo(CFStringRef a, CFStringRef b) { (void)a; (void)b; return 0; }
Boolean UTTypeIsDeclared(CFStringRef a) { (void)a; return 0; }
Boolean UTTypeIsDynamic(CFStringRef a) { (void)a; return 0; }
CFStringRef UTTypeCreatePreferredIdentifierForTag(CFStringRef c, CFStringRef t, CFStringRef f) {
  (void)c; (void)t; (void)f; return 0;
}
CFURLRef UTTypeCopyDeclaringBundleURL(CFStringRef u) { (void)u; return 0; }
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

cat >"$work/sck.m" <<'SRC'
#import <Foundation/Foundation.h>
@interface SCShareableContent : NSObject
@end
@implementation SCShareableContent
@end
SRC
clang -dynamiclib -install_name "$sck_install" -framework Foundation \
  "$work/sck.m" -o "$work/libSCK.dylib"

cat >"$work/un.m" <<'SRC'
#import <Foundation/Foundation.h>

@interface UNUserNotificationCenter : NSObject
@end
@implementation UNUserNotificationCenter
@end
@interface UNMutableNotificationContent : NSObject
@end
@implementation UNMutableNotificationContent
@end
@interface UNNotificationRequest : NSObject
@end
@implementation UNNotificationRequest
@end
NSString *const UNNotificationDefaultActionIdentifier = @"stand-in";
SRC
clang -dynamiclib -install_name "$un_install" -framework Foundation \
  "$work/un.m" -o "$work/libUNStub.dylib"

cat >"$work/main.m" <<'SRC'
#import <Foundation/Foundation.h>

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
extern CFURLRef UTTypeCopyDeclaringBundleURL(CFStringRef);
extern void msoa_fixture_charts(void);

/* UserNotifications, macOS 10.14: linked, so on 10.13 the app does not launch
 * until the shim stands in. The calls below are the documented ones. */
@interface UNNotificationSettings : NSObject
- (NSInteger)authorizationStatus;
@end

@interface UNUserNotificationCenter : NSObject
+ (instancetype)currentNotificationCenter;
- (void)requestAuthorizationWithOptions:(NSUInteger)options
                      completionHandler:(void (^)(BOOL granted, NSError *error))handler;
- (void)getNotificationSettingsWithCompletionHandler:
    (void (^)(UNNotificationSettings *settings))handler;
- (void)addNotificationRequest:(id)request withCompletionHandler:(void (^)(NSError *error))handler;
@end

@interface UNMutableNotificationContent : NSObject
@property (nonatomic, copy) NSString *title;
@property (nonatomic, copy) NSString *body;
@end

@interface UNNotificationRequest : NSObject
+ (instancetype)requestWithIdentifier:(NSString *)identifier
                              content:(id)content
                              trigger:(id)trigger;
@end

extern NSString *const UNNotificationDefaultActionIdentifier;

@interface SCShareableContent : NSObject
@property (nonatomic, readonly) NSArray *displays;
@property (nonatomic, readonly) NSArray *windows;
+ (void)getShareableContentWithCompletionHandler:
    (void (^)(SCShareableContent *content, NSError *error))handler;
@end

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
  __block int called = 0;
  __block NSUInteger displays = 99;
  __block NSUInteger windows = 99;
  __block int error_set = 0;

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

  /* A type that is not in MSoA's table but that macOS itself declares: the
   * answer has to come from the system's own declarations, read at run time.
   * com.apple.icns has been declared in CoreTypes.bundle for years. */
  printf("sysdecl=%d\n", UTTypeIsDeclared(CFSTR("com.apple.icns")) ? 1 : 0);
  value = UTTypeCreatePreferredIdentifierForTag(CFSTR("public.filename-extension"),
                                                CFSTR("icns"), NULL);
  show("sysid", value);
  if (value != NULL) {
    CFRelease(value);
  }
  {
    CFURLRef declaring = UTTypeCopyDeclaringBundleURL(CFSTR("com.apple.icns"));
    printf("sysurl=%d\n", declaring != NULL ? 1 : 0);
    if (declaring != NULL) {
      CFStringRef url_path = CFURLCopyFileSystemPath(declaring, kCFURLPOSIXPathStyle);
      printf("sysurlbundle=%d\n",
             url_path != NULL &&
                     CFStringHasSuffix(url_path, CFSTR("CoreTypes.bundle"))
                 ? 1
                 : 0);
      if (url_path != NULL) {
        CFRelease(url_path);
      }
      CFRelease(declaring);
    }
  }
  declaration = UTTypeCopyDeclaration(CFSTR("com.apple.icns"));
  printf("sysdict=%d\n", declaration != NULL ? 1 : 0);
  if (declaration != NULL) {
    CFRelease(declaration);
  }

  /* The documented query must call back, synchronously, with content whose
   * lists are empty — anything else here used to be a crash. */
  [SCShareableContent getShareableContentWithCompletionHandler:
      ^(SCShareableContent *content, NSError *error) {
        called = 1;
        error_set = error != nil;
        if (content != nil) {
          displays = [[content displays] count];
          windows = [[content windows] count];
        }
      }];
  printf("sck: called=%d displays=%lu windows=%lu error=%d\n", called,
         (unsigned long)displays, (unsigned long)windows, error_set);

  /* UserNotifications: the app asks, and is told no. A refusal that calls back
   * is a state every app draws; an unrecognized selector is not. */
  {
    __block int granted = -1;
    __block int un_error = 0;
    __block int add_called = 0;
    __block int add_error = 0;
    __block NSInteger status = -1;
    UNUserNotificationCenter *center = [UNUserNotificationCenter currentNotificationCenter];
    [center requestAuthorizationWithOptions:(1 << 2)
        completionHandler:^(BOOL ok, NSError *error) {
          granted = ok ? 1 : 0;
          un_error = error != nil;
        }];
    [center getNotificationSettingsWithCompletionHandler:^(UNNotificationSettings *settings) {
      status = [settings authorizationStatus];
    }];
    UNMutableNotificationContent *content = [[[UNMutableNotificationContent alloc] init] autorelease];
    content.title = @"MSoA";
    content.body = @"fixture";
    UNNotificationRequest *note = [UNNotificationRequest requestWithIdentifier:@"msoa-fixture"
                                                                      content:content
                                                                      trigger:nil];
    [center addNotificationRequest:note
             withCompletionHandler:^(NSError *error) {
               add_called = 1;
               add_error = error != nil;
             }];
    printf("un: granted=%d error=%d status=%ld add=%d add_error=%d id=%s\n", granted, un_error,
           (long)status, add_called, add_error,
           [UNNotificationDefaultActionIdentifier UTF8String]);
  }

  msoa_fixture_charts();
  printf("fixture: finished\n");
  return 0;
}
SRC

rm -rf "$out"
# A real bundle always has a Resources directory, and codesign seals one: a
# bundle without it verifies as "code has no resources but signature indicates
# they must be present".
mkdir -p "$out/Contents/MacOS" "$out/Contents/Resources"
# UTTypeCopyDeclaringBundleURL is deprecated since 11.0 and this fixture calls it
# on purpose: deprecated is not unavailable, and the shim has to answer it.
clang -mmacosx-version-min=11.0 -fblocks -Wno-deprecated-declarations \
  "$work/main.m" \
  -L"$work" -lUTI -lCharts -lSCK -lUNStub -framework Foundation -framework CoreFoundation \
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
