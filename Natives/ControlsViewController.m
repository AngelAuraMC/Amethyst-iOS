#import "ControlsViewController.h"
#import "LauncherPreferences.h"
#import "customcontrols/CustomControlsUtils.h"

@implementation ControlsViewController

- (instancetype)init {
    return [super initWithStyle:UITableViewStyleInsetGrouped];
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"Controls";
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemDone target:self action:@selector(actionDone)];
}

- (void)actionDone {
    [self.presentingViewController dismissViewControllerAnimated:YES completion:nil];
}

- (NSArray<NSArray<NSString *> *> *)presets {
    return @[
        @[@"pocket", @"Pocket", @"Like Bedrock: move, jump, sneak, sprint"],
        @[@"simple", @"Simple", @"Only the basics"],
        @[@"building", @"Building", @"Adds break, place and pick block"],
        @[@"pvp", @"PvP", @"Adds hit, use, drop and swap hands"]
    ];
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView {
    return 3;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section {
    return section == 0 ? self.presets.count : 1;
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section {
    return @[@"Layout", @"Button strength", @"Customize"][section];
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath {
    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
    cell.detailTextLabel.numberOfLines = 0;
    if (indexPath.section == 0) {
        NSArray<NSString *> *preset = self.presets[indexPath.row];
        cell.textLabel.text = preset[1];
        cell.detailTextLabel.text = preset[2];
        BOOL selected = [getPrefObject(@"control.default_ctrl") isEqualToString:controlPresetFileName(preset[0])];
        cell.accessoryType = selected ? UITableViewCellAccessoryCheckmark : UITableViewCellAccessoryNone;
    } else if (indexPath.section == 1) {
        UISlider *slider = [UISlider new];
        slider.minimumValue = 20;
        slider.maximumValue = 100;
        slider.value = getPrefFloat(@"control.button_opacity");
        slider.accessibilityLabel = @"Button strength";
        slider.translatesAutoresizingMaskIntoConstraints = NO;
        [slider addTarget:self action:@selector(sliderChanged:) forControlEvents:UIControlEventValueChanged];
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
        [cell.contentView addSubview:slider];
        UILayoutGuide *margins = cell.contentView.layoutMarginsGuide;
        [NSLayoutConstraint activateConstraints:@[
            [slider.leadingAnchor constraintEqualToAnchor:margins.leadingAnchor],
            [slider.trailingAnchor constraintEqualToAnchor:margins.trailingAnchor],
            [slider.topAnchor constraintEqualToAnchor:margins.topAnchor],
            [slider.bottomAnchor constraintEqualToAnchor:margins.bottomAnchor]
        ]];
    } else {
        cell.textLabel.text = @"Move, resize and add buttons";
        cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    }
    return cell;
}

- (void)sliderChanged:(UISlider *)slider {
    setPrefObject(@"control.button_opacity", @((int)slider.value));
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath {
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if (indexPath.section == 0) {
        setPrefObject(@"control.default_ctrl", writeControlPreset(self.presets[indexPath.row][0]));
        [tableView reloadData];
    } else if (indexPath.section == 2) {
        void (^edit)(void) = self.editButtons;
        [self.presentingViewController dismissViewControllerAnimated:YES completion:edit];
    }
}

@end
