#import <UIKit/UIKit.h>

// The selected profile's mods: on/off, update all, speed boost, browse
@interface ModManagerViewController : UITableViewController
// For showing as a tab of the home screen, follows the selected profile
+ (instancetype)tabController;
@end
