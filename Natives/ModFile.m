#import "ModFile.h"

static NSDictionary *jsonObject(NSString *text) {
    id object = [NSJSONSerialization JSONObjectWithData:[text dataUsingEncoding:NSUTF8StringEncoding] ?: NSData.data options:0 error:nil];
    return [object isKindOfClass:NSDictionary.class] ? object : nil;
}

// nil for anything that is not plain numbers, such as a snapshot name
static NSArray<NSNumber *> *numbers(NSString *version) {
    NSString *plain = [version componentsSeparatedByString:@"-"].firstObject;
    plain = [plain componentsSeparatedByString:@"+"].firstObject;
    NSMutableArray *result = [NSMutableArray new];
    for (NSString *part in [plain componentsSeparatedByString:@"."]) {
        if (!part.length || [part rangeOfCharacterFromSet:NSCharacterSet.decimalDigitCharacterSet.invertedSet].location != NSNotFound) return nil;
        [result addObject:@(part.integerValue)];
    }
    return result;
}

static NSComparisonResult compare(NSArray<NSNumber *> *a, NSArray<NSNumber *> *b) {
    for (NSUInteger i = 0; i < MAX(a.count, b.count); i++) {
        NSInteger left = i < a.count ? a[i].integerValue : 0;
        NSInteger right = i < b.count ? b[i].integerValue : 0;
        if (left != right) return left < right ? NSOrderedAscending : NSOrderedDescending;
    }
    return NSOrderedSame;
}

static BOOL matches(NSArray<NSNumber *> *version, NSString *term) {
    NSString *operator = @"";
    for (NSString *candidate in @[@">=", @"<=", @">", @"<", @"=", @"~", @"^"]) {
        if ([term hasPrefix:candidate]) {
            operator = candidate;
            break;
        }
    }
    NSString *rest = [term substringFromIndex:operator.length];
    if (!operator.length && ([rest hasSuffix:@".x"] || [rest hasSuffix:@".X"] || [rest hasSuffix:@".*"])) {
        NSArray *prefix = numbers([rest substringToIndex:rest.length - 2]);
        if (!prefix) return YES;
        return version.count >= prefix.count && [[version subarrayWithRange:NSMakeRange(0, prefix.count)] isEqualToArray:prefix];
    }
    NSArray<NSNumber *> *wanted = numbers(rest);
    if (!wanted) return YES;
    NSComparisonResult result = compare(version, wanted);
    if ([operator isEqualToString:@">="]) return result != NSOrderedAscending;
    if ([operator isEqualToString:@"<="]) return result != NSOrderedDescending;
    if ([operator isEqualToString:@">"]) return result == NSOrderedDescending;
    if ([operator isEqualToString:@"<"]) return result == NSOrderedAscending;
    if ([operator isEqualToString:@"~"] || [operator isEqualToString:@"^"]) {
        // ~ keeps the first two numbers, ^ keeps the first
        NSUInteger kept = [operator isEqualToString:@"^"] ? 1 : MIN(2, wanted.count);
        for (NSUInteger i = 0; i < kept; i++) {
            if ((i < version.count ? version[i].integerValue : 0) != wanted[i].integerValue) return NO;
        }
        return result != NSOrderedAscending;
    }
    return result == NSOrderedSame;
}

@implementation ModFile

+ (BOOL)version:(NSString *)version satisfies:(id)predicate {
    NSArray<NSNumber *> *parsed = numbers(version);
    if (!parsed) return YES;
    // A list means any one of them
    if ([predicate isKindOfClass:NSArray.class]) {
        for (id one in predicate) {
            if ([self version:version satisfies:one]) return YES;
        }
        return [predicate count] == 0;
    }
    if (![predicate isKindOfClass:NSString.class]) return YES;
    for (NSString *term in [predicate componentsSeparatedByString:@" "]) {
        if (term.length && ![term isEqualToString:@"*"] && !matches(parsed, term)) return NO;
    }
    return YES;
}

+ (NSArray<NSString *> *)namesFromMetadata:(NSDictionary<NSString *, NSString *> *)metadata {
    NSMutableArray *names = [NSMutableArray new];
    NSDictionary *fabric = jsonObject(metadata[@"fabric.mod.json"]);
    NSDictionary *quilt = jsonObject(metadata[@"quilt.mod.json"])[@"quilt_loader"];
    for (id name in @[fabric[@"id"] ?: @"", fabric[@"name"] ?: @"", quilt[@"id"] ?: @"", quilt[@"metadata"][@"name"] ?: @""]) {
        if ([name isKindOfClass:NSString.class] && [name length]) [names addObject:[name lowercaseString]];
    }
    NSRegularExpression *regex = [NSRegularExpression regularExpressionWithPattern:@"^\\s*(?:modId|displayName)\\s*=\\s*[\"']([^\"']+)[\"']"
        options:NSRegularExpressionAnchorsMatchLines error:nil];
    for (NSString *file in @[@"META-INF/mods.toml", @"META-INF/neoforge.mods.toml"]) {
        // Only the mod's own block, not the ones listing what it depends on
        NSString *text = [metadata[file] componentsSeparatedByString:@"[[dependencies"].firstObject;
        for (NSTextCheckingResult *match in [regex matchesInString:text ?: @"" options:0 range:NSMakeRange(0, text.length)]) {
            [names addObject:[text substringWithRange:[match rangeAtIndex:1]].lowercaseString];
        }
    }
    return names;
}

+ (NSString *)warningFromMetadata:(NSDictionary<NSString *, NSString *> *)metadata loader:(NSString *)loader version:(NSString *)version {
    NSDictionary *files = @{
        @"fabric": @[@"fabric.mod.json"],
        @"quilt": @[@"quilt.mod.json", @"fabric.mod.json"],
        @"forge": @[@"META-INF/mods.toml"],
        @"neoforge": @[@"META-INF/neoforge.mods.toml", @"META-INF/mods.toml"]
    };
    NSArray *wanted = files[loader];
    if (!wanted) return nil;
    BOOL found = NO;
    for (NSString *file in wanted) {
        found |= metadata[file] != nil;
    }
    if (!found) {
        return [NSString stringWithFormat:@"does not look like a %@ mod", loader.capitalizedString];
    }
    id predicate = jsonObject(metadata[@"fabric.mod.json"])[@"depends"];
    predicate = [predicate isKindOfClass:NSDictionary.class] ? predicate[@"minecraft"] : nil;
    if (([loader isEqualToString:@"fabric"] || [loader isEqualToString:@"quilt"]) && predicate && ![self version:version satisfies:predicate]) {
        return [NSString stringWithFormat:@"was made for a different Minecraft version than %@", version];
    }
    return nil;
}

@end
