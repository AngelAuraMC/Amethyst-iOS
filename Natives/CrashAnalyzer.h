#import <Foundation/Foundation.h>

// Turns a game log into a plain sentence about why the game stopped
@interface CrashAnalyzer : NSObject
// nil when nothing in the log is recognised
+ (NSString *)explanationForLog:(NSString *)log;
@end
