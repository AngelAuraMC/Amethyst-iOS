#import <Foundation/Foundation.h>

// Foundation-only logic for the single mod installer: figuring out what the
// selected profile can load, and which Modrinth files need to be downloaded.

// Performs a GET on a Modrinth API v2 endpoint, returning parsed JSON or nil on failure
typedef id (^ModResolverFetch)(NSString *endpoint, NSDictionary *params);

@interface ModResolver : NSObject

// Returns @{@"loader": fabric|quilt|forge|neoforge, @"mcVersion": ...},
// or nil if the version has no supported mod loader.
// versionJSON is the profile's versions/<id>/<id>.json, may be nil.
+ (NSDictionary *)targetForVersionId:(NSString *)versionId versionJSON:(NSDictionary *)versionJSON;

// Loader names accepted by a target, as Modrinth spells them
+ (NSArray<NSString *> *)apiLoadersForTarget:(NSDictionary *)target;

+ (NSString *)displayNameForLoader:(NSString *)loader;

// Newest compatible version with a jar, releases preferred
+ (NSDictionary *)bestVersionIn:(NSArray *)versions target:(NSDictionary *)target;

+ (NSDictionary *)jarFileOfVersion:(NSDictionary *)version;

// Resolves a project and its required dependencies, recursively.
// installed: Modrinth version objects of the jars already in the mods folder.
// Returns @{@"downloads": [{title, filename, url, sha1, size}],
//           @"present": [title], @"warnings": [string]}, or nil with errorString set.
+ (NSDictionary *)planForProject:(NSString *)projectId target:(NSDictionary *)target installed:(NSArray<NSDictionary *> *)installed fetch:(ModResolverFetch)fetch errorString:(NSString **)errorString;

@end
