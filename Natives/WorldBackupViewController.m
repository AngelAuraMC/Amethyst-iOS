#import "WorldBackup.h"
#import "WorldBackupViewController.h"
#import "ios_uikit_bridge.h"
#import "utils.h"

@interface WorldBackupViewController ()
@property(nonatomic) NSString *gameDir;
@property(nonatomic) NSArray<NSString *> *worlds;
@end

@implementation WorldBackupViewController

- (instancetype)initWithGameDir:(NSString *)gameDir {
    self = [super initWithStyle:UITableViewStyleInsetGrouped];
    self.gameDir = gameDir;
    self.title = @"World backups";
    return self;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemDone target:self action:@selector(actionDone)];
    [self reload];
}

- (void)actionDone {
    [self dismissViewControllerAnimated:YES completion:nil];
}

- (void)reload {
    self.worlds = [WorldBackup worldsInGameDir:self.gameDir];
    [self.tableView reloadData];
}

// Copying a large world takes a moment
- (void)run:(BOOL (^)(NSError **error))work {
    self.view.userInteractionEnabled = NO;
    UIActivityIndicatorView *indicator = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleMedium];
    indicator.frame = CGRectMake(0, 0, 0, 44);
    [indicator startAnimating];
    self.tableView.tableHeaderView = indicator;
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
        NSError *error = nil;
        BOOL ok = work(&error);
        dispatch_async(dispatch_get_main_queue(), ^{
            self.view.userInteractionEnabled = YES;
            self.tableView.tableHeaderView = nil;
            [self reload];
            if (!ok) showDialog(localize(@"Error", nil), error.localizedDescription);
        });
    });
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
    return MAX(1, self.worlds.count);
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    if (!self.worlds.count) return 0;
    return 1 + [WorldBackup backupsForWorld:self.worlds[section] gameDir:self.gameDir].count;
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    return self.worlds.count ? self.worlds[section] : @"No worlds yet. Make one in the game, then come back.";
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
    if (indexPath.row == 0) {
        cell.textLabel.text = @"Back up now";
        cell.imageView.image = [UIImage systemImageNamed:@"square.and.arrow.down"];
    } else {
        cell.textLabel.text = [WorldBackup backupsForWorld:self.worlds[indexPath.section] gameDir:self.gameDir][indexPath.row - 1];
        cell.imageView.image = [UIImage systemImageNamed:@"clock.arrow.circlepath"];
    }
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    NSString *world = self.worlds[indexPath.section];
    NSString *gameDir = self.gameDir;
    if (indexPath.row == 0) {
        [self run:^BOOL(NSError **error) {
            return [WorldBackup backUpWorld:world gameDir:gameDir automatic:NO error:error];
        }];
        return;
    }
    NSString *backup = [WorldBackup backupsForWorld:world gameDir:gameDir][indexPath.row - 1];
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"Restore this backup?"
        message:[NSString stringWithFormat:@"%@ goes back to %@. The world as it is now is saved as a backup first.", world, backup]
        preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:localize(@"Cancel", nil) style:UIAlertActionStyleCancel handler:nil]];
    [alert addAction:[UIAlertAction actionWithTitle:@"Restore" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *action) {
        [self run:^BOOL(NSError **error) {
            return [WorldBackup restoreBackup:backup world:world gameDir:gameDir error:error];
        }];
    }]];
    [self presentViewController:alert animated:YES completion:nil];
}

- (BOOL)tableView:(UITableView *)tableView canEditRowAtIndexPath:(NSIndexPath *)indexPath {
    return indexPath.row > 0;
}

- (void)tableView:(UITableView *)tableView commitEditingStyle:(UITableViewCellEditingStyle)style forRowAtIndexPath:(NSIndexPath *)indexPath {
    NSString *world = self.worlds[indexPath.section];
    NSString *backup = [WorldBackup backupsForWorld:world gameDir:self.gameDir][indexPath.row - 1];
    [NSFileManager.defaultManager removeItemAtPath:[WorldBackup pathForBackup:backup world:world gameDir:self.gameDir] error:nil];
    [self reload];
}

@end
