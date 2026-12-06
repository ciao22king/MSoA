/*
 * MSoA compat layer — UserNotifications, the request and delivery surface.
 *
 * UserNotifications shipped in macOS 10.14, so on 10.13 an app that links it
 * does not launch: dyld stops on the missing library. Once the shim stands in
 * for it, the generator's empty class answers the *symbol*, and the first
 * message — `+[UNUserNotificationCenter currentNotificationCenter]` — is an
 * unrecognized selector, which is a crash on a documented call.
 *
 * So this file gives the classes their documented shape. Nothing is delivered,
 * because nothing can be: there is no notification daemon behind this dylib.
 * What matters is that every call the app makes comes back the way the API says
 * a refusal comes back —
 *
 *   requestAuthorization  handler(NO, UNErrorDomain/NotificationsNotAllowed)
 *   add                   handler(UNErrorDomain/NotificationsNotAllowed)
 *   getNotificationSettings  authorizationStatus = denied, everything off
 *   delivered / pending   empty arrays
 *   remove, setCategories nothing to remove, nothing to keep
 *
 * An app written against the documented API already draws all of these: it asks
 * for permission, is told no, and shows its "notifications are off" state. It
 * does not have to know that the reason is a missing framework.
 *
 * Implemented from the public UserNotifications reference. No Apple code, no
 * Apple headers: only the documented class, method and constant names, which is
 * also how the app spells them.
 */
#import <Foundation/Foundation.h>
#include "compat.h"

#define MSOAG_UN_LIBRARY "UserNotifications"

/* UNErrorDomain, and the code the API uses when it will not show anything. */
static NSString *const MSoAUNErrorDomain = @"UNErrorDomain";
static const NSInteger MSoAUNErrorNotificationsNotAllowed = 1;

static NSError *MSoARefusal(NSString *reason) {
  NSDictionary *info = [NSDictionary dictionaryWithObject:reason
                                                   forKey:NSLocalizedDescriptionKey];
  return [NSError errorWithDomain:MSoAUNErrorDomain
                             code:MSoAUNErrorNotificationsNotAllowed
                         userInfo:info];
}

/* ---- the values the API documents ---------------------------------------- */

NSString *const UNNotificationDefaultActionIdentifier =
    @"com.apple.UNNotificationDefaultActionIdentifier";
NSString *const UNNotificationDismissActionIdentifier =
    @"com.apple.UNNotificationDismissActionIdentifier";

/* ---- content ------------------------------------------------------------- */

@interface UNNotificationContent : NSObject <NSCopying, NSMutableCopying>
@property (nonatomic, copy) NSString *title;
@property (nonatomic, copy) NSString *subtitle;
@property (nonatomic, copy) NSString *body;
@property (nonatomic, copy) NSString *categoryIdentifier;
@property (nonatomic, copy) NSString *threadIdentifier;
@property (nonatomic, copy) NSString *summaryArgument;
@property (nonatomic, assign) NSUInteger summaryArgumentCount;
@property (nonatomic, copy) NSString *launchImageName;
@property (nonatomic, strong) id sound;
@property (nonatomic, strong) NSNumber *badge;
@property (nonatomic, copy) NSDictionary *userInfo;
@property (nonatomic, copy) NSArray *attachments;
- (id)copyWithZone:(NSZone *)zone;
- (id)mutableCopyWithZone:(NSZone *)zone;
@end

@interface UNMutableNotificationContent : UNNotificationContent
@end

@implementation UNNotificationContent
@synthesize title = _title, subtitle = _subtitle, body = _body;
@synthesize categoryIdentifier = _categoryIdentifier, threadIdentifier = _threadIdentifier;
@synthesize summaryArgument = _summaryArgument, summaryArgumentCount = _summaryArgumentCount;
@synthesize launchImageName = _launchImageName, sound = _sound, badge = _badge;
@synthesize userInfo = _userInfo, attachments = _attachments;

- (id)copyWithZone:(NSZone *)zone {
  UNNotificationContent *copy = [[UNNotificationContent allocWithZone:zone] init];
  copy.title = self.title;
  copy.subtitle = self.subtitle;
  copy.body = self.body;
  copy.categoryIdentifier = self.categoryIdentifier;
  copy.threadIdentifier = self.threadIdentifier;
  copy.summaryArgument = self.summaryArgument;
  copy.summaryArgumentCount = self.summaryArgumentCount;
  copy.launchImageName = self.launchImageName;
  copy.sound = self.sound;
  copy.badge = self.badge;
  copy.userInfo = self.userInfo;
  copy.attachments = self.attachments;
  return copy;
}

- (id)mutableCopyWithZone:(NSZone *)zone {
  UNMutableNotificationContent *copy = [[UNMutableNotificationContent allocWithZone:zone] init];
  copy.title = self.title;
  copy.subtitle = self.subtitle;
  copy.body = self.body;
  copy.categoryIdentifier = self.categoryIdentifier;
  copy.threadIdentifier = self.threadIdentifier;
  copy.summaryArgument = self.summaryArgument;
  copy.summaryArgumentCount = self.summaryArgumentCount;
  copy.launchImageName = self.launchImageName;
  copy.sound = self.sound;
  copy.badge = self.badge;
  copy.userInfo = self.userInfo;
  copy.attachments = self.attachments;
  return copy;
}
@end

@implementation UNMutableNotificationContent
@end

/* ---- sound --------------------------------------------------------------- */

@interface UNNotificationSound : NSObject <NSCopying>
+ (instancetype)defaultSound;
+ (instancetype)soundNamed:(NSString *)name;
+ (instancetype)criticalSoundNamed:(NSString *)name;
+ (instancetype)criticalSoundNamed:(NSString *)name withAudioVolume:(float)volume;
@end

@implementation UNNotificationSound
+ (instancetype)defaultSound {
  return [[[self alloc] init] autorelease];
}

+ (instancetype)soundNamed:(NSString *)name {
  (void)name;
  return [[[self alloc] init] autorelease];
}

+ (instancetype)criticalSoundNamed:(NSString *)name {
  (void)name;
  return [[[self alloc] init] autorelease];
}

+ (instancetype)criticalSoundNamed:(NSString *)name withAudioVolume:(float)volume {
  (void)name;
  (void)volume;
  return [[[self alloc] init] autorelease];
}

- (id)copyWithZone:(NSZone *)zone {
  (void)zone;
  return [self retain];
}
@end

/* ---- actions and categories ---------------------------------------------- */

@interface UNNotificationAction : NSObject <NSCopying>
@property (nonatomic, copy) NSString *identifier;
@property (nonatomic, copy) NSString *title;
@property (nonatomic, assign) NSUInteger options;
+ (instancetype)actionWithIdentifier:(NSString *)identifier
                               title:(NSString *)title
                             options:(NSUInteger)options;
@end

@implementation UNNotificationAction
@synthesize identifier = _identifier, title = _title, options = _options;

+ (instancetype)actionWithIdentifier:(NSString *)identifier
                               title:(NSString *)title
                             options:(NSUInteger)options {
  UNNotificationAction *action = [[[self alloc] init] autorelease];
  action.identifier = identifier;
  action.title = title;
  action.options = options;
  return action;
}

- (id)copyWithZone:(NSZone *)zone {
  UNNotificationAction *copy = [[UNNotificationAction allocWithZone:zone] init];
  copy.identifier = self.identifier;
  copy.title = self.title;
  copy.options = self.options;
  return copy;
}
@end

@interface UNNotificationCategory : NSObject <NSCopying>
@property (nonatomic, copy) NSString *identifier;
@property (nonatomic, copy) NSArray *actions;
@property (nonatomic, copy) NSArray *intentIdentifiers;
@property (nonatomic, assign) NSUInteger options;
@property (nonatomic, copy) NSString *hiddenPreviewsBodyPlaceholder;
@property (nonatomic, copy) NSString *categorySummaryFormat;
+ (instancetype)categoryWithIdentifier:(NSString *)identifier
                               actions:(NSArray *)actions
                       intentIdentifiers:(NSArray *)intentIdentifiers
                               options:(NSUInteger)options;
+ (instancetype)categoryWithIdentifier:(NSString *)identifier
                               actions:(NSArray *)actions
                       intentIdentifiers:(NSArray *)intentIdentifiers
             hiddenPreviewsBodyPlaceholder:(NSString *)placeholder
                               options:(NSUInteger)options;
@end

@implementation UNNotificationCategory
@synthesize identifier = _identifier, actions = _actions, intentIdentifiers = _intentIdentifiers;
@synthesize options = _options, hiddenPreviewsBodyPlaceholder = _hiddenPreviewsBodyPlaceholder;
@synthesize categorySummaryFormat = _categorySummaryFormat;

+ (instancetype)categoryWithIdentifier:(NSString *)identifier
                               actions:(NSArray *)actions
                       intentIdentifiers:(NSArray *)intentIdentifiers
                               options:(NSUInteger)options {
  UNNotificationCategory *category = [[[self alloc] init] autorelease];
  category.identifier = identifier;
  category.actions = actions;
  category.intentIdentifiers = intentIdentifiers;
  category.options = options;
  return category;
}

+ (instancetype)categoryWithIdentifier:(NSString *)identifier
                               actions:(NSArray *)actions
                       intentIdentifiers:(NSArray *)intentIdentifiers
             hiddenPreviewsBodyPlaceholder:(NSString *)placeholder
                               options:(NSUInteger)options {
  UNNotificationCategory *category = [self categoryWithIdentifier:identifier
                                                          actions:actions
                                                  intentIdentifiers:intentIdentifiers
                                                          options:options];
  category.hiddenPreviewsBodyPlaceholder = placeholder;
  return category;
}

- (id)copyWithZone:(NSZone *)zone {
  UNNotificationCategory *copy = [[UNNotificationCategory allocWithZone:zone] init];
  copy.identifier = self.identifier;
  copy.actions = self.actions;
  copy.intentIdentifiers = self.intentIdentifiers;
  copy.options = self.options;
  copy.hiddenPreviewsBodyPlaceholder = self.hiddenPreviewsBodyPlaceholder;
  copy.categorySummaryFormat = self.categorySummaryFormat;
  return copy;
}
@end

/* ---- the request --------------------------------------------------------- */

@interface UNNotificationRequest : NSObject <NSCopying>
@property (nonatomic, copy) NSString *identifier;
@property (nonatomic, copy) UNNotificationContent *content;
@property (nonatomic, strong) id trigger;
+ (instancetype)requestWithIdentifier:(NSString *)identifier
                              content:(UNNotificationContent *)content
                              trigger:(id)trigger;
@end

@implementation UNNotificationRequest
@synthesize identifier = _identifier, content = _content, trigger = _trigger;

+ (instancetype)requestWithIdentifier:(NSString *)identifier
                              content:(UNNotificationContent *)content
                              trigger:(id)trigger {
  UNNotificationRequest *request = [[[self alloc] init] autorelease];
  request.identifier = identifier;
  request.content = content;
  request.trigger = trigger;
  return request;
}

- (id)copyWithZone:(NSZone *)zone {
  UNNotificationRequest *copy = [[UNNotificationRequest allocWithZone:zone] init];
  copy.identifier = self.identifier;
  copy.content = self.content;
  copy.trigger = self.trigger;
  return copy;
}
@end

/* ---- settings ------------------------------------------------------------ */

/* UNAuthorizationStatus: 0 not determined, 1 denied, 2 authorized,
 * 3 provisional, 4 ephemeral. UNNotificationSetting: 0 not supported,
 * 1 disabled, 2 enabled. UNAlertStyle: 0 none, 1 banner, 2 alert. */
@interface UNNotificationSettings : NSObject
@property (nonatomic, assign) NSInteger authorizationStatus;
@property (nonatomic, assign) NSInteger soundSetting;
@property (nonatomic, assign) NSInteger alertSetting;
@property (nonatomic, assign) NSInteger notificationCenterSetting;
@property (nonatomic, assign) NSInteger lockScreenSetting;
@property (nonatomic, assign) NSInteger badgeSetting;
@property (nonatomic, assign) NSInteger announcementSetting;
@property (nonatomic, assign) NSInteger alertStyle;
@property (nonatomic, assign) NSInteger showPreviewsSetting;
@property (nonatomic, assign) NSInteger criticalAlertSetting;
@property (nonatomic, assign) BOOL providesAppNotificationSettings;
@property (nonatomic, assign) NSInteger scheduledDeliverySetting;
@property (nonatomic, assign) NSInteger timeSensitiveSetting;
@end

@implementation UNNotificationSettings
@synthesize authorizationStatus = _authorizationStatus, soundSetting = _soundSetting;
@synthesize alertSetting = _alertSetting, notificationCenterSetting = _notificationCenterSetting;
@synthesize lockScreenSetting = _lockScreenSetting, badgeSetting = _badgeSetting;
@synthesize announcementSetting = _announcementSetting, alertStyle = _alertStyle;
@synthesize showPreviewsSetting = _showPreviewsSetting;
@synthesize criticalAlertSetting = _criticalAlertSetting;
@synthesize providesAppNotificationSettings = _providesAppNotificationSettings;
@synthesize scheduledDeliverySetting = _scheduledDeliverySetting;
@synthesize timeSensitiveSetting = _timeSensitiveSetting;
@end

/* ---- the center ---------------------------------------------------------- */

@interface UNUserNotificationCenter : NSObject
@property (nonatomic, assign) id delegate;
+ (instancetype)currentNotificationCenter;
- (void)requestAuthorizationWithOptions:(NSUInteger)options
                      completionHandler:(void (^)(BOOL granted, NSError *error))handler;
- (void)getNotificationSettingsWithCompletionHandler:
    (void (^)(UNNotificationSettings *settings))handler;
- (void)addNotificationRequest:(UNNotificationRequest *)request
         withCompletionHandler:(void (^)(NSError *error))handler;
- (void)getPendingNotificationRequestsWithCompletionHandler:
    (void (^)(NSArray *requests))handler;
- (void)getDeliveredNotificationsWithCompletionHandler:
    (void (^)(NSArray *notifications))handler;
- (void)removePendingNotificationRequestsWithIdentifiers:(NSArray *)identifiers;
- (void)removeAllPendingNotificationRequests;
- (void)removeDeliveredNotificationsWithIdentifiers:(NSArray *)identifiers;
- (void)removeAllDeliveredNotifications;
- (void)setNotificationCategories:(NSSet *)categories;
- (void)getNotificationCategoriesWithCompletionHandler:
    (void (^)(NSSet *categories))handler;
@end

@implementation UNUserNotificationCenter

@synthesize delegate = _delegate;

+ (instancetype)currentNotificationCenter {
  static UNUserNotificationCenter *center = nil;
  if (center == nil) {
    center = [[UNUserNotificationCenter alloc] init];
  }
  return center;
}

- (void)requestAuthorizationWithOptions:(NSUInteger)options
                      completionHandler:(void (^)(BOOL granted, NSError *error))handler {
  (void)options;
  MSOAG_TRACE(MSOAG_UN_LIBRARY, "requestAuthorizationWithOptions");
  if (handler == nil) {
    return;
  }
  /* The documented refusal: not granted, with a reason the app can show. */
  handler(NO, MSoARefusal(@"Notifications cannot be delivered on this macOS version."));
}

- (void)getNotificationSettingsWithCompletionHandler:
    (void (^)(UNNotificationSettings *settings))handler {
  MSOAG_TRACE(MSOAG_UN_LIBRARY, "getNotificationSettings");
  if (handler == nil) {
    return;
  }
  UNNotificationSettings *settings = [[[UNNotificationSettings alloc] init] autorelease];
  /* Denied, not "not determined": asking again will not change the answer. */
  settings.authorizationStatus = 1;
  handler(settings);
}

- (void)addNotificationRequest:(UNNotificationRequest *)request
         withCompletionHandler:(void (^)(NSError *error))handler {
  (void)request;
  MSOAG_TRACE(MSOAG_UN_LIBRARY, "addNotificationRequest");
  if (handler == nil) {
    return;
  }
  handler(MSoARefusal(@"Notifications cannot be delivered on this macOS version."));
}

- (void)getPendingNotificationRequestsWithCompletionHandler:
    (void (^)(NSArray *requests))handler {
  MSOAG_TRACE(MSOAG_UN_LIBRARY, "getPendingNotificationRequests");
  if (handler != nil) {
    handler([NSArray array]);
  }
}

- (void)getDeliveredNotificationsWithCompletionHandler:
    (void (^)(NSArray *notifications))handler {
  MSOAG_TRACE(MSOAG_UN_LIBRARY, "getDeliveredNotifications");
  if (handler != nil) {
    handler([NSArray array]);
  }
}

- (void)removePendingNotificationRequestsWithIdentifiers:(NSArray *)identifiers {
  (void)identifiers;
  MSOAG_TRACE(MSOAG_UN_LIBRARY, "removePendingNotificationRequests");
}

- (void)removeAllPendingNotificationRequests {
  MSOAG_TRACE(MSOAG_UN_LIBRARY, "removeAllPendingNotificationRequests");
}

- (void)removeDeliveredNotificationsWithIdentifiers:(NSArray *)identifiers {
  (void)identifiers;
  MSOAG_TRACE(MSOAG_UN_LIBRARY, "removeDeliveredNotifications");
}

- (void)removeAllDeliveredNotifications {
  MSOAG_TRACE(MSOAG_UN_LIBRARY, "removeAllDeliveredNotifications");
}

- (void)setNotificationCategories:(NSSet *)categories {
  (void)categories;
  MSOAG_TRACE(MSOAG_UN_LIBRARY, "setNotificationCategories");
}

- (void)getNotificationCategoriesWithCompletionHandler:(void (^)(NSSet *categories))handler {
  MSOAG_TRACE(MSOAG_UN_LIBRARY, "getNotificationCategories");
  if (handler != nil) {
    handler([NSSet set]);
  }
}

@end
