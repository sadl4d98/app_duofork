# Notes for Claude

## iPhone Duo: tab rail

- The vertical tab rail is upstream NeoFreeBird's (v7.4.0+): the Labs `vertical_tab_rail` setting turns on
  X's own `ios_tab_bar_vertical_sidebar_enabled` switch, and content scrolls under the rail. The fork's own
  replica/native rail (`BHTGlassTabRail`, `BHTNativeTabHost`, `native_tab_bar`) was dropped for it; see git
  history before the v7.4.0 rebase if it's ever needed.
- Split columns run to the screen edge, under the rail. The split sits on the hinge (window centre).
- With the rail, X puts a post's header buttons in the side strip (back on top, Grok under it). Back is
  hidden on managed posts, so `BHTShiftPostStripButtons` moves the visible strip buttons below its
  (still laid out) slot up into it with a transform, undone when leaving posts. Unconfirmed on device:
  assumes the hidden back circle keeps its frame and Grok is a UIControl in the post's navigation view.

- With the rail, X drops Explore's search field (its `navigationItem.titleView`: `TTSStaticSearchBarView`,
  or `TwitterSearchV2.SearchBar` with the new search navigation) and offers an icon or ⋯ menu item instead.
  `SearchPill.x` shows a floating glass bar at the bottom of any screen whose search title view isn't on
  screen; tapping it calls the field's `handleTap` / `handleFocusTap`. Found with the `inspect_x` input
  of `Build Tweak` (`class:<regex>` dumps class headers via ipsw; anything else greps X's strings).
  Unconfirmed on device: whether `handleFocusTap` opens search while the new search bar is off screen.

## Posts (Liquid Glass)

- X reveals the "Post" bar again when scrolling up a post (and after opening one), so
  `BHTSplitColumnBarHidden` forces it hidden while a post managed by the tweak is on top of its
  navigation stack. The `setNavigationBarHidden:` hooks on XNAV, T1Tab and TFN all route through it.
- Besides UINavigationBar, X's Liquid Glass post screen has its own collapsing header ("Post" title
  and glass back button) that shows at the top and on scroll-up. The tweak hooks
  `_TtC11XNavigation22NavigationBarTitleView` and hides the tallest bar-sized (≤160pt) ancestor of the
  title while a managed post is on top, restoring it when leaving posts. The header's reserved space
  is dropped too: the `setAdditionalSafeAreaInsets:` hook zeroes `top` for the managed post and its
  navigation controller (`BHTPostOwnsTopInset`), reapplied on appear and leave. Unconfirmed: this
  assumes X reserves the space that way. A second floating back button (an `XDSButton` labelled
  "Back") appears after scrolling down; the XDSButton hooks keep it hidden on managed posts
  (`BHTIsPostBackButton`).
- Post-layout report (X 12.46, outer screen): X's post header is `XNavigation.NavigationBarView`
  (377×78) over `XNavigation.ChromeBackgroundView`. The back button is an `XDSButton` inside an
  `XDSGlass` circle (45×44). The post VC (`T1ConversationContainerViewController`) has
  `additionalSafeAreaInsets.top = 78`, set before the tweak starts managing it. Its `TFNTableView`
  pads itself by hand (`contentInsetAdjustmentBehavior` never, `contentInset.top` 78). So the tweak:
  - hooks both header classes (hidden while a managed post is on top, restored on leave);
  - reapplies insets from the current value when nothing is stored;
  - trims the table's manual top padding to the safe area.
- X re-pads the post table as it loads (`contentInset.top` 78, later 122). So `TFNTableView
  setContentInset:` is hooked to cap the top at the safe area on managed posts (`BHTPostTableInset`).
  A one-off trim on layout lost to later re-pads. **Never move contentOffset there.** X re-pads while
  scrolling (its collapsing header), and offset corrections tied to inset changes or layout made the
  post snap back up while scrolling down. The only offset fix is once in `viewDidAppear`
  (`BHTConversationDidAppear`), when the user isn't touching it.
- Top fade: with Liquid Glass, X's top `XDesignSystem.ScrollEdgeTreatment` (fade plus blur) is kept
  at alpha 0 (`BHTIsTopScrollEdge`: in the top 25% of the window). iOS 26's own `topEdgeEffect` on
  `TFNTableView`s is hidden too. Bottom edge treatments are untouched.
- Builds: start `Build Tweak` only **after** `git push` has finished. Starting both at once built the
  previous commit.
- The split column's open/close spring is critically damped (1.0). X's own 0.75 made the timeline
  bounce after a swipe-back close.
- The back swipe moves the column with a transform, so layout places it with bounds/center
  (`BHTPlaceColumn`), never `frame`: a layout pass mid-swipe made it jump left over the timeline.
  A swipe that closes the column hands off to the close spring from where the finger let go, so
  the timeline widens while the column slides off instead of snapping afterwards.
- X re-lays the timeline out at a new width in one frame (left-aligned when narrow, centred when
  wide). During an open/close, a display link (`followColumnEdge`) sets the timeline's width to the
  sliding column's on-screen edge every frame, so X re-lays it out smoothly like a window resize.
  A snapshot crossfade was tried first; the user found the ghosting distracting. Per-frame resizing
  sometimes stuttered and drifted, so it steps every 8pt, lays out synchronously, and keeps the top
  visible row at the same screen position (`resizeTimelineTo:`).
- The right column is revealed only on a scroll-to-replies check that needed no correction;
  revealing on the first reply found showed it, then jumped once X's padding/sort row settled.
- With the bar hidden on posts, X draws its own floating glass "Back" button. It's hidden while a post
  is showing (matched by accessibility label), along with its ≤80pt glass circle, and restored when
  leaving posts. Every hide goes through `BHTHidePostBackButton` so it's recorded: X reuses the
  button on the next screen, and untracked hides left profiles with no back button or an empty circle.
- Taps at the top of a post: X's `XNavigation.NavigationBarView` overrides hitTest and answered taps
  even while hidden (its tap-to-scroll-to-top bounced the post instead of opening the author; the debug
  report's "Taps at x=60" showed it). Its hitTest (and ChromeBackgroundView's) returns nil when hidden
  or on a managed post. That alone didn't work: `XNavigation.NavigationBarHostView` hands back the
  header without calling its hitTest (report: y60 hit the hidden NavigationBarView, whose
  `handleBackgroundTap` gesture scrolls to the top). So the host returns nil for a hit on itself or
  inside a hidden view while a managed post shows.
- Leaving a post: X's header and back buttons are restored in the transition's completion (not if
  cancelled), and `BHTNavigationShowsManagedPost` also counts the transition's from-controller, so the
  "Post" header doesn't reappear over the post as it slides away.
- Gap at the top of the home timeline: with `hide_spaces`, X still sets
  `THFHomeTimelineItemsViewController.additionalSafeAreaInsets.top` to the Spaces bar's height (64pt)
  once it loads. **Zeroing it in the setter froze the app** (no touches a few seconds in):
  `T1FleetLineHeaderController` re-applies it on every layout pass that diverges. The fix stops it at the
  source (HideUI.x): with `hide_spaces`, `_t1_updateTopInsetIfNeeded` and
  `_t1_reportTopInsetDivergenceIfNeeded` do nothing. Upstream's `T1FleetLineView` zero-height fix is in too.

## Split view decisions

- Two columns split on the screen's centre line (the hinge), like Duo apps, and run under the rail.

- Keep the split at two columns. A post opened from the right column pushes inside that column. The
  user found more columns disorienting.
- Back is a right swipe on the right column, with no close button. Posts never show the "Post" bar
  when Liquid Glass is on.
- The right column opens with the reply sort row ("Relevant · View quotes") at the top, else the first
  reply. It hides the post until it's in place. The `split_view_loading_spinner`
  setting shows the column straight away with a spinner over it instead.

## Builds

- `v7 Tests` (on PR / push to `v7`) compiles the tweak on macOS runners with the iOS 26.5 SDK.
- `Build Tweak` (manual) needs a direct link to a decrypted X IPA (X 12.46 matches current code).
  The user uploads it to litterbox.catbox.moe, which gives a temporary direct link (1h by default;
  links expired between builds several times). The workflow caches the last downloaded IPA
  (`x-ipa` cache), so after one successful download the URL can be left empty, and an expired URL
  falls back to the cache. Don't commit the IPA (~300MB, over GitHub's 100MB limit, and it's X's app).
  easyfileupload.io links are download pages, not files; catbox.moe (permanent) caps uploads at 200MB.
  iCloud Drive share links (`icloud.com/iclouddrive/<id>`) are resolved in the workflow through
  CloudKit's public `records/resolve` endpoint to the file's download URL.
