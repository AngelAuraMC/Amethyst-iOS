#import <dlfcn.h>
#import <Security/Security.h>
#import "JITBuiltIn.h"
#import "LauncherPreferences.h"
#import "utils.h"

static NSString *const kRequestKey = @"amethyst-jit-request";
static NSString *const kResponseKey = @"amethyst-jit-response";
static NSString *const kHelperFile = @"AmethystJITHelper.appex";

// Private ExtensionFoundation API (the same calls LiveContainer uses to start its own app extension).
@protocol AMENSExtensionClass <NSObject>
+ (id)extensionWithIdentifier:(NSString *)identifier error:(NSError **)error;
@end
@protocol AMENSExtension <NSObject>
- (void)beginExtensionRequestWithInputItems:(NSArray *)items completion:(void (^)(NSUUID *_Nullable))completion;
- (int)pidForRequestIdentifier:(NSUUID *)identifier;
- (void)setRequestCompletionBlock:(void (^)(NSUUID *_Nullable, NSArray *_Nullable))block;
- (void)setRequestCancellationBlock:(void (^)(NSUUID *_Nullable, NSError *_Nullable))block;
- (void)setRequestInterruptionBlock:(void (^)(NSUUID *_Nullable))block;
@end

static NSMutableArray *sRunning;

@implementation JITBuiltIn

+ (NSString *)unavailableReason {
    if (@available(iOS 17.4, *)) {} else {
        return @"Built-in JIT needs iOS 17.4 or later. Use StikDebug instead.";
    }
    if (getenv("LC_HOME_PATH") != NULL) {
        return @"Built-in JIT is unavailable inside LiveContainer. Use StikDebug instead.";
    }
    if (![self helperIdentifier]) {
        return @"The JIT helper is missing from this installation. Reinstall the app and keep its app extensions if your sideloader asks, or use StikDebug.";
    }
    if (!getEntitlementValue(@"get-task-allow")) {
        return @"This installation does not have get-task-allow. Reinstall with a signing method that keeps it (SideStore/AltStore with a developer account), or use StikDebug.";
    }
    return nil;
}

+ (NSString *)helperIdentifier {
    NSURL *url = [NSBundle.mainBundle.builtInPlugInsURL URLByAppendingPathComponent:kHelperFile];
    return url ? [NSBundle bundleWithURL:url].bundleIdentifier : nil;
}

#pragma mark Pairing file

+ (NSString *)pairingFilePath {
    NSString *docs = NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES).firstObject;
    return [docs stringByAppendingPathComponent:@"StikJIT/pairingFile.plist"];
}

+ (BOOL)hasPairingFile {
    NSData *d = [NSData dataWithContentsOfFile:self.pairingFilePath];
    return d.length > 0;
}

+ (BOOL)storePairingData:(NSData *)data error:(NSError **)error {
    NSString *path = self.pairingFilePath;
    [NSFileManager.defaultManager createDirectoryAtPath:path.stringByDeletingLastPathComponent
                            withIntermediateDirectories:YES attributes:nil error:nil];
    return [data writeToFile:path options:NSDataWritingAtomic error:error];
}

+ (void)deletePairingFile {
    [NSFileManager.defaultManager removeItemAtPath:self.pairingFilePath error:nil];
}

#pragma mark Helper requests

+ (void)sendRequest:(NSDictionary *)request
            started:(void (^)(void))started
         completion:(void (^)(BOOL, NSString *))completion {
    NSString *reason = [self unavailableReason];
    if (reason) { completion(NO, reason); return; }
    if (!NSClassFromString(@"NSExtension")) {
        dlopen("/System/Library/Frameworks/ExtensionFoundation.framework/ExtensionFoundation", RTLD_NOW);
    }
    Class cls = NSClassFromString(@"NSExtension");
    if (!cls) { completion(NO, @"iOS did not provide the extension API the JIT helper needs."); return; }
    NSString *identifier = [self helperIdentifier];
    NSError *error;
    id ext = [(id<AMENSExtensionClass>)cls extensionWithIdentifier:identifier error:&error];
    if (!ext) {
        completion(NO, [NSString stringWithFormat:@"The JIT helper (%@) could not be found: %@", identifier, error.localizedDescription]);
        return;
    }
    NSData *json = [NSJSONSerialization dataWithJSONObject:request options:0 error:nil];
    id<AMENSExtension> e = ext;
    if (!sRunning) sRunning = [NSMutableArray new];
    [sRunning addObject:ext];

    __block BOOL done = NO;
    void (^finish)(BOOL, NSString *) = ^(BOOL ok, NSString *msg) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (done) return;
            done = YES;
            [sRunning removeObject:ext];
            completion(ok, msg);
        });
    };
    [e setRequestCompletionBlock:^(NSUUID *uuid, NSArray *items) {
        NSDictionary *info = [(NSExtensionItem *)items.firstObject userInfo];
        NSData *payload = info[kResponseKey];
        NSDictionary *resp = payload ? [NSJSONSerialization JSONObjectWithData:payload options:0 error:nil] : nil;
        if (![resp isKindOfClass:NSDictionary.class]) { finish(NO, @"The JIT helper finished without an answer."); return; }
        finish([resp[@"success"] boolValue], resp[@"message"] ?: @"");
    }];
    [e setRequestCancellationBlock:^(NSUUID *uuid, NSError *err) {
        finish(NO, [NSString stringWithFormat:@"The JIT helper stopped: %@", err.localizedDescription ?: @"cancelled"]);
    }];
    [e setRequestInterruptionBlock:^(NSUUID *uuid) {
        finish(NO, @"The JIT helper stopped unexpectedly. Try again.");
    }];
    NSExtensionItem *item = [NSExtensionItem new];
    item.userInfo = @{kRequestKey: json};
    [e beginExtensionRequestWithInputItems:@[item] completion:^(NSUUID *uuid) {
        if (!uuid) {
            finish(NO, @"The JIT helper did not start. Reinstall the app and keep its app extensions if your sideloader asks.");
            return;
        }
        NSLog(@"[JITBuiltIn] helper started as pid %d", [e pidForRequestIdentifier:uuid]);
        if (started) dispatch_async(dispatch_get_main_queue(), started);
    }];
}

+ (NSString *)pairingBase64OrNil:(NSString **)err {
    NSData *d = [NSData dataWithContentsOfFile:self.pairingFilePath];
    if (!d.length) { if (err) *err = @"No pairing file. Pair this device (iOS 27) or import a pairing file in Settings first."; return nil; }
    return [d base64EncodedStringWithOptions:0];
}

+ (void)enableJITWithScript:(NSString *)script forceScript:(BOOL)forceScript
                    started:(void (^)(void))started completion:(void (^)(BOOL, NSString *))completion {
    NSString *err;
    NSString *pairing = [self pairingBase64OrNil:&err];
    if (!pairing) { completion(NO, err); return; }
    NSString *scriptB64 = [[script dataUsingEncoding:NSUTF8StringEncoding] base64EncodedStringWithOptions:0];
    [self sendRequest:@{@"operation": @"enable", @"targetPID": @(getpid()), @"pairingData": pairing,
                        @"scriptBase64": scriptB64, @"forceScript": @(forceScript)}
              started:started completion:completion];
}

+ (void)prepareWithCompletion:(void (^)(BOOL, NSString *))completion {
    NSString *err;
    NSString *pairing = [self pairingBase64OrNil:&err];
    if (!pairing) { completion(NO, err); return; }
    [self sendRequest:@{@"operation": @"prepare", @"pairingData": pairing} started:nil completion:completion];
}

+ (void)resetDDIWithCompletion:(void (^)(BOOL, NSString *))completion {
    [self sendRequest:@{@"operation": @"resetDDI"} started:nil completion:completion];
}

@end
