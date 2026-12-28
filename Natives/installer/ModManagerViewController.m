#import "ModManagerViewController.h"
#import "modpack/ModResolver.h"
#import "modpack/ModrinthAPI.h"
#import "../LauncherPreferences.h"
#import "../LauncherProfilesViewController.h"
#import "../PLProfiles.h"
#import "../ios_uikit_bridge.h"
#import "../utils.h"

static NSString *const kDisabledSuffix = @".disabled";

@interface ModManagerViewController()
@property(nonatomic) NSDictionary *target;
@property(nonatomic) NSString *modsPath;
@property(nonatomic) NSArray<NSString *> *files;
@property(nonatomic) BOOL busy;
@property(nonatomic, weak) UIViewController *origin;
@end

@implementation ModManagerViewController

+ (void)presentFrom:(UIViewController *)presenter {
    NSDictionary *profile = PLProfiles.current.selectedProfile;
    NSString *versionId = profile[@"lastVersionId"];
    NSString *jsonPath = [NSString stringWithFormat:@"%1$s/versions/%2$@/%2$@.json", getenv("GAME_DIR"), versionId];
    NSDictionary *json = parseJSONFromFile(jsonPath);
    NSDictionary *target = [ModResolver targetForVersionId:versionId versionJSON:json[@"NSErrorObject"] ? nil : json];
    if (!target) {
        showDialog(localize(@"Error", nil), [NSString stringWithFormat:localize(@"mod.error.no_loader", nil), profile[@"name"], versionId]);
        return;
    }

    ModManagerViewController *vc = [[ModManagerViewController alloc] initWithStyle:UITableViewStyleInsetGrouped];
    vc.target = target;
    vc.origin = presenter;
    // Must match the game directory used by JavaLauncher
    NSString *gameDir = [NSString stringWithFormat:@"%s/instances/%@/%@",
        getenv("AME_HOME"), getPrefObject(@"general.game_directory"),
        [PLProfiles resolveKeyForCurrentProfile:@"gameDir"]].stringByStandardizingPath;
    vc.modsPath = [gameDir stringByAppendingPathComponent:@"mods"];
    [presenter presentViewController:[[UINavigationController alloc] initWithRootViewController:vc] animated:YES completion:nil];
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"Mods";
    [self showCloseButton];
    [self reloadFiles];
}

- (void)reloadFiles {
    NSMutableArray *files = [NSMutableArray new];
    for (NSString *name in [NSFileManager.defaultManager contentsOfDirectoryAtPath:self.modsPath error:nil]) {
        NSString *lower = name.lowercaseString;
        if ([lower hasSuffix:@".jar"] || [lower hasSuffix:[@".jar" stringByAppendingString:kDisabledSuffix]]) {
            [files addObject:name];
        }
    }
    self.files = [files sortedArrayUsingSelector:@selector(localizedStandardCompare:)];
    [self.tableView reloadData];
}

- (void)showCloseButton {
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemClose target:self action:@selector(actionClose)];
}

- (void)actionClose {
    [self.presentingViewController dismissViewControllerAnimated:YES completion:nil];
}

- (void)setBusy:(BOOL)busy {
    _busy = busy;
    if (busy) {
        UIActivityIndicatorView *indicator = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleMedium];
        [indicator startAnimating];
        self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithCustomView:indicator];
    } else {
        [self showCloseButton];
    }
    self.navigationController.modalInPresentation = busy;
    self.tableView.userInteractionEnabled = !busy;
}

#pragma mark Actions

// Runs off the main thread, then asks before downloading anything
- (void)plan:(NSDictionary *(^)(ModrinthAPI *api, NSString **message))work title:(NSString *)title {
    self.busy = YES;
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
        NSString *message = nil;
        NSDictionary *plan = work([ModrinthAPI new], &message);
        dispatch_async(dispatch_get_main_queue(), ^{
            self.busy = NO;
            if (!plan) {
                showDialog(localize(@"Error", nil), message);
                return;
            }
            [self confirm:plan[@"downloads"] title:title note:message];
        });
    });
}

- (void)confirm:(NSArray<NSDictionary *> *)downloads title:(NSString *)title note:(NSString *)note {
    NSMutableArray *lines = [[downloads valueForKey:@"title"] mutableCopy];
    if (note.length) [lines addObject:note];
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:title
        message:[lines componentsJoinedByString:@"\n"] preferredStyle:UIAlertControllerStyleAlert];
    if (downloads.count == 0) {
        [alert addAction:[UIAlertAction actionWithTitle:localize(@"OK", nil) style:UIAlertActionStyleCancel handler:nil]];
    } else {
        [alert addAction:[UIAlertAction actionWithTitle:localize(@"Cancel", nil) style:UIAlertActionStyleCancel handler:nil]];
        [alert addAction:[UIAlertAction actionWithTitle:localize(@"mod.button.install", nil) style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
            [self actionClose];
            [NSNotificationCenter.defaultCenter postNotificationName:@"InstallMods" object:self
                userInfo:@{@"mods": downloads, @"path": self.modsPath}];
        }]];
    }
    [self presentViewController:alert animated:YES completion:nil];
}

- (void)actionUpdateAll {
    [self plan:^NSDictionary *(ModrinthAPI *api, NSString **message) {
        return [api planUpdatesForTarget:self.target modsPath:self.modsPath errorString:message];
    } title:@"Update all mods"];
}

- (void)actionSpeedBoost {
    // Lithium, FerriteCore, EntityCulling, ImmediatelyFast, Dynamic FPS.
    // Sodium is left out, it does not run reliably with the iOS renderers.
    NSArray *projects = @[@"gvQqBUqZ", @"uXXizFIs", @"NNAgCjsB", @"5ZwdcRci", @"LQ3K71Q1"];
    [self plan:^NSDictionary *(ModrinthAPI *api, NSString **message) {
        NSMutableDictionary *byName = [NSMutableDictionary new];
        NSUInteger failed = 0;
        NSString *lastError = nil;
        for (NSString *project in projects) {
            NSString *error = nil;
            NSDictionary *plan = [api planForMod:project target:self.target modsPath:self.modsPath errorString:&error];
            if (!plan) {
                failed++;
                lastError = error;
                continue;
            }
            for (NSDictionary *mod in plan[@"downloads"]) {
                byName[mod[@"filename"]] = mod;
            }
        }
        if (failed == projects.count) {
            *message = lastError;
            return nil;
        }
        if (failed) {
            *message = [NSString stringWithFormat:@"%lu could not be added for this version.", (unsigned long)failed];
        } else if (byName.count == 0) {
            *message = @"The speed boost mods are already installed.";
        }
        return @{@"downloads": byName.allValues};
    } title:@"Speed boost"];
}

- (void)actionBrowse {
    UIViewController *origin = self.origin;
    [self.presentingViewController dismissViewControllerAnimated:YES completion:^{
        [LauncherProfilesViewController browseModsFrom:origin];
    }];
}

- (void)switchChanged:(UISwitch *)sender {
    NSString *name = self.files[sender.tag];
    NSString *newName = sender.on && [name.lowercaseString hasSuffix:kDisabledSuffix] ?
        [name substringToIndex:name.length - kDisabledSuffix.length] :
        !sender.on ? [name stringByAppendingString:kDisabledSuffix] : name;
    NSError *error;
    if (![newName isEqualToString:name] &&
        ![NSFileManager.defaultManager moveItemAtPath:[self.modsPath stringByAppendingPathComponent:name]
            toPath:[self.modsPath stringByAppendingPathComponent:newName] error:&error]) {
        showDialog(localize(@"Error", nil), error.localizedDescription);
    }
    [self reloadFiles];
}

#pragma mark Table

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
    return 2;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return section == 0 ? 3 : self.files.count;
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    if (section == 0) {
        return [NSString stringWithFormat:@"%@ %@", [ModResolver displayNameForLoader:self.target[@"loader"]], self.target[@"mcVersion"]];
    }
    return self.files.count ? @"Installed" : @"No mods installed yet";
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
    if (indexPath.section == 0) {
        cell.textLabel.text = @[@"Get more mods", @"Update all mods", @"Speed boost (more FPS)"][indexPath.row];
        cell.imageView.image = [UIImage systemImageNamed:@[@"plus.circle", @"arrow.triangle.2.circlepath", @"bolt"][indexPath.row]];
        return cell;
    }
    NSString *name = self.files[indexPath.row];
    BOOL enabled = ![name.lowercaseString hasSuffix:kDisabledSuffix];
    cell.textLabel.text = enabled ? name : [name substringToIndex:name.length - kDisabledSuffix.length];
    cell.textLabel.numberOfLines = 0;
    cell.textLabel.enabled = enabled;
    cell.selectionStyle = UITableViewCellSelectionStyleNone;
    UISwitch *toggle = [UISwitch new];
    toggle.on = enabled;
    toggle.tag = indexPath.row;
    toggle.accessibilityLabel = cell.textLabel.text;
    [toggle addTarget:self action:@selector(switchChanged:) forControlEvents:UIControlEventValueChanged];
    cell.accessoryView = toggle;
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if (indexPath.section != 0) return;
    if (indexPath.row == 0) [self actionBrowse];
    else if (indexPath.row == 1) [self actionUpdateAll];
    else [self actionSpeedBoost];
}

@end
