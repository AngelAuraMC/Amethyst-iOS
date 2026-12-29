#import "ModResolver.h"

static NSString* stringOrNil(id value) {
    return [value isKindOfClass:NSString.class] && [value length] > 0 ? value : nil;
}

static NSString* firstGroup(NSString *pattern, NSString *string) {
    NSRegularExpression *regex = [NSRegularExpression regularExpressionWithPattern:pattern options:NSRegularExpressionCaseInsensitive error:nil];
    NSTextCheckingResult *match = [regex firstMatchInString:string options:0 range:NSMakeRange(0, string.length)];
    return match ? [string substringWithRange:[match rangeAtIndex:1]] : nil;
}

static NSString* jsonArray(NSArray *array) {
    NSData *data = [NSJSONSerialization dataWithJSONObject:array options:0 error:nil];
    return [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
}

@implementation ModResolver

#pragma mark Profile

+ (NSDictionary *)targetForVersionId:(NSString *)versionId versionJSON:(NSDictionary *)versionJSON {
    if (versionId.length == 0) return nil;

    // The libraries are the most reliable source, fall back to the version ID
    NSMutableString *libraries = [NSMutableString new];
    for (NSDictionary *library in versionJSON[@"libraries"]) {
        [libraries appendFormat:@"\n%@", library[@"name"]];
    }
    NSString *lowerId = versionId.lowercaseString;

    NSString *loader;
    if ([libraries containsString:@"\norg.quiltmc:quilt-loader:"] || [lowerId containsString:@"quilt-loader"]) {
        loader = @"quilt";
    } else if ([libraries containsString:@"\nnet.fabricmc:fabric-loader:"] || [lowerId containsString:@"fabric-loader"]) {
        loader = @"fabric";
    } else if ([libraries containsString:@"\nnet.neoforged"] || [lowerId containsString:@"neoforge"]) {
        loader = @"neoforge";
    } else if ([libraries containsString:@"\nnet.minecraftforge:"] || [lowerId containsString:@"-forge"]) {
        loader = @"forge";
    } else {
        return nil;
    }

    NSString *mcVersion = stringOrNil(versionJSON[@"inheritsFrom"]);
    if (!mcVersion) {
        if ([loader isEqualToString:@"fabric"] || [loader isEqualToString:@"quilt"]) {
            mcVersion = firstGroup(@"^(?:fabric|quilt)-loader-[0-9]+\\.[0-9]+\\.[0-9]+(?:-(?:beta|pre)\\.[0-9]+)?-(.+)$", versionId);
        } else if ([loader isEqualToString:@"forge"]) {
            mcVersion = firstGroup(@"^([0-9]+\\.[0-9]+(?:\\.[0-9]+)?)-forge", versionId);
        } else {
            // neoforge-21.4.114 is for 1.21.4, neoforge-21.0.10 is for 1.21
            NSString *shortVersion = firstGroup(@"^neoforge-(2[01]\\.[0-9]+)\\.", versionId);
            if (shortVersion) {
                if ([shortVersion hasSuffix:@".0"]) {
                    shortVersion = [shortVersion substringToIndex:shortVersion.length - 2];
                }
                mcVersion = [@"1." stringByAppendingString:shortVersion];
            }
        }
    }
    if (!mcVersion) return nil;

    return @{@"loader": loader, @"mcVersion": mcVersion};
}

+ (NSArray<NSString *> *)apiLoadersForTarget:(NSDictionary *)target {
    NSString *loader = target[@"loader"];
    // NeoForge 1.20.1 also runs Forge mods
    if ([loader isEqualToString:@"neoforge"] && [target[@"mcVersion"] isEqualToString:@"1.20.1"]) {
        return @[@"neoforge", @"forge"];
    }
    // Quilt also loads Fabric mods, which is what most mods ship
    return [loader isEqualToString:@"quilt"] ? @[@"quilt", @"fabric"] : @[loader];
}

+ (NSString *)displayNameForLoader:(NSString *)loader {
    return [loader isEqualToString:@"neoforge"] ? @"NeoForge" : loader.capitalizedString;
}

#pragma mark Version selection

+ (NSDictionary *)jarFileOfVersion:(NSDictionary *)version {
    NSDictionary *result;
    for (NSDictionary *file in version[@"files"]) {
        if (![stringOrNil(file[@"filename"]).lowercaseString hasSuffix:@".jar"]) continue;
        if ([file[@"primary"] boolValue]) return file;
        // No primary file: the first one is considered primary
        if (!result) result = file;
    }
    return result;
}

+ (BOOL)isVersion:(NSDictionary *)version compatibleWith:(NSDictionary *)target {
    if (![version[@"game_versions"] containsObject:target[@"mcVersion"]]) return NO;
    for (NSString *loader in [self apiLoadersForTarget:target]) {
        if ([version[@"loaders"] containsObject:loader]) return YES;
    }
    return NO;
}

// Release over beta over alpha, then native loader over fallback, then newest
+ (NSDictionary *)bestVersionIn:(NSArray *)versions target:(NSDictionary *)target {
    NSDictionary *channelRanks = @{@"release": @2, @"beta": @1};
    NSDictionary *best;
    NSString *bestKey;
    for (NSDictionary *version in versions) {
        if (![self isVersion:version compatibleWith:target] || ![self jarFileOfVersion:version]) continue;
        NSString *key = [NSString stringWithFormat:@"%d%d%@",
            [channelRanks[version[@"version_type"]] intValue],
            [version[@"loaders"] containsObject:target[@"loader"]],
            stringOrNil(version[@"date_published"]) ?: @""];
        if (!best || [key compare:bestKey] == NSOrderedDescending) {
            best = version;
            bestKey = key;
        }
    }
    return best;
}

#pragma mark Dependency resolution

+ (NSDictionary *)planForProject:(NSString *)projectId target:(NSDictionary *)target installed:(NSArray<NSDictionary *> *)installed fetch:(ModResolverFetch)fetch errorString:(NSString **)errorString {
    NSString *targetName = [NSString stringWithFormat:@"%@ %@", [self displayNameForLoader:target[@"loader"]], target[@"mcVersion"]];
    NSString *networkError = @"Could not get mod information from Modrinth. Check your connection and try again.";

    NSMutableDictionary<NSString *, NSDictionary *> *installedByProject = [NSMutableDictionary new];
    for (NSDictionary *version in installed) {
        NSString *pid = stringOrNil(version[@"project_id"]);
        if (pid && (!installedByProject[pid] || [self isVersion:version compatibleWith:target])) {
            installedByProject[pid] = version;
        }
    }

    NSMutableArray *downloads = [NSMutableArray new];
    NSMutableArray *present = [NSMutableArray new];
    NSMutableArray *warnings = [NSMutableArray new];
    NSMutableSet *visited = [NSMutableSet new];
    NSMutableArray<NSDictionary *> *queue = [NSMutableArray arrayWithObject:@{@"project_id": projectId}];

    for (NSUInteger i = 0; i < queue.count; i++) {
        NSDictionary *request = queue[i];
        NSString *pid = stringOrNil(request[@"project_id"]);
        NSString *vid = stringOrNil(request[@"version_id"]);
        NSString *requiredBy = request[@"required_by"];
        NSDictionary *pinned;

        if (!pid && !vid) {
            *errorString = [NSString stringWithFormat:@"%@ requires \"%@\", which is not available on Modrinth. Nothing was installed.",
                requiredBy, stringOrNil(request[@"file_name"]) ?: @"an unknown file"];
            return nil;
        } else if (!pid) {
            pinned = fetch([@"version/" stringByAppendingString:vid], nil);
            pid = stringOrNil(pinned[@"project_id"]);
            if (!pid) {
                *errorString = networkError;
                return nil;
            }
        }
        if ([visited containsObject:pid]) continue;
        [visited addObject:pid];

        NSDictionary *project = fetch([@"project/" stringByAppendingString:pid], nil);
        NSString *title = stringOrNil(project[@"title"]) ?: pid;

        NSDictionary *version = installedByProject[pid];
        if (version) {
            [present addObject:title];
            if (![self isVersion:version compatibleWith:target]) {
                [warnings addObject:[NSString stringWithFormat:@"The installed copy of %@ is not marked for %@. It was left as is; remove it and install again if the game fails to start.", title, targetName]];
                continue;
            }
        } else {
            if (vid) {
                if (!pinned) pinned = fetch([@"version/" stringByAppendingString:vid], nil);
                if (pinned && [self isVersion:pinned compatibleWith:target] && [self jarFileOfVersion:pinned]) {
                    version = pinned;
                }
            }
            if (!version) {
                NSArray *versions = fetch([NSString stringWithFormat:@"project/%@/version", pid], @{
                    @"loaders": jsonArray([self apiLoadersForTarget:target]),
                    @"game_versions": jsonArray(@[target[@"mcVersion"]]),
                    @"include_changelog": @"false"
                });
                if (!versions) {
                    *errorString = networkError;
                    return nil;
                }
                version = [self bestVersionIn:versions target:target];
            }
            if (!version) {
                *errorString = requiredBy ?
                    [NSString stringWithFormat:@"%@ requires %@, which has no version for %@. Nothing was installed.", requiredBy, title, targetName] :
                    [NSString stringWithFormat:@"%@ has no version for %@.", title, targetName];
                return nil;
            }

            NSDictionary *file = [self jarFileOfVersion:version];
            NSString *sha1 = stringOrNil(file[@"hashes"][@"sha1"]);
            NSString *url = stringOrNil(file[@"url"]);
            if (!sha1 || !url) {
                *errorString = [NSString stringWithFormat:@"Modrinth did not provide a download link and SHA1 for %@. Nothing was installed.", title];
                return nil;
            }
            [downloads addObject:@{
                @"title": title,
                @"filename": [file[@"filename"] lastPathComponent],
                @"url": url,
                @"sha1": sha1,
                @"size": file[@"size"] ?: @0
            }];
        }

        for (NSDictionary *dependency in version[@"dependencies"]) {
            if (![dependency[@"dependency_type"] isEqual:@"required"]) continue;
            NSMutableDictionary *next = dependency.mutableCopy;
            next[@"required_by"] = title;
            [queue addObject:next];
        }
    }

    return @{@"downloads": downloads, @"present": present, @"warnings": warnings};
}

@end
