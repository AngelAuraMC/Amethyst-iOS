#import "ModInstallViewController.h"
#import "UIKit+AFNetworking.h"
#import "UIKit+hook.h"
#import "modpack/ModResolver.h"
#import "modpack/ModrinthAPI.h"
#import "ios_uikit_bridge.h"
#import "utils.h"

@interface ModInstallViewController()
@property(nonatomic) UISearchController *searchController;
@property(nonatomic) NSMutableArray *list;
@property(nonatomic) NSString *query;
@property(nonatomic) ModrinthAPI *modrinth;
@property(nonatomic) BOOL reachedLastPage;
@property(nonatomic) NSUInteger searchGeneration;
@property(nonatomic) BOOL searching, resolving;
@end

@implementation ModInstallViewController

- (void)viewDidLoad {
    [super viewDidLoad];

    self.title = localize(@"mod.title.browse", nil);
    self.searchController = [[UISearchController alloc] initWithSearchResultsController:nil];
    self.searchController.searchResultsUpdater = self;
    self.searchController.obscuresBackgroundDuringPresentation = NO;
    self.navigationItem.searchController = self.searchController;
    self.navigationItem.hidesSearchBarWhenScrolling = NO;
    self.modrinth = [ModrinthAPI new];
    [self updateSearchResults];
}

#pragma mark Search

- (void)loadSearchResultsWithPrevList:(BOOL)prevList {
    // The next page belongs to the query of the current list, not to what is being typed
    NSString *query = prevList ? self.query : self.searchController.searchBar.text ?: @"";
    if (prevList ? self.searching || !query : [self.query isEqualToString:query]) {
        return;
    }
    self.query = query;
    self.searching = YES;
    NSUInteger generation = ++self.searchGeneration;
    [self updateLoadingState];

    NSDictionary *filters = @{
        @"isModpack": @(NO),
        @"name": query,
        @"mcVersion": self.target[@"mcVersion"],
        @"loaders": [ModResolver apiLoadersForTarget:self.target]
    };
    NSMutableArray *previous = prevList ? self.list.mutableCopy : nil;
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
        // One instance per search, so a stale search cannot overwrite the state of a newer one
        ModrinthAPI *api = [ModrinthAPI new];
        NSMutableArray *result = [api searchModWithFilters:filters previousPageResult:previous];
        dispatch_async(dispatch_get_main_queue(), ^{
            // A newer search has been started meanwhile
            if (generation != self.searchGeneration) return;
            self.searching = NO;
            [self updateLoadingState];
            if (result) {
                self.list = result;
                self.reachedLastPage = api.reachedLastPage;
                [self.tableView reloadData];
            } else {
                // Allow the same query to be retried
                if (!prevList) self.query = nil;
                showDialog(localize(@"Error", nil), api.lastError.localizedDescription);
            }
        });
    });
}

- (void)updateSearchResults {
    [self loadSearchResultsWithPrevList:NO];
}

- (void)updateSearchResultsForSearchController:(UISearchController *)searchController {
    [NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(updateSearchResults) object:nil];
    [self performSelector:@selector(updateSearchResults) withObject:nil afterDelay:0.5];
}

- (void)actionClose {
    // Also dismisses the search controller, if it is active
    [self.navigationController.presentingViewController dismissViewControllerAnimated:YES completion:nil];
}

- (void)updateLoadingState {
    if (self.searching || self.resolving) {
        UIActivityIndicatorView *indicator = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleMedium];
        self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithCustomView:indicator];
        [indicator startAnimating];
    } else {
        self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemClose target:self action:@selector(actionClose)];
    }
    self.navigationController.modalInPresentation = self.resolving;
    self.tableView.allowsSelection = !self.resolving;
}

#pragma mark Installation

- (void)resolveMod:(NSDictionary *)item {
    self.resolving = YES;
    [self updateLoadingState];
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
        NSString *errorString = nil;
        NSDictionary *plan = [self.modrinth planForMod:item[@"id"] target:self.target modsPath:self.modsPath errorString:&errorString];
        dispatch_async(dispatch_get_main_queue(), ^{
            self.resolving = NO;
            [self updateLoadingState];
            if (plan) {
                [self confirmPlan:plan title:item[@"title"]];
            } else {
                showDialog(localize(@"Error", nil), errorString);
            }
        });
    });
}

- (void)confirmPlan:(NSDictionary *)plan title:(NSString *)title {
    NSArray<NSDictionary *> *downloads = plan[@"downloads"];
    NSMutableArray<NSString *> *lines = [NSMutableArray new];
    for (NSDictionary *mod in downloads) {
        [lines addObject:[NSString stringWithFormat:@"%@ (%@)", mod[@"title"], mod[@"filename"]]];
    }
    if (downloads.count == 0) {
        [lines addObject:localize(@"mod.message.already_installed", nil)];
    } else if ([plan[@"present"] count] > 0) {
        [lines addObject:[NSString stringWithFormat:localize(@"mod.message.present", nil), [plan[@"present"] componentsJoinedByString:@", "]]];
    }
    [lines addObjectsFromArray:plan[@"warnings"]];

    UIAlertController *alert = [UIAlertController alertControllerWithTitle:downloads.count > 0 ? localize(@"mod.title.install", nil) : title
        message:[lines componentsJoinedByString:@"\n"]
        preferredStyle:UIAlertControllerStyleAlert];
    if (downloads.count > 0) {
        [alert addAction:[UIAlertAction actionWithTitle:localize(@"Cancel", nil) style:UIAlertActionStyleCancel handler:nil]];
        [alert addAction:[UIAlertAction actionWithTitle:localize(@"mod.button.install", nil) style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
            [self actionClose];
            [NSNotificationCenter.defaultCenter postNotificationName:@"InstallMods" object:self
                userInfo:@{@"mods": downloads, @"path": self.modsPath}];
        }]];
    } else {
        [alert addAction:[UIAlertAction actionWithTitle:localize(@"OK", nil) style:UIAlertActionStyleCancel handler:nil]];
    }

    // The search controller may be presented on top of us
    UIViewController *presenter = self;
    while (presenter.presentedViewController) {
        presenter = presenter.presentedViewController;
    }
    [presenter presentViewController:alert animated:YES completion:nil];
}

#pragma mark UITableViewDataSource

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
    return 1;
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    return [NSString stringWithFormat:@"%@ - %@ %@", self.profileName,
        [ModResolver displayNameForLoader:self.target[@"loader"]], self.target[@"mcVersion"]];
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return self.list.count;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"cell"];
    if (!cell) {
        cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"cell"];
        cell.detailTextLabel.numberOfLines = 2;
        cell.imageView.clipsToBounds = YES;
        cell.imageView.frame = CGRectMake(0, 0, 40, 40);
        cell.imageView.isSizeFixed = YES;
    }

    NSDictionary *item = self.list[indexPath.row];
    cell.textLabel.text = item[@"title"];
    cell.detailTextLabel.text = item[@"description"];
    UIImage *fallbackImage = [[UIImage imageNamed:@"DefaultProfile"] _imageWithSize:CGSizeMake(40, 40)];
    [cell.imageView setImageWithURL:[NSURL URLWithString:item[@"imageUrl"]] placeholderImage:fallbackImage];

    if (!self.reachedLastPage && indexPath.row == self.list.count-1) {
        [self loadSearchResultsWithPrevList:YES];
    }

    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:NO];
    if (!self.resolving) {
        [self resolveMod:self.list[indexPath.row]];
    }
}

@end
