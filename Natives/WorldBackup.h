#import <Foundation/Foundation.h>

// Copies of the worlds in one game folder
@interface WorldBackup : NSObject
+ (NSArray<NSString *> *)worldsInGameDir:(NSString *)gameDir;
// Newest first
+ (NSArray<NSString *> *)backupsForWorld:(NSString *)world gameDir:(NSString *)gameDir;
+ (NSString *)pathForBackup:(NSString *)backup world:(NSString *)world gameDir:(NSString *)gameDir;
+ (BOOL)backUpWorld:(NSString *)world gameDir:(NSString *)gameDir automatic:(BOOL)automatic error:(NSError **)error;
+ (BOOL)backUpAllWorldsInGameDir:(NSString *)gameDir error:(NSError **)error;
// The world being replaced is kept as a backup of its own
+ (BOOL)restoreBackup:(NSString *)backup world:(NSString *)world gameDir:(NSString *)gameDir error:(NSError **)error;
@end
