#import "GVListController.h"
#import <Preferences/PSSpecifier.h>
#import <notify.h>

static NSString * const GVDomain = @"com.lgyz.glassviews";
static NSString * const GVReloadNote = @"com.lgyz.glassviews/Reload";

@implementation GVListController

- (id)readPreferenceValue:(PSSpecifier *)specifier {
    NSString *key = [specifier propertyForKey:@"key"];
    CFPropertyListRef value = CFPreferencesCopyAppValue((__bridge CFStringRef)key,
                                                        (__bridge CFStringRef)GVDomain);
    if (!value) return [specifier propertyForKey:@"default"];
    return (__bridge_transfer id)value;
}

- (void)setPreferenceValue:(id)value specifier:(PSSpecifier *)specifier {
    NSString *key = [specifier propertyForKey:@"key"];
    CFPreferencesSetAppValue((__bridge CFStringRef)key,
                             (__bridge CFPropertyListRef)value,
                             (__bridge CFStringRef)GVDomain);
    CFPreferencesAppSynchronize((__bridge CFStringRef)GVDomain);
    notify_post(GVReloadNote.UTF8String);
    [super setPreferenceValue:value specifier:specifier];
}

- (NSArray<NSDictionary *> *)rules {
    CFPropertyListRef value = CFPreferencesCopyAppValue(CFSTR("rules"), (__bridge CFStringRef)GVDomain);
    NSArray *array = (__bridge_transfer NSArray *)value;
    if (![array isKindOfClass:NSArray.class]) return @[];
    NSMutableArray *out = [NSMutableArray array];
    for (id item in array) {
        if ([item isKindOfClass:NSDictionary.class] && [item[@"class"] isKindOfClass:NSString.class]) {
            [out addObject:item];
        }
    }
    return out;
}

- (void)saveRules:(NSArray<NSDictionary *> *)rules {
    CFPreferencesSetAppValue(CFSTR("rules"), (__bridge CFPropertyListRef)(rules ?: @[]),
                             (__bridge CFStringRef)GVDomain);
    CFPreferencesAppSynchronize((__bridge CFStringRef)GVDomain);
    notify_post(GVReloadNote.UTF8String);
    [self reloadSpecifiers];
}

- (NSArray *)specifiers {
    if (!_specifiers) {
        NSMutableArray *specs = [NSMutableArray array];

        PSSpecifier *info = [PSSpecifier groupSpecifierWithName:@"总开关"];
        [info setProperty:@"关掉后悬浮按钮和已铺的玻璃都不再工作，respring 后完全恢复原样。"
                   forKey:@"footerText"];
        [specs addObject:info];

        PSSpecifier *enabled = [PSSpecifier preferenceSpecifierNamed:@"启用"
                                                              target:self
                                                                 set:@selector(setPreferenceValue:specifier:)
                                                                 get:@selector(readPreferenceValue:)
                                                              detail:nil
                                                                cell:PSSwitchCell
                                                                edit:nil];
        [enabled setProperty:@"enabled" forKey:@"key"];
        [enabled setProperty:@YES forKey:@"default"];
        [specs addObject:enabled];

        PSSpecifier *sb = [PSSpecifier preferenceSpecifierNamed:@"在桌面显示按钮"
                                                         target:self
                                                            set:@selector(setPreferenceValue:specifier:)
                                                            get:@selector(readPreferenceValue:)
                                                         detail:nil
                                                           cell:PSSwitchCell
                                                           edit:nil];
        [sb setProperty:@"showInSpringBoard" forKey:@"key"];
        [sb setProperty:@YES forKey:@"default"];
        [specs addObject:sb];

        PSSpecifier *buttonGroup = [PSSpecifier groupSpecifierWithName:@"悬浮按钮"];
        [buttonGroup setProperty:@"拖动按钮可以改位置，位置会记住；这里只调大小。" forKey:@"footerText"];
        [specs addObject:buttonGroup];

        PSSpecifier *size = [PSSpecifier preferenceSpecifierNamed:@"按钮尺寸"
                                                           target:self
                                                              set:@selector(setPreferenceValue:specifier:)
                                                              get:@selector(readPreferenceValue:)
                                                           detail:nil
                                                             cell:PSSliderCell
                                                             edit:nil];
        [size setProperty:@"buttonSize" forKey:@"key"];
        [size setProperty:@48 forKey:@"default"];
        [size setProperty:@34 forKey:@"min"];
        [size setProperty:@72 forKey:@"max"];
        [specs addObject:size];

        PSSpecifier *reset = [PSSpecifier preferenceSpecifierNamed:@"恢复默认位置"
                                                            target:self
                                                               set:nil
                                                               get:nil
                                                            detail:nil
                                                              cell:PSButtonCell
                                                              edit:nil];
        [reset setProperty:@"resetPosition:" forKey:@"action"];
        [specs addObject:reset];

        PSSpecifier *rulesGroup = [PSSpecifier groupSpecifierWithName:@"全局规则（所有 App 共用一份）"];
        [rulesGroup setProperty:@"规则只按类名保存，不区分应用：加进来之后，任何 App 里出现这个类都会铺玻璃。点条目可以删除。"
                        forKey:@"footerText"];
        [specs addObject:rulesGroup];

        NSArray<NSDictionary *> *rules = [self rules];
        for (NSDictionary *rule in rules) {
            NSString *cls = rule[@"class"];
            PSSpecifier *row = [PSSpecifier preferenceSpecifierNamed:cls
                                                              target:self
                                                                 set:nil
                                                                 get:nil
                                                              detail:nil
                                                                cell:PSButtonCell
                                                                edit:nil];
            [row setProperty:@"deleteRule:" forKey:@"action"];
            [row setProperty:cls forKey:@"ruleClass"];
            [specs addObject:row];
        }

        PSSpecifier *add = [PSSpecifier preferenceSpecifierNamed:@"添加类名…"
                                                          target:self
                                                             set:nil
                                                             get:nil
                                                          detail:nil
                                                            cell:PSButtonCell
                                                            edit:nil];
        [add setProperty:@"addRule:" forKey:@"action"];
        [specs addObject:add];

        if (rules.count) {
            PSSpecifier *clear = [PSSpecifier preferenceSpecifierNamed:@"清空全部规则"
                                                                target:self
                                                                   set:nil
                                                                   get:nil
                                                                detail:nil
                                                                  cell:PSButtonCell
                                                                  edit:nil];
            [clear setProperty:@"clearRules:" forKey:@"action"];
            [specs addObject:clear];
        }

        PSSpecifier *about = [PSSpecifier groupSpecifierWithName:@""];
        [about setProperty:@"玻璃由 LiquidGlass（com.nya.liquidglass）渲染，没装的话按钮还在，但点了不会出玻璃。"
                    forKey:@"footerText"];
        [specs addObject:about];

        _specifiers = specs;
    }
    return _specifiers;
}

- (void)resetPosition:(PSSpecifier *)specifier {
    CFPreferencesSetAppValue(CFSTR("posX"), NULL, (__bridge CFStringRef)GVDomain);
    CFPreferencesSetAppValue(CFSTR("posY"), NULL, (__bridge CFStringRef)GVDomain);
    CFPreferencesAppSynchronize((__bridge CFStringRef)GVDomain);
    notify_post(GVReloadNote.UTF8String);
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"位置已重置"
                                                                   message:@"respring 或重启 App 后按钮回到右下角默认位置。"
                                                            preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"好" style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}

- (void)addRule:(PSSpecifier *)specifier {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"添加类名"
                                                                   message:@"填 Objective-C 类名，例如 UILabel、UIView、_UINavigationBarContentView"
                                                            preferredStyle:UIAlertControllerStyleAlert];
    [alert addTextFieldWithConfigurationHandler:^(UITextField *textField) {
        textField.placeholder = @"类名";
        textField.autocapitalizationType = UITextAutocapitalizationTypeNone;
        textField.autocorrectionType = UITextAutocorrectionTypeNo;
    }];
    [alert addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    [alert addAction:[UIAlertAction actionWithTitle:@"添加" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        NSString *cls = alert.textFields.firstObject.text;
        cls = [cls stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        if (cls.length == 0) return;
        NSMutableArray *rules = [[self rules] mutableCopy];
        for (NSDictionary *rule in rules) {
            if ([rule[@"class"] isEqualToString:cls]) return;
        }
        [rules addObject:@{ @"class": cls }];
        [self saveRules:rules];
    }]];
    [self presentViewController:alert animated:YES completion:nil];
}

- (void)deleteRule:(PSSpecifier *)specifier {
    NSString *cls = [specifier propertyForKey:@"ruleClass"];
    if (!cls.length) return;
    NSMutableArray *rules = [NSMutableArray array];
    for (NSDictionary *rule in [self rules]) {
        if (![rule[@"class"] isEqualToString:cls]) [rules addObject:rule];
    }
    [self saveRules:rules];
}

- (void)clearRules:(PSSpecifier *)specifier {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"清空全部规则？"
                                                                   message:@"这会把所有 App 的规则一起删掉。"
                                                            preferredStyle:UIAlertControllerStyleActionSheet];
    [alert addAction:[UIAlertAction actionWithTitle:@"清空" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *action) {
        [self saveRules:@[]];
    }]];
    [alert addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    alert.popoverPresentationController.sourceView = self.view;
    alert.popoverPresentationController.sourceRect = self.view.bounds;
    [self presentViewController:alert animated:YES completion:nil];
}

@end
