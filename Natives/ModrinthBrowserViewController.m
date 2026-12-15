#import "AFNetworking.h"
#import "ModrinthBrowserViewController.h"
#import "LauncherPreferences.h"
#import "PLProfiles.h"
#import "UIImageView+AFNetworking.h"
#import "installer/modpack/ModrinthAPI.h"
#import "ios_uikit_bridge.h"
#import "utils.h"

static NSString *const kAPI = @"https://api.modrinth.com/v2";

/// GET JSON from Modrinth (blocking; call from a background queue).
static id mrGET(NSString *path, NSDictionary<NSString *, NSString *> *query, NSError **error) {
    NSURLComponents *c = [NSURLComponents componentsWithString:[kAPI stringByAppendingString:path]];
    NSMutableArray *items = [NSMutableArray new];
    [query enumerateKeysAndObjectsUsingBlock:^(NSString *k, NSString *v, BOOL *stop) {
        [items addObject:[NSURLQueryItem queryItemWithName:k value:v]];
    }];
    if (items.count) c.queryItems = items;
    NSMutableURLRequest *req = [NSMutableURLRequest requestWithURL:c.URL];
    [req setValue:@"akuuvfx/Amethyst-iOS (fork of AngelAuraMC/Amethyst-iOS)" forHTTPHeaderField:@"User-Agent"];
    req.timeoutInterval = 30;
    __block NSData *data; __block NSError *err;
    dispatch_semaphore_t sem = dispatch_semaphore_create(0);
    [[NSURLSession.sharedSession dataTaskWithRequest:req completionHandler:^(NSData *d, NSURLResponse *r, NSError *e) {
        NSInteger code = [(NSHTTPURLResponse *)r statusCode];
        if (!e && code >= 400) e = [NSError errorWithDomain:@"Modrinth" code:code userInfo:@{NSLocalizedDescriptionKey: [NSString stringWithFormat:@"Modrinth returned HTTP %ld", (long)code]}];
        data = d; err = e;
        dispatch_semaphore_signal(sem);
    }] resume];
    dispatch_semaphore_wait(sem, DISPATCH_TIME_FOREVER);
    if (err || !data) { if (error) *error = err; return nil; }
    return [NSJSONSerialization JSONObjectWithData:data options:0 error:error];
}

static NSString *jsonArrayString(NSArray *a) {
    return [[NSString alloc] initWithData:[NSJSONSerialization dataWithJSONObject:a options:0 error:nil] encoding:NSUTF8StringEncoding];
}

/// Game directory of the selected profile (same formula as JavaLauncher).
static NSString *currentGameDir(void) {
    return [NSString stringWithFormat:@"%s/instances/%@/%@", getenv("AME_HOME"), getPrefObject(@"general.game_directory"),
            [PLProfiles resolveKeyForCurrentProfile:@"gameDir"]].stringByStandardizingPath;
}

#pragma mark - Installer

@interface ModrinthInstaller : NSObject
+ (void)installVersion:(NSDictionary *)version project:(NSDictionary *)project type:(NSString *)type
                  from:(UIViewController *)vc;
@end

@implementation ModrinthInstaller

+ (NSString *)folderForType:(NSString *)type {
    if ([type isEqualToString:@"resourcepack"]) return @"resourcepacks";
    if ([type isEqualToString:@"shader"]) return @"shaderpacks";
    return @"mods";
}

+ (NSDictionary *)primaryFile:(NSDictionary *)version {
    for (NSDictionary *f in version[@"files"]) if ([f[@"primary"] boolValue]) return f;
    return [version[@"files"] firstObject];
}

+ (BOOL)download:(NSDictionary *)file to:(NSString *)dir error:(NSError **)error {
    NSURL *url = [NSURL URLWithString:file[@"url"]];
    __block NSURL *tmp; __block NSError *err;
    dispatch_semaphore_t sem = dispatch_semaphore_create(0);
    [[NSURLSession.sharedSession downloadTaskWithURL:url completionHandler:^(NSURL *loc, NSURLResponse *r, NSError *e) {
        NSInteger code = [(NSHTTPURLResponse *)r statusCode];
        if (!e && code >= 400) e = [NSError errorWithDomain:@"Modrinth" code:code userInfo:@{NSLocalizedDescriptionKey: [NSString stringWithFormat:@"Download failed (HTTP %ld)", (long)code]}];
        if (!e && loc) {
            // The temp file is deleted when this block returns: move it now.
            NSString *keep = [NSTemporaryDirectory() stringByAppendingPathComponent:NSUUID.UUID.UUIDString];
            [NSFileManager.defaultManager moveItemAtPath:loc.path toPath:keep error:&e];
            tmp = [NSURL fileURLWithPath:keep];
        }
        err = e;
        dispatch_semaphore_signal(sem);
    }] resume];
    dispatch_semaphore_wait(sem, DISPATCH_TIME_FOREVER);
    if (err || !tmp) { if (error) *error = err; return NO; }
    NSFileManager *fm = NSFileManager.defaultManager;
    [fm createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
    NSString *dest = [dir stringByAppendingPathComponent:[file[@"filename"] lastPathComponent]];
    [fm removeItemAtPath:dest error:nil];
    return [fm moveItemAtPath:tmp.path toPath:dest error:error];
}

+ (void)installVersion:(NSDictionary *)version project:(NSDictionary *)project type:(NSString *)type from:(UIViewController *)vc {
    if ([type isEqualToString:@"modpack"]) {
        [self installModpackVersion:version project:project from:vc];
        return;
    }
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:project[@"title"] message:@"…" preferredStyle:UIAlertControllerStyleAlert];
    [vc presentViewController:alert animated:YES completion:nil];

    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSString *dir = [currentGameDir() stringByAppendingPathComponent:[self folderForType:type]];
        NSMutableArray<NSString *> *installed = [NSMutableArray new];
        NSMutableSet<NSString *> *seenProjects = [NSMutableSet setWithObject:project[@"id"] ?: project[@"project_id"] ?: @""];
        NSMutableArray<NSDictionary *> *queue = [NSMutableArray arrayWithObject:version];
        NSArray *gv = version[@"game_versions"], *loaders = version[@"loaders"];
        NSString *failure = nil;
        int guard = 0;
        while (queue.count && guard++ < 25 && !failure) {
            NSDictionary *v = queue.firstObject; [queue removeObjectAtIndex:0];
            NSDictionary *file = [self primaryFile:v];
            if (!file) continue;
            dispatch_async(dispatch_get_main_queue(), ^{ alert.message = file[@"filename"]; });
            NSError *err;
            if (![self download:file to:dir error:&err]) { failure = err.localizedDescription ?: @"Download failed"; break; }
            [installed addObject:file[@"filename"]];
            if (![type isEqualToString:@"mod"]) continue;
            // Required dependencies (e.g. Fabric API)
            for (NSDictionary *dep in v[@"dependencies"]) {
                if (![dep[@"dependency_type"] isEqualToString:@"required"]) continue;
                NSDictionary *depVersion = nil;
                if ([dep[@"version_id"] isKindOfClass:NSString.class]) {
                    depVersion = mrGET([@"/version/" stringByAppendingString:dep[@"version_id"]], nil, nil);
                } else if ([dep[@"project_id"] isKindOfClass:NSString.class] && ![seenProjects containsObject:dep[@"project_id"]]) {
                    NSDictionary *q = @{@"game_versions": jsonArrayString(gv ? @[gv.firstObject ?: @""] : @[]),
                                        @"loaders": jsonArrayString(loaders ?: @[])};
                    depVersion = [mrGET([NSString stringWithFormat:@"/project/%@/version", dep[@"project_id"]], q, nil) firstObject];
                }
                NSString *pid = depVersion[@"project_id"] ?: dep[@"project_id"];
                if (depVersion && pid && ![seenProjects containsObject:pid]) {
                    [seenProjects addObject:pid];
                    [queue addObject:depVersion];
                } else if (depVersion && !pid) {
                    [queue addObject:depVersion];
                }
            }
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            [alert dismissViewControllerAnimated:YES completion:^{
                if (failure) {
                    showDialog(localize(@"Error", nil), failure);
                } else {
                    showDialog(project[@"title"], [NSString stringWithFormat:@"Installed in %@/:\n%@\n\nSelected profile: %@", [self folderForType:type], [installed componentsJoinedByString:@"\n"], PLProfiles.current.selectedProfileName]);
                }
            }];
        });
    });
}

+ (void)installModpackVersion:(NSDictionary *)version project:(NSDictionary *)project from:(UIViewController *)vc {
    NSDictionary *file = [self primaryFile:version];
    if (!file) { showDialog(localize(@"Error", nil), @"This version has no file."); return; }
    // The existing modpack installer reads the icon from this path.
    NSString *icon = [project[@"icon_url"] isKindOfClass:NSString.class] ? project[@"icon_url"] : nil;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSString *tmpIconPath = [NSTemporaryDirectory() stringByAppendingPathComponent:@"icon.png"];
        NSData *img = icon ? [NSData dataWithContentsOfURL:[NSURL URLWithString:icon]] : nil;
        UIImage *ui = img ? [UIImage imageWithData:img] : nil;
        if (ui) {
            UIGraphicsImageRenderer *r = [[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(40, 40)];
            UIImage *small = [r imageWithActions:^(UIGraphicsImageRendererContext *c) { [ui drawInRect:CGRectMake(0, 0, 40, 40)]; }];
            [UIImagePNGRepresentation(small) writeToFile:tmpIconPath atomically:YES];
        } else {
            [UIImagePNGRepresentation([UIImage imageNamed:@"DefaultProfile"] ?: [UIImage new]) writeToFile:tmpIconPath atomically:YES];
        }
        NSDictionary *detail = @{
            @"apiSource": @(1), @"isModpack": @(YES),
            @"id": project[@"id"] ?: project[@"project_id"] ?: @"",
            @"title": project[@"title"] ?: @"modpack",
            @"versionNames": @[version[@"name"] ?: @""],
            @"mcVersionNames": @[[version[@"game_versions"] firstObject] ?: @""],
            @"versionSizes": @[file[@"size"] ?: @0],
            @"versionUrls": @[file[@"url"]],
            @"versionHashes": @[file[@"hashes"][@"sha1"] ?: [NSNull null]],
            @"versionDetailsLoaded": @(YES)
        };
        dispatch_async(dispatch_get_main_queue(), ^{
            [[ModrinthAPI new] installModpackFromDetail:detail atIndex:0];
            showDialog(project[@"title"], @"Modpack download started. Progress is shown at the bottom of the launcher; a profile will be created when it finishes.");
        });
    });
}

@end

#pragma mark - Versions screen

@interface ModrinthVersionsViewController : UITableViewController
@property(nonatomic) NSDictionary *project;
@property(nonatomic) NSString *type, *mcVersion, *loader;
@property(nonatomic) NSArray<NSDictionary *> *versions;
@end

@implementation ModrinthVersionsViewController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = self.project[@"title"];
    UIActivityIndicatorView *spin = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleMedium];
    self.tableView.backgroundView = spin;
    [spin startAnimating];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSMutableDictionary *q = [NSMutableDictionary new];
        if (self.mcVersion.length) q[@"game_versions"] = jsonArrayString(@[self.mcVersion]);
        if (self.loader.length && ![self.type isEqualToString:@"resourcepack"] && ![self.type isEqualToString:@"shader"])
            q[@"loaders"] = jsonArrayString(@[self.loader]);
        NSError *err;
        NSArray *vs = mrGET([NSString stringWithFormat:@"/project/%@/version", self.project[@"project_id"] ?: self.project[@"id"]], q, &err);
        dispatch_async(dispatch_get_main_queue(), ^{
            [spin stopAnimating];
            if (![vs isKindOfClass:NSArray.class]) {
                showDialog(localize(@"Error", nil), err.localizedDescription ?: @"Could not load versions");
                return;
            }
            self.versions = vs;
            if (!vs.count) {
                UILabel *l = [UILabel new];
                l.text = @"No version matches the selected Minecraft version / loader.";
                l.textAlignment = NSTextAlignmentCenter; l.numberOfLines = 0; l.textColor = UIColor.secondaryLabelColor;
                self.tableView.backgroundView = l;
            }
            [self.tableView reloadData];
        });
    });
}

- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)s { return self.versions.count; }

- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip {
    UITableViewCell *cell = [tv dequeueReusableCellWithIdentifier:@"v"] ?: [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"v"];
    NSDictionary *v = self.versions[ip.row];
    cell.textLabel.text = v[@"name"];
    NSString *gv = [[v[@"game_versions"] subarrayWithRange:NSMakeRange(0, MIN(3, [v[@"game_versions"] count]))] componentsJoinedByString:@", "];
    cell.detailTextLabel.text = [NSString stringWithFormat:@"%@ • %@ • %@", v[@"version_number"], [v[@"loaders"] componentsJoinedByString:@"/"], gv];
    cell.accessoryView = [UIImageView.alloc initWithImage:[UIImage systemImageNamed:@"arrow.down.circle"]];
    return cell;
}

- (void)tableView:(UITableView *)tv didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [tv deselectRowAtIndexPath:ip animated:YES];
    [ModrinthInstaller installVersion:self.versions[ip.row] project:self.project type:self.type from:self];
}

@end

#pragma mark - Browser

@interface ModrinthBrowserViewController ()
@property(nonatomic) UISearchController *searchController;
@property(nonatomic) UISegmentedControl *typeControl;
@property(nonatomic) UIButton *versionButton, *loaderButton;
@property(nonatomic) NSMutableArray<NSDictionary *> *results;
@property(nonatomic) NSArray<NSString *> *gameVersions;
@property(nonatomic) NSString *mcVersion, *loader, *query;
@property(nonatomic) NSInteger total, requestID;
@property(nonatomic) BOOL loading;
@end

@implementation ModrinthBrowserViewController

- (instancetype)init {
    return [super initWithStyle:UITableViewStylePlain];
}

- (NSString *)title { return @"Mods"; }
- (NSString *)imageName { return @"puzzlepiece.extension"; }

- (NSString *)currentType {
    return @[@"mod", @"modpack", @"resourcepack", @"shader"][self.typeControl.selectedSegmentIndex];
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.results = [NSMutableArray new];
    self.query = @"";

    // Defaults from the selected profile (e.g. "fabric-loader-0.17.2-26.1" / "1.21.4")
    NSString *last = [PLProfiles resolveKeyForCurrentProfile:@"lastVersionId"] ?: @"";
    NSRegularExpression *re = [NSRegularExpression regularExpressionWithPattern:@"(\\d+\\.\\d+(\\.\\d+)?)" options:0 error:nil];
    NSTextCheckingResult *m = [re matchesInString:last options:0 range:NSMakeRange(0, last.length)].lastObject;
    if (m && ![last hasPrefix:@"latest"]) self.mcVersion = [last substringWithRange:m.range];
    NSString *low = last.lowercaseString;
    self.loader = [low containsString:@"neoforge"] ? @"neoforge" : [low containsString:@"fabric"] ? @"fabric" :
                  [low containsString:@"quilt"] ? @"quilt" : [low containsString:@"forge"] ? @"forge" : @"fabric";

    self.searchController = [[UISearchController alloc] initWithSearchResultsController:nil];
    self.searchController.searchResultsUpdater = self;
    self.searchController.obscuresBackgroundDuringPresentation = NO;
    self.searchController.searchBar.placeholder = @"Modrinth";
    self.navigationItem.searchController = self.searchController;
    self.navigationItem.hidesSearchBarWhenScrolling = NO;

    self.typeControl = [[UISegmentedControl alloc] initWithItems:@[@"Mods", @"Modpacks", @"Resource packs", @"Shaders"]];
    self.typeControl.selectedSegmentIndex = 0;
    [self.typeControl addTarget:self action:@selector(filtersChanged) forControlEvents:UIControlEventValueChanged];
    self.versionButton = [UIButton buttonWithType:UIButtonTypeSystem];
    self.loaderButton = [UIButton buttonWithType:UIButtonTypeSystem];
    for (UIButton *b in @[self.versionButton, self.loaderButton]) {
        b.showsMenuAsPrimaryAction = YES;
        b.titleLabel.adjustsFontSizeToFitWidth = YES;
        [b setImage:[UIImage systemImageNamed:@"chevron.up.chevron.down"] forState:UIControlStateNormal];
        b.semanticContentAttribute = UISemanticContentAttributeForceRightToLeft;
    }
    UIStackView *row = [[UIStackView alloc] initWithArrangedSubviews:@[self.versionButton, self.loaderButton]];
    row.distribution = UIStackViewDistributionFillEqually;
    UIStackView *header = [[UIStackView alloc] initWithArrangedSubviews:@[self.typeControl, row]];
    header.axis = UILayoutConstraintAxisVertical;
    header.spacing = 8;
    header.layoutMargins = UIEdgeInsetsMake(8, 16, 8, 16);
    header.layoutMarginsRelativeArrangement = YES;
    header.frame = CGRectMake(0, 0, self.view.bounds.size.width, 92);
    header.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    self.tableView.tableHeaderView = header;
    self.tableView.keyboardDismissMode = UIScrollViewKeyboardDismissModeOnDrag;
    [self refreshFilterButtons];

    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSArray *tags = mrGET(@"/tag/game_version", nil, nil);
        NSMutableArray *rel = [NSMutableArray new];
        if ([tags isKindOfClass:NSArray.class]) {
            for (NSDictionary *t in tags) if ([t[@"version_type"] isEqualToString:@"release"]) [rel addObject:t[@"version"]];
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            self.gameVersions = rel;
            [self refreshFilterButtons];
        });
    });
    [self reload];
}

- (void)refreshFilterButtons {
    BOOL loaderApplies = [self.currentType isEqualToString:@"mod"] || [self.currentType isEqualToString:@"modpack"];
    [self.versionButton setTitle:[NSString stringWithFormat:@"Minecraft: %@", self.mcVersion.length ? self.mcVersion : @"Any"] forState:UIControlStateNormal];
    [self.loaderButton setTitle:[NSString stringWithFormat:@"Loader: %@", self.loader.length ? self.loader.capitalizedString : @"Any"] forState:UIControlStateNormal];
    self.loaderButton.enabled = loaderApplies;

    NSMutableArray *vActions = [NSMutableArray new];
    [vActions addObject:[UIAction actionWithTitle:@"Any" image:nil identifier:nil handler:^(UIAction *a) { self.mcVersion = nil; [self filtersChanged]; }]];
    NSMutableArray *list = self.gameVersions.count ? self.gameVersions.mutableCopy : [NSMutableArray new];
    if (self.mcVersion.length && ![list containsObject:self.mcVersion]) [list insertObject:self.mcVersion atIndex:0];
    for (NSString *v in list) {
        UIAction *act = [UIAction actionWithTitle:v image:nil identifier:nil handler:^(UIAction *a) { self.mcVersion = v; [self filtersChanged]; }];
        act.state = [v isEqualToString:self.mcVersion] ? UIMenuElementStateOn : UIMenuElementStateOff;
        [vActions addObject:act];
    }
    self.versionButton.menu = [UIMenu menuWithChildren:vActions];

    NSMutableArray *lActions = [NSMutableArray new];
    for (NSString *l in @[@"", @"fabric", @"forge", @"neoforge", @"quilt"]) {
        UIAction *act = [UIAction actionWithTitle:l.length ? l.capitalizedString : @"Any" image:nil identifier:nil handler:^(UIAction *a) { self.loader = l; [self filtersChanged]; }];
        act.state = [l isEqualToString:self.loader ?: @""] ? UIMenuElementStateOn : UIMenuElementStateOff;
        [lActions addObject:act];
    }
    self.loaderButton.menu = [UIMenu menuWithChildren:lActions];
}

- (void)filtersChanged {
    [self refreshFilterButtons];
    [self reload];
}

- (void)updateSearchResultsForSearchController:(UISearchController *)sc {
    NSString *text = sc.searchBar.text ?: @"";
    if ([text isEqualToString:self.query]) return;
    self.query = text;
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(reload) object:nil];
    [self performSelector:@selector(reload) withObject:nil afterDelay:0.4];
}

- (void)reload {
    [self.results removeAllObjects];
    self.total = 0;
    self.requestID++;
    self.loading = NO;
    [self.tableView reloadData];
    [self loadMore];
}

- (void)loadMore {
    if (self.loading) return;
    self.loading = YES;
    NSInteger rid = self.requestID;
    NSString *type = self.currentType;
    NSMutableArray *facets = [NSMutableArray arrayWithObject:@[[@"project_type:" stringByAppendingString:type]]];
    if (self.mcVersion.length) [facets addObject:@[[@"versions:" stringByAppendingString:self.mcVersion]]];
    if (self.loader.length && ([type isEqualToString:@"mod"] || [type isEqualToString:@"modpack"]))
        [facets addObject:@[[@"categories:" stringByAppendingString:self.loader]]];
    NSDictionary *q = @{@"query": self.query ?: @"", @"facets": jsonArrayString(facets), @"limit": @"30",
                        @"offset": @(self.results.count).stringValue, @"index": self.query.length ? @"relevance" : @"downloads"};
    UIActivityIndicatorView *spin = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleMedium];
    if (!self.results.count) { self.tableView.backgroundView = spin; [spin startAnimating]; }
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSError *err;
        NSDictionary *resp = mrGET(@"/search", q, &err);
        dispatch_async(dispatch_get_main_queue(), ^{
            if (rid != self.requestID) return;
            self.loading = NO;
            [spin stopAnimating];
            self.tableView.backgroundView = nil;
            if (![resp isKindOfClass:NSDictionary.class]) {
                showDialog(localize(@"Error", nil), err.localizedDescription ?: @"Could not reach Modrinth");
                return;
            }
            [self.results addObjectsFromArray:resp[@"hits"]];
            self.total = [resp[@"total_hits"] integerValue];
            if (!self.results.count) {
                UILabel *l = [UILabel new];
                l.text = @"No results."; l.textAlignment = NSTextAlignmentCenter; l.textColor = UIColor.secondaryLabelColor;
                self.tableView.backgroundView = l;
            }
            [self.tableView reloadData];
        });
    });
}

#pragma mark Table

- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)s { return self.results.count; }

- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip {
    UITableViewCell *cell = [tv dequeueReusableCellWithIdentifier:@"p"];
    if (!cell) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"p"];
        cell.imageView.contentMode = UIViewContentModeScaleAspectFill;
        cell.imageView.clipsToBounds = YES;
        cell.imageView.layer.cornerRadius = 8;
        cell.detailTextLabel.numberOfLines = 2;
        cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    }
    NSDictionary *p = self.results[ip.row];
    cell.textLabel.text = p[@"title"];
    cell.detailTextLabel.text = [NSString stringWithFormat:@"%@\n%@ downloads", p[@"description"], p[@"downloads"]];
    UIImage *ph = [UIImage systemImageNamed:@"puzzlepiece.extension"];
    NSString *icon = [p[@"icon_url"] isKindOfClass:NSString.class] ? p[@"icon_url"] : nil;
    if (icon) [cell.imageView setImageWithURL:[NSURL URLWithString:icon] placeholderImage:ph];
    else cell.imageView.image = ph;
    if (ip.row >= (NSInteger)self.results.count - 5 && (NSInteger)self.results.count < self.total) [self loadMore];
    return cell;
}

- (CGFloat)tableView:(UITableView *)tv heightForRowAtIndexPath:(NSIndexPath *)ip { return 72; }

- (void)tableView:(UITableView *)tv didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [tv deselectRowAtIndexPath:ip animated:YES];
    ModrinthVersionsViewController *vc = [ModrinthVersionsViewController new];
    vc.project = self.results[ip.row];
    vc.type = self.currentType;
    vc.mcVersion = self.mcVersion;
    vc.loader = self.loader;
    [self.navigationController pushViewController:vc animated:YES];
}

@end
