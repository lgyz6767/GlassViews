// GlassViews — 悬浮按钮 + 一键给任意视图铺液态玻璃
// 设计要点（相对 com.lgyz.pro 的重写）：
//   1. 全进程只有一个窗口、一个按钮、一个菜单；菜单是 toggle，再次点按钮或点背景必定关闭
//   2. 规则只有一份（全局），不按应用分开；设置页也只维护这一份
//   3. 玻璃直接走 LiquidGlass 的 LGGlassView，不依赖 liquidass
//   4. 热路径（didMoveToWindow 之类）一律不挂钩子，只在 App 激活和手动操作时扫一次
#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import <substrate.h>
#import <notify.h>

static NSString * const GVDomain = @"com.lgyz.glassviews";
static NSString * const GVReloadNote = @"com.lgyz.glassviews/Reload";

static const NSInteger GVMenuTag   = 0x475632;
static const NSInteger GVPickerTag = 0x475633;
static const NSInteger GVGlassTag  = 0x475634;
static const NSInteger GVToastTag  = 0x475635;

static void *kGVGlassKey = &kGVGlassKey;

static void GVPickStart(void);
static void GVApplyRulesEverywhere(void);

#pragma mark - 偏好读写

static id GVPreference(NSString *key, id fallback) {
    CFStringRef k = (__bridge CFStringRef)key;
    CFStringRef d = (__bridge CFStringRef)GVDomain;
    CFPreferencesAppSynchronize(d);
    CFPropertyListRef v = CFPreferencesCopyAppValue(k, d);
    if (!v) return fallback;
    return (__bridge_transfer id)v;
}

static BOOL GVBool(NSString *key, BOOL fallback) {
    id v = GVPreference(key, nil);
    return [v isKindOfClass:NSNumber.class] ? [v boolValue] : fallback;
}

static CGFloat GVFloat(NSString *key, CGFloat fallback) {
    id v = GVPreference(key, nil);
    return [v isKindOfClass:NSNumber.class] ? [v doubleValue] : fallback;
}

static void GVSetPreference(NSString *key, id value) {
    CFStringRef k = (__bridge CFStringRef)key;
    CFStringRef d = (__bridge CFStringRef)GVDomain;
    CFPreferencesSetAppValue(k, (__bridge CFPropertyListRef)value, d);
    CFPreferencesAppSynchronize(d);
}

static NSArray<NSDictionary *> *GVLoadRules(void) {
    id v = GVPreference(@"rules", nil);
    if (![v isKindOfClass:NSArray.class]) return @[];
    NSMutableArray *out = [NSMutableArray array];
    for (id item in (NSArray *)v) {
        if ([item isKindOfClass:NSDictionary.class] && [item[@"class"] isKindOfClass:NSString.class]) {
            [out addObject:item];
        } else if ([item isKindOfClass:NSString.class]) {
            [out addObject:@{ @"class": item }];
        }
    }
    return out;
}

static void GVSaveRules(NSArray<NSDictionary *> *rules) {
    GVSetPreference(@"rules", rules ?: @[]);
    notify_post(GVReloadNote.UTF8String);
}

static BOOL GVRuleExists(NSString *cls) {
    for (NSDictionary *r in GVLoadRules()) {
        if ([r[@"class"] isEqualToString:cls]) return YES;
    }
    return NO;
}

#pragma mark - 玻璃

// LiquidGlass 引擎的私有类：LGGlassView / LGGlassEffect，靠运行时探测，引擎不在就静默跳过。
static UIView *GVCreateEngine(void) {
    Class viewClass = NSClassFromString(@"LGGlassView");
    if (!viewClass) return nil;

    id effect = nil;
    Class effectClass = NSClassFromString(@"LGGlassEffect");
    if ([effectClass respondsToSelector:@selector(regular)]) {
        effect = ((id (*)(id, SEL))objc_msgSend)(effectClass, @selector(regular));
    } else if ([effectClass respondsToSelector:@selector(clear)]) {
        effect = ((id (*)(id, SEL))objc_msgSend)(effectClass, @selector(clear));
    }

    UIView *engine = nil;
    if (effect && [viewClass instancesRespondToSelector:@selector(initWithEffect:)]) {
        engine = ((id (*)(id, SEL, id))objc_msgSend)([viewClass alloc], @selector(initWithEffect:), effect);
    }
    if (!engine && [viewClass instancesRespondToSelector:@selector(initWithFrame:)]) {
        engine = ((id (*)(id, SEL, CGRect))objc_msgSend)([viewClass alloc], @selector(initWithFrame:), CGRectZero);
    }
    return engine;
}

static void GVApplyGlass(UIView *host, CGFloat radius) {
    if (!host) return;
    if (objc_getAssociatedObject(host, kGVGlassKey)) return;
    if (!NSClassFromString(@"LGGlassView")) return;

    UIView *engine = GVCreateEngine();
    if (!engine) return;

    CGFloat r = radius > 0 ? radius : (host.layer.cornerRadius > 0 ? host.layer.cornerRadius : 14.0);
    if ([engine respondsToSelector:@selector(setCornerRadius:)]) {
        ((void (*)(id, SEL, CGFloat))objc_msgSend)(engine, @selector(setCornerRadius:), r);
    }
    if ([engine respondsToSelector:@selector(setInteractive:)]) {
        ((void (*)(id, SEL, BOOL))objc_msgSend)(engine, @selector(setInteractive:), NO);
    }
    engine.tag = GVGlassTag;
    engine.frame = host.bounds;
    engine.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    engine.userInteractionEnabled = NO;
    engine.backgroundColor = UIColor.clearColor;
    engine.opaque = NO;

    [host insertSubview:engine atIndex:0];
    objc_setAssociatedObject(host, kGVGlassKey, engine, OBJC_ASSOCIATION_RETAIN_NONATOMIC);

    if ([engine respondsToSelector:@selector(updateCompositor)]) {
        ((void (*)(id, SEL))objc_msgSend)(engine, @selector(updateCompositor));
    }
    if ([engine respondsToSelector:@selector(updateMaterial)]) {
        ((void (*)(id, SEL))objc_msgSend)(engine, @selector(updateMaterial));
    }
}

static NSInteger GVVisitBudget = 0;

static void GVApplyRulesInView(UIView *view, NSArray<NSDictionary *> *rules, NSInteger depth) {
    if (!view || depth > 14 || GVVisitBudget <= 0) return;
    GVVisitBudget--;

    NSString *cls = NSStringFromClass([view class]);
    for (NSDictionary *rule in rules) {
        NSString *name = rule[@"class"];
        if (![name isKindOfClass:NSString.class] || name.length == 0) continue;
        if (![cls isEqualToString:name] && ![cls hasPrefix:name]) continue;
        CGFloat radius = [rule[@"radius"] isKindOfClass:NSNumber.class] ? [rule[@"radius"] doubleValue] : 0;
        GVApplyGlass(view, radius);
        break;
    }

    for (UIView *sub in view.subviews) {
        GVApplyRulesInView(sub, rules, depth + 1);
    }
}

static void GVApplyRulesEverywhere(void) {
    if (!GVBool(@"enabled", YES)) return;
    NSArray *rules = GVLoadRules();
    if (rules.count == 0) return;

    GVVisitBudget = 6000;
    for (UIWindow *window in UIApplication.sharedApplication.windows) {
        if (window.hidden || window.alpha < 0.01) continue;
        GVApplyRulesInView(window, rules, 0);
    }
}

#pragma mark - 轻提示

static void GVToast(NSString *text) {
    dispatch_async(dispatch_get_main_queue(), ^{
        UIWindow *window = nil;
        for (UIWindow *w in UIApplication.sharedApplication.windows) {
            if (w.windowLevel >= UIWindowLevelAlert) { window = w; break; }
        }
        if (!window) window = UIApplication.sharedApplication.keyWindow;
        if (!window) return;

        UILabel *label = (UILabel *)[window viewWithTag:GVToastTag];
        if (!label) {
            label = [UILabel new];
            label.tag = GVToastTag;
            label.font = [UIFont systemFontOfSize:13 weight:UIFontWeightMedium];
            label.textColor = UIColor.whiteColor;
            label.textAlignment = NSTextAlignmentCenter;
            label.backgroundColor = [UIColor colorWithWhite:0 alpha:0.72];
            label.layer.cornerRadius = 14;
            label.layer.masksToBounds = YES;
            label.numberOfLines = 2;
            label.userInteractionEnabled = NO;
            [window addSubview:label];
        }
        label.text = text;
        CGSize size = [label sizeThatFits:CGSizeMake(300, 100)];
        CGRect frame = label.frame;
        frame.size = CGSizeMake(size.width + 32, size.height + 18);
        frame.origin = CGPointMake((window.bounds.size.width - frame.size.width) / 2.0,
                                   window.bounds.size.height - frame.size.height - 120);
        label.frame = frame;
        label.alpha = 1;
        label.layer.transform = CATransform3DIdentity;

        [UIView animateWithDuration:0.25 delay:1.6 options:UIViewAnimationOptionCurveEaseIn
                         animations:^{ label.alpha = 0; } completion:nil];
    });
}

#pragma mark - 玻璃窗口

@interface GVWindow : UIWindow
@end

@implementation GVWindow

// 只有按钮/菜单/拾取层接触摸，其余位置一律穿透回 App，避免挡住系统手势
- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    UIView *hit = [super hitTest:point withEvent:event];
    if (!hit) return nil;
    UIViewController *root = self.rootViewController;
    if (hit == self || hit == root.view) return nil;
    if (hit.tag == GVToastTag) return nil;
    return hit;
}

@end

#pragma mark - 悬浮按钮

@interface GVMenuView : UIView
+ (void)toggleInWindow:(UIWindow *)window;
+ (void)closeIfPresent;
@end

@interface GVButton : UIView
@property (nonatomic, weak) GVWindow *hostWindow;
@end

@implementation GVButton {
    UIVisualEffectView *_blur;
    UIImageView *_icon;
}

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (!self) return nil;

    self.backgroundColor = [UIColor clearColor];
    self.layer.cornerRadius = frame.size.width / 2.0;
    self.layer.masksToBounds = NO;
    self.layer.shadowColor = UIColor.blackColor.CGColor;
    self.layer.shadowOpacity = 0.25;
    self.layer.shadowRadius = 8;
    self.layer.shadowOffset = CGSizeMake(0, 3);

    UIBlurEffect *effect = [UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemUltraThinMaterialDark];
    _blur = [[UIVisualEffectView alloc] initWithEffect:effect];
    _blur.frame = self.bounds;
    _blur.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    _blur.userInteractionEnabled = NO;
    _blur.layer.cornerRadius = frame.size.width / 2.0;
    _blur.layer.masksToBounds = YES;
    [self addSubview:_blur];

    _icon = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"drop.fill"]];
    _icon.tintColor = UIColor.whiteColor;
    _icon.contentMode = UIViewContentModeScaleAspectFit;
    _icon.userInteractionEnabled = NO;
    [self addSubview:_icon];

    UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(handlePan:)];
    [self addGestureRecognizer:pan];

    UITapGestureRecognizer *tap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(handleTap)];
    [self addGestureRecognizer:tap];

    return self;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    _icon.frame = CGRectInset(self.bounds, self.bounds.size.width * 0.28, self.bounds.size.height * 0.28);
}

- (void)handleTap {
    if (self.hostWindow) [GVMenuView toggleInWindow:self.hostWindow];
}

- (void)handlePan:(UIPanGestureRecognizer *)pan {
    UIView *parent = self.superview;
    if (!parent) return;

    CGPoint translation = [pan translationInView:parent];
    CGPoint center = CGPointMake(self.center.x + translation.x, self.center.y + translation.y);
    [pan setTranslation:CGPointZero inView:parent];

    CGFloat half = self.bounds.size.width / 2.0;
    center.x = MAX(half + 4, MIN(parent.bounds.size.width - half - 4, center.x));
    center.y = MAX(half + 40, MIN(parent.bounds.size.height - half - 40, center.y));
    self.center = center;

    if (pan.state == UIGestureRecognizerStateEnded || pan.state == UIGestureRecognizerStateCancelled) {
        CGSize size = parent.bounds.size;
        if (size.width > 0 && size.height > 0) {
            GVSetPreference(@"posX", @(center.x / size.width));
            GVSetPreference(@"posY", @(center.y / size.height));
        }
    }
}

@end

#pragma mark - 菜单

@implementation GVMenuView {
    UIView *_backdrop;
    UIVisualEffectView *_panel;
    BOOL _closing;
}

static GVMenuView *sMenu = nil;

+ (void)closeIfPresent {
    GVMenuView *menu = sMenu;
    sMenu = nil;
    if (!menu) return;
    [menu removeFromSuperview];
}

+ (void)toggleInWindow:(GVWindow *)window {
    if (sMenu) { [GVMenuView closeIfPresent]; return; }
    if (!window) return;

    UIViewController *root = window.rootViewController;
    if (!root) return;

    CGRect bounds = root.view.bounds;
    GVMenuView *menu = [[GVMenuView alloc] initWithFrame:bounds];
    menu.tag = GVMenuTag;
    [root.view addSubview:menu];
    sMenu = menu;
}

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (!self) return nil;

    self.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;

    _backdrop = [[UIView alloc] initWithFrame:self.bounds];
    _backdrop.backgroundColor = [UIColor colorWithWhite:0 alpha:0.18];
    _backdrop.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [_backdrop addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(dismiss)]];
    [self addSubview:_backdrop];

    CGFloat width = MIN(300, self.bounds.size.width - 56);
    UIVisualEffectView *panel = [[UIVisualEffectView alloc] initWithEffect:
        [UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemMaterialDark]];
    panel.tag = GVMenuTag;
    panel.layer.cornerRadius = 22;
    panel.layer.cornerCurve = kCACornerCurveContinuous;
    panel.layer.masksToBounds = YES;
    panel.frame = CGRectMake((self.bounds.size.width - width) / 2.0,
                             (self.bounds.size.height - 260) / 2.0, width, 260);
    panel.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin | UIViewAutoresizingFlexibleRightMargin |
                             UIViewAutoresizingFlexibleTopMargin | UIViewAutoresizingFlexibleBottomMargin;
    _panel = panel;
    [self addSubview:panel];

    UILabel *title = [UILabel new];
    title.text = @"Glass Views";
    title.font = [UIFont systemFontOfSize:15 weight:UIFontWeightSemibold];
    title.textColor = [UIColor colorWithWhite:1 alpha:0.95];
    title.textAlignment = NSTextAlignmentCenter;
    title.frame = CGRectMake(0, 16, width, 20);
    [panel.contentView addSubview:title];

    NSUInteger count = GVLoadRules().count;
    NSArray *titles = @[ @"拾取视图（点哪铺哪）",
                         [NSString stringWithFormat:@"全局规则：%lu 条", (unsigned long)count],
                         @"清空全部规则",
                         @"关闭菜单" ];
    SEL actions[4] = { @selector(beginPick), @selector(showRules), @selector(clearRules), @selector(dismiss) };

    CGFloat top = 52;
    CGFloat rowHeight = 46;
    for (NSInteger i = 0; i < (NSInteger)titles.count; i++) {
        UIButton *row = [UIButton buttonWithType:UIButtonTypeSystem];
        row.frame = CGRectMake(12, top + i * rowHeight, width - 24, rowHeight - 6);
        [row setTitle:titles[i] forState:UIControlStateNormal];
        [row setTitleColor:(i == 3 ? [UIColor colorWithWhite:1 alpha:0.55] : UIColor.whiteColor)
                  forState:UIControlStateNormal];
        row.titleLabel.font = [UIFont systemFontOfSize:15 weight:(i == 3 ? UIFontWeightRegular : UIFontWeightMedium)];
        row.contentHorizontalAlignment = UIControlContentHorizontalAlignmentLeft;
        row.contentEdgeInsets = UIEdgeInsetsMake(0, 14, 0, 14);
        row.backgroundColor = [UIColor colorWithWhite:1 alpha:0.08];
        row.layer.cornerRadius = 12;
        row.layer.cornerCurve = kCACornerCurveContinuous;
        [row addTarget:self action:actions[i] forControlEvents:UIControlEventTouchUpInside];
        [panel.contentView addSubview:row];
    }

    // 入场动画
    self.alpha = 0;
    panel.transform = CGAffineTransformMakeScale(0.94, 0.94);
    [UIView animateWithDuration:0.18 animations:^{
        self.alpha = 1;
        panel.transform = CGAffineTransformIdentity;
    }];

    return self;
}

- (void)dismiss {
    if (_closing) return;
    _closing = YES;
    if (sMenu == self) sMenu = nil;
    [UIView animateWithDuration:0.16 animations:^{
        self.alpha = 0;
        self->_panel.transform = CGAffineTransformMakeScale(0.96, 0.96);
    } completion:^(BOOL finished) {
        [self removeFromSuperview];
    }];
}

- (void)showRules {
    NSArray *rules = GVLoadRules();
    NSMutableArray *lines = [NSMutableArray array];
    for (NSDictionary *r in rules) {
        [lines addObject:r[@"class"] ?: @"?"];
    }
    NSString *message = lines.count ? [lines componentsJoinedByString:@"\n"] : @"还没有规则";
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"全局规则"
                                                                   message:message
                                                            preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"好" style:UIAlertActionStyleCancel handler:nil]];
    UIViewController *top = [self gv_topmostViewController];
    [top presentViewController:alert animated:YES completion:nil];
}

- (void)clearRules {
    GVSaveRules(@[]);
    GVToast(@"规则已清空");
    [self dismiss];
}

- (void)beginPick {
    [self dismiss];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.18 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        GVPickStart();
    });
}

- (UIViewController *)gv_topmostViewController {
    UIViewController *vc = self.window.rootViewController;
    while (vc.presentedViewController) vc = vc.presentedViewController;
    return vc ?: self.window.rootViewController;
}

@end

#pragma mark - 拾取视图

@interface GVPickerView : UIView
@end

@implementation GVPickerView

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (!self) return nil;
    self.tag = GVPickerTag;
    self.backgroundColor = [UIColor colorWithWhite:0 alpha:0.06];
    self.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;

    UILabel *hint = [UILabel new];
    hint.text = @"点击要铺玻璃的视图（轻点空白处取消）";
    hint.font = [UIFont systemFontOfSize:13 weight:UIFontWeightMedium];
    hint.textColor = UIColor.whiteColor;
    hint.textAlignment = NSTextAlignmentCenter;
    hint.backgroundColor = [UIColor colorWithWhite:0 alpha:0.6];
    hint.layer.cornerRadius = 12;
    hint.layer.masksToBounds = YES;
    hint.frame = CGRectMake(20, frame.size.height - 110, frame.size.width - 40, 34);
    hint.autoresizingMask = UIViewAutoresizingFlexibleTopMargin | UIViewAutoresizingFlexibleWidth;
    [self addSubview:hint];
    return self;
}

- (void)touchesBegan:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {}

- (void)touchesEnded:(NSSet<UITouch *> *)touches withEvent:(UIEvent *)event {
    UITouch *touch = touches.anyObject;
    CGPoint point = [touch locationInView:self];
    UIView *target = [self gv_targetAtPoint:point];

    [self removeFromSuperview];

    if (!target) {
        GVToast(@"没取到视图");
        return;
    }

    NSString *cls = NSStringFromClass([target class]);
    if (!cls.length) {
        GVToast(@"取不到类名");
        return;
    }

    if (!GVRuleExists(cls)) {
        NSMutableArray *rules = [GVLoadRules() mutableCopy];
        [rules addObject:@{ @"class": cls }];
        GVSaveRules(rules);
    }
    GVApplyGlass(target, target.layer.cornerRadius);
    UIImpactFeedbackGenerator *feedback = [[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight];
    [feedback impactOccurred];
    GVToast([NSString stringWithFormat:@"已铺：%@", cls]);
}

// 在自己盖住屏幕的情况下，向底下的真实窗口做一次几何命中
- (UIView *)gv_targetAtPoint:(CGPoint)point {
    UIView *result = nil;
    BOOL previous = self.hidden;
    self.hidden = YES;

    for (UIWindow *window in UIApplication.sharedApplication.windows) {
        if (window == self.window) continue;
        if (window.hidden || window.alpha < 0.01) continue;
        if (window.windowLevel > UIWindowLevelStatusBar + 1) continue;
        CGPoint converted = [window convertPoint:point fromView:self];
        UIView *hit = [window hitTest:converted withEvent:nil];
        if (hit && hit.tag != GVPickerTag) { result = hit; break; }
    }

    self.hidden = previous;
    return result;
}

@end

static void GVPickStart(void) {
    UIWindow *host = nil;
    for (UIWindow *w in UIApplication.sharedApplication.windows) {
        if ([w isKindOfClass:[GVWindow class]]) { host = w; break; }
    }
    if (!host || !host.rootViewController) return;

    GVPickerView *picker = [[GVPickerView alloc] initWithFrame:host.rootViewController.view.bounds];
    [host.rootViewController.view addSubview:picker];
}

#pragma mark - 窗口与按钮的生命周期

static GVWindow *sWindow = nil;
static GVButton *sButton = nil;
static BOOL sScheduled = NO;

static BOOL GVShouldShowInThisProcess(void) {
    if (!GVBool(@"enabled", YES)) return NO;
    NSString *process = NSProcessInfo.processInfo.processName;
    if ([process isEqualToString:@"SpringBoard"]) {
        return GVBool(@"showInSpringBoard", YES);
    }
    return YES;
}

static void GVPlaceButton(void) {
    if (!sWindow || !sButton) return;
    UIView *parent = sButton.superview;
    if (!parent) return;

    CGFloat size = MAX(34.0, MIN(72.0, GVFloat(@"buttonSize", 48.0)));
    CGFloat x = GVFloat(@"posX", -1);
    CGFloat y = GVFloat(@"posY", -1);
    CGSize bounds = parent.bounds.size;
    if (bounds.width < 10 || bounds.height < 10) return;

    if (x < 0 || y < 0) {
        x = 0.92;
        y = 0.62;
    }
    sButton.bounds = CGRectMake(0, 0, size, size);
    sButton.layer.cornerRadius = size / 2.0;
    sButton.center = CGPointMake(bounds.width * x, bounds.height * y);
    [sButton setNeedsLayout];
}

static void GVEnsureButton(const char *why) {
    if (!GVShouldShowInThisProcess()) {
        if (sButton) sButton.hidden = YES;
        return;
    }

    UIWindow *keyWindow = nil;
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
    keyWindow = UIApplication.sharedApplication.keyWindow;
#pragma clang diagnostic pop
    if (!keyWindow) {
        for (UIWindow *w in UIApplication.sharedApplication.windows) {
            if (!w.hidden && w.windowLevel <= UIWindowLevelNormal + 1 && w.bounds.size.width > 100) {
                keyWindow = w;
                break;
            }
        }
    }
    UIWindowScene *scene = keyWindow.windowScene;
    if (!scene && UIApplication.sharedApplication.connectedScenes.count) {
        for (UIScene *s in UIApplication.sharedApplication.connectedScenes) {
            if ([s isKindOfClass:UIWindowScene.class]) { scene = (UIWindowScene *)s; break; }
        }
    }
    if (!scene) return;

    if (!sWindow) {
        sWindow = [[GVWindow alloc] initWithWindowScene:scene];
        sWindow.frame = scene.coordinateSpace.bounds;
        sWindow.windowLevel = UIWindowLevelAlert + 5;
        sWindow.backgroundColor = UIColor.clearColor;
        sWindow.hidden = NO;
        sWindow.rootViewController = [UIViewController new];
        sWindow.rootViewController.view.backgroundColor = UIColor.clearColor;
        sWindow.rootViewController.view.userInteractionEnabled = YES;
        NSLog(@"[GlassViews] 创建悬浮窗口（%s）", why ?: "");
    } else if (sWindow.windowScene != scene) {
        sWindow.windowScene = scene;
    }

    sWindow.hidden = NO;

    if (!sButton) {
        sButton = [[GVButton alloc] initWithFrame:CGRectMake(0, 0, 48, 48)];
        sButton.hostWindow = sWindow;
    }
    if (sButton.superview != sWindow.rootViewController.view) {
        [sWindow.rootViewController.view addSubview:sButton];
    }
    sButton.hidden = NO;
    [sWindow.rootViewController.view bringSubviewToFront:sButton];
    GVPlaceButton();
}

static void GVScheduleEnsure(void) {
    if (sScheduled) return;
    sScheduled = YES;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.35 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        sScheduled = NO;
        GVEnsureButton("延迟");
        GVApplyRulesEverywhere();
    });
}

static void GVPreferencesChanged(CFNotificationCenterRef center, void *observer, CFStringRef name,
                                 const void *object, CFDictionaryRef userInfo) {
    dispatch_async(dispatch_get_main_queue(), ^{
        GVMenuView *menu = (GVMenuView *)[sWindow.rootViewController.view viewWithTag:GVMenuTag];
        (void)menu;
        [GVMenuView closeIfPresent];
        GVEnsureButton("偏好变更");
        GVApplyRulesEverywhere();
    });
}

static void GVAppDidBecomeActive(void) {
    GVScheduleEnsure();
}

__attribute__((constructor))
static void GVInit(void) {
    NSLog(@"[GlassViews] 载入 %@", NSProcessInfo.processInfo.processName);

    CFNotificationCenterAddObserver(CFNotificationCenterGetDarwinNotifyCenter(), NULL,
                                    GVPreferencesChanged, (__bridge CFStringRef)GVReloadNote,
                                    NULL, CFNotificationSuspensionBehaviorDeliverImmediately);

    [[NSNotificationCenter defaultCenter] addObserverForName:UIApplicationDidBecomeActiveNotification
                                                      object:nil queue:[NSOperationQueue mainQueue]
                                                  usingBlock:^(NSNotification *note) {
        GVAppDidBecomeActive();
    }];
    [[NSNotificationCenter defaultCenter] addObserverForName:UIApplicationDidFinishLaunchingNotification
                                                      object:nil queue:[NSOperationQueue mainQueue]
                                                  usingBlock:^(NSNotification *note) {
        GVScheduleEnsure();
    }];

    if (UIApplication.sharedApplication) {
        GVScheduleEnsure();
    }
}
