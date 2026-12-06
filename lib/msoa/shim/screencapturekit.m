/*
 * MSoA compat layer — ScreenCaptureKit, the shareable-content query.
 *
 * The framework shipped in macOS 12.3, so on anything older the app that links
 * it does not launch at all. Once the shim stands in for the library, the empty
 * class the generator emits answers the *symbol* — and then dies on the first
 * message, because an empty root class has no methods: "-[SCShareableContent
 * getShareableContentWithCompletionHandler:]: unrecognized selector sent to
 * class". A crash on a documented call is exactly what this layer exists to
 * avoid.
 *
 * So this file gives the class its documented shape: the three content queries
 * call their completion handler, synchronously, with a content object whose
 * displays, windows and applications are empty, and no error. "There is nothing
 * to share" is a state every screen-sharing picker already has to draw; the app
 * shows an empty list instead of dying on the first message.
 *
 * What it deliberately does not do: capture. There is no display, no stream, no
 * frame, and SCStream is left to the generic stub. Implemented from the public
 * ScreenCaptureKit reference; no Apple code, no Apple headers.
 */
#import <Foundation/Foundation.h>
#import <stdint.h>

@interface SCShareableContent : NSObject
@property (nonatomic, readonly) NSArray *displays;
@property (nonatomic, readonly) NSArray *windows;
@property (nonatomic, readonly) NSArray *applications;

+ (void)getShareableContentWithCompletionHandler:
    (void (^)(SCShareableContent *content, NSError *error))handler;

+ (void)getShareableContentExcludingDesktopWindows:(BOOL)excludeDesktopWindows
                               onScreenWindowsOnly:(BOOL)onScreenWindowsOnly
                                 completionHandler:
                                     (void (^)(SCShareableContent *content,
                                              NSError *error))handler;

+ (void)getShareableContentExcludingDesktopWindows:(BOOL)excludeDesktopWindows
                               onScreenWindowsOnly:(BOOL)onScreenWindowsOnly
                        belowWindowWithWindowID:(uint32_t)windowID
                                 completionHandler:
                                     (void (^)(SCShareableContent *content,
                                              NSError *error))handler;
@end

/* The empty answer every query returns. A fresh object each time, autoreleased,
 * because that is what the real API hands to the handler. */
static SCShareableContent *MSoAEmptyContent(void) {
  return [[[SCShareableContent alloc] init] autorelease];
}

@implementation SCShareableContent

- (NSArray *)displays {
  return [NSArray array];
}

- (NSArray *)windows {
  return [NSArray array];
}

- (NSArray *)applications {
  return [NSArray array];
}

+ (void)getShareableContentWithCompletionHandler:
    (void (^)(SCShareableContent *content, NSError *error))handler {
  if (handler == nil) {
    return;
  }
  handler(MSoAEmptyContent(), nil);
}

+ (void)getShareableContentExcludingDesktopWindows:(BOOL)excludeDesktopWindows
                               onScreenWindowsOnly:(BOOL)onScreenWindowsOnly
                                 completionHandler:
                                     (void (^)(SCShareableContent *content,
                                              NSError *error))handler {
  (void)excludeDesktopWindows;
  (void)onScreenWindowsOnly;
  if (handler == nil) {
    return;
  }
  handler(MSoAEmptyContent(), nil);
}

+ (void)getShareableContentExcludingDesktopWindows:(BOOL)excludeDesktopWindows
                               onScreenWindowsOnly:(BOOL)onScreenWindowsOnly
                        belowWindowWithWindowID:(uint32_t)windowID
                                 completionHandler:
                                     (void (^)(SCShareableContent *content,
                                              NSError *error))handler {
  (void)excludeDesktopWindows;
  (void)onScreenWindowsOnly;
  (void)windowID;
  if (handler == nil) {
    return;
  }
  handler(MSoAEmptyContent(), nil);
}

@end
