#import <UIKit/UIKit.h>

// The selected profile's mods: on/off, update all, speed boost, browse
@interface ModManagerViewController : UITableViewController
+ (void)presentFrom:(UIViewController *)presenter;
@end
