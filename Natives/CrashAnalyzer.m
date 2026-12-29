#import "CrashAnalyzer.h"

static NSArray<NSString *> *groups(NSString *pattern, NSString *text) {
    NSRegularExpression *regex = [NSRegularExpression regularExpressionWithPattern:pattern options:NSRegularExpressionCaseInsensitive error:nil];
    NSTextCheckingResult *match = [regex firstMatchInString:text options:0 range:NSMakeRange(0, text.length)];
    if (!match) return nil;
    NSMutableArray *result = [NSMutableArray new];
    for (NSUInteger i = 1; i < match.numberOfRanges; i++) {
        NSRange range = [match rangeAtIndex:i];
        [result addObject:range.location == NSNotFound ? @"" : [text substringWithRange:range]];
    }
    return result;
}

@implementation CrashAnalyzer

+ (NSString *)culpritForLog:(NSString *)log {
    if (log.length > 300000) {
        log = [log substringFromIndex:log.length - 300000];
    }
    NSArray<NSString *> *found;
    if (groups(@"requires version \\d+ or later of '[^'\\n]*' \\(java\\)", log)) return nil;
    if ((found = groups(@"Mod '([^'\\n]+)' \\([^)\\n]+\\)[^\\n]*? requires [^\\n]*?, (?:which is missing|but only the wrong version)", log))) {
        return found[0];
    }
    if ([log containsString:@"java.lang.OutOfMemoryError"]) return nil;
    if (groups(@"(sodium)[^\\n]*(?:not supported|unsupported)[^\\n]*(?:Pojav|launcher)", log) ||
        groups(@"(?:Pojav|Amethyst)[^\\n]*(?:not supported|unsupported)[^\\n]*(sodium)", log)) {
        return @"sodium";
    }
    if ((found = groups(@"Mixin (?:apply|transformation) (?:for mod ([A-Za-z0-9_-]+) )?failed", log)) && found[0].length) {
        return found[0];
    }
    if ((found = groups(@"mixins?[^\\n]*?\\.json[^\\n]*? from mod ([A-Za-z0-9_-]+)", log)) && ![found[0] isEqualToString:@"unknown"] &&
        [log containsString:@"Mixin"] && [log containsString:@"Exception"]) {
        return found[0];
    }
    if ((found = groups(@"Could not execute entrypoint stage '[^']*' due to errors, provided by '([^']+)'", log))) {
        return found[0];
    }
    return nil;
}

+ (NSString *)explanationForLog:(NSString *)log {
    // Only the end matters, and logs can be large
    if (log.length > 300000) {
        log = [log substringFromIndex:log.length - 300000];
    }
    NSArray<NSString *> *found;

    // Wrong Java, reported by Fabric as if it were a mod
    if ((found = groups(@"requires version (\\d+) or later of '[^'\\n]*' \\(java\\)", log))) {
        return [NSString stringWithFormat:@"This game version needs Java %@, but an older one was used. Pick Java %@ in Settings.", found[0], found[0]];
    }
    // Fabric and Quilt, missing or wrong dependency
    if ((found = groups(@"Mod '([^'\\n]+)' \\([^)\\n]+\\)[^\\n]*? requires ([^\\n]*?) of (?:mod )?'?([^,'\\n]+?)'?(?: \\([^)\\n]*\\))?, (?:which is missing|but only the wrong version)", log))) {
        return [NSString stringWithFormat:@"%@ needs %@ (%@), which is missing or the wrong version. Install or update %@, or turn %@ off.", found[0], found[2], found[1], found[2], found[0]];
    }
    // Forge and NeoForge
    if ((found = groups(@"Mod (?:ID: )?'?([A-Za-z0-9_-]+)'?,? (?:requires|Requested by:) '?([A-Za-z0-9_-]+)'?", log)) &&
        [log rangeOfString:@"mandatory dependencies" options:NSCaseInsensitiveSearch].location != NSNotFound) {
        return [NSString stringWithFormat:@"A mod dependency is missing (%@ and %@). Install the missing one, or turn the other off.", found[0], found[1]];
    }
    if (groups(@"(sodium)[^\\n]*(?:not supported|unsupported)[^\\n]*(?:Pojav|launcher)", log) ||
        groups(@"(?:Pojav|Amethyst)[^\\n]*(?:not supported|unsupported)[^\\n]*(sodium)", log)) {
        return @"Sodium does not run on this launcher. Turn Sodium off in Mods.";
    }
    if ([log containsString:@"java.lang.OutOfMemoryError"]) {
        return @"The game ran out of memory. Turn some mods off, lower the render distance, or give Java more memory in Settings.";
    }
    if ((found = groups(@"Mixin (?:apply|transformation) (?:for mod ([A-Za-z0-9_-]+) )?failed", log)) && found[0].length) {
        return [NSString stringWithFormat:@"The mod \"%@\" does not fit this game version. Update it or turn it off in Mods.", found[0]];
    }
    if ((found = groups(@"mixins?[^\\n]*?\\.json[^\\n]*? from mod ([A-Za-z0-9_-]+)", log)) && ![found[0] isEqualToString:@"unknown"] &&
        [log containsString:@"Mixin"] && [log containsString:@"Exception"]) {
        return [NSString stringWithFormat:@"The mod \"%@\" failed to load. Update it or turn it off in Mods.", found[0]];
    }
    if ((found = groups(@"Could not execute entrypoint stage '[^']*' due to errors, provided by '([^']+)'", log))) {
        return [NSString stringWithFormat:@"The mod \"%@\" crashed while starting. Update it or turn it off in Mods.", found[0]];
    }
    if ([log containsString:@"UnsupportedClassVersionError"]) {
        return @"A mod or the game needs a newer Java. Pick a newer Java version for this profile.";
    }
    if (groups(@"(Pixel format not accelerated|Failed to create (?:the )?(?:GLFW )?window|GLFW error 65543)", log)) {
        return @"The graphics renderer could not start. Try another renderer in Settings.";
    }
    return nil;
}

@end
