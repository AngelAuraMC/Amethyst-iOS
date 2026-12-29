#import "AFNetworking.h"
#import "ControlsViewController.h"
#import "installer/ModManagerViewController.h"
#import "ObsidiaTheme.h"
#import "LauncherHomeViewController.h"
#import "LauncherMenuViewController.h"
#import "LauncherNavigationController.h"
#import "LauncherPreferences.h"
#import "LauncherPreferencesViewController.h"
#import "LauncherProfileEditorViewController.h"
#import "LauncherProfilesViewController.h"
#import "PLProfiles.h"
#import "installer/modpack/ModResolver.h"
#import "utils.h"

// Version artwork comes from Mojang's own launcher feed at run time
static NSString *const kContentHost = @"https://launchercontent.mojang.com";
static NSDictionary<NSString *, NSString *> *artworkURLs;

// Pictures are kept on disk so the home screen looks the same offline
static NSString *artworkCachePath(NSURL *url) {
    NSString *caches = NSSearchPathForDirectoriesInDomains(NSCachesDirectory, NSUserDomainMask, YES).firstObject;
    return [caches stringByAppendingPathComponent:[@"art-" stringByAppendingString:url.lastPathComponent]];
}

static void showArtwork(UIImageView *view, NSURL *url) {
    view.accessibilityIdentifier = url.absoluteString;
    UIImage *saved = url ? [UIImage imageWithContentsOfFile:artworkCachePath(url)] : nil;
    view.image = saved;
    if (!url || saved) return;
    [[NSURLSession.sharedSession dataTaskWithURL:url completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        UIImage *image = data ? [UIImage imageWithData:data] : nil;
        if (!image) return;
        [data writeToFile:artworkCachePath(url) atomically:YES];
        dispatch_async(dispatch_get_main_queue(), ^{
            // The view may want another picture by now
            if ([view.accessibilityIdentifier isEqualToString:url.absoluteString]) view.image = image;
        });
    }] resume];
}

@interface LauncherHomeViewController ()<UIGestureRecognizerDelegate>
@property(nonatomic) NSInteger tabIndex;
@property(nonatomic) UIImageView *heroView;
@property(nonatomic) CAGradientLayer *shade;
@property(nonatomic) UILabel *titleLabel, *subtitleLabel;
@property(nonatomic) UIButton *launchButton, *accountButton;
@property(nonatomic) UIStackView *cardStack;
@property(nonatomic) UIScrollView *cardScroll;
@property(nonatomic) NSArray<NSLayoutConstraint *> *wideConstraints, *narrowConstraints;
@property(nonatomic) NSArray<UIView *> *homeViews;
@property(nonatomic) NSArray<UIButton *> *tabButtons;
@property(nonatomic) UIView *contentView, *dimView;
@property(nonatomic) UIButton *addButton, *settingsButton;
@property(nonatomic) UITableViewController *tab;
@end

@implementation LauncherHomeViewController

- (instancetype)init {
    self = [super init];
    self.title = @"Home";
    return self;
}

- (NSString *)imageName {
    return @"house";
}

#pragma mark - Layout

- (UIButton *)buttonWithSymbol:(NSString *)symbol action:(SEL)action {
    UIButton *button = [UIButton buttonWithType:UIButtonTypeSystem];
    [button setImage:[UIImage systemImageNamed:symbol] forState:UIControlStateNormal];
    button.tintColor = UIColor.whiteColor;
    if (action) {
        [button addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
    }
    [button.widthAnchor constraintEqualToConstant:36].active = YES;
    [button.heightAnchor constraintEqualToConstant:36].active = YES;
    return button;
}

- (UIButton *)tabWithTitle:(NSString *)title action:(SEL)action {
    UIButton *button = [UIButton buttonWithType:UIButtonTypeSystem];
    [button setTitle:title forState:UIControlStateNormal];
    button.titleLabel.font = [UIFont systemFontOfSize:15 weight:UIFontWeightSemibold];
    [button addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
    return button;
}

- (void)highlight:(UIButton *)selected {
    // NSNotFound on settings, which is not part of the swipe order
    self.tabIndex = [self.tabButtons indexOfObject:selected];
    for (UIButton *button in [self.tabButtons arrayByAddingObject:self.settingsButton]) {
        button.tintColor = button == selected ? UIColor.whiteColor : [UIColor colorWithWhite:1 alpha:0.55];
    }
}

// Shows a screen under the top bar, nil goes back to the home art
- (void)showTab:(UITableViewController *)tab {
    [self.tab willMoveToParentViewController:nil];
    [self.tab.view removeFromSuperview];
    [self.tab removeFromParentViewController];
    self.tab = tab;
    for (UIView *view in self.homeViews) {
        view.hidden = tab != nil;
    }
    self.contentView.hidden = self.dimView.hidden = !tab;
    self.addButton.hidden = YES;
    if (!tab) {
        [self reloadContent];
        return;
    }
    [self addChildViewController:tab];
    // Table screens replace their view while loading, so load before asking for it
    [tab loadViewIfNeeded];
    tab.tableView.backgroundColor = UIColor.clearColor;
    tab.view.frame = self.contentView.bounds;
    tab.view.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [self.contentView addSubview:tab.view];
    [tab didMoveToParentViewController:self];
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    self.view.backgroundColor = obsidiaBackground();
    self.view.clipsToBounds = YES;

    self.heroView = [UIImageView new];
    self.heroView.contentMode = UIViewContentModeScaleAspectFill;
    self.heroView.clipsToBounds = YES;
    [self.view addSubview:self.heroView];

    // Darken the top and bottom so the text stays readable over any artwork
    self.shade = [CAGradientLayer layer];
    self.shade.colors = @[
        (id)[UIColor colorWithRed:0.04 green:0.05 blue:0.09 alpha:0.85].CGColor,
        (id)[UIColor colorWithRed:0.04 green:0.05 blue:0.09 alpha:0.35].CGColor,
        (id)[UIColor colorWithRed:0.04 green:0.05 blue:0.09 alpha:0.92].CGColor
    ];
    self.shade.locations = @[@0, @0.4, @1];
    [self.view.layer insertSublayer:self.shade above:self.heroView.layer];

    UILabel *brand = [UILabel new];
    brand.text = @"OBSIDIA";
    brand.textColor = UIColor.whiteColor;
    brand.font = [UIFont systemFontOfSize:19 weight:UIFontWeightHeavy];
    [brand setContentCompressionResistancePriority:UILayoutPriorityDefaultLow forAxis:UILayoutConstraintAxisHorizontal];

    self.tabButtons = @[
        [self tabWithTitle:@"Home" action:@selector(actionHome)],
        [self tabWithTitle:@"Versions" action:@selector(actionVersions)],
        [self tabWithTitle:@"Mods" action:@selector(actionBrowse)],
        [self tabWithTitle:@"Controls" action:@selector(actionControls)]
    ];
    UIStackView *tabs = [[UIStackView alloc] initWithArrangedSubviews:self.tabButtons];
    tabs.spacing = 20;

    self.accountButton = [self buttonWithSymbol:@"person.crop.circle" action:@selector(actionAccount:)];
    self.settingsButton = [self buttonWithSymbol:@"gearshape" action:@selector(actionSettings)];
    // The "+" of the Versions tab, to create a new version
    self.addButton = [self buttonWithSymbol:@"plus" action:nil];
    self.addButton.showsMenuAsPrimaryAction = YES;
    self.addButton.hidden = YES;
    UIStackView *icons = [[UIStackView alloc] initWithArrangedSubviews:@[
        self.addButton,
        self.settingsButton,
        self.accountButton,
        [self buttonWithSymbol:@"line.3.horizontal" action:@selector(actionSidebar)]
    ]];
    icons.spacing = 4;

    self.titleLabel = [UILabel new];
    self.titleLabel.textColor = UIColor.whiteColor;
    self.titleLabel.font = [UIFont systemFontOfSize:40 weight:UIFontWeightBold];
    self.titleLabel.adjustsFontSizeToFitWidth = YES;
    self.titleLabel.minimumScaleFactor = 0.5;

    self.subtitleLabel = [UILabel new];
    self.subtitleLabel.textColor = [UIColor colorWithWhite:1 alpha:0.65];
    self.subtitleLabel.font = [UIFont systemFontOfSize:15 weight:UIFontWeightMedium];

    self.launchButton = [UIButton buttonWithType:UIButtonTypeSystem];
    [self.launchButton setTitle:@"Launch" forState:UIControlStateNormal];
    self.launchButton.titleLabel.font = [UIFont systemFontOfSize:17 weight:UIFontWeightSemibold];
    self.launchButton.tintColor = UIColor.whiteColor;
    self.launchButton.backgroundColor = obsidiaAccent();
    self.launchButton.layer.cornerRadius = 10;
    // Primary action, so the account picker can resume the launch
    [self.launchButton addTarget:self action:@selector(actionLaunch:) forControlEvents:UIControlEventPrimaryActionTriggered];

    UIButton *editButton = [self buttonWithSymbol:@"slider.horizontal.3" action:@selector(actionEdit)];

    self.cardScroll = [UIScrollView new];
    self.cardScroll.showsHorizontalScrollIndicator = NO;
    self.cardStack = [UIStackView new];
    self.cardStack.spacing = 12;
    self.cardStack.translatesAutoresizingMaskIntoConstraints = NO;
    [self.cardScroll addSubview:self.cardStack];

    for (UIView *view in @[brand, tabs, icons, self.titleLabel, self.subtitleLabel, self.launchButton, editButton, self.cardScroll]) {
        view.translatesAutoresizingMaskIntoConstraints = NO;
        [self.view addSubview:view];
    }

    UILayoutGuide *safe = self.view.safeAreaLayoutGuide;
    // On a narrow (portrait) screen the tabs move under the name
    NSLayoutConstraint *tabsCentered = [tabs.centerXAnchor constraintEqualToAnchor:safe.centerXAnchor];
    tabsCentered.priority = UILayoutPriorityDefaultHigh;
    self.wideConstraints = @[
        tabsCentered,
        [tabs.centerYAnchor constraintEqualToAnchor:icons.centerYAnchor],
    ];
    self.narrowConstraints = @[
        [tabs.leadingAnchor constraintEqualToAnchor:brand.leadingAnchor],
        [tabs.topAnchor constraintEqualToAnchor:icons.bottomAnchor constant:8],
    ];

    NSLayoutConstraint *cardHeight = [self.cardScroll.heightAnchor constraintEqualToAnchor:safe.heightAnchor multiplier:0.28];
    cardHeight.priority = UILayoutPriorityDefaultHigh;

    [NSLayoutConstraint activateConstraints:@[
        [icons.topAnchor constraintEqualToAnchor:safe.topAnchor constant:8],
        [icons.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor constant:-16],
        [brand.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor constant:20],
        [brand.centerYAnchor constraintEqualToAnchor:icons.centerYAnchor],

        [self.cardScroll.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor constant:20],
        [self.cardScroll.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor constant:-16],
        [self.cardScroll.bottomAnchor constraintEqualToAnchor:safe.bottomAnchor constant:-8],
        cardHeight,
        [self.cardScroll.heightAnchor constraintLessThanOrEqualToConstant:150],
        [self.cardStack.leadingAnchor constraintEqualToAnchor:self.cardScroll.contentLayoutGuide.leadingAnchor],
        [self.cardStack.trailingAnchor constraintEqualToAnchor:self.cardScroll.contentLayoutGuide.trailingAnchor],
        [self.cardStack.topAnchor constraintEqualToAnchor:self.cardScroll.contentLayoutGuide.topAnchor],
        [self.cardStack.bottomAnchor constraintEqualToAnchor:self.cardScroll.contentLayoutGuide.bottomAnchor],
        [self.cardStack.heightAnchor constraintEqualToAnchor:self.cardScroll.frameLayoutGuide.heightAnchor],

        [self.launchButton.leadingAnchor constraintEqualToAnchor:brand.leadingAnchor],
        [self.launchButton.bottomAnchor constraintEqualToAnchor:self.cardScroll.topAnchor constant:-16],
        [self.launchButton.widthAnchor constraintEqualToConstant:130],
        [self.launchButton.heightAnchor constraintEqualToConstant:42],
        [editButton.leadingAnchor constraintEqualToAnchor:self.launchButton.trailingAnchor constant:10],
        [editButton.centerYAnchor constraintEqualToAnchor:self.launchButton.centerYAnchor],

        [self.subtitleLabel.leadingAnchor constraintEqualToAnchor:brand.leadingAnchor],
        [self.subtitleLabel.trailingAnchor constraintLessThanOrEqualToAnchor:safe.trailingAnchor constant:-20],
        [self.subtitleLabel.bottomAnchor constraintEqualToAnchor:self.launchButton.topAnchor constant:-10],
        [self.titleLabel.leadingAnchor constraintEqualToAnchor:brand.leadingAnchor],
        [self.titleLabel.trailingAnchor constraintLessThanOrEqualToAnchor:safe.trailingAnchor constant:-20],
        [self.titleLabel.bottomAnchor constraintEqualToAnchor:self.subtitleLabel.topAnchor constant:-2]
    ]];

    // Tab screens sit under the top bar, over a darkened picture
    self.dimView = [UIView new];
    self.dimView.backgroundColor = [obsidiaBackground() colorWithAlphaComponent:0.7];
    self.dimView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    self.dimView.frame = self.view.bounds;
    self.dimView.hidden = YES;
    [self.view insertSubview:self.dimView aboveSubview:self.heroView];
    self.contentView = [UIView new];
    self.contentView.translatesAutoresizingMaskIntoConstraints = NO;
    self.contentView.clipsToBounds = YES;
    self.contentView.hidden = YES;
    [self.view addSubview:self.contentView];
    NSLayoutConstraint *contentTop = [self.contentView.topAnchor constraintEqualToAnchor:icons.bottomAnchor constant:8];
    contentTop.priority = UILayoutPriorityDefaultHigh;
    [NSLayoutConstraint activateConstraints:@[
        contentTop,
        [self.contentView.topAnchor constraintGreaterThanOrEqualToAnchor:tabs.bottomAnchor constant:8],
        [self.contentView.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor],
        [self.contentView.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor],
        [self.contentView.bottomAnchor constraintEqualToAnchor:safe.bottomAnchor]
    ]];

    self.homeViews = @[self.titleLabel, self.subtitleLabel, self.launchButton, editButton, self.cardScroll];
    [self highlight:self.tabButtons[0]];
    for (NSNumber *direction in @[@(UISwipeGestureRecognizerDirectionLeft), @(UISwipeGestureRecognizerDirectionRight)]) {
        UISwipeGestureRecognizer *swipe = [[UISwipeGestureRecognizer alloc] initWithTarget:self action:@selector(swiped:)];
        swipe.direction = direction.unsignedIntegerValue;
        swipe.delegate = self;
        [self.view addGestureRecognizer:swipe];
    }
    [self fetchArtwork];
}

- (void)viewWillLayoutSubviews {
    [super viewWillLayoutSubviews];
    BOOL narrow = self.view.safeAreaLayoutGuide.layoutFrame.size.width < 700;
    [NSLayoutConstraint deactivateConstraints:narrow ? self.wideConstraints : self.narrowConstraints];
    [NSLayoutConstraint activateConstraints:narrow ? self.narrowConstraints : self.wideConstraints];
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    self.heroView.frame = self.view.bounds;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    self.shade.frame = self.view.bounds;
    [CATransaction commit];
}

- (void)viewWillAppear:(BOOL)animated {
    [super viewWillAppear:animated];
    LauncherNavigationController *nav = (id)self.navigationController;
    [nav setNavigationBarHidden:YES animated:animated];
    // Otherwise a swipe to the right pulls out the sidebar; its button still works
    self.splitViewController.presentsWithGesture = NO;
    [nav setToolbarHidden:!nav.isBusy animated:animated];
    [PLProfiles updateCurrent];
    [self reloadContent];
    [self.tab.tableView reloadData];
}

- (void)viewWillDisappear:(BOOL)animated {
    [super viewWillDisappear:animated];
    self.splitViewController.presentsWithGesture = YES;
    [self.navigationController setNavigationBarHidden:NO animated:animated];
    [self.navigationController setToolbarHidden:NO animated:animated];
}

#pragma mark - Swiping between tabs

- (void)swiped:(UISwipeGestureRecognizer *)swipe {
    BOOL forward = swipe.direction == UISwipeGestureRecognizerDirectionLeft;
    NSInteger next = self.tabIndex + (forward ? 1 : -1);
    if (self.tabIndex == NSNotFound || next < 0 || next >= self.tabButtons.count) return;
    NSInteger before = self.tabIndex;
    [self.tabButtons[next] sendActionsForControlEvents:UIControlEventTouchUpInside];
    if (self.tabIndex == before) return;

    // The new screen slides in from the side the finger is moving away from
    NSArray<UIView *> *incoming = self.tab ? @[self.contentView] : self.homeViews;
    CGAffineTransform start = CGAffineTransformMakeTranslation((forward ? 0.35 : -0.35) * self.view.bounds.size.width, 0);
    for (UIView *view in incoming) {
        view.transform = start;
        view.alpha = 0;
    }
    [UIView animateWithDuration:0.25 delay:0 options:UIViewAnimationOptionCurveEaseOut | UIViewAnimationOptionAllowUserInteraction animations:^{
        for (UIView *view in incoming) {
            view.transform = CGAffineTransformIdentity;
            view.alpha = 1;
        }
    } completion:nil];
}

// Leave the gesture alone where a sideways drag already means something
- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gesture shouldReceiveTouch:(UITouch *)touch {
    BOOL left = ((UISwipeGestureRecognizer *)gesture).direction == UISwipeGestureRecognizerDirectionLeft;
    for (UIView *view = touch.view; view && view != self.view; view = view.superview) {
        if ([view isKindOfClass:UISlider.class] || [view isKindOfClass:UISwitch.class]) return NO;
        if (view == self.cardScroll && self.cardScroll.contentSize.width > self.cardScroll.bounds.size.width) return NO;
        // Swiping a row to the left deletes it
        if (left && [view isKindOfClass:UITableViewCell.class]) {
            UITableView *table = self.tab.tableView;
            NSIndexPath *path = [table indexPathForCell:(UITableViewCell *)view];
            if (path && [table.delegate respondsToSelector:@selector(tableView:editingStyleForRowAtIndexPath:)] &&
                [table.delegate tableView:table editingStyleForRowAtIndexPath:path] == UITableViewCellEditingStyleDelete) return NO;
        }
    }
    return YES;
}

#pragma mark - Content

- (NSString *)gameVersionForProfile:(NSDictionary *)profile loader:(NSString **)loader {
    NSString *versionId = profile[@"lastVersionId"] ?: @"";
    if ([versionId isEqualToString:@"latest-release"] || [versionId isEqualToString:@"latest-snapshot"]) {
        NSDictionary *latest = getPrefObject(@"internal.latest_version");
        NSString *key = [versionId isEqualToString:@"latest-release"] ? @"release" : @"snapshot";
        *loader = @"Vanilla";
        return [latest isKindOfClass:NSDictionary.class] && latest[key] ? latest[key] : @"Latest";
    }

    NSString *jsonPath = [NSString stringWithFormat:@"%1$s/versions/%2$@/%2$@.json", getenv("GAME_DIR"), versionId];
    NSDictionary *json = parseJSONFromFile(jsonPath);
    NSDictionary *target = [ModResolver targetForVersionId:versionId versionJSON:json[@"NSErrorObject"] ? nil : json];
    if (target) {
        NSDictionary *names = @{@"fabric": @"Fabric", @"quilt": @"Quilt", @"forge": @"Forge", @"neoforge": @"NeoForge"};
        *loader = names[target[@"loader"]];
        return target[@"mcVersion"];
    }
    *loader = @"Vanilla";
    return versionId;
}

- (void)fetchArtwork {
    if (artworkURLs) return;
    // Last list seen, used until (or unless) a newer one arrives
    artworkURLs = [NSUserDefaults.standardUserDefaults dictionaryForKey:@"obsidia.artwork"];
    [self reloadContent];
    __weak LauncherHomeViewController *weakSelf = self;
    AFHTTPSessionManager *manager = [AFHTTPSessionManager manager];
    [manager GET:[kContentHost stringByAppendingString:@"/v2/javaPatchNotes.json"] parameters:nil headers:nil progress:nil
    success:^(NSURLSessionTask *task, NSDictionary *response) {
        NSMutableDictionary *urls = [NSMutableDictionary new];
        for (NSDictionary *entry in response[@"entries"]) {
            NSString *version = entry[@"version"], *path = entry[@"image"][@"url"];
            if (version && path) {
                urls[version] = [kContentHost stringByAppendingString:path];
            }
        }
        artworkURLs = urls;
        [NSUserDefaults.standardUserDefaults setObject:urls forKey:@"obsidia.artwork"];
        [weakSelf reloadContent];
    } failure:^(NSURLSessionTask *task, NSError *error) {
        NSLog(@"[Home] Could not load version artwork: %@", error.localizedDescription);
    }];
}

// A patch release without its own picture uses its major version's
- (NSURL *)artworkForVersion:(NSString *)version {
    NSString *url = artworkURLs[version];
    NSArray *parts = [version componentsSeparatedByString:@"."];
    if (!url && parts.count > 2) {
        url = artworkURLs[[[parts subarrayWithRange:NSMakeRange(0, 2)] componentsJoinedByString:@"."]];
    }
    return url ? [NSURL URLWithString:url] : nil;
}

- (UIControl *)cardWithTitle:(NSString *)title {
    UIControl *card = [UIControl new];
    card.backgroundColor = [UIColor colorWithRed:0.11 green:0.12 blue:0.17 alpha:1];
    card.layer.cornerRadius = 12;
    card.clipsToBounds = YES;
    card.accessibilityLabel = title;
    card.isAccessibilityElement = YES;
    card.accessibilityTraits = UIAccessibilityTraitButton;
    return card;
}

- (void)reloadContent {
    if (!self.isViewLoaded) return;
    NSDictionary *selected = PLProfiles.current.selectedProfile;
    NSString *loader;
    NSString *version = [self gameVersionForProfile:selected loader:&loader];
    self.titleLabel.text = [NSString stringWithFormat:@"%@ %@", version, loader];
    self.subtitleLabel.text = PLProfiles.current.selectedProfileName;

    showArtwork(self.heroView, [self artworkForVersion:version]);

    [self.cardStack.arrangedSubviews makeObjectsPerformSelector:@selector(removeFromSuperview)];
    for (NSString *name in [PLProfiles.current.profiles.allKeys sortedArrayUsingSelector:@selector(localizedStandardCompare:)]) {
        NSString *cardLoader;
        NSString *cardVersion = [self gameVersionForProfile:PLProfiles.current.profiles[name] loader:&cardLoader];
        NSString *title = [NSString stringWithFormat:@"%@ %@", cardVersion, cardLoader];

        UIControl *card = [self cardWithTitle:[NSString stringWithFormat:@"%@, %@", name, title]];
        card.accessibilityIdentifier = name;
        [card addTarget:self action:@selector(actionSelect:) forControlEvents:UIControlEventTouchUpInside];
        if ([name isEqualToString:PLProfiles.current.selectedProfileName]) {
            card.layer.borderWidth = 2.5;
            card.layer.borderColor = obsidiaAccent().CGColor;
        }

        UIImageView *art = [UIImageView new];
        art.contentMode = UIViewContentModeScaleAspectFill;
        showArtwork(art, [self artworkForVersion:cardVersion]);

        UILabel *label = [UILabel new];
        label.text = title;
        label.textColor = UIColor.whiteColor;
        label.font = [UIFont systemFontOfSize:15 weight:UIFontWeightBold];
        label.adjustsFontSizeToFitWidth = YES;
        label.minimumScaleFactor = 0.6;
        label.shadowColor = [UIColor colorWithWhite:0 alpha:0.9];
        label.shadowOffset = CGSizeMake(0, 1);

        for (UIView *view in @[art, label]) {
            view.translatesAutoresizingMaskIntoConstraints = NO;
            [card addSubview:view];
        }
        [NSLayoutConstraint activateConstraints:@[
            [art.topAnchor constraintEqualToAnchor:card.topAnchor],
            [art.bottomAnchor constraintEqualToAnchor:card.bottomAnchor],
            [art.leadingAnchor constraintEqualToAnchor:card.leadingAnchor],
            [art.trailingAnchor constraintEqualToAnchor:card.trailingAnchor],
            [label.leadingAnchor constraintEqualToAnchor:card.leadingAnchor constant:12],
            [label.trailingAnchor constraintLessThanOrEqualToAnchor:card.trailingAnchor constant:-12],
            [label.bottomAnchor constraintEqualToAnchor:card.bottomAnchor constant:-10]
        ]];
        [self.cardStack addArrangedSubview:card];
        [card.widthAnchor constraintEqualToAnchor:card.heightAnchor multiplier:1.5].active = YES;
    }

    UIControl *more = [self cardWithTitle:@"All versions"];
    [more addTarget:self action:@selector(actionVersions) forControlEvents:UIControlEventTouchUpInside];
    UIImageView *grid = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"square.grid.3x3.fill"]];
    grid.tintColor = UIColor.whiteColor;
    grid.translatesAutoresizingMaskIntoConstraints = NO;
    [more addSubview:grid];
    [grid.centerXAnchor constraintEqualToAnchor:more.centerXAnchor].active = YES;
    [grid.centerYAnchor constraintEqualToAnchor:more.centerYAnchor].active = YES;
    [self.cardStack addArrangedSubview:more];
    [more.widthAnchor constraintEqualToAnchor:more.heightAnchor multiplier:0.65].active = YES;
}

#pragma mark - Actions

- (void)actionSelect:(UIControl *)card {
    [(LauncherNavigationController *)self.navigationController selectProfileNamed:card.accessibilityIdentifier];
    [self reloadContent];
}

- (void)actionLaunch:(UIButton *)sender {
    [(LauncherNavigationController *)self.navigationController launchSelectedProfileFrom:sender];
}

- (void)actionEdit {
    NSMutableDictionary *profile = PLProfiles.current.selectedProfile;
    if (!profile) return;
    LauncherProfileEditorViewController *vc = [LauncherProfileEditorViewController new];
    vc.profile = profile.mutableCopy;
    [self presentViewController:[[UINavigationController alloc] initWithRootViewController:vc] animated:YES completion:nil];
}

- (void)actionHome {
    [self highlight:self.tabButtons[0]];
    [self showTab:nil];
}

- (void)actionVersions {
    [self highlight:self.tabButtons[1]];
    LauncherProfilesViewController *vc = [LauncherProfilesViewController new];
    [self showTab:vc];
    self.addButton.menu = [(UIBarButtonItem *)[vc valueForKey:@"createButtonItem"] menu];
    self.addButton.hidden = !self.addButton.menu;
}

- (void)actionBrowse {
    if (getenv("DEMO_LOCK")) return;
    [self highlight:self.tabButtons[2]];
    [self showTab:[ModManagerViewController tabController]];
}

- (void)actionControls {
    [self highlight:self.tabButtons[3]];
    ControlsViewController *vc = [ControlsViewController new];
    __weak UINavigationController *nav = self.navigationController;
    vc.editButtons = ^{
        [nav performSelector:@selector(enterCustomControls)];
    };
    [self showTab:vc];
}

- (void)actionSettings {
    [self highlight:self.settingsButton];
    [self showTab:(id)[LauncherPreferencesViewController new]];
}

- (void)actionAccount:(UIButton *)sender {
    [sidebarViewController selectAccount:sender];
}

- (void)actionSidebar {
    [UIView animateWithDuration:0.25 animations:^{
        self.splitViewController.preferredDisplayMode = UISplitViewControllerDisplayModeOneOverSecondary;
    }];
}

@end
