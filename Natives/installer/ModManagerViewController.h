#import <UIKit/UIKit.h>

// The selected profile's mods: on/off, update all, speed boost, browse
@interface ModManagerViewController : UITableViewController
// For showing as a tab of the home screen, follows the selected profile
+ (instancetype)tabController;
// Path of the switched-on jar with this mod name or id, in the current profile
+ (NSString *)enabledModNamed:(NSString *)name;
@end
