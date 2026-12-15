// On-device pairing for the built-in JIT (iOS 27+). The app pretends to be a computer on the local network:
// iOS lists it in Settings > Privacy & Security > Developer Mode, shows a code (PIN) and we get a pairing file.
// Based on Husk's JITPairing.swift (GPL-2.0-or-later) and idevice's PairableHost (MIT).
#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSInteger, JITPairingPhase) {
    JITPairingPhaseIdle,
    JITPairingPhaseWaiting,   // advertised, the user pairs from Settings
    JITPairingPhasePIN,       // iOS asked for the code: `pin` is set
    JITPairingPhasePaired,
    JITPairingPhaseFailed,    // `message` is set
};

extern NSNotificationName const JITPairingDidChangeNotification;

@interface JITPairing : NSObject
@property(class, readonly) JITPairing *shared;
/// iOS 27+ and the pairing library is linked into this build.
@property(class, readonly) BOOL isSupported;
@property(readonly) JITPairingPhase phase;
@property(readonly, nullable) NSString *pin;
@property(readonly, nullable) NSString *message;
@property(readonly) BOOL active;
- (void)start;
- (void)cancel;
@end

NS_ASSUME_NONNULL_END
