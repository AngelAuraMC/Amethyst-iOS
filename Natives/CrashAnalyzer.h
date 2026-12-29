#import <Foundation/Foundation.h>

// Turns a game log into a plain sentence about why the game stopped
@interface CrashAnalyzer : NSObject
// nil when nothing in the log is recognised
+ (NSString *)explanationForLog:(NSString *)log;
// The name or id of the one mod to turn off, nil when no single mod is to blame
+ (NSString *)culpritForLog:(NSString *)log;
@end
