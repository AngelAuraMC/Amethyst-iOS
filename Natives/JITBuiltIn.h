// Built-in JIT: runs StikJIT in a helper app extension (PlugIns/AmethystJITHelper.appex) that debugs this
// process, so no second app (StikDebug) is needed. Based on Husk's design (GPL-2.0-or-later) and StikJIT (MPL-2.0).
#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface JITBuiltIn : NSObject
/// nil when the built-in method can be used, otherwise a user-readable reason.
+ (nullable NSString *)unavailableReason;
/// Documents/StikJIT/pairingFile.plist (same place StikDebug-style tools and idevice_pair use).
+ (NSString *)pairingFilePath;
+ (BOOL)hasPairingFile;
+ (BOOL)storePairingData:(NSData *)data error:(NSError **)error;
+ (void)deletePairingFile;

/// Starts the helper and attaches to this process. `script` is the JIT script (UniversalJIT26.js).
/// `started` is called once the helper is running; `completion` when it ends (the script detached, or an error).
+ (void)enableJITWithScript:(NSString *)script
                forceScript:(BOOL)forceScript
                    started:(void (^_Nullable)(void))started
                 completion:(void (^)(BOOL success, NSString *message))completion;
/// Checks LocalDevVPN / the Developer Disk Image without attaching.
+ (void)prepareWithCompletion:(void (^)(BOOL success, NSString *message))completion;
+ (void)resetDDIWithCompletion:(void (^)(BOOL success, NSString *message))completion;
@end

NS_ASSUME_NONNULL_END
