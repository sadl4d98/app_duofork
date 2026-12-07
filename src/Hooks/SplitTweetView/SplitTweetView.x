#import "SplitTweetView.h"

@protocol BHTSplitAppNavigation <NSObject>
- (id)appNavigation;
- (UIViewController*)currentPanelNavigationController;
@end

@interface T1TabbedAppNavigationViewController (BHTSplitTweet)
@property (nonatomic, readonly) UINavigationController* currentTabNavigationController;
@end

@interface BHTSplitTweetState () <UIGestureRecognizerDelegate>
@end

@implementation BHTSplitTweetHostController

- (instancetype)initWithContent:(UIViewController*)content detail:(UINavigationController*)detail {
    self = [super initWithNibName:nil bundle:nil];
    if (self) {
        _content = content;
        _detail = detail;
    }
    return self;
}

- (BOOL)hasRoomForDetail {
    // Should only be true for macOS, iPads, and unfolded iPhone Duo.
    return self.isViewLoaded && self.view.window && CGRectGetWidth(self.view.bounds) >= 800.0;
}

// For a host `width` wide: where the columns end, and the left column's width.
// Like iPhone Duo apps, the split sits on the screen's centre line (the hinge).
// The columns run to the edge, under X's own vertical tab rail.
// Sets the column's untransformed frame. Setting `frame` while the back swipe's
// translation is applied offsets the column by that translation, so a layout pass
// mid-swipe made it jump left over the timeline.
static void BHTPlaceColumn(UIView* column, CGRect frame) {
    column.bounds = (CGRect){column.bounds.origin, frame.size};
    column.center = CGPointMake(CGRectGetMidX(frame), CGRectGetMidY(frame));
}

- (CGFloat)columnsEndForWidth:(CGFloat)width leftWidth:(CGFloat*)leftWidth {
    UIView* view = self.viewIfLoaded;
    UIWindow* window = view.window;
    CGFloat divider = 1.0 / MAX(window.screen.scale, 1.0);
    CGFloat end = MAX(0.0, width);
    CGFloat hinge = floor(width / 2.0);
    // Only the current size maps onto the window; mid-rotation, assume the host fills it.
    if (window && fabs(width - CGRectGetWidth(view.bounds)) < 1.0) {
        hinge = floor(CGRectGetMidX(window.bounds) - [view convertPoint:CGPointZero toView:nil].x);
    }
    if (leftWidth) *leftWidth = MAX(0.0, MIN(hinge, end - divider));
    return end;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    [self addChildViewController:self.content];
    self.content.view.frame = self.view.bounds;
    [self.view addSubview:self.content.view];
    [self.content didMoveToParentViewController:self];
    self.divider = [UIView new];
    self.divider.backgroundColor = UIColor.separatorColor;
    self.divider.hidden = YES;
    [self.view addSubview:self.divider];
    self.view.clipsToBounds = YES;
}

- (void)setDetailVisible:(BOOL)visible {
    [self setDetailVisible:visible animated:NO completion:nil];
}

- (void)finishColumnAnimation {
    UIViewPropertyAnimator* animator = self.columnAnimator;
    if (animator.state == UIViewAnimatingStateActive) {
        [animator stopAnimation:NO];
        [animator finishAnimationAtPosition:UIViewAnimatingPositionEnd];
    }
}

- (void)setDetailVisible:(BOOL)visible animated:(BOOL)animated completion:(void (^)(void))completion {
    [self finishColumnAnimation];
    if (_detailVisible == visible) {
        if (completion) completion();
        return;
    }
    [self loadViewIfNeeded];
    [self.view layoutIfNeeded];
    BOOL animate = animated && self.appeared && self.view.window &&
                   !UIAccessibilityIsReduceMotionEnabled() && UIView.areAnimationsEnabled;
    BOOL forwardAppearance = self.appeared;
    if (visible) {
        [self addChildViewController:self.detail];
        if (forwardAppearance) {
            [self.detail beginAppearanceTransition:YES animated:animate];
        }
        CGFloat width = CGRectGetWidth(self.view.bounds);
        CGFloat left = 0.0;
        CGFloat end = [self columnsEndForWidth:width leftWidth:&left];
        CGFloat divider = 1.0 / MAX(self.view.window.screen.scale, 1.0);
        CGFloat detailWidth = MAX(0.0, end - left - divider);
        self.detail.view.frame = CGRectMake(width, 0, detailWidth, CGRectGetHeight(self.view.bounds));
        self.divider.frame = CGRectMake(width, 0, divider, CGRectGetHeight(self.view.bounds));
        [self.view addSubview:self.detail.view];
        [self.detail didMoveToParentViewController:self];
    } else {
        [self.detail willMoveToParentViewController:nil];
        if (forwardAppearance) {
            [self.detail beginAppearanceTransition:NO animated:animate];
        }
    }
    _detailVisible = visible;
    self.divider.hidden = NO;
    // Keep the actual detail controller attached until the closing animation ends
    __weak BHTSplitTweetHostController* weakSelf = self;
    void (^layout)(void) = ^{
        BHTSplitTweetHostController* host = weakSelf;
        [host.view setNeedsLayout];
        [host.view layoutIfNeeded];
        BHTLayoutTweetColumnChrome(host);
    };
    void (^finish)(UIViewAnimatingPosition) = ^(UIViewAnimatingPosition position) {
        BHTSplitTweetHostController* host = weakSelf;
        if (!host) return;
        if (host.edgeLink) {
            [host.edgeLink invalidate];
            host.edgeLink = nil;
            [host resizeTimelineTo:[host sizeForChildContentContainer:host.content
                                              withParentContainerSize:host.view.bounds.size]
                                       .width];
            [host.view setNeedsLayout];
            [host.view layoutIfNeeded];
        }
        host.columnAnimator = nil;
        if (!visible) {
            [host.detail.view removeFromSuperview];
            [host.detail removeFromParentViewController];
        }
        host.divider.hidden = !visible;
        if (forwardAppearance) [host.detail endAppearanceTransition];
        if (completion) completion();
        [BHTTweetState(host) scheduleUpdate];
    };
    if (animate) {
        // Critically damped: X's own split uses 0.75, whose overshoot made the
        // timeline visibly bounce as the column re-laid out on close.
        UISpringTimingParameters* timing = [[UISpringTimingParameters alloc] initWithDampingRatio:1.0];
        UIViewPropertyAnimator* animator = [[UIViewPropertyAnimator alloc]
            initWithDuration:CATransaction.animationDuration
            timingParameters:timing];
        self.columnAnimator = animator;
        [animator addAnimations:layout];
        [animator addCompletion:finish];
        // The timeline's width follows the sliding column's edge frame by frame, so X
        // re-lays it out smoothly (as in a window resize) instead of in one jump.
        self.edgeLink = [CADisplayLink displayLinkWithTarget:self selector:@selector(followColumnEdge)];
        [self.edgeLink addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];
        [animator startAnimation];
    } else {
        layout();
        finish(UIViewAnimatingPositionEnd);
    }
}

// Each open/close step: end the timeline where the sliding column is drawn.
// ponytail: steps of 8pt, since X re-lays the whole timeline out on every change.
- (void)followColumnEdge {
    CALayer* layer = self.detail.viewIfLoaded.layer;
    CALayer* shown = layer.presentationLayer ?: layer;
    if (!shown) return;
    CGFloat end = [self columnsEndForWidth:CGRectGetWidth(self.view.bounds) leftWidth:NULL];
    CGFloat divider = 1.0 / MAX(self.view.window.screen.scale, 1.0);
    CGFloat width = round(MIN(end, CGRectGetMinX(shown.frame) - divider));
    if (width > 0 && fabs(CGRectGetWidth(self.content.view.frame) - width) >= 8.0) [self resizeTimelineTo:width];
}

// Resizes the timeline now (not on the next pass, which drew a frame late) and keeps
// its top visible post where it was: posts change height with the width, which
// otherwise made the list drift up or down mid-resize.
- (void)resizeTimelineTo:(CGFloat)width {
    UIScrollView* list = BHTLargestScrollView(self.content.view);
    UITableView* table = [list isKindOfClass:UITableView.class] && !list.isTracking && !list.isDecelerating
                             ? (UITableView*)list
                             : nil;
    NSIndexPath* row = table.indexPathsForVisibleRows.firstObject;
    CGFloat before = row ? CGRectGetMinY([table rectForRowAtIndexPath:row]) - table.contentOffset.y : 0.0;
    CGRect frame = self.content.view.frame;
    frame.size.width = width;
    self.content.view.frame = frame;
    [BHTTweetColumnAppView(self) setNeedsLayout];
    [self.content.view layoutIfNeeded];
    if (!row || row.section >= table.numberOfSections || row.row >= [table numberOfRowsInSection:row.section]) return;
    CGFloat shift = CGRectGetMinY([table rectForRowAtIndexPath:row]) - table.contentOffset.y - before;
    if (fabs(shift) >= 0.5) table.contentOffset = CGPointMake(table.contentOffset.x, table.contentOffset.y + shift);
}

- (CGSize)sizeForChildContentContainer:(id<UIContentContainer>)container
               withParentContainerSize:(CGSize)parentSize {
    CGFloat leftWidth = 0.0;
    CGFloat end = [self columnsEndForWidth:parentSize.width leftWidth:&leftWidth];
    if (self.detailVisible && (container == self.content || container == self.detail)) {
        CGFloat dividerWidth = 1.0 / MAX(self.view.window.screen.scale, 1.0);
        CGFloat width = container == self.content ? leftWidth : MAX(0.0, end - leftWidth - dividerWidth);
        return CGSizeMake(width, parentSize.height);
    }
    return parentSize;
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    CGRect bounds = self.view.bounds;
    CGFloat dividerWidth = 1.0 / MAX(self.view.window.screen.scale, 1.0);
    CGSize contentSize = [self sizeForChildContentContainer:self.content
                                    withParentContainerSize:bounds.size];
    CGFloat leftWidth = contentSize.width;
    BOOL contentResized = !CGSizeEqualToSize(self.content.view.bounds.size, contentSize);
    // Mid open/close, followColumnEdge owns the timeline's width.
    CGFloat shownWidth = self.edgeLink ? CGRectGetWidth(self.content.view.frame) : leftWidth;
    self.content.view.frame = CGRectMake(0, 0, shownWidth, bounds.size.height);
    if (contentResized) {
        [self.content.view setNeedsLayout];
        [BHTTweetColumnAppView(self) setNeedsLayout];
    }
    if (self.detailVisible) {
        self.divider.frame = CGRectMake(leftWidth, 0, dividerWidth, bounds.size.height);
        CGFloat end = [self columnsEndForWidth:bounds.size.width leftWidth:NULL];
        BHTPlaceColumn(self.detail.view, CGRectMake(leftWidth + dividerWidth, 0,
                                                    MAX(0.0, end - leftWidth - dividerWidth), bounds.size.height));
    } else if (self.detail.parentViewController == self) {
        // Closing: slide the attached pane past the trailing edge.
        BHTPlaceColumn(self.detail.view, CGRectMake(bounds.size.width, 0, CGRectGetWidth(self.detail.view.bounds),
                                                    bounds.size.height));
        self.divider.frame = CGRectMake(bounds.size.width, 0, dividerWidth, bounds.size.height);
    }
    [BHTTweetState(self) scheduleUpdate];
}

- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    self.appeared = YES;
    [BHTTweetState(self) scheduleUpdate];
}

- (void)viewDidDisappear:(BOOL)animated {
    [super viewDidDisappear:animated];
    self.appeared = NO;
    [self finishColumnAnimation];
}

- (void)viewWillDisappear:(BOOL)animated {
    [self finishColumnAnimation];
    [super viewWillDisappear:animated];
}

- (void)viewWillTransitionToSize:(CGSize)size
       withTransitionCoordinator:(id<UIViewControllerTransitionCoordinator>)coordinator {
    [self finishColumnAnimation];
    [super viewWillTransitionToSize:size withTransitionCoordinator:coordinator];
}

- (UIViewController*)childViewControllerForStatusBarStyle {
    return self.content;
}

- (UIViewController*)childViewControllerForStatusBarHidden {
    return self.content;
}

@end

@implementation BHTSplitTweetState

- (UINavigationController*)currentPrimary {
    id delegate = self.split.delegate;
    id primary = nil;
    if ([delegate respondsToSelector:@selector(currentTabNavigationController)]) {
        primary = [delegate currentTabNavigationController];
    } else if ([delegate respondsToSelector:@selector(appNavigation)]) {
        id<BHTSplitAppNavigation> router = [(id<BHTSplitAppNavigation>)delegate appNavigation];
        if ([router respondsToSelector:@selector(currentPanelNavigationController)]) {
            primary = [router currentPanelNavigationController];
        }
    }
    return [primary isKindOfClass:UINavigationController.class] ? primary : nil;
}

- (BOOL)hasRoomForDetail {
    if (self.glassHost) {
        return [self.glassHost hasRoomForDetail];
    }
    T1AppSplitViewController* split = self.split;
    if (!split.isViewLoaded || !split.view.window) {
        return NO;
    }
    // Let X's code take over
    NSInteger mode = [split private_splitModeForSize:split.view.bounds.size
                              displayExtendedContent:YES
                                      displaySideBar:split.displaySideBar];
    return mode == 4 || mode == 5 || mode == 6;
}

- (void)setDetailVisible:(BOOL)visible {
    [self setDetailVisible:visible animated:NO];
}

- (void)setDetailVisible:(BOOL)visible animated:(BOOL)animated {
    if (self.glassHost) {
        [self.glassHost setDetailVisible:visible animated:animated completion:nil];
    } else {
        [self.split setDisplayExtendedContent:visible animated:animated && !UIAccessibilityIsReduceMotionEnabled()];
    }
}

- (void)setUpDetailColumn {
    UINavigationController* detail = self.detail;
    // The "Post" title is all that lives in the column's bar; back is a swipe.
    [detail setNavigationBarHidden:YES animated:NO];
    UIPanGestureRecognizer* pan = [[UIPanGestureRecognizer alloc] initWithTarget:self
                                                                          action:@selector(handleBackPan:)];
    pan.delegate = self;
    [detail.view addGestureRecognizer:pan];
}

- (BOOL)gestureRecognizerShouldBegin:(UIGestureRecognizer*)gesture {
    if (!self.active || self.collapsed || self.updating || self.swiping ||
        self.detail.presentedViewController || self.detail.transitionCoordinator) return NO;
    return BHTIsBackSwipeStart((UIPanGestureRecognizer*)gesture);
}

- (BOOL)gestureRecognizer:(UIGestureRecognizer*)gesture
    shouldBeRequiredToFailByGestureRecognizer:(UIGestureRecognizer*)other {
    return BHTBackSwipeBlocksScrolling(gesture, other);
}

- (void)handleBackPan:(UIPanGestureRecognizer*)pan {
    UIView* column = self.detail.view;
    CGFloat width = CGRectGetWidth(column.bounds);
    CGFloat x = MAX(0.0, [pan translationInView:column.superview].x);
    switch (pan.state) {
        case UIGestureRecognizerStateBegan:
            [self.glassHost finishColumnAnimation];
            self.swiping = YES;
            break;
        case UIGestureRecognizerStateChanged:
            column.transform = CGAffineTransformMakeTranslation(x, 0);
            break;
        case UIGestureRecognizerStateEnded:
        case UIGestureRecognizerStateCancelled:
        case UIGestureRecognizerStateFailed: {
            BOOL back = pan.state == UIGestureRecognizerStateEnded &&
                        (x > width * 0.3 || [pan velocityInView:column].x > 600.0);
            if (back && self.glassHost && self.detail.viewControllers.count <= 1) {
                // Closing the column: one motion from where the finger left it, so
                // the timeline widens while the column slides off instead of after.
                CGPoint center = column.center;
                center.x += column.transform.tx;
                column.transform = CGAffineTransformIdentity;
                column.center = center;
                self.swiping = NO;
                [self closeDetail:nil];
                break;
            }
            __weak BHTSplitTweetState* weakSelf = self;
            [UIView animateWithDuration:0.22
                delay:0
                options:UIViewAnimationOptionCurveEaseOut | UIViewAnimationOptionBeginFromCurrentState
                animations:^{
                    column.transform = back ? CGAffineTransformMakeTranslation(width, 0) : CGAffineTransformIdentity;
                }
                completion:^(BOOL finished) {
                    BHTSplitTweetState* state = weakSelf;
                    state.swiping = NO;
                    if (back) {
                        [state goBack];
                    } else {
                        column.transform = CGAffineTransformIdentity;
                    }
                    [state scheduleUpdate];
                }];
            break;
        }
        default:
            break;
    }
}

// Called once the right column has slid off screen.
- (void)goBack {
    UINavigationController* detail = self.detail;
    UIView* column = detail.view;
    if (detail.viewControllers.count > 1) {
        // A post, profile or media opened inside the column: pop it.
        [detail popViewControllerAnimated:NO];
    } else {
        // Nothing left to go back to: close the column from where it already is.
        column.transform = CGAffineTransformIdentity;
        if (self.glassHost) {
            CGRect frame = column.frame;
            frame.origin.x = CGRectGetWidth(self.glassHost.view.bounds);
            column.frame = frame;
        }
        [self closeDetail:nil];
        return;
    }
    column.transform = CGAffineTransformIdentity;
    column.alpha = 0.0;
    [UIView animateWithDuration:0.18
                     animations:^{
                         column.alpha = 1.0;
                     }];
}

- (void)clearDetail {
    [self clearDetailAnimated:NO];
}

- (void)discardHiddenDetail {
    if (!self.active) {
        [self.detail setViewControllers:@[self.emptyController] animated:NO];
    }
}

- (void)clearDetailAnimated:(BOOL)animated {
    [self.glassHost finishColumnAnimation];
    self.active = NO;
    self.collapsed = NO;
    BHTRevealColumn(self.detail.viewIfLoaded);
    self.conversation = nil;
    self.primaryScreen = nil;
    self.primary = nil;
    if (self.glassHost) {
        __weak BHTSplitTweetState* weakSelf = self;
        [self.glassHost setDetailVisible:NO
                                animated:animated
                              completion:^{
                                  [weakSelf discardHiddenDetail];
                              }];
    } else {
        [self setDetailVisible:NO animated:animated];
        if (!animated || UIAccessibilityIsReduceMotionEnabled()) [self discardHiddenDetail];
    }
}

- (void)closeDetail:(id)sender {
    [self.detail.view endEditing:YES];
    [self clearDetailAnimated:YES];
}

- (BOOL)showConversation:(UIViewController*)controller
             fromPrimary:(UINavigationController*)primary {
    [self.glassHost finishColumnAnimation];
    if (self.updating || self.collapsed || !self.detail ||
        primary != [self currentPrimary] || ![self hasRoomForDetail] ||
        primary.presentedViewController || self.detail.presentedViewController ||
        primary.transitionCoordinator || self.detail.transitionCoordinator ||
        controller.parentViewController || !primary.topViewController || self.swiping) {
        return NO;
    }

    self.updating = YES;
    self.primary = primary;
    self.primaryScreen = primary.topViewController;
    self.conversation = controller;
    self.active = YES;
    // X has already built this controller, including the account, tweet model,
    // reply sorting and navigation metadata. Only its destination changes.
    [self.detail setViewControllers:@[controller] animated:NO];
    BHTMarkScrollToReplies(controller, self.detail.view);
    [self setDetailVisible:YES animated:YES];
    self.updating = NO;
    return YES;
}

- (void)updateLayout {
    if (!BHTSplitTweetViewEnabled()) {
        if (self.active) {
            [self clearDetail];
        }
        return;
    }
    if (self.updating || self.swiping || !self.active || !self.split.viewIfLoaded.window ||
        self.glassHost.columnAnimator || self.nativeColumnTransitioning) {
        return;
    }
    UINavigationController* primary = self.primary;
    UINavigationController* selected = [self currentPrimary];
    UIViewController* conversation = self.conversation;
    if (!primary || !conversation || !selected) {
        [self clearDetail];
        return;
    }

    if (primary.presentedViewController || selected.presentedViewController ||
        self.detail.presentedViewController || self.split.presentedViewController) {
        return;
    }
    id<UIViewControllerTransitionCoordinator> transition =
        selected.transitionCoordinator ?: primary.transitionCoordinator ?
                                                                        : self.detail.transitionCoordinator;
    if (transition) {
        if (!self.waitingForTransition) {
            self.waitingForTransition = YES;
            __weak BHTSplitTweetState* weakSelf = self;
            BOOL registered = [transition animateAlongsideTransition:nil
                                                          completion:^(id<UIViewControllerTransitionCoordinatorContext> context) {
                                                              weakSelf.waitingForTransition = NO;
                                                              [weakSelf scheduleUpdate];
                                                          }];
            if (!registered) {
                dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.1 * NSEC_PER_SEC)),
                               dispatch_get_main_queue(), ^{
                                   weakSelf.waitingForTransition = NO;
                                   [weakSelf scheduleUpdate];
                               });
            }
        }
        return;
    }

    BOOL hasRoom = [self hasRoomForDetail];
    if (selected != primary) {
        if (self.collapsed || !hasRoom || BHTTweetStateForController(selected) != self ||
            !selected.topViewController || BHTIsConversationController(selected.topViewController) ||
            selected.viewIfLoaded.window != self.split.viewIfLoaded.window ||
            primary.topViewController != self.primaryScreen ||
            self.detail.viewControllers.firstObject != conversation ||
            conversation.parentViewController != self.detail) {
            [self clearDetail];
            return;
        }
        self.primary = primary = selected;
        self.primaryScreen = selected.topViewController;
    }

    if (!self.collapsed && ![self hasValidDetailHierarchy]) {
        [self clearDetail];
        return;
    }
    NSArray<UIViewController*>* primaryStack = primary.viewControllers;
    if (self.collapsed) {
        NSUInteger index = [primaryStack indexOfObjectIdenticalTo:conversation];
        if (index == NSNotFound || index == 0 || primaryStack[index - 1] != self.primaryScreen) {
            // Back was pressed, or X replaced the tab's stack while compact.
            [self clearDetail];
            return;
        }
        if (hasRoom) {
            self.updating = YES;
            NSArray* detailStack = [primaryStack subarrayWithRange:NSMakeRange(index, primaryStack.count - index)];
            // A controller must leave one navigation stack before joining the other.
            [primary setViewControllers:[primaryStack subarrayWithRange:NSMakeRange(0, index)] animated:NO];
            [self.detail setViewControllers:detailStack animated:NO];
            self.collapsed = NO;
            [self setDetailVisible:YES];
            self.updating = NO;
        }
    } else if (primary.topViewController != self.primaryScreen) {
        // A new navigation within the current tab still invalidates its anchor.
        [self clearDetailAnimated:YES];
    } else if (!hasRoom) {
        self.updating = YES;
        NSArray* detailStack = self.detail.viewControllers;
        [self.detail setViewControllers:@[self.emptyController] animated:NO];
        self.collapsed = YES;
        BHTRevealColumn(self.detail.viewIfLoaded);
        [primary setViewControllers:[primaryStack arrayByAddingObjectsFromArray:detailStack] animated:NO];
        [self setDetailVisible:NO];
        self.updating = NO;
    }
}

- (BOOL)hasValidDetailHierarchy {
    if (self.detail.viewControllers.firstObject != self.conversation ||
        self.conversation.parentViewController != self.detail) return NO;
    BHTSplitTweetHostController* host = self.glassHost;
    if (!host) {
        return self.split.extendedContentViewController == self.detail &&
               BHTTweetStateForController(self.detail.parentViewController) == self &&
               self.detail.viewIfLoaded.window == self.split.viewIfLoaded.window;
    }
    if (!host.detailVisible || host.content.parentViewController != host ||
        self.detail.parentViewController != host ||
        host.content.viewIfLoaded.superview != host.view ||
        self.detail.viewIfLoaded.superview != host.view ||
        self.detail.viewIfLoaded.window != host.view.window) return NO;
    CGRect left = host.content.view.frame;
    CGRect right = self.detail.view.frame;
    CGFloat expectedLeft = 0.0;
    CGFloat width = [host columnsEndForWidth:CGRectGetWidth(host.view.bounds) leftWidth:&expectedLeft];
    CGFloat height = CGRectGetHeight(host.view.bounds);
    CGFloat divider = 1.0 / MAX(host.view.window.screen.scale, 1.0);
    // Comparisons also reject NaN/infinite geometry. Check only after animation
    // and tab transitions settle, when frames represent the final layout.
    return width > 0 && height > 0 &&
           fabs(left.origin.x) < 1 && fabs(left.origin.y) < 1 &&
           fabs(left.size.width - expectedLeft) < 1 && fabs(left.size.height - height) < 1 &&
           fabs(right.origin.x - expectedLeft - divider) < 1 && fabs(right.origin.y) < 1 &&
           fabs(right.size.width - (width - expectedLeft - divider)) < 1 &&
           fabs(right.size.height - height) < 1;
}

- (void)scheduleUpdate {
    if (self.updateScheduled || self.updating || !self.active) {
        return;
    }
    self.updateScheduled = YES;
    __weak BHTSplitTweetState* weakSelf = self;
    dispatch_async(dispatch_get_main_queue(), ^{
        BHTSplitTweetState* state = weakSelf;
        state.updateScheduled = NO;
        [state updateLayout];
    });
}

@end

%group BHTIPadModernTweetColumn

%hook T1AppSplitViewController

- (id)initWithDashContentController:(id)dash
               tabBarViewController:(id)tabBar
     tabBottomSegmentViewController:(id)bottomSegment
              contentViewController:(UIViewController*)content
                            account:(id)account {
    BHTSplitTweetHostController* host = BHTMakeTweetColumnHost(content);
    if (!host) {
        return %orig;
    }
    T1AppSplitViewController* split = %orig(dash, tabBar, bottomSegment, host, account);
    BHTAttachTweetColumn(split, host);
    return split;
}

%end

%end

    %group BHTIPadLegacyTweetColumn

    %hook XTabbedAppNavigationSplitViewControllerFactory

+ (id)splitViewControllerWithDashContentController:(id)dash
                             contentViewController:(UIViewController*)content
                                           account:(id)account {
    BHTSplitTweetHostController* host = BHTMakeTweetColumnHost(content);
    if (!host) {
        return %orig;
    }
    T1AppSplitViewController* split = %orig(dash, host, account);
    BHTAttachTweetColumn(split, host);
    return split;
}

%end

%hook T1AppSplitViewController

- (id)initWithDashContentController:(id)dash
               tabBarViewController:(id)tabBar
     tabBottomSegmentViewController:(id)bottomSegment
              contentViewController:(id)content
      extendedContentViewController:(id)extended
                            account:(id)account {
    Class extendedClass = %c(T1ExtendedContentNavigationController);
    // The legacy tab bar identifies the native-column path. The redesign's
    // factory passes nil and already wraps its content in our host.
    if (!BHTSplitTweetViewEnabled() || !tabBar || !extendedClass ||
        ![self respondsToSelector:@selector(private_splitModeForSize:displayExtendedContent:displaySideBar:)] ||
        (extended && ![extended isKindOfClass:extendedClass])) {
        return %orig;
    }

    T1ExtendedContentNavigationController* detail = extended ?: [[extendedClass alloc] init];
    if (!detail) {
        return %orig;
    }
    BHTSplitTweetState* state = [BHTSplitTweetState new];
    state.detail = detail;
    state.emptyController = [UIViewController new];
    // Associate before initialization can trigger the legacy data-source observer.
    objc_setAssociatedObject(detail, &BHTSplitTweetStateKey, state, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    T1AppSplitViewController* split = %orig(dash, tabBar, bottomSegment, content, detail, account);
    if (!split) {
        objc_setAssociatedObject(detail, &BHTSplitTweetStateKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        return nil;
    }
    state.split = split;
    objc_setAssociatedObject(split, &BHTSplitTweetStateKey, state, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [detail setViewControllers:@[state.emptyController] animated:NO];
    [state setUpDetailColumn];
    [split setDisplayExtendedContent:NO animated:NO];
    return split;
}

- (void)setDisplayExtendedContent:(BOOL)display animated:(BOOL)animated {
    BHTSplitTweetState* state = BHTTweetState(self);
    if (state.glassHost) {
        %orig(NO, animated);
        return;
    }
    %orig(state ? (state.active && !state.collapsed) : display, animated);
}

- (void)private_updateForSplitModeWithSizeTransition:(BOOL)transition
                                      removeSubviews:(BOOL)removeSubviews
                                           prelayout:(BOOL)prelayout {
    BHTSplitTweetState* state = BHTTweetState(self);
    if (state && !state.glassHost && prelayout) state.nativeColumnTransitioning = YES;
    %orig;
    // Both native animation branches call this with removeSubviews:YES and
    // transition:NO at completion.
    if (state && !state.glassHost && removeSubviews && !prelayout) {
        state.nativeColumnTransitioning = NO;
        [state discardHiddenDetail];
        [state scheduleUpdate];
    }
}

%end

%end

    %group BHTIPadTweetColumn

    %hook T1AppSplitViewController

- (void)viewDidLayoutSubviews {
    %orig;
    [BHTTweetState(self) scheduleUpdate];
}

%end

%hook T1TabNavigationController

- (void)pushViewController:(UIViewController*)controller animated:(BOOL)animated {
    if (BHTRouteTweetToDetail(self, controller)) {
        return;
    }
    %orig;
    [BHTTweetStateForController(self) scheduleUpdate];
}

- (void)viewDidAppear:(BOOL)animated {
    %orig;
    [BHTTweetStateForController(self) scheduleUpdate];
}

- (void)setNavigationBarHidden:(BOOL)hidden animated:(BOOL)animated {
    %orig(BHTSplitColumnBarHidden(self, hidden), animated);
}

%end

// The right column comes from X's TFN fallback factory, which the hooks above
// may not cover. Only the column itself carries state directly, so only it routes here.
%hook TFNNavigationController

- (void)pushViewController:(UIViewController*)controller animated:(BOOL)animated {
    if (BHTTweetState(self) && BHTRouteTweetToDetail(self, controller)) {
        return;
    }
    %orig;
}

- (void)setNavigationBarHidden:(BOOL)hidden animated:(BOOL)animated {
    %orig(BHTSplitColumnBarHidden(self, hidden), animated);
}

%end

// Liquid Glass: no "Post" bar above posts anywhere; a right swipe goes back.
%hook T1ConversationContainerViewController

- (void)viewWillAppear:(BOOL)animated {
    %orig;
    BHTConversationWillAppear((UIViewController*)self, animated);
}

- (void)viewWillDisappear:(BOOL)animated {
    %orig;
    BHTConversationWillDisappear((UIViewController*)self, animated);
}

- (void)viewDidLayoutSubviews {
    %orig;
    BHTConversationDidLayout((UIViewController*)self);
}

- (void)viewDidAppear:(BOOL)animated {
    %orig;
    BHTConversationDidAppear((UIViewController*)self);
}

%end

// X's own post header (title view) shows on top of posts and on scroll-up.
%hook _TtC11XNavigation22NavigationBarTitleView

- (void)didMoveToWindow {
    %orig;
    BHTNavigationTitleDidLayout((UIView*)self);
}

- (void)layoutSubviews {
    %orig;
    BHTNavigationTitleDidLayout((UIView*)self);
}

%end

// X's own post header: XNavigation.NavigationBarView (title, glass back button)
// over XNavigation.ChromeBackgroundView. Hidden while a managed post is on top.
%hook _TtC11XNavigation17NavigationBarView

- (void)didMoveToWindow {
    %orig;
    BHTPostChromeChanged((UIView*)self);
}

- (void)layoutSubviews {
    %orig;
    BHTPostChromeChanged((UIView*)self);
}

- (void)setHidden:(BOOL)hidden {
    %orig(hidden || BHTIsPostChrome((UIView*)self));
}

// X's override answers taps even while hidden (the header's tap-to-scroll-to-top
// stole taps on the post's author), so hidden means hidden here too.
- (UIView*)hitTest:(CGPoint)point withEvent:(UIEvent*)event {
    return ((UIView*)self).hidden || BHTIsPostChrome((UIView*)self) ? nil : %orig;
}

%end

%hook _TtC11XNavigation20ChromeBackgroundView

- (void)didMoveToWindow {
    %orig;
    BHTPostChromeChanged((UIView*)self);
}

- (void)layoutSubviews {
    %orig;
    BHTPostChromeChanged((UIView*)self);
}

- (void)setHidden:(BOOL)hidden {
    %orig(hidden || BHTIsPostChrome((UIView*)self));
}

// X's override answers taps even while hidden (the header's tap-to-scroll-to-top
// stole taps on the post's author), so hidden means hidden here too.
- (UIView*)hitTest:(CGPoint)point withEvent:(UIEvent*)event {
    return ((UIView*)self).hidden || BHTIsPostChrome((UIView*)self) ? nil : %orig;
}

%end

// Holds X's header; with the header out of the way it caught the tap itself (so
// nothing under it got it), so it passes taps through on a managed post.
%hook _TtC11XNavigation21NavigationBarHostView

- (UIView*)hitTest:(CGPoint)point withEvent:(UIEvent*)event {
    UIView* hit = %orig;
    if (!hit || !BHTIsPostChrome((UIView*)self)) return hit;
    // It hands back the header itself without asking it, hidden or not, so any
    // tap landing on itself or on a hidden header goes to the post underneath.
    for (UIView* view = hit; view && view != (UIView*)self; view = view.superview) {
        if (view.hidden) return nil;
    }
    return hit == (UIView*)self ? nil : hit;
}

%end

%hook TFNTableView

- (void)setContentInset:(UIEdgeInsets)inset {
    %orig(BHTPostTableInset((UIScrollView*)self, inset));
}

- (void)didMoveToWindow {
    %orig;
    if (((UIView*)self).window) BHTHideTopEdgeEffect((UIScrollView*)self);
}

%end

// With Liquid Glass, X's fade/blur along the top edge is removed.
%hook _TtC13XDesignSystem19ScrollEdgeTreatment

- (void)layoutSubviews {
    %orig;
    if (BHTIsTopScrollEdge((UIView*)self)) ((UIView*)self).alpha = 0.0;
}

- (void)setAlpha:(CGFloat)alpha {
    %orig(BHTIsTopScrollEdge((UIView*)self) ? 0.0 : alpha);
}

- (void)didMoveToWindow {
    %orig;
    if (BHTIsTopScrollEdge((UIView*)self)) ((UIView*)self).alpha = 0.0;
}

%end

// Managed posts drop the top safe area X reserves for its (hidden) post header.
%hook UIViewController

- (void)setAdditionalSafeAreaInsets:(UIEdgeInsets)insets {
    %orig(BHTPostSafeAreaInsets((UIViewController*)self, insets));
}

%end

// X's glass "Back" buttons stay hidden on managed posts (back is a swipe).
%hook XDSButton

- (void)didMoveToWindow {
    %orig;
    if (BHTIsPostBackButton((UIView*)self)) BHTHidePostBackButton((UIView*)self);
}

- (void)layoutSubviews {
    %orig;
    if (BHTIsPostBackButton((UIView*)self)) BHTHidePostBackButton((UIView*)self);
    else BHTPostStripButtonChanged((UIView*)self);
}

- (void)setHidden:(BOOL)hidden {
    // Hidden with its glass circle when it has one, else on its own.
    if (!hidden && BHTIsPostBackButton((UIView*)self)) hidden = BHTHidePostBackButton((UIView*)self) == (UIView*)self;
    %orig(hidden);
}

%end

%hook T1ConversationFocalStatusView

- (void)didMoveToWindow {
    %orig;
    BHTScrollPastFocalIfNeeded((UIView*)self);
}

%end

%hook XNAVNavigationController

- (void)setNavigationBarHidden:(BOOL)hidden animated:(BOOL)animated {
    %orig(BHTSplitColumnBarHidden(self, hidden), animated);
}

- (void)pushViewController:(UIViewController*)controller animated:(BOOL)animated {
    if (BHTRouteTweetToDetail(self, controller)) {
        return;
    }
    %orig;
    [BHTTweetStateForController(self) scheduleUpdate];
}

- (void)setViewControllers:(NSArray<UIViewController*>*)controllers animated:(BOOL)animated {
    if (BHTRouteAppendedTweet(self, controllers)) {
        return;
    }
    %orig;
    [BHTTweetStateForController(self) scheduleUpdate];
}

- (void)viewDidAppear:(BOOL)animated {
    %orig;
    [BHTTweetStateForController(self) scheduleUpdate];
}

%end

%end

    %group BHTIPadLegacyDetailNavigation

    %hook T1ExtendedContentNavigationController

- (void)_t1_updateContentViewControllerAnimated:(BOOL)animated {
    BHTSplitTweetState* state = BHTTweetState(self);
    if (state) {
        [state scheduleUpdate];
        return;
    }
    %orig;
}

- (id)viewController:(UIViewController*)controller willPresentWithPresentationInfo:(id)info {
    return BHTTweetState(self) ? controller : %orig;
}

- (BOOL)tfn_isResponderChainVetoed {
    return BHTTweetState(self) ? NO : %orig;
}

- (void)setNavigationBarHidden:(BOOL)hidden animated:(BOOL)animated {
    %orig(BHTSplitColumnBarHidden(self, hidden), animated);
}

- (void)viewDidAppear:(BOOL)animated {
    %orig;
    [BHTTweetState(self) scheduleUpdate];
}

%end

%end

    %ctor {
    %init(BHTIPadTweetColumn);
    Class splitClass = NSClassFromString(@"T1AppSplitViewController");
    if (class_getInstanceMethod(splitClass, @selector(initWithDashContentController:tabBarViewController:tabBottomSegmentViewController:contentViewController:account:))) {
        %init(BHTIPadModernTweetColumn);
    } else if (class_getInstanceMethod(splitClass, @selector(initWithDashContentController:tabBarViewController:tabBottomSegmentViewController:contentViewController:extendedContentViewController:account:))) {
        %init(BHTIPadLegacyTweetColumn);
        %init(BHTIPadLegacyDetailNavigation);
    }
}
