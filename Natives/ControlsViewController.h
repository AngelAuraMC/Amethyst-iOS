#import <UIKit/UIKit.h>

// Ready-made button layouts, see-through strength and the button editor
@interface ControlsViewController : UITableViewController
@property(nonatomic, copy) void (^editButtons)(void);
@end
