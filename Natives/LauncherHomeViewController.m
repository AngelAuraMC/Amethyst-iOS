#import "AFNetworking.h"
#import "ControlsViewController.h"
#import "installer/ModManagerViewController.h"
#import "LauncherHomeViewController.h"
#import "LauncherMenuViewController.h"
#import "LauncherNavigationController.h"
#import "LauncherPreferences.h"
#import "LauncherPreferencesViewController.h"
#import "LauncherProfileEditorViewController.h"
#import "LauncherProfilesViewController.h"
#import "PLProfiles.h"
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wunguarded-availability-new"
#import "UIImageView+AFNetworking.h"
#pragma clang diagnostic pop
#import "installer/modpack/ModResolver.h"
#import "utils.h"

// Version artwork comes from Mojang's own launcher feed at run time
static NSString *const kContentHost = @"https://launchercontent.mojang.com";
static NSDictionary<NSString *, NSString *> *artworkURLs;

static UIColor *accentColor(void) {
    return [UIColor colorWithRed:47/255.0 green:72/255.0 blue:232/255.0 alpha:1];
}

@interface LauncherHomeViewController ()
@property(nonatomic) UIImageView *heroView;
@property(nonatomic) CAGradientLayer *shade;
@property(nonatomic) UILabel *titleLabel, *subtitleLabel;
@property(nonatomic) UIButton *launchButton, *accountButton;
@property(nonatomic) UIStackView *cardStack;
@property(nonatomic) UIScrollView *cardScroll;
@property(nonatomic) NSArray<NSLayoutConstraint *> *wideConstraints, *narrowConstraints;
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
    [button addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
    [button.widthAnchor constraintEqualToConstant:36].active = YES;
    [button.heightAnchor constraintEqualToConstant:36].active = YES;
    return button;
}

- (UIButton *)tabWithTitle:(NSString *)title selected:(BOOL)selected action:(SEL)action {
    UIButton *button = [UIButton buttonWithType:UIButtonTypeSystem];
    [button setTitle:title forState:UIControlStateNormal];
    button.titleLabel.font = [UIFont systemFontOfSize:15 weight:UIFontWeightSemibold];
    button.tintColor = selected ? UIColor.whiteColor : [UIColor colorWithWhite:1 alpha:0.55];
    if (action) {
        [button addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
    }
    return button;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    self.view.backgroundColor = [UIColor colorWithRed:0.055 green:0.063 blue:0.09 alpha:1];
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

    UIStackView *tabs = [[UIStackView alloc] initWithArrangedSubviews:@[
        [self tabWithTitle:@"Home" selected:YES action:nil],
        [self tabWithTitle:@"Versions" selected:NO action:@selector(actionVersions)],
        [self tabWithTitle:@"Mods" selected:NO action:@selector(actionBrowse)],
        [self tabWithTitle:@"Controls" selected:NO action:@selector(actionControls)]
    ]];
    tabs.spacing = 20;

    self.accountButton = [self buttonWithSymbol:@"person.crop.circle" action:@selector(actionAccount:)];
    UIStackView *icons = [[UIStackView alloc] initWithArrangedSubviews:@[
        [self buttonWithSymbol:@"gearshape" action:@selector(actionSettings)],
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
    self.launchButton.backgroundColor = accentColor();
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
    [nav setToolbarHidden:!nav.isBusy animated:animated];
    [PLProfiles updateCurrent];
    [self reloadContent];
}

- (void)viewWillDisappear:(BOOL)animated {
    [super viewWillDisappear:animated];
    [self.navigationController setNavigationBarHidden:NO animated:animated];
    [self.navigationController setToolbarHidden:NO animated:animated];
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

    self.heroView.image = nil;
    NSURL *heroURL = [self artworkForVersion:version];
    if (heroURL) {
        [self.heroView setImageWithURL:heroURL];
    } else {
        [self.heroView cancelImageDownloadTask];
    }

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
            card.layer.borderColor = accentColor().CGColor;
        }

        UIImageView *art = [UIImageView new];
        art.contentMode = UIViewContentModeScaleAspectFill;
        NSURL *artURL = [self artworkForVersion:cardVersion];
        if (artURL) [art setImageWithURL:artURL];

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

- (void)actionVersions {
    [self.navigationController pushViewController:[LauncherProfilesViewController new] animated:YES];
}

- (void)actionBrowse {
    if (getenv("DEMO_LOCK")) return;
    [ModManagerViewController presentFrom:self];
}

- (void)actionControls {
    ControlsViewController *vc = [ControlsViewController new];
    __weak UINavigationController *nav = self.navigationController;
    vc.editButtons = ^{
        [nav performSelector:@selector(enterCustomControls)];
    };
    [self presentViewController:[[UINavigationController alloc] initWithRootViewController:vc] animated:YES completion:nil];
}

- (void)actionSettings {
    [self.navigationController pushViewController:[LauncherPreferencesViewController new] animated:YES];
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
