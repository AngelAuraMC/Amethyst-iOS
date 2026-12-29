#import "ModManagerViewController.h"
#import "modpack/ModResolver.h"
#import "modpack/ModrinthAPI.h"
#import "../LauncherPreferences.h"
#import "../LauncherProfilesViewController.h"
#import "../PLProfiles.h"
#import "../ios_uikit_bridge.h"
#import "../ModFile.h"
#import "../WorldBackup.h"
#import "../WorldBackupViewController.h"
#import "UnzipKit.h"
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import "../utils.h"

static NSString *const kDisabledSuffix = @".disabled";

static NSDictionary<NSString *, NSString *> *jarMetadata(NSString *path) {
    UZKArchive *archive = [[UZKArchive alloc] initWithPath:path error:nil];
    NSMutableDictionary *result = [NSMutableDictionary new];
    for (NSString *name in @[@"fabric.mod.json", @"quilt.mod.json", @"META-INF/mods.toml", @"META-INF/neoforge.mods.toml"]) {
        NSData *data = [archive extractDataFromFile:name error:nil];
        NSString *text = data ? [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding] : nil;
        if (text) result[name] = text;
    }
    return result;
}

// Must match the game directory used by JavaLauncher
static NSString *currentGameDir(void) {
    return [NSString stringWithFormat:@"%s/instances/%@/%@",
        getenv("AME_HOME"), getPrefObject(@"general.game_directory"),
        [PLProfiles resolveKeyForCurrentProfile:@"gameDir"]].stringByStandardizingPath;
}

@interface ModManagerViewController()<UIDocumentPickerDelegate>
@property(nonatomic) NSDictionary *target;
@property(nonatomic) NSString *modsPath;
@property(nonatomic) NSArray<NSString *> *files;
@property(nonatomic) BOOL busy;
@end

@implementation ModManagerViewController

+ (instancetype)tabController {
    return [[ModManagerViewController alloc] initWithStyle:UITableViewStyleInsetGrouped];
}

// nil target: this version cannot load mods
- (void)loadProfile {
    NSDictionary *profile = PLProfiles.current.selectedProfile;
    NSString *versionId = profile[@"lastVersionId"];
    NSString *jsonPath = [NSString stringWithFormat:@"%1$s/versions/%2$@/%2$@.json", getenv("GAME_DIR"), versionId];
    NSDictionary *json = parseJSONFromFile(jsonPath);
    self.target = [ModResolver targetForVersionId:versionId versionJSON:json[@"NSErrorObject"] ? nil : json];
    self.modsPath = [currentGameDir() stringByAppendingPathComponent:@"mods"];
}

- (void)viewDidLoad {
    [super viewDidLoad];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(reloadFiles) name:@"ModsChanged" object:nil];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    [self reloadFiles];
}

- (void)reloadFiles {
    [self loadProfile];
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

- (void)setBusy:(BOOL)busy {
    _busy = busy;
    if (busy) {
        UIActivityIndicatorView *indicator = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleMedium];
        indicator.frame = CGRectMake(0, 0, 0, 44);
        [indicator startAnimating];
        self.tableView.tableHeaderView = indicator;
    } else {
        self.tableView.tableHeaderView = nil;
    }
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
    [LauncherProfilesViewController browseModsFrom:self];
}

- (void)actionAddFile {
    UTType *jar = [UTType typeWithFilenameExtension:@"jar"] ?: UTTypeData;
    UIDocumentPickerViewController *picker = [[UIDocumentPickerViewController alloc] initForOpeningContentTypes:@[jar] asCopy:YES];
    picker.allowsMultipleSelection = YES;
    picker.delegate = self;
    [self presentViewController:picker animated:YES completion:nil];
}

- (void)documentPicker:(UIDocumentPickerViewController *)controller didPickDocumentsAtURLs:(NSArray<NSURL *> *)urls {
    NSDictionary *target = self.target;
    NSString *modsPath = self.modsPath;
    self.busy = YES;
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
        NSFileManager *fm = NSFileManager.defaultManager;
        NSMutableArray *lines = [NSMutableArray new];
        NSError *error = nil;
        // Worlds are saved before the mods change
        BOOL ready = [WorldBackup backUpAllWorldsInGameDir:modsPath.stringByDeletingLastPathComponent error:&error] &&
            [fm createDirectoryAtPath:modsPath withIntermediateDirectories:YES attributes:nil error:&error];
        for (NSURL *url in ready ? urls : @[]) {
            NSString *name = url.lastPathComponent;
            if (![name.pathExtension.lowercaseString isEqualToString:@"jar"]) {
                [lines addObject:[name stringByAppendingString:@" was skipped, it is not a .jar mod"]];
                continue;
            }
            NSString *dest = [modsPath stringByAppendingPathComponent:name];
            [fm removeItemAtPath:dest error:nil];
            [fm removeItemAtPath:[dest stringByAppendingString:kDisabledSuffix] error:nil];
            if (![fm copyItemAtPath:url.path toPath:dest error:&error]) {
                [lines addObject:[NSString stringWithFormat:@"%@: %@", name, error.localizedDescription]];
                continue;
            }
            NSString *warning = [ModFile warningFromMetadata:jarMetadata(dest) loader:target[@"loader"] version:target[@"mcVersion"]];
            [lines addObject:warning ? [NSString stringWithFormat:@"%@ was added, but it %@. If the game stops, turn it off.", name, warning] :
                [name stringByAppendingString:@" was added"]];
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            self.busy = NO;
            [self reloadFiles];
            showDialog(ready ? @"Add mods" : localize(@"Error", nil), ready ? [lines componentsJoinedByString:@"\n"] : error.localizedDescription);
        });
    });
}

- (void)actionBackups {
    WorldBackupViewController *backups = [[WorldBackupViewController alloc] initWithGameDir:currentGameDir()];
    UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:backups];
    nav.modalPresentationStyle = UIModalPresentationFormSheet;
    [self presentViewController:nav animated:YES completion:nil];
}

+ (NSString *)enabledModNamed:(NSString *)culprit {
    if (!culprit.length) return nil;
    NSString *modsPath = [currentGameDir() stringByAppendingPathComponent:@"mods"];
    for (NSString *name in [NSFileManager.defaultManager contentsOfDirectoryAtPath:modsPath error:nil]) {
        if (![name.lowercaseString hasSuffix:@".jar"]) continue;
        NSString *path = [modsPath stringByAppendingPathComponent:name];
        if ([[ModFile namesFromMetadata:jarMetadata(path)] containsObject:culprit.lowercaseString]) return path;
    }
    return nil;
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
    // Without mod support only the world backups are offered
    if (!self.target) return section == 0 ? 1 : 0;
    return section == 0 ? 5 : self.files.count;
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    if (!self.target) {
        return section == 0 ? @"This version can't use mods. Pick or create a Fabric version in Versions." : nil;
    }
    if (section == 0) {
        return [NSString stringWithFormat:@"%@ %@", [ModResolver displayNameForLoader:self.target[@"loader"]], self.target[@"mcVersion"]];
    }
    return self.files.count ? @"Installed" : @"No mods installed yet";
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
    if (indexPath.section == 0) {
        NSInteger action = self.target ? indexPath.row : 4;
        cell.textLabel.text = @[@"Get more mods", @"Update all mods", @"Speed boost (more FPS)", @"Add mod from file", @"World backups"][action];
        cell.imageView.image = [UIImage systemImageNamed:@[@"plus.circle", @"arrow.triangle.2.circlepath", @"bolt", @"folder.badge.plus", @"clock.arrow.circlepath"][action]];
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
    NSInteger action = self.target ? indexPath.row : 4;
    if (action == 0) [self actionBrowse];
    else if (action == 1) [self actionUpdateAll];
    else if (action == 2) [self actionSpeedBoost];
    else if (action == 3) [self actionAddFile];
    else [self actionBackups];
}

@end
