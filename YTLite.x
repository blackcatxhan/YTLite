#import "YTLite.h"
#import <MediaPlayer/MediaPlayer.h>
#import <objc/message.h>

__weak static YTPlayerViewController *ytlActivePlayerVC = nil;
static NSString *ytlCurrentPivotIdentifier = nil;
static NSTimer *ytlSleepTimer = nil;
static BOOL ytlSleepAtEndOfVideo = NO;
static BOOL ytlOverlayLocked = NO;

static void YTLiteSeekVideo(id video, double seconds) {
    if (!video) return;
    SEL seekSel = @selector(seekToTime:);
    if ([video respondsToSelector:seekSel]) {
        ((void (*)(id, SEL, double))objc_msgSend)(video, seekSel, seconds);
    }
}

static void YTLiteStartSleepTimer(NSTimeInterval minutes, UIResponder *responder) {
    [ytlSleepTimer invalidate];
    ytlSleepTimer = nil;
    ytlSleepAtEndOfVideo = NO;
    if (minutes <= 0) {
        [[%c(YTToastResponderEvent) eventWithMessage:LOC(@"Done") firstResponder:responder] send];
        return;
    }
    ytlSleepTimer = [NSTimer scheduledTimerWithTimeInterval:(minutes * 60.0) repeats:NO block:^(NSTimer * _Nonnull timer) {
        dispatch_async(dispatch_get_main_queue(), ^{
            if (ytlActivePlayerVC) {
                [ytlActivePlayerVC pause];
            }
            [[%c(YTToastResponderEvent) eventWithMessage:LOC(@"SleepTimer") firstResponder:[%c(YTUIUtils) topViewControllerForPresenting]] send];
        });
    }];
    [[%c(YTToastResponderEvent) eventWithMessage:[NSString stringWithFormat:@"%@: %ldm", LOC(@"SleepTimer"), (long)minutes] firstResponder:responder] send];
}

static UIImage *YTImageNamed(NSString *imageName) {
    return [UIImage imageNamed:imageName inBundle:[NSBundle mainBundle] compatibleWithTraitCollection:nil];
}

// YouTube-X (https://github.com/PoomSmart/YouTube-X/)
// Background Playback
%hook YTIPlayabilityStatus
- (BOOL)isPlayableInBackground { return ytlBool(@"backgroundPlayback") ? YES : NO; }
%end

%hook MLVideo
- (BOOL)playableInBackground { return ytlBool(@"backgroundPlayback") ? YES : NO; }
%end

// Disable Ads
%hook YTIPlayerResponse
- (BOOL)isMonetized { return ytlBool(@"noAds") ? NO : YES; }
%end

%hook YTDataUtils
+ (id)spamSignalsDictionary { return ytlBool(@"noAds") ? nil : %orig; }
+ (id)spamSignalsDictionaryWithoutIDFA { return ytlBool(@"noAds") ? nil : %orig; }
%end

%hook YTAdsInnerTubeContextDecorator
- (void)decorateContext:(id)context { if (!ytlBool(@"noAds")) %orig; }
%end

%hook YTAccountScopedAdsInnerTubeContextDecorator
- (void)decorateContext:(id)context { if (!ytlBool(@"noAds")) %orig; }
%end

%hook YTIElementRenderer
- (NSData *)elementData {
    if (self.hasCompatibilityOptions && self.compatibilityOptions.hasAdLoggingData && ytlBool(@"noAds")) return nil;

    NSString *description = [self description];

    NSArray *ads = @[@"brand_promo", @"product_carousel", @"product_engagement_panel", @"product_item", @"text_search_ad", @"text_image_button_layout", @"carousel_headered_layout", @"carousel_footered_layout", @"square_image_layout", @"landscape_image_wide_button_layout", @"feed_ad_metadata"];
    if (ytlBool(@"noAds") && [ads containsObject:description]) {
        return [NSData data];
    }

    NSArray *shortsToRemove = @[@"shorts_shelf.eml", @"shorts_video_cell.eml", @"6Shorts"];
    BOOL inSubsTab = [ytlCurrentPivotIdentifier isEqualToString:@"FEsubscriptions"];
    for (NSString *shorts in shortsToRemove) {
        if (ytlBool(@"hideShorts") && !(inSubsTab && ytlBool(@"keepSubsShorts")) && [description containsString:shorts] && ![description containsString:@"history*"]) {
            return nil;
        }
    }

    if (ytlBool(@"removeInlineComment") && ([description containsString:@"comment_teaser"] || [description containsString:@"inline_comment"] || [description containsString:@"comments_entry_point"])) {
        return nil;
    }
    if (ytlBool(@"removeCommentGuidelines") && ([description containsString:@"comment_guidelines"] || [description containsString:@"community_guidelines"])) {
        return nil;
    }
    if (ytlBool(@"removeShortsPosts") && ([description containsString:@"shorts_post"] || [description containsString:@"reel_post"])) {
        return nil;
    }

    return %orig;
}
%end

%hook YTSectionListViewController
- (void)loadWithModel:(YTISectionListRenderer *)model {
    if (ytlBool(@"noAds")) {
        NSMutableArray <YTISectionListSupportedRenderers *> *contentsArray = model.contentsArray;
        NSIndexSet *removeIndexes = [contentsArray indexesOfObjectsPassingTest:^BOOL(YTISectionListSupportedRenderers *renderers, NSUInteger idx, BOOL *stop) {
            YTIItemSectionRenderer *sectionRenderer = renderers.itemSectionRenderer;
            YTIItemSectionSupportedRenderers *firstObject = [sectionRenderer.contentsArray firstObject];
            return firstObject.hasPromotedVideoRenderer || firstObject.hasCompactPromotedVideoRenderer || firstObject.hasPromotedVideoInlineMutedRenderer;
        }];
        [contentsArray removeObjectsAtIndexes:removeIndexes];
    } %orig;
}
%end

// NOYTPremium (https://github.com/PoomSmart/NoYTPremium)
// Alert
%hook YTCommerceEventGroupHandler
- (void)addEventHandlers {}
%end

// Full-screen
%hook YTInterstitialPromoEventGroupHandler
- (void)addEventHandlers {}
%end

%hook YTPromosheetEventGroupHandler
- (void)addEventHandlers {}
%end

%hook YTPromoThrottleController
- (BOOL)canShowThrottledPromo { return NO; }
- (BOOL)canShowThrottledPromoWithFrequencyCap:(id)arg1 { return NO; }
- (BOOL)canShowThrottledPromoWithFrequencyCaps:(id)arg1 { return NO; }
%end

%hook YTIShowFullscreenInterstitialCommand
- (BOOL)shouldThrottleInterstitial { return YES; }
%end

// "Try new features" in settings
%hook YTSettingsSectionItemManager
- (void)updatePremiumEarlyAccessSectionWithEntry:(id)arg1 {}
%end

// Survey
%hook YTSurveyController
- (void)showSurveyWithRenderer:(id)arg1 surveyParentResponder:(id)arg2 {}
%end

// Navbar Stuff
// Disable Cast
%hook MDXPlaybackRouteButtonController
- (BOOL)isPersistentCastIconEnabled { return ytlBool(@"noCast") ? NO : YES; }
- (void)updateRouteButton:(id)arg1 { if (!ytlBool(@"noCast")) %orig; }
- (void)updateAllRouteButtons { if (!ytlBool(@"noCast")) %orig; }
%end

%hook YTSettings
- (void)setDisableMDXDeviceDiscovery:(BOOL)arg1 { %orig(ytlBool(@"noCast")); }
%end

// Hide Navigation Bar Buttons
%hook YTRightNavigationButtons
- (void)layoutSubviews {
    %orig;

    if (ytlBool(@"noNotifsButton")) self.notificationButton.hidden = YES;
    if (ytlBool(@"noSearchButton")) self.searchButton.hidden = YES;

    for (UIView *subview in self.subviews) {
        if (ytlBool(@"noVoiceSearchButton") && [subview.accessibilityLabel isEqualToString:NSLocalizedString(@"search.voice.access", nil)]) subview.hidden = YES;
        if (ytlBool(@"noCast") && [subview.accessibilityIdentifier isEqualToString:@"id.mdx.playbackroute.button"]) subview.hidden = YES;
        if (ytlBool(@"noMessagesButton") && ([subview.accessibilityIdentifier containsString:@"message"] || [subview.accessibilityLabel containsString:@"Message"] || [subview.accessibilityLabel isEqualToString:LOC(@"Messages")])) subview.hidden = YES;
    }
}
%end

%hook YTSearchViewController
- (void)viewDidLoad {
    %orig;

    if (ytlBool(@"noVoiceSearchButton")) [self setValue:@(NO) forKey:@"_isVoiceSearchAllowed"];
}

- (void)setSuggestions:(id)arg1 { if (!ytlBool(@"noSearchHistory")) %orig; }
%end

%hook YTPersonalizedSuggestionsCacheProvider
- (id)activeCache { return ytlBool(@"noSearchHistory") ? nil : %orig; }
%end

// Remove Videos Section Under Player
%hook YTWatchNextResultsViewController
- (void)setVisibleSections:(NSInteger)arg1 {
    arg1 = (ytlBool(@"noRelatedWatchNexts")) ? 1 : arg1;
    %orig(arg1);
}
%end

%hook YTHeaderView
// Stick Navigation bar
- (BOOL)stickyNavHeaderEnabled { return ytlBool(@"stickyNavbar") ? YES : %orig; }

// Hide YouTube Logo
- (void)setCustomTitleView:(UIView *)customTitleView { if (!ytlBool(@"noYTLogo")) %orig; }
- (void)setTitle:(NSString *)title { ytlBool(@"noYTLogo") ? %orig(@"") : %orig; }
%end

// Premium logo
%hook UIImageView
- (void)setImage:(UIImage *)image {
    if (!ytlBool(@"premiumYTLogo")) return %orig;

    NSString *resourcesPath = [[[NSBundle mainBundle] resourcePath] stringByAppendingPathComponent:@"Frameworks/Module_Framework.framework/Innertube_Resources.bundle"];
    NSBundle *frameworkBundle = [NSBundle bundleWithPath:resourcesPath];

    if ([[image description] containsString:@"Resources: youtube_logo)"]) {
        image = [UIImage imageNamed:@"youtube_premium_logo" inBundle:frameworkBundle compatibleWithTraitCollection:nil];
    }

    else if ([[image description] containsString:@"Resources: youtube_logo_dark)"]) {
        image = [UIImage imageNamed:@"youtube_premium_logo_white" inBundle:frameworkBundle compatibleWithTraitCollection:nil];
    }

    %orig(image);
}
%end

// Remove Subbar & Subscriptions Bar
%hook YTMySubsFilterHeaderView
- (void)setChipFilterView:(id)arg1 { if (!ytlBool(@"noSubbar") && !ytlBool(@"noSubsBar")) %orig; }
- (void)layoutSubviews {
    %orig;
    if (ytlBool(@"noSubsBar")) {
        self.hidden = YES;
        CGRect f = self.frame;
        if (f.size.height > 0) {
            f.size.height = 0;
            self.frame = f;
        }
    }
}
%end

%hook YTHeaderContentComboView
- (void)enableSubheaderBarWithView:(id)arg1 { if (!ytlBool(@"noSubbar")) %orig; }
- (void)setFeedHeaderScrollMode:(int)arg1 { ytlBool(@"noSubbar") ? %orig(0) : %orig; }
%end

%hook YTChipCloudCell
- (void)layoutSubviews {
    if (self.superview && ytlBool(@"noSubbar")) {
        [self removeFromSuperview];
    } %orig;
}
%end

%hook YTMainAppControlsOverlayView
// Hide Autoplay Switch
- (void)setAutoplaySwitchButtonRenderer:(id)arg1 { if (!ytlBool(@"hideAutoplay")) %orig; }

// Hide Subs Button
- (void)setClosedCaptionsOrSubtitlesButtonAvailable:(BOOL)arg1 { ytlBool(@"hideSubs") ? %orig(NO) : %orig; }

// Pause On Overlay
- (void)setOverlayVisible:(BOOL)visible {
    if (ytlOverlayLocked && visible) {
        return;
    }
    %orig;

    if (!ytlBool(@"pauseOnOverlay")) return;

    visible ? [self.playerViewController pause] : [self.playerViewController play];
}

- (void)layoutSubviews {
    %orig;
    [self ytl_setupOverlayButtons];

    if (ytlBool(@"hideOverlayTitle")) {
        for (UIView *sub in self.subviews) {
            NSString *cls = NSStringFromClass([sub class]);
            if ([cls containsString:@"Title"] || [sub.accessibilityIdentifier containsString:@"title"]) {
                sub.hidden = YES;
            }
        }
    }
    if (ytlBool(@"noMoreVideosButton")) {
        for (UIView *sub in self.subviews) {
            NSString *acc = [sub.accessibilityIdentifier lowercaseString] ?: @"";
            if ([acc containsString:@"more_videos"] || [NSStringFromClass([sub class]) containsString:@"RelatedVideos"]) {
                sub.hidden = YES;
            }
        }
    }
}

%new
- (void)ytl_setupOverlayButtons {
    BOOL showPiP = ytlBool(@"pipButton");
    BOOL showMute = ytlBool(@"muteButton");
    BOOL showLock = ytlBool(@"lockButton");
    BOOL showFS = ytlBool(@"fullscreenButton");
    BOOL showSB = ytlBool(@"sbPlayerButton") && ytlBool(@"enableSponsorBlock");

    NSArray *configs = @[
        @{@"tag": @78901, @"show": @(showPiP), @"icon": @"pip.enter", @"sel": @"ytl_didTapPiP:"},
        @{@"tag": @78902, @"show": @(showMute), @"icon": @"speaker.wave.2", @"sel": @"ytl_didTapMute:"},
        @{@"tag": @78903, @"show": @(showLock), @"icon": ytlOverlayLocked ? @"lock.fill" : @"lock.open", @"sel": @"ytl_didTapLock:"},
        @{@"tag": @78904, @"show": @(showSB), @"icon": @"shield.lefthalf.filled", @"sel": @"ytl_didTapSponsorBlock:"},
        @{@"tag": @78905, @"show": @(showFS), @"icon": @"arrow.up.left.and.arrow.down.right", @"sel": @"ytl_didTapFullscreen:"}
    ];

    CGFloat x = 16.0;
    CGFloat y = 12.0;
    for (NSDictionary *cfg in configs) {
        NSInteger tag = [cfg[@"tag"] integerValue];
        BOOL show = [cfg[@"show"] boolValue];
        UIButton *btn = (UIButton *)[self viewWithTag:tag];
        if (!show) {
            [btn removeFromSuperview];
            continue;
        }
        if (!btn) {
            btn = [UIButton buttonWithType:UIButtonTypeSystem];
            btn.tag = tag;
            btn.tintColor = [UIColor whiteColor];
            btn.backgroundColor = [UIColor colorWithWhite:0.0 alpha:0.35];
            btn.layer.cornerRadius = 16.0;
            [btn addTarget:self action:NSSelectorFromString(cfg[@"sel"]) forControlEvents:UIControlEventTouchUpInside];
            [self addSubview:btn];
        }
        if (@available(iOS 13.0, *)) {
            [btn setImage:[UIImage systemImageNamed:cfg[@"icon"]] forState:UIControlStateNormal];
        }
        btn.frame = CGRectMake(x, y, 32.0, 32.0);
        x += 40.0;
    }
}

%new
- (void)ytl_didTapPiP:(UIButton *)sender {
    YTPlayerViewController *vc = self.playerViewController ?: ytlActivePlayerVC;
    SEL pipSel = NSSelectorFromString(@"startPictureInPicture");
    if (vc && [vc respondsToSelector:pipSel]) {
        ((void (*)(id, SEL))objc_msgSend)(vc, pipSel);
    } else if (vc.activeVideo && [vc.activeVideo respondsToSelector:pipSel]) {
        ((void (*)(id, SEL))objc_msgSend)(vc.activeVideo, pipSel);
    } else {
        [[%c(YTToastResponderEvent) eventWithMessage:LOC(@"PiPButton") firstResponder:vc] send];
    }
}

%new
- (void)ytl_didTapMute:(UIButton *)sender {
    YTPlayerViewController *vc = self.playerViewController ?: ytlActivePlayerVC;
    id video = vc.activeVideo;
    if (video && [video respondsToSelector:@selector(isMuted)] && [video respondsToSelector:@selector(setMuted:)]) {
        BOOL muted = ((BOOL (*)(id, SEL))objc_msgSend)(video, @selector(isMuted));
        ((void (*)(id, SEL, BOOL))objc_msgSend)(video, @selector(setMuted:), !muted);
        if (@available(iOS 13.0, *)) {
            [sender setImage:[UIImage systemImageNamed:!muted ? @"speaker.slash" : @"speaker.wave.2"] forState:UIControlStateNormal];
        }
    }
}

%new
- (void)ytl_didTapLock:(UIButton *)sender {
    ytlOverlayLocked = !ytlOverlayLocked;
    if (@available(iOS 13.0, *)) {
        [sender setImage:[UIImage systemImageNamed:ytlOverlayLocked ? @"lock.fill" : @"lock.open"] forState:UIControlStateNormal];
    }
    [[%c(YTToastResponderEvent) eventWithMessage:ytlOverlayLocked ? LOC(@"LockButton") : LOC(@"Done") firstResponder:self.playerViewController] send];
}

%new
- (void)ytl_didTapFullscreen:(UIButton *)sender {
    YTPlayerViewController *vc = self.playerViewController ?: ytlActivePlayerVC;
    id watchController = [vc valueForKey:@"_UIDelegate"];
    if ([watchController respondsToSelector:@selector(showFullScreen)]) {
        [watchController performSelector:@selector(showFullScreen)];
    }
}

%new
- (void)ytl_didTapSponsorBlock:(UIButton *)sender {
    BOOL enabled = !ytlBool(@"enableSponsorBlock");
    ytlSetBool(enabled, @"enableSponsorBlock");
    [[%c(YTToastResponderEvent) eventWithMessage:[NSString stringWithFormat:@"SponsorBlock: %@", enabled ? LOC(@"Yes") : LOC(@"No")] firstResponder:self.playerViewController] send];
}
%end

// Remove HUD Messages & Compact Toast
%hook YTHUDMessageView
- (id)initWithMessage:(id)arg1 dismissHandler:(id)arg2 { return ytlBool(@"noHUDMsgs") ? nil : %orig; }
- (void)layoutSubviews {
    %orig;
    if (ytlBool(@"compactToast")) {
        UIView *view = (UIView *)self;
        CGRect f = view.frame;
        if (f.size.height > 36.0) {
            f.size.height = 36.0;
            view.frame = f;
        }
        view.layer.cornerRadius = view.frame.size.height / 2.0;
        view.clipsToBounds = YES;
    }
}
%end

%hook YTColdConfig
// Hide Next & Previous buttons
- (BOOL)removeNextPaddleForSingletonVideos { return ytlBool(@"hidePrevNext") ? YES : %orig; }
- (BOOL)removePreviousPaddleForSingletonVideos { return ytlBool(@"hidePrevNext") ? YES : %orig; }
// Replace Next & Previous with Fast Forward & Rewind buttons
- (BOOL)replaceNextPaddleWithFastForwardButtonForSingletonVods { return ytlBool(@"replacePrevNext") ? YES : %orig; }
- (BOOL)replacePreviousPaddleWithRewindButtonForSingletonVods { return ytlBool(@"replacePrevNext") ? YES : %orig; }
// Disable Free Zoom
- (BOOL)videoZoomFreeZoomEnabledGlobalConfig { return ytlBool(@"noFreeZoom") ? NO : %orig; }
// Stick Sort Buttons in Comments Section
- (BOOL)enableHideChipsInTheCommentsHeaderOnScrollIos { return ytlBool(@"stickSortComments") ? NO : %orig; }
// Hide Sort Buttons in Comments Section
- (BOOL)enableChipsInTheCommentsHeaderIos { return ytlBool(@"hideSortComments") ? NO : %orig; }
// Use System Theme
- (BOOL)shouldUseAppThemeSetting { return YES; }
// Dismiss Panel By Swiping in Fullscreen Mode
- (BOOL)isLandscapeEngagementPanelSwipeRightToDismissEnabled { return YES; }
// Remove Video in Playlist By Swiping To The Right
- (BOOL)enableSwipeToRemoveInPlaylistWatchEp { return YES; }
// Enable Old-style Minibar For Playlist Panel
- (BOOL)queueClientGlobalConfigEnableFloatingPlaylistMinibar { return ytlBool(@"playlistOldMinibar") ? NO : %orig; }
%end

// Remove Dark Background in Overlay
%hook YTMainAppVideoPlayerOverlayView
- (void)setBackgroundVisible:(BOOL)arg1 isGradientBackground:(BOOL)arg2 { ytlBool(@"noDarkBg") ? %orig(NO, arg2) : %orig; }
%end

// No Endscreen Cards
%hook YTCreatorEndscreenView
- (void)setHidden:(BOOL)arg1 { ytlBool(@"endScreenCards") ? %orig(YES) : %orig; }
%end

%hook YTAutonavEndscreenController
- (void)showEndscreen {
    if (ytlBool(@"noAutonavEndScreenCards")) return;
    %orig;
}
%end

%hook YTAutonavEndscreenView
- (void)setHidden:(BOOL)arg1 { ytlBool(@"noAutonavEndScreenCards") ? %orig(YES) : %orig; }
%end

// Disable Fullscreen Actions
%hook YTFullscreenActionsView
- (BOOL)enabled { return ytlBool(@"noFullscreenActions") ? NO : YES; }
- (void)setEnabled:(BOOL)arg1 { ytlBool(@"noFullscreenActions") ? %orig(NO) : %orig; }
%end

// Dont Show Related Videos on Finish
%hook YTFullscreenEngagementOverlayController
- (void)setRelatedVideosVisible:(BOOL)arg1 { ytlBool(@"noRelatedVids") ? %orig(NO) : %orig; }
%end

// Hide Paid Promotion Cards
%hook YTMainAppVideoPlayerOverlayViewController
- (void)setPaidContentWithPlayerData:(id)data { if (!ytlBool(@"noPromotionCards")) %orig; }
- (void)playerOverlayProvider:(YTPlayerOverlayProvider *)provider didInsertPlayerOverlay:(YTPlayerOverlay *)overlay {
    if ([[overlay overlayIdentifier] isEqualToString:@"player_overlay_paid_content"] && ytlBool(@"noPromotionCards")) return;
    %orig;
}
%end

%hook YTInlineMutedPlaybackPlayerOverlayViewController
- (void)setPaidContentWithPlayerData:(id)data { if (!ytlBool(@"noPromotionCards")) %orig; }
%end

%hook YTInlinePlayerBarContainerView
- (void)setPlayerBarAlpha:(CGFloat)alpha { ytlBool(@"persistentProgressBar") ? %orig(1.0) : %orig; }
%end

// Remove Watermarks
%hook YTAnnotationsViewController
- (void)loadFeaturedChannelWatermark { if (!ytlBool(@"noWatermarks")) %orig; }
%end

%hook YTMainAppVideoPlayerOverlayView
- (BOOL)isWatermarkEnabled { return ytlBool(@"noWatermarks") ? NO : %orig; }
%end

// Forcibly Enable Miniplayer
%hook YTWatchMiniBarViewController
- (void)updateMiniBarPlayerStateFromRenderer { if (!ytlBool(@"miniplayer")) %orig; }
%end

// Portrait Fullscreen
%hook YTWatchViewController
- (unsigned long long)allowedFullScreenOrientations { return ytlBool(@"portraitFullscreen") ? UIInterfaceOrientationMaskAllButUpsideDown : %orig; }
%end

// Disable Autoplay
%hook YTPlaybackConfig
- (void)setStartPlayback:(BOOL)arg1 { ytlBool(@"disableAutoplay") ? %orig(NO) : %orig; }
%end

// Skip Content Warning (https://github.com/qnblackcat/uYouPlus/blob/main/uYouPlus.xm#L452-L454)
%hook YTPlayabilityResolutionUserActionUIController
- (void)showConfirmAlert {
    if (ytlBool(@"noContentWarning") && [self respondsToSelector:@selector(confirmAlertDidPressConfirm)]) {
        [self confirmAlertDidPressConfirm];
        return;
    }
    %orig;
}
- (void)showConfirmAlertWithCompletion:(id)completion {
    if (ytlBool(@"noContentWarning") && [self respondsToSelector:@selector(confirmAlertDidPressConfirm)]) {
        [self confirmAlertDidPressConfirm];
        return;
    }
    %orig;
}
%end

// Classic Video Quality (https://github.com/PoomSmart/YTClassicVideoQuality)
%hook YTVideoQualitySwitchControllerFactory
- (id)videoQualitySwitchControllerWithParentResponder:(id)responder {
    Class originalClass = %c(YTVideoQualitySwitchOriginalController);
    return ytlBool(@"classicQuality") && originalClass ? [[originalClass alloc] initWithParentResponder:responder] : %orig;
}
%end

// Extra Speed Options
%hook YTVarispeedSwitchController
- (void)setDelegate:(id)arg1 {
    NSMutableArray *optionsCopy = [[self valueForKey:@"_options"] mutableCopy];
    NSArray *speedOptions = @[@"2.5", @"3", @"3.5", @"4", @"5"];

    for (NSString *title in speedOptions) {
        float rate = [title floatValue];
        YTVarispeedSwitchControllerOption *option = [[%c(YTVarispeedSwitchControllerOption) alloc] initWithTitle:title rate:rate];
        [optionsCopy addObject:option];
    }

    if (ytlBool(@"extraSpeedOptions")) [self setValue:[optionsCopy copy] forKey:@"_options"];

    return %orig;
}
%end

// Temprorary Fix For 'Classic Video Quality' and 'Extra Speed Options'
%hook YTVersionUtils
+ (NSString *)appVersion {
    NSString *originalVersion = %orig;
    NSString *fakeVersion = @"18.18.2";

    return (!ytlBool(@"classicQuality") && !ytlBool(@"extraSpeedOptions") && [originalVersion compare:fakeVersion options:NSNumericSearch] == NSOrderedDescending) ? originalVersion : fakeVersion;
}
%end

// Show real version in YT Settings
%hook YTSettingsCell
- (void)setDetailText:(id)arg1 {
    NSDictionary *infoDictionary = [[NSBundle mainBundle] infoDictionary];
    NSString *appVersion = infoDictionary[@"CFBundleShortVersionString"];

    if ([arg1 isEqualToString:@"18.18.2"]) {
        arg1 = appVersion;
    } %orig(arg1);
}
%end

// Disable Snap To Chapter & Tap To Seek
%hook YTSegmentableInlinePlayerBarView
- (void)didMoveToWindow {
    %orig;
    if (ytlBool(@"dontSnapToChapter")) self.enableSnapToChapter = NO;
    if (ytlBool(@"tapToSeek") && ![self viewWithTag:78910]) {
        UITapGestureRecognizer *tap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(ytl_handleTapToSeek:)];
        [self addGestureRecognizer:tap];
        UIView *marker = [[UIView alloc] initWithFrame:CGRectZero];
        marker.tag = 78910;
        marker.hidden = YES;
        [self addSubview:marker];
    }
}

%new
- (void)ytl_handleTapToSeek:(UITapGestureRecognizer *)gesture {
    if (!ytlBool(@"tapToSeek") || !ytlActivePlayerVC.activeVideo) return;
    CGFloat width = self.bounds.size.width;
    if (width <= 0) return;
    CGFloat x = [gesture locationInView:self].x;
    double fraction = MAX(0.0, MIN(1.0, x / width));
    double total = ytlActivePlayerVC.activeVideo.totalMediaTime;
    if (total > 0) {
        YTLiteSeekVideo(ytlActivePlayerVC.activeVideo, fraction * total);
    }
}
%end

// Red Progress Bar and Gray Buffer Progress
%hook YTInlinePlayerBarContainerView
- (id)quietProgressBarColor { return ytlBool(@"redProgressBar") ? [UIColor redColor] : %orig; }
%end

%hook YTSegmentableInlinePlayerBarView
- (void)setBufferedProgressBarColor:(id)arg1 { if (ytlBool(@"redProgressBar")) %orig([UIColor colorWithRed:0.65 green:0.65 blue:0.65 alpha:0.60]); }
%end

// Disable Hints
%hook YTSettings
- (BOOL)areHintsDisabled { return ytlBool(@"noHints") ? YES : NO; }
- (void)setHintsDisabled:(BOOL)arg1 { ytlBool(@"noHints") ? %orig(YES) : %orig; }
%end

%hook YTUserDefaults
- (BOOL)areHintsDisabled { return ytlBool(@"noHints") ? YES : NO; }
- (void)setHintsDisabled:(BOOL)arg1 { ytlBool(@"noHints") ? %orig(YES) : %orig; }
%end

void addEndTime(YTPlayerViewController *self, YTSingleVideoController *video, YTSingleVideoTime *time) {
    if (!ytlBool(@"videoEndTime")) return;

    CGFloat rate = video.playbackRate != 0 ? video.playbackRate : 1.0;
    NSTimeInterval remainingTime = (lround(video.totalMediaTime) - lround(time.time)) / rate;

    NSDate *estimatedEndTime = [NSDate dateWithTimeIntervalSinceNow:remainingTime];

    NSDateFormatter *dateFormatter = [[NSDateFormatter alloc] init];
    [dateFormatter setLocale:[[NSLocale alloc] initWithLocaleIdentifier:@"en_US_POSIX"]];
    [dateFormatter setDateFormat:ytlBool(@"24hrFormat") ? @"HH:mm" : @"h:mm a"];

    NSString *formattedEndTime = [dateFormatter stringFromDate:estimatedEndTime];

    YTPlayerView *playerView = (YTPlayerView *)self.view;
    if (![playerView.overlayView isKindOfClass:%c(YTMainAppVideoPlayerOverlayView)]) return;

    YTMainAppVideoPlayerOverlayView *overlay = (YTMainAppVideoPlayerOverlayView*)playerView.overlayView;
    YTLabel *durationLabel = overlay.playerBar.durationLabel;
    overlay.playerBar.endTimeString = formattedEndTime;

    if (![durationLabel.text containsString:formattedEndTime]) {
        durationLabel.text = [durationLabel.text stringByAppendingString:[NSString stringWithFormat:@" • %@", formattedEndTime]];
        [durationLabel sizeToFit];
    }
}

void loopPlayback(YTPlayerViewController *self, YTSingleVideoController *video, YTSingleVideoTime *time) {
    if (!ytlBool(@"loopButton")) return;
    if (video.totalMediaTime > 0.5 && floor(time.time) >= floor(video.totalMediaTime)) {
        if ([video respondsToSelector:@selector(seekToTime:)]) {
            [video performSelector:@selector(seekToTime:) withObject:@0.0];
        }
    }
}

void autoSkipShorts(YTPlayerViewController *self, YTSingleVideoController *video, YTSingleVideoTime *time) {
    if (!ytlBool(@"autoSkipShorts")) return;

    if (floor(time.time) >= floor(video.totalMediaTime)) {
        if ([self.parentViewController isKindOfClass:%c(YTShortsPlayerViewController)]) {
            YTShortsPlayerViewController *shortsVC = (YTShortsPlayerViewController *)self.parentViewController;

            if ([shortsVC respondsToSelector:@selector(reelContentViewRequestsAdvanceToNextVideo:)]) {
                [shortsVC performSelector:@selector(reelContentViewRequestsAdvanceToNextVideo:)];
            }
        }
    }
}

void checkSponsorBlock(YTPlayerViewController *self, YTSingleVideoController *video, YTSingleVideoTime *time) {
    if (!ytlBool(@"enableSponsorBlock")) return;
    NSString *vid = self.contentVideoID;
    if (!vid.length) return;
    YTSBSegment *seg = [[YTSponsorBlock sharedInstance] segmentToSkipForVideoID:vid atTime:time.time];
    if (seg) {
        YTLiteSeekVideo(video, seg.endTime);
        [[YTSponsorBlock sharedInstance] triggerSkipFeedback];
        [[%c(YTToastResponderEvent) eventWithMessage:[NSString stringWithFormat:@"SponsorBlock: %@", seg.category] firstResponder:self] send];
    }
    if (ytlBool(@"durationWithoutSegments") && video.totalMediaTime > 0) {
        double skipped = [[YTSponsorBlock sharedInstance] totalSkippedDurationForVideoID:vid];
        if (skipped > 1.0) {
            YTPlayerView *playerView = (YTPlayerView *)self.view;
            if ([playerView.overlayView isKindOfClass:%c(YTMainAppVideoPlayerOverlayView)]) {
                YTMainAppVideoPlayerOverlayView *overlay = (YTMainAppVideoPlayerOverlayView *)playerView.overlayView;
                YTLabel *durationLabel = overlay.playerBar.durationLabel;
                NSInteger netSec = MAX(0, (NSInteger)lround(video.totalMediaTime - skipped));
                NSString *netStr = [NSString stringWithFormat:@"(%ld:%02ld)", (long)(netSec / 60), (long)(netSec % 60)];
                if (durationLabel.text && ![durationLabel.text containsString:netStr]) {
                    durationLabel.text = [durationLabel.text stringByAppendingFormat:@" %@", netStr];
                    [durationLabel sizeToFit];
                }
            }
        }
    }
}

void checkSleepTimerEndOfVideo(YTPlayerViewController *self, YTSingleVideoController *video, YTSingleVideoTime *time) {
    if (ytlSleepAtEndOfVideo && video.totalMediaTime > 1.0 && time.time >= (video.totalMediaTime - 1.0)) {
        ytlSleepAtEndOfVideo = NO;
        [self pause];
        [[%c(YTToastResponderEvent) eventWithMessage:LOC(@"SleepTimer.EndOfVideo") firstResponder:self] send];
    }
}

%hook YTPlayerViewController
- (void)loadWithPlayerTransition:(id)arg1 playbackConfig:(id)arg2 {
    %orig;
    ytlActivePlayerVC = self;

    if (ytlBool(@"enableSponsorBlock") && self.contentVideoID.length) {
        [[YTSponsorBlock sharedInstance] fetchSegmentsForVideoID:self.contentVideoID];
    }
    if (ytlBool(@"ignoreAutoDub")) {
        [self performSelector:@selector(ytl_selectOriginalAudioTrack) withObject:nil afterDelay:1.0];
    }
    if (ytlInt(@"wiFiQualityIndex") != 0 || ytlInt(@"cellQualityIndex") != 0) [self performSelector:@selector(autoQuality) withObject:nil afterDelay:1.0];
    if (ytlBool(@"autoFullscreen")) [self performSelector:@selector(autoFullscreen) withObject:nil afterDelay:0.75];
    if (ytlBool(@"shortsToRegular")) [self performSelector:@selector(shortsToRegular) withObject:nil afterDelay:0.75];
    if (ytlInt(@"autoSpeedIndex") != 3) [self performSelector:@selector(setAutoSpeed) withObject:nil afterDelay:0.75];
    if (ytlBool(@"disableAutoCaptions")) [self performSelector:@selector(turnOffCaptions) withObject:nil afterDelay:1.0];
}

%new
- (void)ytl_selectOriginalAudioTrack {
    id video = self.activeVideo;
    if (!video || ![video respondsToSelector:@selector(selectableAudioFormats)]) return;
    NSArray *audioFormats = [video performSelector:@selector(selectableAudioFormats)];
    for (id fmt in audioFormats) {
        NSString *desc = [[fmt description] lowercaseString];
        if ([desc containsString:@"original"] || ([fmt respondsToSelector:@selector(isDefaultAudioTrack)] && [[fmt valueForKey:@"isDefaultAudioTrack"] boolValue])) {
            SEL setAudioSel = NSSelectorFromString(@"setActiveAudioTrack:");
            if ([self respondsToSelector:setAudioSel]) {
                ((void (*)(id, SEL, id))objc_msgSend)(self, setAudioSel, fmt);
            }
            break;
        }
    }
}

%new
- (void)autoFullscreen {
    YTWatchController *watchController = [self valueForKey:@"_UIDelegate"];
    [watchController showFullScreen];
}

%new
- (void)shortsToRegular {
    if (self.contentVideoID != nil && [self.parentViewController isKindOfClass:NSClassFromString(@"YTShortsPlayerViewController")]) {
        NSString *vidLink = [NSString stringWithFormat:@"vnd.youtube://%@", self.contentVideoID];
        if ([[UIApplication sharedApplication] canOpenURL:[NSURL URLWithString:vidLink]]) {
            [[UIApplication sharedApplication] openURL:[NSURL URLWithString:vidLink] options:@{} completionHandler:nil];
        }
    }
}

%new
- (void)turnOffCaptions {
    if ([self.view.superview isKindOfClass:NSClassFromString(@"YTWatchView")]) {
        [self setActiveCaptionTrack:nil];
    }
}

%new
- (void)setAutoSpeed {
    if ([self.activeVideoPlayerOverlay isKindOfClass:NSClassFromString(@"YTMainAppVideoPlayerOverlayViewController")]
        && [self.view.superview isKindOfClass:NSClassFromString(@"YTWatchView")]) {
        YTMainAppVideoPlayerOverlayViewController *overlayVC = (YTMainAppVideoPlayerOverlayViewController *)self.activeVideoPlayerOverlay;

        NSArray *speedLabels = @[@0.25, @0.5, @0.75, @1.0, @1.25, @1.5, @1.75, @2.0, @3.0, @4.0, @5.0];
        [overlayVC setPlaybackRate:[speedLabels[ytlInt(@"autoSpeedIndex")] floatValue]];
    }
}

%new
- (void)autoQuality {
    if (![self.view.superview isKindOfClass:NSClassFromString(@"YTWatchView")]) {
        return;
    }

    NetworkStatus status = [[Reachability reachabilityForInternetConnection] currentReachabilityStatus];
    NSInteger kQualityIndex = status == ReachableViaWiFi ? ytlInt(@"wiFiQualityIndex") : ytlInt(@"cellQualityIndex");

    NSString *bestQualityLabel;
    int highestResolution = 0;
    for (MLFormat *format in self.activeVideo.selectableVideoFormats) {
        int reso = format.singleDimensionResolution;
        if (reso > highestResolution) {
            highestResolution = reso;
            bestQualityLabel = format.qualityLabel;
        }
    }

    NSArray *qualityLabels = @[@"Default", bestQualityLabel, @"2160p60", @"2160p", @"1440p60", @"1440p", @"1080p60", @"1080p", @"720p60", @"720p", @"480p", @"360p"];
    NSString *qualityLabel = qualityLabels[kQualityIndex];

    if (![qualityLabel isEqualToString:bestQualityLabel]) {
        BOOL exactMatch = NO;
        NSString *closestQualityLabel = qualityLabel;

        for (MLFormat *format in self.activeVideo.selectableVideoFormats) {
            if ([format.qualityLabel isEqualToString:qualityLabel]) {
                exactMatch = YES;
                break;
            }
        }

        if (!exactMatch) {
            NSInteger bestQualityDifference = NSIntegerMax;

            for (MLFormat *format in self.activeVideo.selectableVideoFormats) {
                NSArray *formatСomponents = [format.qualityLabel componentsSeparatedByString:@"p"];
                NSArray *targetComponents = [qualityLabel componentsSeparatedByString:@"p"];
                if (formatСomponents.count == 2) {
                    NSInteger formatQuality = [formatСomponents.firstObject integerValue];
                    NSInteger targetQuality = [targetComponents.firstObject integerValue];
                    NSInteger difference = labs(formatQuality - targetQuality);
                    if (difference < bestQualityDifference) {
                        bestQualityDifference = difference;
                        closestQualityLabel = format.qualityLabel;
                    }
                }
            }

            qualityLabel = closestQualityLabel;
        }
    }

    MLQuickMenuVideoQualitySettingFormatConstraint *fc = [[%c(MLQuickMenuVideoQualitySettingFormatConstraint) alloc] init];
    if ([fc respondsToSelector:@selector(initWithVideoQualitySetting:formatSelectionReason:qualityLabel:)]) {
        [self.activeVideo setVideoFormatConstraint:[fc initWithVideoQualitySetting:3 formatSelectionReason:2 qualityLabel:qualityLabel]];
    }
}

- (void)singleVideo:(YTSingleVideoController *)video currentVideoTimeDidChange:(YTSingleVideoTime *)time {
    %orig;

    addEndTime(self, video, time);
    autoSkipShorts(self, video, time);
    loopPlayback(self, video, time);
    checkSponsorBlock(self, video, time);
    checkSleepTimerEndOfVideo(self, video, time);
}

- (void)potentiallyMutatedSingleVideo:(YTSingleVideoController *)video currentVideoTimeDidChange:(YTSingleVideoTime *)time {
    %orig;

    addEndTime(self, video, time);
    autoSkipShorts(self, video, time);
    loopPlayback(self, video, time);
    checkSponsorBlock(self, video, time);
    checkSleepTimerEndOfVideo(self, video, time);
}
%end

%hook YTInlinePlayerBarContainerView
%property (nonatomic, strong) NSString *endTimeString;
- (void)setPeekableViewVisible:(BOOL)visible {
    %orig;

    if (!ytlBool(@"videoEndTime")) return;

    if (self.endTimeString && ![self.durationLabel.text containsString:self.endTimeString]) {
        self.durationLabel.text = [self.durationLabel.text stringByAppendingString:[NSString stringWithFormat:@" • %@", self.endTimeString]];
        [self.durationLabel sizeToFit];
    }
}
%end

// Exit Fullscreen on Finish
%hook YTWatchFlowController
- (BOOL)shouldExitFullScreenOnFinish { return ytlBool(@"exitFullscreen") ? YES : NO; }
%end

%hook YTMainAppVideoPlayerOverlayViewController
// Disable Double Tap To Seek
- (BOOL)allowDoubleTapToSeekGestureRecognizer { return ytlBool(@"noDoubleTapToSeek") ? NO : %orig; }

// Disable Two Finger Double Tap
- (BOOL)allowTwoFingerDoubleTapGestureRecognizer { return ytlBool(@"noTwoFingerSnapToChapter") ? NO : %orig; }

// Copy Timestamped Link by Pressing On Pause
- (void)didPressPause:(id)arg1 {
    %orig;

    if (ytlBool(@"copyWithTimestamp")) {
        NSInteger mediaTimeInteger = (NSInteger)self.mediaTime;
        NSString *currentTimeLink = [NSString stringWithFormat:@"https://www.youtube.com/watch?v=%@&t=%lds", self.videoID, mediaTimeInteger];

        UIPasteboard *pasteboard = [UIPasteboard generalPasteboard];
        pasteboard.string = currentTimeLink;
    }
}
%end

// Fit 'Play All' Buttons Text For Localizations
%hook YTQTMButton
- (UILabel *)titleLabel {
    UILabel *label = %orig;

    if ([self.accessibilityIdentifier isEqualToString:@"id.playlist.playall.button"]) {
        label.adjustsFontSizeToFitWidth = YES;
    }

    return label;
}
%end

// Fit Shorts Button Labels For Localizations
%hook YTReelPlayerButton
- (UILabel *)titleLabel {
    UILabel *label = %orig;
    label.adjustsFontSizeToFitWidth = YES;

    return label;
}
%end

// Fix Playlist Mini-bar Height For Small Screens
%hook YTPlaylistMiniBarView
- (void)setFrame:(CGRect)frame {
    if (frame.size.height < 54.0) frame.size.height = 54.0;
    %orig(frame);
}
%end

// Remove "Play next in queue" from the menu @PoomSmart (https://github.com/qnblackcat/uYouPlus/issues/1138#issuecomment-1606415080)
%hook YTMenuItemVisibilityHandler
- (BOOL)shouldShowServiceItemRenderer:(YTIMenuConditionalServiceItemRenderer *)renderer {
    if (ytlBool(@"removePlayNext") && renderer.icon.iconType == 251) {
        return NO;
    } return %orig;
}
%end

// Remove Download button from the menu
%hook YTDefaultSheetController
- (void)addAction:(YTActionSheetAction *)action {
    NSString *identifier = [action valueForKey:@"_accessibilityIdentifier"];
    NSString *title = [action valueForKey:@"_title"];

    NSDictionary *actionsToRemove = @{
        @"7": @(ytlBool(@"removeDownloadMenu")),
        @"1": @(ytlBool(@"removeWatchLaterMenu")),
        @"3": @(ytlBool(@"removeSaveToPlaylistMenu")),
        @"5": @(ytlBool(@"removeShareMenu")),
        @"12": @(ytlBool(@"removeNotInterestedMenu")),
        @"31": @(ytlBool(@"removeDontRecommendMenu")),
        @"58": @(ytlBool(@"removeReportMenu"))
    };

    if ([actionsToRemove[identifier] boolValue]) {
        return;
    }

    if (title && [title isKindOfClass:[NSString class]]) {
        NSString *lowerTitle = [title lowercaseString];
        if (ytlBool(@"removeRemixMenu") && [lowerTitle containsString:@"remix"]) return;
        if (ytlBool(@"removeYTMMenu") && ([lowerTitle containsString:@"music"] || [lowerTitle containsString:@"ytm"])) return;
        if (ytlBool(@"removeFeedbackMenu") && [lowerTitle containsString:@"feedback"]) return;
        if (ytlBool(@"removePlayLast") && ([lowerTitle containsString:@"queue"] || [lowerTitle containsString:@"play last"])) return;
        if (ytlBool(@"removePlayOnDifferent") && [lowerTitle containsString:@"different device"]) return;
    }

    if (ytlBool(@"sleepTimer") && [identifier isEqualToString:@"5"]) {
        YTActionSheetAction *sleepAction = [%c(YTActionSheetAction) actionWithTitle:LOC(@"SleepTimer") iconImage:YTImageNamed(@"yt_outline_clock_24pt") style:0 handler:^{
            YTDefaultSheetController *timerSheet = [%c(YTDefaultSheetController) sheetControllerWithParentResponder:nil];
            NSArray *durations = @[@10, @15, @30, @45, @60];
            for (NSNumber *mins in durations) {
                [timerSheet addAction:[%c(YTActionSheetAction) actionWithTitle:[NSString stringWithFormat:@"%ld min", (long)mins.integerValue] iconImage:YTImageNamed(@"yt_outline_clock_24pt") style:0 handler:^{
                    YTLiteStartSleepTimer(mins.doubleValue, [%c(YTUIUtils) topViewControllerForPresenting]);
                }]];
            }
            [timerSheet addAction:[%c(YTActionSheetAction) actionWithTitle:LOC(@"SleepTimer.EndOfVideo") iconImage:YTImageNamed(@"yt_outline_clock_24pt") style:0 handler:^{
                [ytlSleepTimer invalidate];
                ytlSleepTimer = nil;
                ytlSleepAtEndOfVideo = YES;
                [[%c(YTToastResponderEvent) eventWithMessage:LOC(@"SleepTimer.EndOfVideo") firstResponder:[%c(YTUIUtils) topViewControllerForPresenting]] send];
            }]];
            [timerSheet addAction:[%c(YTActionSheetAction) actionWithTitle:LOC(@"Cancel") iconImage:YTImageNamed(@"yt_outline_x_mark_24pt") style:0 handler:^{
                YTLiteStartSleepTimer(0, [%c(YTUIUtils) topViewControllerForPresenting]);
            }]];
            [timerSheet presentFromViewController:[%c(YTUIUtils) topViewControllerForPresenting] animated:YES completion:nil];
        }];
        %orig(sleepAction);
    }

    %orig;
}
%end

// Hide buttons under the video player (@PoomSmart)
static BOOL findCell(ASNodeController *nodeController, NSArray <NSString *> *identifiers) {
    for (id child in [nodeController children]) {
        if ([child isKindOfClass:%c(ELMNodeController)]) {
            NSArray <ELMComponent *> *elmChildren = [(ELMNodeController *)child children];
            for (ELMComponent *elmChild in elmChildren) {
                for (NSString *identifier in identifiers) {
                    if ([[elmChild description] containsString:identifier])
                        return YES;
                }
            }
        }

        if ([child isKindOfClass:%c(ASNodeController)]) {
            ASDisplayNode *childNode = ((ASNodeController *)child).node; // ELMContainerNode
            NSArray *yogaChildren = childNode.yogaChildren;
            for (ASDisplayNode *displayNode in yogaChildren) {
                if ([identifiers containsObject:displayNode.accessibilityIdentifier])
                    return YES;
            }

            return findCell(child, identifiers);
        }

        return NO;
    }
    return NO;
}

%hook ASCollectionView
- (CGSize)sizeForElement:(ASCollectionElement *)element {
    if ([self.accessibilityIdentifier isEqualToString:@"id.video.scrollable_action_bar"]) {
        ASCellNode *node = [element node];
        ASNodeController *nodeController = [node controller];

        if ((ytlBool(@"noPlayerRemixButton") || ytlBool(@"playerNoRemix")) && findCell(nodeController, @[@"id.video.remix.button", @"remix"])) {
            return CGSizeZero;
        }

        if ((ytlBool(@"noPlayerClipButton") || ytlBool(@"playerNoClip")) && findCell(nodeController, @[@"clip_button.eml", @"clip"])) {
            return CGSizeZero;
        }

        if ((ytlBool(@"noPlayerDownloadButton") || ytlBool(@"playerNoDownload")) && findCell(nodeController, @[@"id.ui.add_to.offline.button", @"download"])) {
            return CGSizeZero;
        }

        if (ytlBool(@"playerNoThanks") && findCell(nodeController, @[@"id.video.thanks.button", @"thanks"])) {
            return CGSizeZero;
        }

        if (ytlBool(@"playerNoHype") && findCell(nodeController, @[@"id.video.hype.button", @"hype"])) {
            return CGSizeZero;
        }

        if (ytlBool(@"playerNoAsk") && findCell(nodeController, @[@"id.video.ask.button", @"ask"])) {
            return CGSizeZero;
        }

        if (ytlBool(@"playerNoReport") && findCell(nodeController, @[@"id.video.report.button", @"report"])) {
            return CGSizeZero;
        }

        if (ytlBool(@"playerNoSave") && findCell(nodeController, @[@"id.video.save.button", @"save", @"playlist"])) {
            return CGSizeZero;
        }

        if (ytlBool(@"playerNoShare") && findCell(nodeController, @[@"id.video.share.button", @"share"])) {
            return CGSizeZero;
        }

        if (ytlBool(@"playerNoStopAds") && findCell(nodeController, @[@"stop_ads", @"stopads"])) {
            return CGSizeZero;
        }

        if (ytlBool(@"noSubUnderPlayer") && findCell(nodeController, @[@"subscribe_button", @"subscribe"])) {
            return CGSizeZero;
        }
    }

    return %orig;
}
%end

// Remove Premium Pop-up, Horizontal Video Carousel and Shorts (https://github.com/MiRO92/YTNoShorts)
%hook YTAsyncCollectionView
- (id)cellForItemAtIndexPath:(NSIndexPath *)indexPath {
    UICollectionViewCell *cell = %orig;

    if ([cell isKindOfClass:objc_lookUpClass("_ASCollectionViewCell")]) {
        _ASCollectionViewCell *cell = %orig;
        if ([cell respondsToSelector:@selector(node)]) {
            NSString *idToRemove = [[cell node] accessibilityIdentifier];
            BOOL inSubsTab = [ytlCurrentPivotIdentifier isEqualToString:@"FEsubscriptions"];
            BOOL shouldHideShorts = ytlBool(@"hideShorts") && !(inSubsTab && ytlBool(@"keepSubsShorts"));
            BOOL shouldHidePlaylists = (ytlBool(@"removePlaylists") || ytlBool(@"removeMixPlaylists")) && !(inSubsTab && ytlBool(@"keepPlaylistsInSubscriptions"));
            if ([idToRemove isEqualToString:@"statement_banner.view"] ||
                (([idToRemove isEqualToString:@"eml.shorts-grid"] || [idToRemove isEqualToString:@"eml.shorts-shelf"]) && shouldHideShorts) ||
                ([idToRemove containsString:@"playable"] && ytlBool(@"removePlayables")) ||
                ([idToRemove containsString:@"members-only"] && ytlBool(@"removeMembersOnly")) ||
                ([idToRemove containsString:@"upcoming"] && ytlBool(@"removeUpcomingLives")) ||
                ([idToRemove containsString:@"live"] && ytlBool(@"removeLiveVids")) ||
                (([idToRemove containsString:@"past_live"] || [idToRemove containsString:@"streamed"] || [idToRemove containsString:@"vod_live"]) && ytlBool(@"removePastLives")) ||
                (([idToRemove containsString:@"channel_list_sub_menu"] || [idToRemove containsString:@"subs_channel_bar"]) && ytlBool(@"noSubsBar")) ||
                ([idToRemove containsString:@"more-topics"] && ytlBool(@"removeMoreTopics")) ||
                (([idToRemove containsString:@"comment_teaser"] || [idToRemove containsString:@"inline_comment"]) && ytlBool(@"removeInlineComment")) ||
                ([idToRemove containsString:@"comment_guidelines"] && ytlBool(@"removeCommentGuidelines")) ||
                ([idToRemove containsString:@"mix"] && shouldHidePlaylists && ytlBool(@"removeMixPlaylists")) ||
                (([idToRemove containsString:@"playlist"] || [idToRemove containsString:@"mix"]) && shouldHidePlaylists && ytlBool(@"removePlaylists"))) {
                [self removeCellsAtIndexPath:indexPath];
            }
        }
    } else {
        BOOL inSubsTab = [ytlCurrentPivotIdentifier isEqualToString:@"FEsubscriptions"];
        BOOL shouldHideShorts = ytlBool(@"hideShorts") && !(inSubsTab && ytlBool(@"keepSubsShorts"));
        BOOL shouldHidePlaylists = (ytlBool(@"removePlaylists") || ytlBool(@"removeMixPlaylists")) && !(inSubsTab && ytlBool(@"keepPlaylistsInSubscriptions"));
        if (([cell isKindOfClass:objc_lookUpClass("YTReelShelfCell")] && shouldHideShorts) ||
            ([cell isKindOfClass:objc_lookUpClass("YTHorizontalCardListCell")] && (ytlBool(@"noContinueWatching") || ytlBool(@"removeMoreTopics") || ytlBool(@"removeHorizontalFeeds"))) ||
            ([cell isKindOfClass:objc_lookUpClass("YTPlayableShelfCell")] && ytlBool(@"removePlayables")) ||
            ([cell isKindOfClass:objc_lookUpClass("YTPostCell")] && ytlBool(@"removeCommunityPosts")) ||
            ([cell isKindOfClass:objc_lookUpClass("YTBackstagePostCell")] && ytlBool(@"removeCommunityPosts")) ||
            ([cell isKindOfClass:objc_lookUpClass("YTPlaylistCell")] && shouldHidePlaylists)) {
            [self removeCellsAtIndexPath:indexPath];
        }
    } return %orig;
}

%new
- (void)removeCellsAtIndexPath:(NSIndexPath *)indexPath {
    [self deleteItemsAtIndexPaths:@[indexPath]];
}
%end

// Shorts Progress Bar (https://github.com/PoomSmart/YTShortsProgress)
%hook YTReelPlayerViewController
- (BOOL)shouldEnablePlayerBar { return ytlBool(@"shortsProgress") ? YES : NO; }
- (BOOL)shouldAlwaysEnablePlayerBar { return ytlBool(@"shortsProgress") ? YES : NO; }
- (BOOL)shouldEnablePlayerBarOnlyOnPause { return ytlBool(@"shortsProgress") ? NO : YES; }
%end

%hook YTReelPlayerViewControllerSub
- (BOOL)shouldEnablePlayerBar { return ytlBool(@"shortsProgress") ? YES : NO; }
- (BOOL)shouldAlwaysEnablePlayerBar { return ytlBool(@"shortsProgress") ? YES : NO; }
- (BOOL)shouldEnablePlayerBarOnlyOnPause { return ytlBool(@"shortsProgress") ? NO : YES; }
%end

%hook YTShortsPlayerViewController
- (BOOL)shouldAlwaysEnablePlayerBar { return ytlBool(@"shortsProgress") ? YES : NO; }
- (BOOL)shouldEnablePlayerBarOnlyOnPause { return ytlBool(@"shortsProgress") ? NO : YES; }
%end

%hook YTColdConfig
- (BOOL)isSharePlayAvailable { return ytlBool(@"noSharePlayPrompt") ? NO : %orig; }
- (BOOL)enableSharePlay { return ytlBool(@"noSharePlayPrompt") ? NO : %orig; }
- (BOOL)iosEnableVideoPlayerScrubber { return ytlBool(@"shortsProgress") ? YES : NO; }
- (BOOL)mobileShortsTabInlined { return ytlBool(@"shortsProgress") ? YES : NO; }
- (BOOL)iosUseSystemVolumeControlInFullscreen { return ytlBool(@"stockVolumeHUD") ? YES : NO; }
- (BOOL)isFloatingPivotBarEnabled { return ytlBool(@"nativeTabBar") ? NO : %orig; }
- (BOOL)enableFloatingPivotBar { return ytlBool(@"nativeTabBar") ? NO : %orig; }
- (BOOL)enableHidePivotBarOnScroll { return ytlBool(@"stickyTabBar") ? NO : %orig; }
- (BOOL)enableSeekAnywhere { return ytlBool(@"seekAnywhere") ? YES : %orig; }
- (BOOL)enableSeekAnywhereInFeed { return ytlBool(@"seekAnywhereFeed") ? YES : %orig; }
- (BOOL)enableInlinePlaybackScrubbing { return ytlBool(@"seekAnywhereFeed") ? YES : %orig; }
- (BOOL)isCairoThemeEnabled { return ytlBool(@"oldYTUI") ? NO : %orig; }
- (BOOL)iosEnableCairoSettings { return ytlBool(@"oldYTUI") ? NO : %orig; }
- (BOOL)enableModernTypography { return ytlBool(@"oldYTUI") ? NO : %orig; }
- (BOOL)isPlaybackRetryEnabled { return ytlBool(@"fixPlayback") ? YES : %orig; }
%end

%hook YTHotConfig
- (BOOL)enablePlayerBarForVerticalVideoWhenControlsHiddenInFullscreen { return ytlBool(@"shortsProgress") ? YES : NO; }
%end

// Dont Startup Shorts
%hook YTShortsStartupCoordinator
- (id)evaluateResumeToShorts { return ytlBool(@"resumeShorts") ? nil : %orig; }
%end

// Hide Shorts Elements
%hook YTReelPausedStateCarouselView
- (void)setPausedStateCarouselVisible:(BOOL)arg1 animated:(BOOL)arg2 { ytlBool(@"hideShortsSubscriptions") ? %orig(arg1 = NO, arg2) : %orig; }
%end

%hook YTReelWatchPlaybackOverlayView
- (void)setReelLikeButton:(id)arg1 { if (!ytlBool(@"hideShortsLike")) %orig; }
- (void)setReelDislikeButton:(id)arg1 { if (!ytlBool(@"hideShortsDislike")) %orig; }
- (void)setViewCommentButton:(id)arg1 { if (!ytlBool(@"hideShortsComments")) %orig; }
- (void)setRemixButton:(id)arg1 { if (!ytlBool(@"hideShortsRemix")) %orig; }
- (void)setShareButton:(id)arg1 { if (!ytlBool(@"hideShortsShare")) %orig; }
- (void)setNativePivotButton:(id)arg1 { if (!ytlBool(@"hideShortsAvatars")) %orig; }
- (void)setPivotButtonElementRenderer:(id)arg1 { if (!ytlBool(@"hideShortsAvatars")) %orig; }
- (void)setSubscribeButton:(id)arg1 { if (!ytlBool(@"hideShortsSubscribe")) %orig; }
- (void)setSubscribeButtonElementRenderer:(id)arg1 { if (!ytlBool(@"hideShortsSubscribe")) %orig; }
- (void)setAudioIndicatorView:(id)arg1 { if (!ytlBool(@"hideShortsAudio")) %orig; }
- (void)setMuteButton:(id)arg1 { if (!ytlBool(@"hideShortsMute")) %orig; }
- (void)setAudioButton:(id)arg1 { if (!ytlBool(@"hideShortsAudioButton")) %orig; }
- (void)setDownloadButton:(id)arg1 { if (!ytlBool(@"hideShortsDownload")) %orig; }
- (void)setAskButton:(id)arg1 { if (!ytlBool(@"hideShortsAsk")) %orig; }
- (void)setCommentBarView:(id)arg1 { if (!ytlBool(@"hideShortsCommentBar")) %orig; }
- (void)setShoppingButton:(id)arg1 { if (!ytlBool(@"hideShortsProducts")) %orig; }
- (void)setSuggestedActionView:(id)arg1 { if (!ytlBool(@"hideShortsSuggestion")) %orig; }
- (void)layoutSubviews {
    %orig;
    BOOL hideCommentBar = ytlBool(@"hideShortsCommentBar");
    BOOL hideProducts = ytlBool(@"hideShortsProducts");
    BOOL hideSuggestion = ytlBool(@"hideShortsSuggestion");
    if (hideCommentBar || hideProducts || hideSuggestion) {
        for (UIView *sub in self.subviews) {
            NSString *acc = [sub.accessibilityIdentifier lowercaseString] ?: @"";
            if (hideCommentBar && ([acc containsString:@"comment_bar"] || [acc containsString:@"add_comment"])) sub.hidden = YES;
            if (hideProducts && ([acc containsString:@"product"] || [acc containsString:@"shopping"])) sub.hidden = YES;
            if (hideSuggestion && [acc containsString:@"suggest"]) sub.hidden = YES;
        }
    }
}
%end

%hook YTReelHeaderView
- (void)setTitleLabelVisible:(BOOL)arg1 animated:(BOOL)arg2 { ytlBool(@"hideShortsLogo") ? %orig(arg1 = NO, arg2) : %orig; }
%end

%hook YTReelTransparentStackView
- (void)layoutSubviews {
    %orig;

    for (YTQTMButton *button in self.subviews) {
        NSString *accId = [button.accessibilityIdentifier lowercaseString] ?: @"";
        NSString *accLabel = [button.accessibilityLabel lowercaseString] ?: @"";
        int iconType = [button respondsToSelector:@selector(buttonRenderer)] ? button.buttonRenderer.icon.iconType : 0;

        if (ytlBool(@"hideShortsSearch") && (iconType == 1045 || [accId containsString:@"search"])) button.hidden = YES;
        if (ytlBool(@"hideShortsCamera") && (iconType == 1046 || [accId containsString:@"camera"])) button.hidden = YES;
        if (ytlBool(@"hideShortsMore") && (iconType == 1047 || [accId containsString:@"more"] || [accId containsString:@"overflow"])) button.hidden = YES;
        if (ytlBool(@"hideShortsMute") && ([accId containsString:@"mute"] || [accId containsString:@"sound"] || [accId containsString:@"volume"])) button.hidden = YES;
        if (ytlBool(@"hideShortsAsk") && ([accId containsString:@"ask"] || [accId containsString:@"spark"] || [accLabel isEqualToString:@"ask"])) button.hidden = YES;
    }
}
%end

%hook YTReelWatchHeaderView
- (void)setChannelBarElementRenderer:(id)renderer { if (!ytlBool(@"hideShortsChannelName") && !ytlBool(@"hideShortsUsername")) %orig; }
- (void)setHeaderRenderer:(id)renderer { if (!ytlBool(@"hideShortsDescription")) %orig; }
- (void)setShortsVideoTitleElementRenderer:(id)renderer { if (!ytlBool(@"hideShortsDescription")) %orig; }
- (void)setSoundMetadataElementRenderer:(id)renderer { if (!ytlBool(@"hideShortsAudioTrack")) %orig; }
- (void)setActionElement:(id)renderer { if (!ytlBool(@"hideShortsPromoCards") && !ytlBool(@"hideShortsSuggestion")) %orig; }
- (void)setBadgeRenderer:(id)renderer { if (!ytlBool(@"hideShortsThanks")) %orig; }
- (void)setMultiFormatLinkElementRenderer:(id)renderer { if (!ytlBool(@"hideShortsSource") && !ytlBool(@"hideShortsProducts")) %orig; }
- (void)setSubscribeButton:(id)renderer { if (!ytlBool(@"hideShortsSubscribe")) %orig; }
- (void)setSubscribeButtonElementRenderer:(id)renderer { if (!ytlBool(@"hideShortsSubscribe")) %orig; }
%end

static BOOL isOverlayShown = YES;

%hook YTPlayerView
- (void)didPinch:(UIPinchGestureRecognizer *)gesture {
    %orig;

    if (ytlBool(@"pinchToFullscreenShorts") && [self.playerViewDelegate.parentViewController isKindOfClass:NSClassFromString(@"YTShortsPlayerViewController")]) {
        YTShortsPlayerViewController *shortsPlayerVC = (YTShortsPlayerViewController *)self.playerViewDelegate.parentViewController;
        YTReelContentView *contentView = (YTReelContentView *)shortsPlayerVC.view;
        UIWindow *mainWindow = [[[UIApplication sharedApplication] delegate] window];
        YTAppViewController *appVC = (YTAppViewController *)mainWindow.rootViewController;

        if (gesture.scale > 1) {
            if (!ytlBool(@"shortsOnlyMode")) [appVC hidePivotBar];

            [UIView animateWithDuration:0.3 animations:^{
                contentView.playbackOverlay.alpha = 0;
                isOverlayShown = contentView.playbackOverlay.alpha;
            }];
        } else {
            if (!ytlBool(@"shortsOnlyMode")) [appVC showPivotBar];

            [UIView animateWithDuration:0.3 animations:^{
                contentView.playbackOverlay.alpha = 1;
                isOverlayShown = contentView.playbackOverlay.alpha;
            }];
        }
    }
}
%end

%hook YTReelContentView
- (void)setPlaybackView:(id)arg1 {
    %orig;

    self.playbackOverlay.alpha = isOverlayShown;

    if (ytlBool(@"shortsOnlyMode")) {
        UILongPressGestureRecognizer *longPressGesture = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(turnShortsOnlyModeOff:)];
        longPressGesture.numberOfTouchesRequired = 2;
        longPressGesture.minimumPressDuration = 0.5;

        [self addGestureRecognizer:longPressGesture];
    }

    if (ytlBool(@"speedByLongTap")) {
        UILongPressGestureRecognizer *speedGesture = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(ytl_handleShortsLongTap:)];
        speedGesture.minimumPressDuration = 0.35;
        [self addGestureRecognizer:speedGesture];
    }
}

%new
- (void)ytl_handleShortsLongTap:(UILongPressGestureRecognizer *)gesture {
    if (!ytlBool(@"speedByLongTap")) return;
    if (gesture.state == UIGestureRecognizerStateBegan) {
        [ytlActivePlayerVC setPlaybackRate:2.0];
    } else if (gesture.state == UIGestureRecognizerStateEnded || gesture.state == UIGestureRecognizerStateCancelled) {
        [ytlActivePlayerVC setPlaybackRate:1.0];
    }
}

%new
- (void)turnShortsOnlyModeOff:(UILongPressGestureRecognizer *)gesture {
    if (gesture.state == UIGestureRecognizerStateBegan) {
        ytlSetBool(NO, @"shortsOnlyMode");

        [[%c(YTToastResponderEvent) eventWithMessage:LOC(@"ShortsModeTurnedOff") firstResponder:[%c(YTUIUtils) topViewControllerForPresenting]] send];

        UIWindow *mainWindow = [[[UIApplication sharedApplication] delegate] window];
        YTAppViewController *appVC = (YTAppViewController *)mainWindow.rootViewController;
        [appVC performSelector:@selector(showPivotBar) withObject:nil afterDelay:1.0];
    }
}
%end

static void downloadImageFromURL(UIResponder *responder, NSURL *URL, BOOL download) {
    NSString *URLString = URL.absoluteString;

    if (ytlBool(@"fixAlbums") && [URLString hasPrefix:@"https://yt3."]) {
        URLString = [URLString stringByReplacingOccurrencesOfString:@"https://yt3." withString:@"https://yt4."];
    }

    NSURL *downloadURL = nil;
    if ([URLString containsString:@"c-fcrop"]) {
        NSRange croppedURL = [URLString rangeOfString:@"c-fcrop"];
        if (croppedURL.location != NSNotFound) {
            NSString *newURL = [URLString stringByReplacingOccurrencesOfString:[URLString substringFromIndex:croppedURL.location] withString:@"nd-v1"];
            downloadURL = [NSURL URLWithString:newURL];
        }
    } else {
        downloadURL = URL;
    }

    NSURLSession *session = [NSURLSession sharedSession];
    [[session dataTaskWithURL:downloadURL completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
        if (data) {
            if (download) {
                [[PHPhotoLibrary sharedPhotoLibrary] performChanges:^{
                    PHAssetCreationRequest *request = [PHAssetCreationRequest creationRequestForAsset];
                    [request addResourceWithType:PHAssetResourceTypePhoto data:data options:nil];
                } completionHandler:^(BOOL success, NSError *error) {
                    [[%c(YTToastResponderEvent) eventWithMessage:success ? LOC(@"Saved") : [NSString stringWithFormat:LOC(@"%@: %@"), LOC(@"Error"), error.localizedDescription] firstResponder:responder] send];
                }];
            } else {
                [UIPasteboard generalPasteboard].image = [UIImage imageWithData:data];
                [[%c(YTToastResponderEvent) eventWithMessage:LOC(@"Copied") firstResponder:responder] send];
            }
        } else {
            [[%c(YTToastResponderEvent) eventWithMessage:[NSString stringWithFormat:LOC(@"%@: %@"), LOC(@"Error"), error.localizedDescription] firstResponder:responder] send];
        }
    }] resume];
}

static void genImageFromLayer(CALayer *layer, UIColor *backgroundColor, void (^completionHandler)(UIImage *)) {
    UIGraphicsBeginImageContextWithOptions(layer.frame.size, NO, 0.0);
    CGContextRef context = UIGraphicsGetCurrentContext();
    CGContextSetFillColorWithColor(context, backgroundColor.CGColor);
    CGContextFillRect(context, CGRectMake(0, 0, layer.frame.size.width, layer.frame.size.height));
    [layer renderInContext:context];
    UIImage *image = UIGraphicsGetImageFromCurrentImageContext();
    UIGraphicsEndImageContext();

    if (completionHandler) {
        completionHandler(image);
    }
}

%hook ELMContainerNode
%property (nonatomic, strong) NSString *copiedComment;
%property (nonatomic, strong) NSURL *copiedURL;
%end

%hook ASDisplayNode
- (void)setFrame:(CGRect)frame {
    %orig;

    if (ytlBool(@"commentManager") && [[self valueForKey:@"_accessibilityIdentifier"] isEqualToString:@"id.comment.content.label"]) {
        if ([self isKindOfClass:NSClassFromString(@"ASTextNode")]) {
            ASTextNode *textNode = (ASTextNode *)self;

            NSString *comment;
            if ([textNode respondsToSelector:@selector(attributedText)]) {
                if (textNode.attributedText) comment = textNode.attributedText.string;
            }

            NSMutableArray *allObjects = self.supernodes.allObjects;
            for (ELMContainerNode *containerNode in allObjects) {
                if ([containerNode.description containsString:@"id.ui.comment_cell"] && comment) {
                    containerNode.copiedComment = comment;
                    break;
                }
            }
        }
    }

    if (ytlBool(@"postManager") && [self isKindOfClass:NSClassFromString(@"ELMExpandableTextNode")]) {
        ELMExpandableTextNode *expandableTextNode = (ELMExpandableTextNode *)self;

        if ([expandableTextNode.currentTextNode isKindOfClass:NSClassFromString(@"ASTextNode")]) {
            ASTextNode *textNode = (ASTextNode *)expandableTextNode.currentTextNode;

            NSString *text;
            if ([textNode respondsToSelector:@selector(attributedText)]) {
                if (textNode.attributedText) text = textNode.attributedText.string;
            }

            NSMutableArray *allObjects = self.supernodes.allObjects;
            for (ELMContainerNode *containerNode in allObjects) {
                if ([containerNode.description containsString:@"id.ui.backstage.original_post"] && text) {
                    containerNode.copiedComment = text;
                    break;
                }
            }
        }
    }
}
%end

%hook YTImageZoomNode
- (BOOL)gestureRecognizer:(id)arg1 shouldRecognizeSimultaneouslyWithGestureRecognizer:(id)arg2 {
    BOOL isImageLoaded = [self valueForKey:@"_didLoadImage"];
    if (ytlBool(@"postManager") && isImageLoaded) {
        ASDisplayNode *displayNode = (ASDisplayNode *)self;
        ASNetworkImageNode *imageNode = (ASNetworkImageNode *)self;
        NSURL *URL = imageNode.URL;

        NSMutableArray *allObjects = displayNode.supernodes.allObjects;
        for (ELMContainerNode *containerNode in allObjects) {
            if ([containerNode.description containsString:@"id.ui.backstage.original_post"]) {
                containerNode.copiedURL = URL;
                break;
            }
        }
    }

    return %orig;
}
%end

%hook _ASDisplayView
- (void)setKeepalive_node:(id)arg1 {
    %orig;

    NSArray *gesturesInfo = @[
        @{@"selector": @"postManager:", @"text": @"id.ui.backstage.original_post", @"key": @(ytlBool(@"postManager"))},
        @{@"selector": @"savePFP:", @"text": @"ELMImageNode-View", @"key": @(ytlBool(@"saveProfilePhoto"))},
        @{@"selector": @"commentManager:", @"text": @"id.ui.comment_cell", @"key": @(ytlBool(@"commentManager"))}
    ];

    for (NSDictionary *gestureInfo in gesturesInfo) {
        SEL selector = NSSelectorFromString(gestureInfo[@"selector"]);

        if ([gestureInfo[@"key"] boolValue] && [[self description] containsString:gestureInfo[@"text"]]) {
            UILongPressGestureRecognizer *longPress = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:selector];
            longPress.minimumPressDuration = 0.3;
            [self addGestureRecognizer:longPress];
            break;
        }
    }
}

%new
- (void)savePFP:(UILongPressGestureRecognizer *)sender {
    if (sender.state == UIGestureRecognizerStateBegan) {

        ASNetworkImageNode *imageNode = (ASNetworkImageNode *)self.keepalive_node;
        NSString *URLString = imageNode.URL.absoluteString;
        if (URLString) {
            NSRange sizeRange = [URLString rangeOfString:@"=s"];
            if (sizeRange.location != NSNotFound) {
                NSRange dashRange = [URLString rangeOfString:@"-" options:0 range:NSMakeRange(sizeRange.location, URLString.length - sizeRange.location)];
                if (dashRange.location != NSNotFound) {
                    NSString *newURLString = [URLString stringByReplacingCharactersInRange:NSMakeRange(sizeRange.location + 2, dashRange.location - sizeRange.location - 2) withString:@"1024"];
                    NSURL *PFPURL = [NSURL URLWithString:newURLString];

                    UIImage *image = [UIImage imageWithData:[NSData dataWithContentsOfURL:PFPURL]];
                    if (image) {
                        YTDefaultSheetController *sheetController = [%c(YTDefaultSheetController) sheetControllerWithParentResponder:nil];
    
                        [sheetController addAction:[%c(YTActionSheetAction) actionWithTitle:LOC(@"SaveProfilePicture") iconImage:YTImageNamed(@"yt_outline_image_24pt") style:0 handler:^ {
                            UIImageWriteToSavedPhotosAlbum(image, nil, nil, nil);

                            [[%c(YTToastResponderEvent) eventWithMessage:LOC(@"Saved") firstResponder:self.keepalive_node.closestViewController] send];
                        }]];

                        [sheetController addAction:[%c(YTActionSheetAction) actionWithTitle:LOC(@"CopyProfilePicture") iconImage:YTImageNamed(@"yt_outline_library_image_24pt") style:0 handler:^ {
                            [UIPasteboard generalPasteboard].image = image;
                            [[%c(YTToastResponderEvent) eventWithMessage:LOC(@"Copied") firstResponder:self.keepalive_node.closestViewController] send];
                        }]];

                        [sheetController presentFromViewController:self.keepalive_node.closestViewController animated:YES completion:nil];
                    }
                }
            }
        }
    }
}

%new
- (void)postManager:(UILongPressGestureRecognizer *)sender {
    if (sender.state == UIGestureRecognizerStateBegan) {
        ELMContainerNode *nodeForLayer = (ELMContainerNode *)self.keepalive_node.yogaChildren[0];
        ELMContainerNode *containerNode = (ELMContainerNode *)self.keepalive_node;
        NSString *text = containerNode.copiedComment;
        NSURL *URL = containerNode.copiedURL;
        CALayer *layer = nodeForLayer.layer;
        UIColor *backgroundColor = containerNode.closestViewController.view.backgroundColor;

        YTDefaultSheetController *sheetController = [%c(YTDefaultSheetController) sheetControllerWithParentResponder:nil];
        
        [sheetController addAction:[%c(YTActionSheetAction) actionWithTitle:LOC(@"CopyPostText") iconImage:YTImageNamed(@"yt_outline_message_bubble_right_24pt") style:0 handler:^ {
            if (text) {
                [UIPasteboard generalPasteboard].string = text;
                [[%c(YTToastResponderEvent) eventWithMessage:LOC(@"Copied") firstResponder:containerNode.closestViewController] send];
            }
        }]];

        if (URL) {
            [sheetController addAction:[%c(YTActionSheetAction) actionWithTitle:LOC(@"SaveCurrentImage") iconImage:YTImageNamed(@"yt_outline_image_24pt") style:0 handler:^ {
                downloadImageFromURL(containerNode.closestViewController, URL, YES);
            }]];

            [sheetController addAction:[%c(YTActionSheetAction) actionWithTitle:LOC(@"CopyCurrentImage") iconImage:YTImageNamed(@"yt_outline_library_image_24pt") style:0 handler:^ {
                downloadImageFromURL(containerNode.closestViewController, URL, NO);
            }]];
        }

        [sheetController addAction:[%c(YTActionSheetAction) actionWithTitle:LOC(@"SavePostAsImage") titleColor:[UIColor colorWithRed:0.75 green:0.50 blue:0.90 alpha:1.0] iconImage:YTImageNamed(@"yt_outline_image_24pt") iconColor:[UIColor colorWithRed:0.75 green:0.50 blue:0.90 alpha:1.0] disableAutomaticButtonColor:YES accessibilityIdentifier:nil handler:^ {
            genImageFromLayer(layer, backgroundColor, ^(UIImage *image) {
                [[PHPhotoLibrary sharedPhotoLibrary] performChanges:^{
                    PHAssetCreationRequest *request = [PHAssetCreationRequest creationRequestForAssetFromImage:image];
                    request.creationDate = [NSDate date];
                } completionHandler:^(BOOL success, NSError *error) {
                    NSString *message = success ? LOC(@"Saved") : [NSString stringWithFormat:LOC(@"%@: %@"), LOC(@"Error"), error.localizedDescription];
                    [[%c(YTToastResponderEvent) eventWithMessage:message firstResponder:containerNode.closestViewController] send];
                }];
            });
        }]];

        [sheetController addAction:[%c(YTActionSheetAction) actionWithTitle:LOC(@"CopyPostAsImage") titleColor:[UIColor colorWithRed:0.75 green:0.50 blue:0.90 alpha:1.0] iconImage:YTImageNamed(@"yt_outline_library_image_24pt") iconColor:[UIColor colorWithRed:0.75 green:0.50 blue:0.90 alpha:1.0] disableAutomaticButtonColor:YES accessibilityIdentifier:nil handler:^ {
            genImageFromLayer(layer, backgroundColor, ^(UIImage *image) {
                [UIPasteboard generalPasteboard].image = image;
                [[%c(YTToastResponderEvent) eventWithMessage:LOC(@"Copied") firstResponder:containerNode.closestViewController] send];
            });
        }]];

        [sheetController presentFromViewController:containerNode.closestViewController animated:YES completion:nil];
    }
}

%new
- (void)commentManager:(UILongPressGestureRecognizer *)sender {
    if (sender.state == UIGestureRecognizerStateBegan) {
        ELMContainerNode *containerNode = (ELMContainerNode *)self.keepalive_node;
        NSString *comment = containerNode.copiedComment;

        CALayer *layer = self.layer;
        UIColor *backgroundColor = containerNode.closestViewController.view.backgroundColor;

        YTDefaultSheetController *sheetController = [%c(YTDefaultSheetController) sheetControllerWithParentResponder:nil];

        [sheetController addAction:[%c(YTActionSheetAction) actionWithTitle:LOC(@"CopyCommentText") iconImage:YTImageNamed(@"yt_outline_message_bubble_right_24pt") style:0 handler:^ {
            if (comment) {
                [UIPasteboard generalPasteboard].string = comment;
                [[%c(YTToastResponderEvent) eventWithMessage:LOC(@"Copied") firstResponder:containerNode.closestViewController] send];
            }
        }]];

        [sheetController addAction:[%c(YTActionSheetAction) actionWithTitle:LOC(@"SaveCommentAsImage") iconImage:YTImageNamed(@"yt_outline_image_24pt") style:0 handler:^ {
            genImageFromLayer(layer, backgroundColor, ^(UIImage *image) {
                [[PHPhotoLibrary sharedPhotoLibrary] performChanges:^{
                    PHAssetCreationRequest *request = [PHAssetCreationRequest creationRequestForAssetFromImage:image];
                    request.creationDate = [NSDate date];
                } completionHandler:^(BOOL success, NSError *error) {
                    NSString *message = success ? LOC(@"Saved") : [NSString stringWithFormat:LOC(@"%@: %@"), LOC(@"Error"), error.localizedDescription];
                    [[%c(YTToastResponderEvent) eventWithMessage:message firstResponder:containerNode.closestViewController] send];
                }];
            });
        }]];

        [sheetController addAction:[%c(YTActionSheetAction) actionWithTitle:LOC(@"CopyCommentAsImage") iconImage:YTImageNamed(@"yt_outline_library_image_24pt") style:0 handler:^ {
            genImageFromLayer(layer, backgroundColor, ^(UIImage *image) {
                [UIPasteboard generalPasteboard].image = image;
                [[%c(YTToastResponderEvent) eventWithMessage:LOC(@"Copied") firstResponder:containerNode.closestViewController] send];
            });
        }]];

        [sheetController presentFromViewController:containerNode.closestViewController animated:YES completion:nil];
    }
}
%end

// Remove Tabs
%hook YTPivotBarView
- (void)setRenderer:(YTIPivotBarRenderer *)renderer {
    NSMutableArray <YTIPivotBarSupportedRenderers *> *items = [renderer itemsArray];

    NSDictionary *identifiersToRemove = @{
        @"FEshorts": @[@(ytlBool(@"removeShorts")), @(ytlBool(@"reExplore"))],
        @"FEsubscriptions": @[@(ytlBool(@"removeSubscriptions"))],
        @"FEuploads": @[@(ytlBool(@"removeUploads"))],
        @"FElibrary": @[@(ytlBool(@"removeLibrary"))]
    };

    for (NSString *identifier in identifiersToRemove) {
        NSArray *removeValues = identifiersToRemove[identifier];
        BOOL shouldRemoveItem = [removeValues containsObject:@(YES)];

        NSUInteger index = [items indexOfObjectPassingTest:^BOOL(YTIPivotBarSupportedRenderers *renderer, NSUInteger idx, BOOL *stop) {
            if ([identifier isEqualToString:@"FEuploads"]) {
                return shouldRemoveItem && [[[renderer pivotBarIconOnlyItemRenderer] pivotIdentifier] isEqualToString:identifier];
            } else {
                return shouldRemoveItem && [[[renderer pivotBarItemRenderer] pivotIdentifier] isEqualToString:identifier];
            }
        }];

        if (index != NSNotFound) {
            [items removeObjectAtIndex:index];
        }
    }
    
    NSUInteger exploreIndex = [items indexOfObjectPassingTest:^BOOL(YTIPivotBarSupportedRenderers *renderers, NSUInteger idx, BOOL *stop) {
        return [[[renderers pivotBarItemRenderer] pivotIdentifier] isEqualToString:[%c(YTIBrowseRequest) browseIDForExploreTab]];
    }];

    if (exploreIndex == NSNotFound && (ytlBool(@"reExplore") || ytlBool(@"addExplore"))) {
        YTIPivotBarSupportedRenderers *exploreTab = [%c(YTIPivotBarRenderer) pivotSupportedRenderersWithBrowseId:[%c(YTIBrowseRequest) browseIDForExploreTab] title:LOC(@"Explore") iconType:292];
        [items insertObject:exploreTab atIndex:1];
    }

    %orig;
}
%end

// Hide Tab Bar Indicators
%hook YTPivotBarIndicatorView
- (void)setFillColor:(id)arg1 { %orig(ytlBool(@"removeIndicators") ? [UIColor clearColor] : arg1); }
- (void)setBorderColor:(id)arg1 { %orig(ytlBool(@"removeIndicators") ? [UIColor clearColor] : arg1); }
%end

// Hide Tab Labels
%hook YTPivotBarItemView
- (void)setRenderer:(YTIPivotBarRenderer *)renderer {
    %orig;

    if (ytlBool(@"removeLabels")) {
        [self.navigationButton setTitle:@"" forState:UIControlStateNormal];
        [self.navigationButton setSizeWithPaddingAndInsets:NO];
    }

    UILongPressGestureRecognizer *longPress = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(manageTab:)];
    longPress.minimumPressDuration = 0.3;
    if ([self.renderer.pivotIdentifier isEqualToString:@"FEwhat_to_watch"]) [self addGestureRecognizer:longPress];
}

%new
- (void)manageTab:(UILongPressGestureRecognizer *)gesture {
    if (gesture.state == UIGestureRecognizerStateBegan) {
        ytlBool(@"removeLibrary") ? ytlSetBool(NO, @"removeLibrary") : ytlSetBool(YES, @"removeLibrary");
        [[[%c(YTHeaderContentComboViewController) alloc] init] refreshPivotBar];
        [[%c(YTToastResponderEvent) eventWithMessage:ytlBool(@"removeLibrary") ? LOC(@"LibraryRemoved") : LOC(@"LibraryAdded") firstResponder:self.delegate] send];
    }
}
%end

// Startup Tab
BOOL isTabSelected = NO;
%hook YTPivotBarViewController
- (void)selectItemWithPivotIdentifier:(id)pivotIdentifier {
    if ([pivotIdentifier isKindOfClass:[NSString class]]) {
        ytlCurrentPivotIdentifier = (NSString *)pivotIdentifier;
    }
    %orig;
}

- (void)viewDidAppear:(BOOL)animated {
    %orig;

    if (!isTabSelected && !ytlBool(@"shortsOnlyMode")) {
        NSArray *pivotIdentifiers = @[@"FEwhat_to_watch", @"FEexplore", @"FEshorts", @"FEsubscriptions", @"FElibrary"];
        [self selectItemWithPivotIdentifier:pivotIdentifiers[ytlInt(@"pivotIndex")]];
        isTabSelected = YES;
    }

    if (ytlBool(@"shortsOnlyMode")) {
        [self selectItemWithPivotIdentifier:@"FEshorts"];
        [self.parentViewController hidePivotBar];
    }
}
%end

%hook YTAppViewController
- (void)showPivotBar {
    if (!ytlBool(@"shortsOnlyMode")) {
        %orig;

        isOverlayShown = YES;
    }
}
%end

%hook YTReelWatchRootViewController
- (void)viewDidAppear:(BOOL)animated {
    %orig;

    if (ytlBool(@"shortsOnlyMode")) {
        [self.navigationController.parentViewController hidePivotBar];
    }
}
%end

%hook YTEngagementPanelView
- (void)layoutSubviews {
    %orig;

    if (ytlBool(@"copyVideoInfo") && [self.panelIdentifier.identifierString isEqualToString:@"video-description-ep-identifier"]) {
        YTQTMButton *copyInfoButton = [%c(YTQTMButton) iconButton];
        copyInfoButton.accessibilityLabel = LOC(@"CopyVideoInfo");
        [copyInfoButton setTag:999];
        [copyInfoButton enableNewTouchFeedback];
        [copyInfoButton setImage:YTImageNamed(@"yt_outline_copy_24pt") forState:UIControlStateNormal];
        [copyInfoButton setTintColor:[UIColor labelColor]];
        [copyInfoButton setTranslatesAutoresizingMaskIntoConstraints:false];
        [copyInfoButton addTarget:self action:@selector(didTapCopyInfoButton:) forControlEvents:UIControlEventTouchUpInside];

        if (self.headerView && ![self.headerView viewWithTag:999]) {
            [self.headerView addSubview:copyInfoButton];

            [NSLayoutConstraint activateConstraints:@[
                [copyInfoButton.trailingAnchor constraintEqualToAnchor:self.headerView.trailingAnchor constant:-48],
                [copyInfoButton.centerYAnchor constraintEqualToAnchor:self.headerView.centerYAnchor],
                [copyInfoButton.widthAnchor constraintEqualToConstant:40.0],
                [copyInfoButton.heightAnchor constraintEqualToConstant:40.0],
            ]];
        }
    }
}

%new
- (void)didTapCopyInfoButton:(UIButton *)sender {
    YTPlayerViewController *playerVC = self.resizeDelegate.parentViewController.parentViewController.parentViewController.playerViewController;
    NSString *title = playerVC.playerResponse.playerData.videoDetails.title;
    NSString *shortDescription = playerVC.playerResponse.playerData.videoDetails.shortDescription;

    YTDefaultSheetController *sheetController = [%c(YTDefaultSheetController) sheetControllerWithParentResponder:nil];

    [sheetController addAction:[%c(YTActionSheetAction) actionWithTitle:LOC(@"CopyTitle") iconImage:YTImageNamed(@"yt_outline_text_box_24pt") style:0 handler:^ {
        [UIPasteboard generalPasteboard].string = title;
        [[%c(YTToastResponderEvent) eventWithMessage:LOC(@"Copied") firstResponder:self.resizeDelegate] send];
    }]];

    [sheetController addAction:[%c(YTActionSheetAction) actionWithTitle:LOC(@"CopyDescription") iconImage:YTImageNamed(@"yt_outline_message_bubble_right_24pt") style:0 handler:^ {
        [UIPasteboard generalPasteboard].string = shortDescription;
        [[%c(YTToastResponderEvent) eventWithMessage:LOC(@"Copied") firstResponder:self.resizeDelegate] send];
    }]];

    [sheetController presentFromViewController:self.resizeDelegate animated:YES completion:nil];
}
%end

CGFloat rateBeforeSpeedmaster = 1.0;

static void manageSpeedmasterYTLite(UILongPressGestureRecognizer *gesture, YTMainAppVideoPlayerOverlayViewController *delegate, YTInlinePlayerScrubUserEducationView *edu) {
    NSArray *speedLabels = @[@0, @2.0, @0.25, @0.5, @0.75, @1.0, @1.25, @1.5, @1.75, @2.0, @3.0, @4.0, @5.0];

    YTLabel *label = [edu valueForKey:@"_userEducationLabel"];
    edu.labelType = 1;
    [label setValue:[NSString stringWithFormat:@"%@: %@×", LOC(@"PlaybackSpeed"), speedLabels[ytlInt(@"speedIndex")]] forKey:@"text"];

    if (gesture.state == UIGestureRecognizerStateBegan) {
        rateBeforeSpeedmaster = delegate.currentPlaybackRate;
        [delegate setPlaybackRate:[speedLabels[ytlInt(@"speedIndex")] floatValue]];
        [edu setVisible:YES];
    }

    else if (gesture.state == UIGestureRecognizerStateEnded) {
        if (!ytlBool(@"preserveSpeed")) {
            [delegate setPlaybackRate:rateBeforeSpeedmaster];
        }
        [edu setVisible:NO];
    }
}

%hook YTMainAppVideoPlayerOverlayView
- (void)setSeekAnywherePanGestureRecognizer:(id)arg1 {
    if (ytlBool(@"seekAnywhere")) {
        %orig;
    } else if (ytlInt(@"speedIndex") == 0) {
        return %orig;
    }

    if (ytlInt(@"speedIndex") != 0) {
        UILongPressGestureRecognizer *longPress = [[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(speedmasterYtLite:)];
        longPress.minimumPressDuration = 0.3;
        [self addGestureRecognizer:longPress];
    }

    if (ytlBool(@"adjustWithFinger")) {
        UIPanGestureRecognizer *pan = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(ytl_handleVerticalPan:)];
        pan.maximumNumberOfTouches = 1;
        [self addGestureRecognizer:pan];
    }
    if (ytlBool(@"twoFingerPanToBrightness")) {
        UIPanGestureRecognizer *twoPan = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(ytl_handleTwoFingerPan:)];
        twoPan.minimumNumberOfTouches = 2;
        twoPan.maximumNumberOfTouches = 2;
        [self addGestureRecognizer:twoPan];
    }
    if (ytlBool(@"twoFingerTapToPause")) {
        UITapGestureRecognizer *twoTap = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(ytl_handleTwoFingerTap:)];
        twoTap.numberOfTouchesRequired = 2;
        [self addGestureRecognizer:twoTap];
    }
}

%new
- (void)ytl_handleVerticalPan:(UIPanGestureRecognizer *)gesture {
    if (!ytlBool(@"adjustWithFinger")) return;
    CGPoint velocity = [gesture velocityInView:self];
    if (fabs(velocity.y) <= fabs(velocity.x)) return;
    CGFloat delta = -[gesture translationInView:self].y / MAX(self.bounds.size.height, 200.0);
    [gesture setTranslation:CGPointZero inView:self];
    CGPoint loc = [gesture locationInView:self];
    if (loc.x < self.bounds.size.width / 2.0) {
        UIScreen.mainScreen.brightness = MAX(0.0, MIN(1.0, UIScreen.mainScreen.brightness + delta));
    } else {
        MPVolumeView *volumeView = [[MPVolumeView alloc] init];
        for (UIView *v in volumeView.subviews) {
            if ([v isKindOfClass:[UISlider class]]) {
                UISlider *slider = (UISlider *)v;
                slider.value = MAX(0.0f, MIN(1.0f, slider.value + (float)delta));
                break;
            }
        }
    }
}

%new
- (void)ytl_handleTwoFingerPan:(UIPanGestureRecognizer *)gesture {
    if (!ytlBool(@"twoFingerPanToBrightness")) return;
    CGFloat delta = -[gesture translationInView:self].y / MAX(self.bounds.size.height, 200.0);
    [gesture setTranslation:CGPointZero inView:self];
    UIScreen.mainScreen.brightness = MAX(0.0, MIN(1.0, UIScreen.mainScreen.brightness + delta));
}

%new
- (void)ytl_handleTwoFingerTap:(UITapGestureRecognizer *)gesture {
    if (!ytlBool(@"twoFingerTapToPause") || !ytlActivePlayerVC) return;
    static BOOL ytlPaused = NO;
    ytlPaused = !ytlPaused;
    ytlPaused ? [ytlActivePlayerVC pause] : [ytlActivePlayerVC play];
}

%new
- (void)speedmasterYtLite:(UILongPressGestureRecognizer *)gesture {
    YTInlinePlayerScrubUserEducationView *edu = self.scrubUserEducationView;
    manageSpeedmasterYTLite(gesture, self.delegate, edu);
}
%end

%hook YTSpeedmasterController
- (void)speedmasterDidLongPressWithRecognizer:(UILongPressGestureRecognizer *)gesture {
    if (ytlInt(@"speedIndex") == 0) return;
    if (ytlInt(@"speedIndex") == 1) return %orig;

    YTMainAppVideoPlayerOverlayViewController *delegate = [self valueForKey:@"_delegate"];
    YTInlinePlayerScrubUserEducationView *edu = (YTInlinePlayerScrubUserEducationView *)delegate.videoPlayerOverlayView.scrubUserEducationView;
    manageSpeedmasterYTLite(gesture, delegate, edu);
}
%end

// Disable Right-To-Left Formatting
%hook NSParagraphStyle
+ (NSWritingDirection)defaultWritingDirectionForLanguage:(id)lang { return ytlBool(@"disableRTL") ? NSWritingDirectionLeftToRight : %orig; }
+ (NSWritingDirection)_defaultWritingDirection { return ytlBool(@"disableRTL") ? NSWritingDirectionLeftToRight : %orig; }
%end

// Fix Albums For Russian Users
static NSURL *newCoverURL(NSURL *originalURL) {
    NSDictionary <NSString *, NSString *> *hostsToReplace = @{
        @"yt3.ggpht.com": @"yt4.ggpht.com",
        @"yt3.googleusercontent.com": @"yt4.googleusercontent.com",
    };

    NSString *const replacement = hostsToReplace[originalURL.host];
    if (ytlBool(@"fixAlbums") && replacement) {
        NSURLComponents *components = [NSURLComponents componentsWithURL:originalURL resolvingAgainstBaseURL:NO];
        components.host = replacement;
        return components.URL;
    }
    return originalURL;
}

%hook YTImageSelectionStrategyImageURLs
- (id)initWithSelectedImageURL:(NSURL *)selectedImageURL updatedImageURL:(NSURL *)updatedImageURL {
    return %orig(newCoverURL(selectedImageURL), newCoverURL(updatedImageURL));
}
%end

// %hook ELMImageDownloader
// - (id)downloadImageWithURL:(id)arg1 targetSize:(CGSize)arg2 callbackQueue:(id)arg3 downloadProgress:(id)arg4 completion:(id)arg5 {
//     return %orig(newCoverURL(arg1), arg2, arg3, arg4, arg5);
// }
// %end


// Additional Theme, Audio and Playback hooks
%hook YTPageStyleController
+ (NSInteger)pageStyle {
    if (ytlBool(@"oledTheme")) return 1;
    return %orig;
}
%end

%hook YTWatchView
- (void)setBackgroundColor:(UIColor *)color {
    if (ytlBool(@"oledTheme")) {
        %orig([UIColor blackColor]);
        return;
    }
    %orig;
}
%end

%hook YTCinematicContainerView
- (void)layoutSubviews {
    %orig;
    if (ytlBool(@"disableAmbientMode")) {
        ((UIView *)self).hidden = YES;
    }
}
%end

%hook YTIPlayerConfigModel
- (BOOL)isStableVolumeEnabled {
    if (ytlBool(@"audioDRC")) return YES;
    return %orig;
}
%end

%hook YTColdConfig
- (BOOL)enableVolumeKeyUnmuteInFeed {
    if (ytlBool(@"suppressUnmute")) return NO;
    return %orig;
}
%end

%hook YTUIUtils
+ (BOOL)openURL:(NSURL *)url {
    if (ytlBool(@"noLinkTracking") || ytlBool(@"noShareChunk")) {
        NSString *urlString = url.absoluteString;
        if ([urlString containsString:@"si="] || [urlString containsString:@"pp="] || [urlString containsString:@"feature="]) {
            NSURLComponents *components = [NSURLComponents componentsWithURL:url resolvingAgainstBaseURL:NO];
            NSMutableArray *filtered = [NSMutableArray array];
            for (NSURLQueryItem *item in components.queryItems) {
                if (![item.name isEqualToString:@"si"] && ![item.name isEqualToString:@"pp"] && ![item.name isEqualToString:@"feature"]) {
                    [filtered addObject:item];
                }
            }
            components.queryItems = filtered;
            if (components.URL) url = components.URL;
        }
    }
    return %orig(url);
}
%end

// Strip Share Chunk (?si=...) on Share Sheet
%hook UIActivityViewController
- (instancetype)initWithActivityItems:(NSArray *)activityItems applicationActivities:(NSArray *)applicationActivities {
    if (ytlBool(@"noShareChunk") || ytlBool(@"noLinkTracking")) {
        NSMutableArray *cleaned = [NSMutableArray arrayWithCapacity:activityItems.count];
        for (id item in activityItems) {
            if ([item isKindOfClass:[NSURL class]]) {
                NSURL *u = (NSURL *)item;
                if ([u.host containsString:@"youtube.com"] || [u.host containsString:@"youtu.be"]) {
                    NSURLComponents *comps = [NSURLComponents componentsWithURL:u resolvingAgainstBaseURL:NO];
                    NSMutableArray *q = [NSMutableArray array];
                    for (NSURLQueryItem *qi in comps.queryItems) {
                        if (![qi.name isEqualToString:@"si"] && ![qi.name isEqualToString:@"pp"]) [q addObject:qi];
                    }
                    comps.queryItems = q.count ? q : nil;
                    [cleaned addObject:comps.URL ?: u];
                    continue;
                }
            }
            [cleaned addObject:item];
        }
        return %orig(cleaned, applicationActivities);
    }
    return %orig;
}
%end

// OLED Keyboard & Floating Keyboard
%hook UITextInputTraits
- (UIKeyboardAppearance)keyboardAppearance {
    if (ytlBool(@"oledKeyboard")) return UIKeyboardAppearanceDark;
    return %orig;
}
%end

%hook UIKeyboardDockView
- (void)didMoveToWindow {
    %orig;
    if (ytlBool(@"oledKeyboard")) {
        ((UIView *)self).backgroundColor = [UIColor blackColor];
    }
}
%end

%hook UIKeyboardImpl
- (BOOL)isFloatingKeyboardEnabled {
    if (ytlBool(@"floatingKeyboard")) return YES;
    return %orig;
}
%end

// Liquid Glass Effect on Header & Pivot Bar
%hook YTHeaderView
- (void)layoutSubviews {
    %orig;
    UIView *view = (UIView *)self;
    if (ytlBool(@"liquidGlass") && ![view viewWithTag:78920]) {
        if (@available(iOS 13.0, *)) {
            UIVisualEffectView *blur = [[UIVisualEffectView alloc] initWithEffect:[UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemUltraThinMaterial]];
            blur.tag = 78920;
            blur.frame = view.bounds;
            blur.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
            [view insertSubview:blur atIndex:0];
            view.backgroundColor = [UIColor clearColor];
        }
    }
}
%end

// Remove Live Shorts in Shorts feed
%hook YTReelPlayerViewController
- (void)viewDidAppear:(BOOL)animated {
    %orig;
    if (ytlBool(@"removeShortsLive")) {
        NSString *desc = [[self description] lowercaseString];
        if ([desc containsString:@"live"] && [self respondsToSelector:@selector(reelContentViewRequestsAdvanceToNextVideo:)]) {
            [self reelContentViewRequestsAdvanceToNextVideo:nil];
        }
    }
}
%end

%ctor {
    if (ytlBool(@"shortsOnlyMode") && (ytlBool(@"removeShorts") || ytlBool(@"reExplore"))) {
        ytlSetBool(NO, @"removeShorts");
        ytlSetBool(NO, @"reExplore");
    }

    if (ytlBool(@"clearCacheAtStart")) {
        dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_BACKGROUND, 0), ^{
            NSString *cachePath = NSSearchPathForDirectoriesInDomains(NSCachesDirectory, NSUserDomainMask, YES).firstObject;
            NSFileManager *fm = [NSFileManager defaultManager];
            for (NSString *file in [fm contentsOfDirectoryAtPath:cachePath error:nil]) {
                [fm removeItemAtPath:[cachePath stringByAppendingPathComponent:file] error:nil];
            }
        });
    }

    // Full features unlocked like 5.2b4 without login prompt or reminder alert
    if (!ytlBool(@"advancedMode")) {
        ytlSetBool(YES, @"advancedMode");
    }
}
