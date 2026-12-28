#import "ObsidiaTheme.h"

UIColor* obsidiaAccent(void) {
    return [UIColor colorWithRed:47/255.0 green:72/255.0 blue:232/255.0 alpha:1];
}

UIColor* obsidiaBackground(void) {
    return [UIColor colorWithRed:0.055 green:0.063 blue:0.09 alpha:1];
}

UIColor* obsidiaCard(void) {
    return [UIColor colorWithRed:0.11 green:0.12 blue:0.17 alpha:0.92];
}

void obsidiaApplyTheme(UIWindow *window) {
    window.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
    // Lighter than the accent so text stays readable on navy
    window.tintColor = [UIColor colorWithRed:0.52 green:0.62 blue:1 alpha:1];
    UITableView.appearance.backgroundColor = obsidiaBackground();
    UITableViewCell.appearance.backgroundColor = obsidiaCard();
    UISwitch.appearance.onTintColor = obsidiaAccent();
}
