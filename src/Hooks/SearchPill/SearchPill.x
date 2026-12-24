#import "../HookHelpers.h"
#import <objc/message.h>

// With Liquid Glass and the vertical tab rail, X drops Explore's search field from
// its bar: search hides behind an icon in the side strip or the ⋯ menu. A floating
// glass bar at the bottom (like the reply bar on posts) stands in for the field
// whenever it isn't on screen, and taps X's own field to open search.

static char BHTSearchPillKey;

// Explore's search field: X sets it as the screen's title view.
static UIView* BHTSearchTitleView(UIViewController* controller) {
    static Class staticBar, searchBar;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        staticBar = NSClassFromString(@"TTSStaticSearchBarView");
        searchBar = NSClassFromString(@"_TtC15TwitterSearchV29SearchBar");
    });
    UIView* title = controller.navigationItem.titleView;
    if ((staticBar && [title isKindOfClass:staticBar]) || (searchBar && [title isKindOfClass:searchBar])) return title;
    return nil;
}

static void BHTOpenSearch(UIViewController* controller) {
    UIView* title = BHTSearchTitleView(controller);
    // TTSStaticSearchBarView opens search on handleTap; the newer search bar focuses on handleFocusTap.
    for (NSString* name in @[@"handleTap", @"handleFocusTap"]) {
        SEL selector = NSSelectorFromString(name);
        if ([title respondsToSelector:selector]) {
            ((void (*)(id, SEL))objc_msgSend)(title, selector);
            return;
        }
    }
}

static UIButton* BHTMakeSearchPill(UIViewController* controller, UIView* title) {
    UIButtonConfiguration* config = nil;
    SEL glass = NSSelectorFromString(@"glassButtonConfiguration"); // iOS 26
    if ([UIButtonConfiguration respondsToSelector:glass]) {
        config = ((UIButtonConfiguration * (*)(id, SEL)) objc_msgSend)(UIButtonConfiguration.class, glass);
    } else {
        config = [UIButtonConfiguration filledButtonConfiguration];
        config.baseBackgroundColor = UIColor.secondarySystemBackgroundColor;
    }
    NSString* placeholder = [title respondsToSelector:@selector(placeholder)] ? [(id)title placeholder] : nil;
    config.title = placeholder.length ? placeholder : @"Search";
    config.image = [UIImage systemImageNamed:@"magnifyingglass"];
    config.imagePadding = 10.0;
    config.baseForegroundColor = UIColor.secondaryLabelColor;
    config.cornerStyle = UIButtonConfigurationCornerStyleCapsule;
    config.contentInsets = NSDirectionalEdgeInsetsMake(0, 20, 0, 20);
    UIButton* pill = [UIButton buttonWithConfiguration:config primaryAction:nil];
    pill.contentHorizontalAlignment = UIControlContentHorizontalAlignmentLeading;
    pill.accessibilityTraits |= UIAccessibilityTraitSearchField;
    __weak UIViewController* weakController = controller;
    [pill addAction:[UIAction actionWithHandler:^(UIAction* action) {
              BHTOpenSearch(weakController);
          }]
        forControlEvents:UIControlEventTouchUpInside];
    return pill;
}

static void BHTUpdateSearchPill(UIViewController* controller) {
    UIView* view = controller.viewIfLoaded;
    UIWindow* window = view.window;
    UIButton* pill = objc_getAssociatedObject(controller, &BHTSearchPillKey);
    UIView* title = NFBLiquidGlassEnabled() && window ? BHTSearchTitleView(controller) : nil;
    // Only stand in while X isn't showing the field itself.
    if (!title || (title.window && !title.hidden && title.alpha > 0.01)) {
        pill.hidden = YES;
        return;
    }
    if (!pill) {
        pill = BHTMakeSearchPill(controller, title);
        objc_setAssociatedObject(controller, &BHTSearchPillKey, pill, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (pill.superview != view) [view addSubview:pill];
    [view bringSubviewToFront:pill];
    pill.hidden = NO;
    // Window safe area: clear of the side strip and home indicator, but not of X's
    // own bottom insets for its floating bar. ponytail: 50pt tall, 16pt margins, 4pt above
    // the home indicator, matched by eye to the reply bar; tune on device.
    UIEdgeInsets safe = window.safeAreaInsets;
    CGRect area = CGRectMake(safe.left + 16.0, 0, CGRectGetWidth(window.bounds) - safe.left - safe.right - 32.0,
                             CGRectGetHeight(window.bounds) - MAX(safe.bottom, 12.0) - 4.0);
    area = CGRectIntersection([view convertRect:area fromView:nil], CGRectInset(view.bounds, 16.0, 0));
    if (CGRectIsNull(area)) return;
    pill.frame = CGRectMake(CGRectGetMinX(area), CGRectGetMaxY(area) - 50.0, CGRectGetWidth(area), 50.0);
}

%hook UIViewController

- (void)viewDidLayoutSubviews {
    %orig;
    BHTUpdateSearchPill((UIViewController*)self);
}

- (void)viewDidAppear:(BOOL)animated {
    %orig;
    BHTUpdateSearchPill((UIViewController*)self);
    // X can drop or restore the field just after the screen appears.
    __weak UIViewController* weakSelf = (UIViewController*)self;
    dispatch_async(dispatch_get_main_queue(), ^{
        BHTUpdateSearchPill(weakSelf);
    });
}

%end
