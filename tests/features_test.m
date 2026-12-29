#import <Foundation/Foundation.h>
#import "CrashAnalyzer.h"
#import "ModFile.h"
#import "WorldBackup.h"

static int failures;
static void check(BOOL ok, NSString *what) {
    if (!ok) failures++;
    printf("%s %s\n", ok ? "ok  " : "FAIL", what.UTF8String);
}

static NSString *level(NSString *dir) {
    return [NSString stringWithContentsOfFile:[dir stringByAppendingPathComponent:@"saves/World/level.dat"] encoding:NSUTF8StringEncoding error:nil];
}

int main(void) {
    @autoreleasepool {
        NSDictionary *fabric = @{@"fabric.mod.json": @"{\"id\":\"clearview\",\"name\":\"Clear View\",\"depends\":{\"minecraft\":\"~26.3\"}}"};
        check([ModFile warningFromMetadata:fabric loader:@"fabric" version:@"26.3"] == nil, @"matching mod has no warning");
        check([ModFile warningFromMetadata:fabric loader:@"fabric" version:@"1.21.4"] != nil, @"wrong version warns");
        check([ModFile warningFromMetadata:fabric loader:@"forge" version:@"26.3"] != nil, @"wrong loader warns");
        check([[ModFile namesFromMetadata:fabric] containsObject:@"clear view"], @"name is read");
        NSDictionary *forge = @{@"META-INF/mods.toml": @"[[mods]]\nmodId=\"jei\"\n[[dependencies.jei]]\nmodId=\"forge\"\n"};
        check([[ModFile namesFromMetadata:forge] isEqualToArray:@[@"jei"]], @"forge name, without dependencies");
        check([ModFile version:@"1.21.4" satisfies:@">=1.21 <1.21.5"], @"range");
        check([ModFile version:@"1.21.4" satisfies:(@[@"1.20.x", @"1.21.x"])], @"list and wildcard");
        check(![ModFile version:@"1.22" satisfies:@"~1.21"], @"tilde");
        check([ModFile version:@"25w14a" satisfies:@"1.21"], @"snapshots are not judged");

        check([[CrashAnalyzer culpritForLog:@"- Mod 'Iris' (iris) 1.8.0 requires version 0.6.0 or later of mod 'Sodium' (sodium), which is missing!"] isEqualToString:@"Iris"], @"culprit of a missing dependency");
        check([[CrashAnalyzer culpritForLog:@"Mixin apply for mod lithium failed lithium.mixins.json"] isEqualToString:@"lithium"], @"culprit of a mixin failure");
        check([CrashAnalyzer culpritForLog:@"- Mod 'Fabric API' (fabric-api) 1 requires version 25 or later of 'OpenJDK' (java), but only the wrong version is present: 17!"] == nil, @"wrong Java blames no mod");
        check([CrashAnalyzer culpritForLog:@"java.lang.OutOfMemoryError"] == nil, @"memory blames no mod");

        NSFileManager *fm = NSFileManager.defaultManager;
        NSString *dir = [NSTemporaryDirectory() stringByAppendingPathComponent:NSUUID.UUID.UUIDString];
        [fm createDirectoryAtPath:[dir stringByAppendingPathComponent:@"saves/World"] withIntermediateDirectories:YES attributes:nil error:nil];
        NSString *file = [dir stringByAppendingPathComponent:@"saves/World/level.dat"];
        [@"old" writeToFile:file atomically:YES encoding:NSUTF8StringEncoding error:nil];
        check([WorldBackup backUpWorld:@"World" gameDir:dir automatic:NO error:nil], @"back up");
        NSString *first = [WorldBackup backupsForWorld:@"World" gameDir:dir].firstObject;
        [NSThread sleepForTimeInterval:0.01];
        [@"new" writeToFile:file atomically:YES encoding:NSUTF8StringEncoding error:nil];
        check([WorldBackup restoreBackup:first world:@"World" gameDir:dir error:nil] && [level(dir) isEqualToString:@"old"], @"restore");
        check([WorldBackup backupsForWorld:@"World" gameDir:dir].count == 2, @"replaced world is kept");
        for (int i = 0; i < 8; i++) {
            [NSThread sleepForTimeInterval:0.01];
            [WorldBackup backUpAllWorldsInGameDir:dir error:nil];
        }
        check([WorldBackup backupsForWorld:@"World" gameDir:dir].count == 7, @"only five automatic backups stay");
        [fm removeItemAtPath:dir error:nil];
    }
    return failures;
}
