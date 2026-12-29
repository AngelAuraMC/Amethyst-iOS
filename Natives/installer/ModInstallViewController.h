#import <UIKit/UIKit.h>

@interface ModInstallViewController : UITableViewController<UISearchResultsUpdating>
// From +[ModResolver targetForVersionId:versionJSON:]
@property(nonatomic) NSDictionary *target;
@property(nonatomic) NSString *profileName;
@property(nonatomic) NSString *modsPath;
@end
