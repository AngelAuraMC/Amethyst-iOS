#import "WorldBackup.h"

static NSString *const kAutomatic = @" auto";
static const NSUInteger kAutomaticKept = 5;

static NSString *savesPath(NSString *gameDir) {
    return [gameDir stringByAppendingPathComponent:@"saves"];
}

static NSString *backupsPath(NSString *world, NSString *gameDir) {
    return [[gameDir stringByAppendingPathComponent:@"backups-obsidia"] stringByAppendingPathComponent:world];
}

// Sorts by time, and is unique even for two backups in the same second
static NSString *stamp(void) {
    NSDateFormatter *formatter = [NSDateFormatter new];
    formatter.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
    formatter.dateFormat = @"yyyy-MM-dd HH.mm.ss.SSS";
    return [formatter stringFromDate:NSDate.date];
}

@implementation WorldBackup

+ (NSArray<NSString *> *)worldsInGameDir:(NSString *)gameDir {
    NSMutableArray *worlds = [NSMutableArray new];
    for (NSString *name in [NSFileManager.defaultManager contentsOfDirectoryAtPath:savesPath(gameDir) error:nil]) {
        NSString *level = [[savesPath(gameDir) stringByAppendingPathComponent:name] stringByAppendingPathComponent:@"level.dat"];
        if (![name hasPrefix:@"."] && [NSFileManager.defaultManager fileExistsAtPath:level]) [worlds addObject:name];
    }
    return [worlds sortedArrayUsingSelector:@selector(localizedStandardCompare:)];
}

+ (NSArray<NSString *> *)backupsForWorld:(NSString *)world gameDir:(NSString *)gameDir {
    NSMutableArray *backups = [NSMutableArray new];
    for (NSString *name in [NSFileManager.defaultManager contentsOfDirectoryAtPath:backupsPath(world, gameDir) error:nil]) {
        // Half finished copies start with a dot
        if (![name hasPrefix:@"."]) [backups addObject:name];
    }
    return [[backups sortedArrayUsingSelector:@selector(compare:)] reverseObjectEnumerator].allObjects;
}

+ (NSString *)pathForBackup:(NSString *)backup world:(NSString *)world gameDir:(NSString *)gameDir {
    return [backupsPath(world, gameDir) stringByAppendingPathComponent:backup];
}

+ (BOOL)backUpWorld:(NSString *)world gameDir:(NSString *)gameDir automatic:(BOOL)automatic error:(NSError **)error {
    NSFileManager *fm = NSFileManager.defaultManager;
    NSString *folder = backupsPath(world, gameDir);
    if (![fm createDirectoryAtPath:folder withIntermediateDirectories:YES attributes:nil error:error]) return NO;
    NSString *name = [stamp() stringByAppendingString:automatic ? kAutomatic : @""];
    NSString *partial = [folder stringByAppendingPathComponent:[@"." stringByAppendingString:name]];
    // Copied under a hidden name, so a backup that stops halfway is never offered
    if (![fm copyItemAtPath:[savesPath(gameDir) stringByAppendingPathComponent:world] toPath:partial error:error] ||
        ![fm moveItemAtPath:partial toPath:[folder stringByAppendingPathComponent:name] error:error]) {
        [fm removeItemAtPath:partial error:nil];
        return NO;
    }
    NSUInteger seen = 0;
    for (NSString *old in [self backupsForWorld:world gameDir:gameDir]) {
        if ([old hasSuffix:kAutomatic] && ++seen > kAutomaticKept) {
            [fm removeItemAtPath:[folder stringByAppendingPathComponent:old] error:nil];
        }
    }
    return YES;
}

+ (BOOL)backUpAllWorldsInGameDir:(NSString *)gameDir error:(NSError **)error {
    for (NSString *world in [self worldsInGameDir:gameDir]) {
        if (![self backUpWorld:world gameDir:gameDir automatic:YES error:error]) return NO;
    }
    return YES;
}

+ (BOOL)restoreBackup:(NSString *)backup world:(NSString *)world gameDir:(NSString *)gameDir error:(NSError **)error {
    NSFileManager *fm = NSFileManager.defaultManager;
    NSString *target = [savesPath(gameDir) stringByAppendingPathComponent:world];
    NSString *incoming = [savesPath(gameDir) stringByAppendingPathComponent:[@"." stringByAppendingString:world]];
    [fm createDirectoryAtPath:savesPath(gameDir) withIntermediateDirectories:YES attributes:nil error:nil];
    [fm removeItemAtPath:incoming error:nil];
    if (![fm copyItemAtPath:[self pathForBackup:backup world:world gameDir:gameDir] toPath:incoming error:error]) return NO;
    NSString *replaced = [self pathForBackup:[stamp() stringByAppendingString:@" before restore"] world:world gameDir:gameDir];
    BOOL existed = [fm fileExistsAtPath:target];
    if (existed && ![fm moveItemAtPath:target toPath:replaced error:error]) {
        [fm removeItemAtPath:incoming error:nil];
        return NO;
    }
    if (![fm moveItemAtPath:incoming toPath:target error:error]) {
        if (existed) [fm moveItemAtPath:replaced toPath:target error:nil];
        return NO;
    }
    return YES;
}

@end
