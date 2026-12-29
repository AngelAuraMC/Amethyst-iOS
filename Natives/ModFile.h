#import <Foundation/Foundation.h>

// What a mod jar says about itself, used to check files added by hand
@interface ModFile : NSObject
// metadata maps the jar's metadata file names to their text
+ (NSArray<NSString *> *)namesFromMetadata:(NSDictionary<NSString *, NSString *> *)metadata;
// nil when the mod looks right, or when it cannot be told
+ (NSString *)warningFromMetadata:(NSDictionary<NSString *, NSString *> *)metadata loader:(NSString *)loader version:(NSString *)version;
+ (BOOL)version:(NSString *)version satisfies:(id)predicate;
@end
