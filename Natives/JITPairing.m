#import <BackgroundTasks/BackgroundTasks.h>
#import <UIKit/UIKit.h>
#import <UserNotifications/UserNotifications.h>
#import <arpa/inet.h>
#import <dns_sd.h>
#import "JITBuiltIn.h"
#import "JITPairing.h"

#if __has_include("HuskRPPairing.h") && defined(AME_BUILTIN_JIT)
#import "HuskRPPairing.h"
#define HAVE_RPPAIRING 1
#endif

NSNotificationName const JITPairingDidChangeNotification = @"JITPairingDidChange";

@interface JITPairing ()
@property(readwrite) JITPairingPhase phase;
@property(readwrite, nullable) NSString *pin, *message;
@end

#ifdef HAVE_RPPAIRING
static void pinCallback(const char *pin, void *context);
static void registerCallback(DNSServiceRef sd, DNSServiceFlags flags, DNSServiceErrorType error,
                             const char *name, const char *regtype, const char *domain, void *ctx);
#endif

@implementation JITPairing {
#ifdef HAVE_RPPAIRING
    HuskRPPairing *_session;
#endif
    DNSServiceRef _registration;
    UIBackgroundTaskIdentifier _grace;
    NSTimer *_deadline;
    id _continued;               // BGContinuedProcessingTask (iOS 26+)
    NSString *_registeredIdentifier;
}

+ (JITPairing *)shared {
    static JITPairing *s; static dispatch_once_t once;
    dispatch_once(&once, ^{ s = [JITPairing new]; s->_grace = UIBackgroundTaskInvalid; });
    return s;
}

+ (BOOL)isSupported {
#ifdef HAVE_RPPAIRING
    return [NSProcessInfo.processInfo isOperatingSystemAtLeastVersion:(NSOperatingSystemVersion){27, 0, 0}];
#else
    return NO;
#endif
}

- (BOOL)active {
    return self.phase == JITPairingPhaseWaiting || self.phase == JITPairingPhasePIN;
}

- (void)setPhase:(JITPairingPhase)phase pin:(NSString *)pin message:(NSString *)message {
    dispatch_async(dispatch_get_main_queue(), ^{
        self.phase = phase; self.pin = pin; self.message = message;
        [NSNotificationCenter.defaultCenter postNotificationName:JITPairingDidChangeNotification object:self];
    });
}

#ifndef HAVE_RPPAIRING
- (void)start { [self setPhase:JITPairingPhaseFailed pin:nil message:@"This build does not include on-device pairing."]; }
- (void)cancel {}
#else

- (void)start {
    if (!JITPairing.isSupported || self.active || _session) return;
    char *error = NULL;
    HuskRPPairing *session = husk_rppairing_new("Amethyst", &error);
    if (!session) {
        NSString *m = error ? @(error) : @"The app could not open its pairing port.";
        if (error) husk_rppairing_string_free(error);
        [self setPhase:JITPairingPhaseFailed pin:nil message:m];
        return;
    }
    _session = session;
    [self setPhase:JITPairingPhaseWaiting pin:nil message:nil];
    [UNUserNotificationCenter.currentNotificationCenter requestAuthorizationWithOptions:UNAuthorizationOptionAlert | UNAuthorizationOptionSound completionHandler:^(BOOL g, NSError *e) {}];
    if (![self publish]) {
        husk_rppairing_free(session);
        _session = NULL;
        return;
    }
    [self beginBackground];
    _deadline = [NSTimer scheduledTimerWithTimeInterval:300 repeats:NO block:^(NSTimer *t) {
        [self cancelWithReason:@"Pairing timed out. Try again when you are ready to pair from Settings."];
    }];

    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        uint8_t *bytes = NULL; size_t length = 0; char *device = NULL; char *failure = NULL;
        int32_t status = husk_rppairing_accept(session, pinCallback, NULL, &bytes, &length, &device, &failure);
        NSData *data = bytes ? [NSData dataWithBytes:bytes length:length] : nil;
        if (bytes) husk_rppairing_bytes_free(bytes, length);
        NSString *name = device ? @(device) : nil;
        NSString *msg = failure ? @(failure) : nil;
        if (device) husk_rppairing_string_free(device);
        if (failure) husk_rppairing_string_free(failure);
        dispatch_async(dispatch_get_main_queue(), ^{
            [self finishedWithStatus:status data:data device:name message:msg];
        });
    });
}

static void pinCallback(const char *pin, void *context) {
    if (!pin) return;
    NSString *code = @(pin);
    dispatch_async(dispatch_get_main_queue(), ^{ [JITPairing.shared showPIN:code]; });
}

- (void)showPIN:(NSString *)pin {
    if (!self.active) return;
    [self setPhase:JITPairingPhasePIN pin:pin message:nil];
    if (@available(iOS 26.0, *)) {
        if ([_continued isKindOfClass:BGContinuedProcessingTask.class]) {
            BGContinuedProcessingTask *t = _continued;
            [t updateTitle:[NSString stringWithFormat:@"Pairing code %@", pin] subtitle:@"Enter it on this device to pair with Amethyst"];
            t.progress.completedUnitCount = 1;
        }
    }
    if (UIApplication.sharedApplication.applicationState != UIApplicationStateActive) {
        [self notify:[NSString stringWithFormat:@"Amethyst pairing code: %@", pin] body:@"Enter this code on your device to finish pairing."];
    }
}

- (void)finishedWithStatus:(int32_t)status data:(NSData *)data device:(NSString *)device message:(NSString *)message {
    if (_session) { husk_rppairing_free(_session); _session = NULL; }
    [self stopAdvertising];
    [_deadline invalidate]; _deadline = nil;
    if (status == 0) {
        NSError *err;
        if (data && [JITBuiltIn storePairingData:data error:&err]) {
            [self setPhase:JITPairingPhasePaired pin:nil message:device];
            if (UIApplication.sharedApplication.applicationState != UIApplicationStateActive) {
                [self notify:@"Paired with Amethyst" body:@"Return to Amethyst: built-in JIT is ready."];
            }
            [self endBackground:YES];
        } else {
            [self failWith:@"Pairing finished, but the pairing file could not be saved."];
        }
    } else if (status == 2) {
        [self endBackground:NO];
    } else {
        [self failWith:message ? [@"Pairing failed: " stringByAppendingString:message] : @"Pairing failed. Try again."];
    }
}

- (void)failWith:(NSString *)message {
    if (_session) husk_rppairing_cancel(_session);
    [self stopAdvertising];
    [self setPhase:JITPairingPhaseFailed pin:nil message:message];
    [self endBackground:NO];
}

- (void)cancel { [self cancelWithReason:nil]; }

- (void)cancelWithReason:(NSString *)reason {
    if (!_session) return;
    husk_rppairing_cancel(_session);
    [self stopAdvertising];
    [self setPhase:reason ? JITPairingPhaseFailed : JITPairingPhaseIdle pin:nil message:reason];
}

#pragma mark Advertising (mDNSResponder through dns_sd: only the Local Network permission is needed)

- (BOOL)publish {
    TXTRecordRef txt;
    TXTRecordCreate(&txt, 0, NULL);
    for (size_t i = 0; i < husk_rppairing_txt_count(_session); i++) {
        const char *k = husk_rppairing_txt_key(_session, i), *v = husk_rppairing_txt_value(_session, i);
        if (k && v) TXTRecordSetValue(&txt, k, (uint8_t)MIN(strlen(v), 255), v);
    }
    DNSServiceRef ref = NULL;
    DNSServiceErrorType err = DNSServiceRegister(&ref, 0, 0, husk_rppairing_service_name(_session),
        "_remotepairing-pairable-host._tcp", NULL, NULL, htons(husk_rppairing_port(_session)),
        TXTRecordGetLength(&txt), TXTRecordGetBytesPtr(&txt), registerCallback, NULL);
    TXTRecordDeallocate(&txt);
    if (err != kDNSServiceErr_NoError || !ref) {
        [self advertisingFailed:err];
        return NO;
    }
    DNSServiceSetDispatchQueue(ref, dispatch_get_main_queue());
    _registration = ref;
    return YES;
}

static void registerCallback(DNSServiceRef sd, DNSServiceFlags flags, DNSServiceErrorType error,
                             const char *name, const char *regtype, const char *domain, void *ctx) {
    if (error == kDNSServiceErr_NoError) return;
    dispatch_async(dispatch_get_main_queue(), ^{ [JITPairing.shared advertisingFailed:error]; });
}

- (void)advertisingFailed:(DNSServiceErrorType)error {
    if (self.phase == JITPairingPhaseFailed) return;
    [self failWith:error == kDNSServiceErr_PolicyDenied
        ? @"Amethyst needs Local Network access to pair. Allow it in Settings > Apps > Amethyst, then try again."
        : @"Amethyst could not announce itself on the local network. Check that Wi-Fi is on, then try again."];
}

- (void)stopAdvertising {
    if (_registration) { DNSServiceRefDeallocate(_registration); _registration = NULL; }
}

#pragma mark Background (the user pairs from Settings, so we must keep running)

- (NSString *)taskIdentifier {
    NSArray *permitted = [NSBundle.mainBundle objectForInfoDictionaryKey:@"BGTaskSchedulerPermittedIdentifiers"];
    for (NSString *p in permitted) {
        if ([p hasSuffix:@".pairing.*"]) return [[p substringToIndex:p.length - 1] stringByAppendingString:@"session"];
    }
    return nil;
}

- (void)beginBackground {
    _grace = [UIApplication.sharedApplication beginBackgroundTaskWithName:@"Amethyst pairing" expirationHandler:^{
        if (!self->_continued && self.active) {
            [self cancelWithReason:@"iOS stopped Amethyst in the background before pairing finished. Try again, and pair from Settings straight away."];
        }
        [self endGrace];
    }];
    if (@available(iOS 26.0, *)) [self submitContinued];
}

- (void)submitContinued API_AVAILABLE(ios(26.0)) {
    NSString *identifier = [self taskIdentifier];
    if (!identifier) return;
    if (![_registeredIdentifier isEqualToString:identifier]) {
        BOOL ok = [BGTaskScheduler.sharedScheduler registerForTaskWithIdentifier:identifier usingQueue:dispatch_get_main_queue() launchHandler:^(BGTask *task) {
            if (![task isKindOfClass:BGContinuedProcessingTask.class] || !self.active) { [task setTaskCompletedWithSuccess:NO]; return; }
            BGContinuedProcessingTask *t = (BGContinuedProcessingTask *)task;
            self->_continued = t;
            t.progress.totalUnitCount = 2;
            if (self.pin) {
                [t updateTitle:[NSString stringWithFormat:@"Pairing code %@", self.pin] subtitle:@"Enter it on this device to pair with Amethyst"];
                t.progress.completedUnitCount = 1;
            }
            t.expirationHandler = ^{
                dispatch_async(dispatch_get_main_queue(), ^{
                    self->_continued = nil;
                    [self cancelWithReason:@"iOS stopped the pairing in the background. Try again."];
                });
            };
        }];
        if (!ok) return;
        _registeredIdentifier = identifier;
    }
    BGContinuedProcessingTaskRequest *req = [[BGContinuedProcessingTaskRequest alloc] initWithIdentifier:identifier
        title:@"Pairing with Amethyst" subtitle:@"Settings > Privacy & Security > Developer Mode"];
    req.strategy = BGContinuedProcessingTaskRequestSubmissionStrategyFail;
    [BGTaskScheduler.sharedScheduler submitTaskRequest:req error:nil];
}

- (void)endBackground:(BOOL)success {
    if (@available(iOS 26.0, *)) {
        if ([_continued isKindOfClass:BGContinuedProcessingTask.class]) {
            BGContinuedProcessingTask *t = _continued;
            t.progress.completedUnitCount = t.progress.totalUnitCount;
            [t setTaskCompletedWithSuccess:success];
        }
    }
    _continued = nil;
    [self endGrace];
}

- (void)endGrace {
    if (_grace == UIBackgroundTaskInvalid) return;
    [UIApplication.sharedApplication endBackgroundTask:_grace];
    _grace = UIBackgroundTaskInvalid;
}

- (void)notify:(NSString *)title body:(NSString *)body {
    UNMutableNotificationContent *c = [UNMutableNotificationContent new];
    c.title = title; c.body = body; c.sound = UNNotificationSound.defaultSound;
    [UNUserNotificationCenter.currentNotificationCenter addNotificationRequest:
        [UNNotificationRequest requestWithIdentifier:NSUUID.UUID.UUIDString content:c trigger:nil] withCompletionHandler:nil];
}

#endif
@end
