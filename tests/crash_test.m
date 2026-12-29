#import <Foundation/Foundation.h>
#import "CrashAnalyzer.h"

int main(void) {
    @autoreleasepool {
        // log, and a word the explanation must contain (empty means no explanation)
        NSArray *cases = @[
            @[@"- Mod 'Iris' (iris) 1.8.0 requires version 0.6.0 or later of mod 'Sodium' (sodium), which is missing!", @"Sodium"],
            @[@"- Mod 'Mod Menu' (modmenu) 11.0 requires any version of fabric-api, which is missing!", @"fabric-api"],
            @[@"- Mod 'Fabric API' (fabric-api) 0.170.0+26.3 requires version 25 or later of 'OpenJDK 64-Bit Server VM' (java), but only the wrong version is present: 17!", @"needs Java 25"],
            @[@"java.lang.OutOfMemoryError: Java heap space", @"memory"],
            @[@"Could not execute entrypoint stage 'main' due to errors, provided by 'badmod'!", @"badmod"],
            @[@"Mixin apply for mod lithium failed lithium.mixins.json", @"lithium"],
            @[@"java.lang.UnsupportedClassVersionError: net/x", @"Java"],
            @[@"[Render thread/INFO]: Stopping!", @""]
        ];
        int failures = 0;
        for (NSArray *c in cases) {
            NSString *result = [CrashAnalyzer explanationForLog:c[0]];
            BOOL ok = [c[1] length] ? [result containsString:c[1]] : result == nil;
            if (!ok) failures++;
            printf("%s %s -> %s\n", ok ? "ok  " : "FAIL", [c[0] UTF8String], result.UTF8String ?: "(none)");
        }
        return failures;
    }
}
