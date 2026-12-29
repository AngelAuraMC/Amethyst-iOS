#include <CommonCrypto/CommonDigest.h>

#import "AFNetworking.h"
#import "MinecraftResourceDownloadTask.h"
#import "ModResolver.h"
#import "ModrinthAPI.h"
#import "PLProfiles.h"

@implementation ModrinthAPI

- (instancetype)init {
    return [super initWithURL:@"https://api.modrinth.com/v2"];
}

- (NSMutableArray *)searchModWithFilters:(NSDictionary<NSString *, NSString *> *)searchFilters previousPageResult:(NSMutableArray *)modrinthSearchResult {
    int limit = 50;

    NSMutableString *facetString = [NSMutableString new];
    [facetString appendString:@"["];
    [facetString appendFormat:@"[\"project_type:%@\"]", searchFilters[@"isModpack"].boolValue ? @"modpack" : @"mod"];
    if (searchFilters[@"mcVersion"].length > 0) {
        [facetString appendFormat:@",[\"versions:%@\"]", searchFilters[@"mcVersion"]];
    }
    // Loaders are listed as categories in search, any of them may match
    NSArray<NSString *> *loaders = (id)searchFilters[@"loaders"];
    if (loaders.count > 0) {
        [facetString appendFormat:@",[\"categories:%@\"]", [loaders componentsJoinedByString:@"\",\"categories:"]];
    }
    [facetString appendString:@"]"];

    NSDictionary *params = @{
        @"facets": facetString,
        @"query": searchFilters[@"isModpack"].boolValue ?
            [searchFilters[@"name"] stringByReplacingOccurrencesOfString:@" " withString:@"+"] :
            searchFilters[@"name"],
        @"limit": @(limit),
        @"index": @"relevance",
        @"offset": @(modrinthSearchResult.count)
    };
    NSDictionary *response = [self getEndpoint:@"search" params:params];
    if (!response) {
        return nil;
    }

    NSMutableArray *result = modrinthSearchResult ?: [NSMutableArray new];
    for (NSDictionary *hit in response[@"hits"]) {
        BOOL isModpack = [hit[@"project_type"] isEqualToString:@"modpack"];
        [result addObject:@{
            @"apiSource": @(1), // Constant MODRINTH
            @"isModpack": @(isModpack),
            @"id": hit[@"project_id"],
            @"title": hit[@"title"],
            @"description": hit[@"description"],
            @"imageUrl": [hit[@"icon_url"] isKindOfClass:NSString.class] ? hit[@"icon_url"] : @""
        }.mutableCopy];
    }
    self.reachedLastPage = result.count >= [response[@"total_hits"] unsignedLongValue];
    return result;
}

- (void)loadDetailsOfMod:(NSMutableDictionary *)item {
    NSArray *response = [self getEndpoint:[NSString stringWithFormat:@"project/%@/version", item[@"id"]] params:nil];
    if (!response) {
        return;
    }
    NSArray<NSString *> *names = [response valueForKey:@"name"];
    NSMutableArray<NSString *> *mcNames = [NSMutableArray new];
    NSMutableArray<NSString *> *urls = [NSMutableArray new];
    NSMutableArray<NSString *> *hashes = [NSMutableArray new];
    NSMutableArray<NSString *> *sizes = [NSMutableArray new];
    [response enumerateObjectsUsingBlock:
  ^(NSDictionary *version, NSUInteger i, BOOL *stop) {
        NSDictionary *file = [version[@"files"] firstObject];
        mcNames[i] = [version[@"game_versions"] firstObject];
        sizes[i] = file[@"size"];
        urls[i] = file[@"url"];
        NSDictionary *hashesMap = file[@"hashes"];
        hashes[i] = hashesMap[@"sha1"] ?: [NSNull null];
    }];
    item[@"versionNames"] = names;
    item[@"mcVersionNames"] = mcNames;
    item[@"versionSizes"] = sizes;
    item[@"versionUrls"] = urls;
    item[@"versionHashes"] = hashes;
    item[@"versionDetailsLoaded"] = @(YES);
}

- (NSDictionary *)planForMod:(NSString *)projectId target:(NSDictionary *)target modsPath:(NSString *)modsPath errorString:(NSString **)errorString {
    // Identify the installed jars by their hash, so they are not downloaded twice
    NSMutableArray<NSString *> *hashes = [NSMutableArray new];
    for (NSString *name in [NSFileManager.defaultManager contentsOfDirectoryAtPath:modsPath error:nil]) {
        if (![name.lowercaseString hasSuffix:@".jar"] && ![name.lowercaseString hasSuffix:@".jar.disabled"]) continue;
        NSData *data = [NSData dataWithContentsOfFile:[modsPath stringByAppendingPathComponent:name]];
        if (!data) continue;
        unsigned char digest[CC_SHA1_DIGEST_LENGTH];
        CC_SHA1(data.bytes, (CC_LONG)data.length, digest);
        NSMutableString *hash = [NSMutableString stringWithCapacity:CC_SHA1_DIGEST_LENGTH * 2];
        for (int i = 0; i < CC_SHA1_DIGEST_LENGTH; i++) {
            [hash appendFormat:@"%02x", digest[i]];
        }
        [hashes addObject:hash];
    }

    NSArray *installed = @[];
    if (hashes.count > 0) {
        NSDictionary *response = [self postEndpoint:@"version_files" body:@{@"hashes": hashes, @"algorithm": @"sha1"}];
        if (!response) {
            *errorString = [NSString stringWithFormat:@"Could not check the installed mods: %@", self.lastError.localizedDescription];
            return nil;
        }
        installed = response.allValues;
    }

    return [ModResolver planForProject:projectId target:target installed:installed fetch:^id(NSString *endpoint, NSDictionary *params) {
        return [self getEndpoint:endpoint params:params];
    } errorString:errorString];
}

- (id)postEndpoint:(NSString *)endpoint body:(NSDictionary *)body {
    __block id result;
    dispatch_group_t group = dispatch_group_create();
    dispatch_group_enter(group);
    NSString *url = [NSString stringWithFormat:@"%@/%@", self.baseURL, endpoint];
    AFHTTPSessionManager *manager = [AFHTTPSessionManager manager];
    manager.requestSerializer = [AFJSONRequestSerializer serializer];
    [manager POST:url parameters:body headers:@{@"User-Agent": ModpackAPI.userAgent} progress:nil
    success:^(NSURLSessionTask *task, id obj) {
        result = obj;
        dispatch_group_leave(group);
    } failure:^(NSURLSessionTask *operation, NSError *error) {
        self.lastError = error;
        dispatch_group_leave(group);
    }];
    dispatch_group_wait(group, DISPATCH_TIME_FOREVER);
    return result;
}

- (void)downloader:(MinecraftResourceDownloadTask *)downloader submitDownloadTasksFromPackage:(NSString *)packagePath toPath:(NSString *)destPath {
    NSError *error;
    UZKArchive *archive = [[UZKArchive alloc] initWithPath:packagePath error:&error];
    if (error) {
        [downloader finishDownloadWithErrorString:[NSString stringWithFormat:@"Failed to open modpack package: %@", error.localizedDescription]];
        return;
    }

    NSData *indexData = [archive extractDataFromFile:@"modrinth.index.json" error:&error];
    NSDictionary* indexDict = [NSJSONSerialization JSONObjectWithData:indexData options:kNilOptions error:&error];
    if (error) {
        [downloader finishDownloadWithErrorString:[NSString stringWithFormat:@"Failed to parse modrinth.index.json: %@", error.localizedDescription]];
        return;
    }

    downloader.progress.totalUnitCount = [indexDict[@"files"] count];
    for (NSDictionary *indexFile in indexDict[@"files"]) {
/*
        if ([indexFile[@"downloads"] count] > 1) {
            [downloader finishDownloadWithErrorString:[NSString stringWithFormat:@"Unhandled multiple files download %@", indexFile[@"downloads"]]];
            return;
        }
*/
        NSString *url = [indexFile[@"downloads"] firstObject];
        NSString *sha = indexFile[@"hashes"][@"sha1"];
        NSString *path = [destPath stringByAppendingPathComponent:indexFile[@"path"]];
        // The pack must not write outside of its own folder
        if ([[indexFile[@"path"] pathComponents] containsObject:@".."]) {
            [downloader finishDownloadWithErrorString:[NSString stringWithFormat:@"Unsafe path in modpack: %@", indexFile[@"path"]]];
            return;
        }
        NSUInteger size = [indexFile[@"fileSize"] unsignedLongLongValue];
        NSURLSessionDownloadTask *task = [downloader createDownloadTask:url size:size sha:sha altName:nil toPath:path];
        if (task) {
            [downloader.fileList addObject:indexFile[@"path"]];
            [task resume];
        } else if (!downloader.progress.cancelled) {
            downloader.progress.completedUnitCount++;
        } else {
            return; // cancelled
        }
    }

    [ModpackUtils archive:archive extractDirectory:@"overrides" toPath:destPath error:&error];
    if (error) {
        [downloader finishDownloadWithErrorString:[NSString stringWithFormat:@"Failed to extract overrides from modpack package: %@", error.localizedDescription]];
        return;
    }

    [ModpackUtils archive:archive extractDirectory:@"client-overrides" toPath:destPath error:&error];
    if (error) {
        [downloader finishDownloadWithErrorString:[NSString stringWithFormat:@"Failed to extract client-overrides from modpack package: %@", error.localizedDescription]];
        return;
    }

    // Delete package cache
    [NSFileManager.defaultManager removeItemAtPath:packagePath error:nil];

    // Download dependency client json (if available)
    NSDictionary<NSString *, NSString *> *depInfo = [ModpackUtils infoForDependencies:indexDict[@"dependencies"]];
    if (depInfo[@"json"]) {
        NSString *jsonPath = [NSString stringWithFormat:@"%1$s/versions/%2$@/%2$@.json", getenv("GAME_DIR"), depInfo[@"id"]];
        NSURLSessionDownloadTask *task = [downloader createDownloadTask:depInfo[@"json"] size:0 sha:nil altName:nil toPath:jsonPath];
        [task resume];
    }
    // TODO: automation for Forge

    // Create profile
    NSString *tmpIconPath = [NSTemporaryDirectory() stringByAppendingPathComponent:@"icon.png"];
    PLProfiles.current.profiles[indexDict[@"name"]] = @{
        @"gameDir": [NSString stringWithFormat:@"./custom_gamedir/%@", destPath.lastPathComponent],
        @"name": indexDict[@"name"],
        @"lastVersionId": depInfo[@"id"],
        @"icon": [NSString stringWithFormat:@"data:image/png;base64,%@",
            [[NSData dataWithContentsOfFile:tmpIconPath]
            base64EncodedStringWithOptions:0]]
    }.mutableCopy;
    PLProfiles.current.selectedProfileName = indexDict[@"name"];
}

- (NSDictionary *)planUpdatesForTarget:(NSDictionary *)target modsPath:(NSString *)modsPath errorString:(NSString **)errorString {
    NSMutableDictionary<NSString *, NSString *> *pathByHash = [NSMutableDictionary new];
    for (NSString *name in [NSFileManager.defaultManager contentsOfDirectoryAtPath:modsPath error:nil]) {
        if (![name.lowercaseString hasSuffix:@".jar"]) continue;
        NSString *path = [modsPath stringByAppendingPathComponent:name];
        NSData *data = [NSData dataWithContentsOfFile:path];
        if (!data) continue;
        unsigned char digest[CC_SHA1_DIGEST_LENGTH];
        CC_SHA1(data.bytes, (CC_LONG)data.length, digest);
        NSMutableString *hash = [NSMutableString new];
        for (int i = 0; i < CC_SHA1_DIGEST_LENGTH; i++) {
            [hash appendFormat:@"%02x", digest[i]];
        }
        pathByHash[hash] = path;
    }
    if (pathByHash.count == 0) {
        *errorString = @"There are no mods to update.";
        return nil;
    }

    NSDictionary *installed = [self postEndpoint:@"version_files" body:@{@"hashes": pathByHash.allKeys, @"algorithm": @"sha1"}];
    if (!installed) {
        *errorString = [NSString stringWithFormat:@"Could not check the installed mods: %@", self.lastError.localizedDescription];
        return nil;
    }

    NSData *loaderData = [NSJSONSerialization dataWithJSONObject:[ModResolver apiLoadersForTarget:target] options:0 error:nil];
    NSData *versionData = [NSJSONSerialization dataWithJSONObject:@[target[@"mcVersion"]] options:0 error:nil];
    NSDictionary *params = @{
        @"loaders": [[NSString alloc] initWithData:loaderData encoding:NSUTF8StringEncoding],
        @"game_versions": [[NSString alloc] initWithData:versionData encoding:NSUTF8StringEncoding],
        @"include_changelog": @"false"
    };

    NSMutableArray *downloads = [NSMutableArray new];
    NSUInteger failed = 0;
    for (NSString *hash in installed) {
        NSDictionary *current = installed[hash];
        NSArray *versions = [self getEndpoint:[NSString stringWithFormat:@"project/%@/version", current[@"project_id"]] params:params];
        if (!versions) {
            failed++;
            continue;
        }
        NSDictionary *best = [ModResolver bestVersionIn:versions target:target];
        // Never go back to an older build
        if (!best || [best[@"date_published"] compare:current[@"date_published"]] != NSOrderedDescending) continue;
        NSDictionary *file = [ModResolver jarFileOfVersion:best];
        NSString *sha1 = file[@"hashes"][@"sha1"], *url = file[@"url"], *path = pathByHash[hash];
        if (!sha1 || !url || !path || pathByHash[sha1]) continue;
        [downloads addObject:@{
            @"title": [NSString stringWithFormat:@"%@ \u2192 %@", path.lastPathComponent, best[@"version_number"]],
            @"filename": [file[@"filename"] lastPathComponent],
            @"url": url,
            @"sha1": sha1,
            @"size": file[@"size"] ?: @0,
            @"replaces": path
        }];
    }

    if (failed && downloads.count == 0) {
        *errorString = @"Could not check for updates on Modrinth. Try again.";
        return nil;
    }
    if (failed) {
        *errorString = [NSString stringWithFormat:@"%lu mods could not be checked.", (unsigned long)failed];
    } else if (downloads.count == 0) {
        *errorString = @"Everything is up to date.";
    }
    return @{@"downloads": downloads};
}

@end
