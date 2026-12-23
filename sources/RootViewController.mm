//
//  RootViewController.mm
//  DarkFF
//

#import <notify.h>
#import <QuartzCore/QuartzCore.h>

#import "HUDHelper.h"
#import "DSBridge.h"
#import "MainButton.h"
#import "MainApplication.h"
#import "HUDPresetPosition.h"
#import "RootViewController.h"
#import "UIApplication+Private.h"
#import "HUDRootViewController.h"

#define HUD_TRANSITION_DURATION 0.28

static BOOL _gShouldToggleHUDAfterLaunch = NO;

@implementation RootViewController {
    NSMutableDictionary *_userDefaults;
    CAGradientLayer *_bgGradientLayer;
    UIView *_orbTopView;
    UIView *_orbBottomView;

    UIView *_positionPill;
    UIVisualEffectView *_positionBlur;
    UIButton *_topLeftButton;
    UIButton *_topRightButton;
    UIButton *_topCenterButton;

    UIView *_heroShadowView;
    UIView *_heroGlassView;
    UIVisualEffectView *_heroBlur;
    CAGradientLayer *_heroTintLayer;
    CAGradientLayer *_heroSheenLayer;
    UIView *_emblemView;
    CAGradientLayer *_emblemGradient;
    UIImageView *_emblemIcon;
    UILabel *_appTitleLabel;
    UILabel *_appSubtitleLabel;
    UIView *_statusPill;
    UIView *_statusDot;
    UILabel *_statusTextLabel;
    MainButton *_mainButton;
    CAGradientLayer *_mainButtonGradient;
    UILabel *_authorLabel;

    UIView *_settingsGlassWrap;
    UIVisualEffectView *_settingsBlur;
    UIButton *_settingsButton;

    BOOL _supportsCenterMost;
    NSLayoutConstraint *_positionTopConstraint;
    BOOL _isRemoteHUDActive;
    HUDRootViewController *_localHUDRootViewController;
    UIImpactFeedbackGenerator *_impactFeedbackGenerator;
#if USE_DARKSWORD
    UIView *_dsProgressOverlay;
    UIVisualEffectView *_dsProgressBackdrop;
    UIView *_dsProgressCard;
    UIProgressView *_dsProgressBar;
    UILabel *_dsProgressLabel;
#endif
}

+ (void)setShouldToggleHUDAfterLaunch:(BOOL)flag
{
    _gShouldToggleHUDAfterLaunch = flag;
}

+ (BOOL)shouldToggleHUDAfterLaunch
{
    return _gShouldToggleHUDAfterLaunch;
}

- (BOOL)isHUDEnabled
{
    return IsHUDEnabled();
}

- (void)setHUDEnabled:(BOOL)enabled
{
    SetHUDEnabled(enabled);
}

- (void)registerNotifications
{
    int token;
    notify_register_dispatch(NOTIFY_RELOAD_APP, &token, dispatch_get_main_queue(), ^(int token) {
        [self loadUserDefaults:YES];
        [self reloadMainButtonState];
#if USE_DARKSWORD
        if (DSBridgeLastError().length > 0) {
            [self showDSFailure:DSBridgeLastError()];
            [self.backgroundView setUserInteractionEnabled:YES];
        }
#endif
    });

    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(toggleHUDNotificationReceived:) name:kToggleHUDAfterLaunchNotificationName object:nil];

#if USE_DARKSWORD
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(dsProgressDidChange:) name:DSBridgeProgressNotification object:nil];
#endif
}

- (UIImage *)dsSymbol:(NSString *)name size:(CGFloat)pt weight:(UIImageSymbolWeight)weight
{
    UIImage *img = [UIImage systemImageNamed:name];
    if (!img) return nil;
    UIImageSymbolConfiguration *cfg = [UIImageSymbolConfiguration configurationWithPointSize:pt weight:weight];
    return [[img imageByApplyingSymbolConfiguration:cfg] imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
}

- (UIButton *)dsMakePositionButtonWithSymbol:(NSString *)symbol action:(SEL)action
{
    UIButton *btn = [UIButton buttonWithType:UIButtonTypeCustom];
    btn.translatesAutoresizingMaskIntoConstraints = NO;
    btn.tintColor = UIColor.whiteColor;
    btn.layer.cornerRadius = 17.0;
    btn.layer.masksToBounds = YES;
    [btn setImage:[self dsSymbol:symbol size:14.0 weight:UIImageSymbolWeightSemibold] forState:UIControlStateNormal];
    [btn addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
    return btn;
}

- (void)loadView
{
    CGRect bounds = UIScreen.mainScreen.bounds;

    self.view = [[UIView alloc] initWithFrame:bounds];
    self.view.backgroundColor = [UIColor colorWithRed:0.03 green:0.07 blue:0.15 alpha:1.0];

    self.backgroundView = [[UIView alloc] initWithFrame:bounds];
    self.backgroundView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    self.backgroundView.clipsToBounds = YES;
    [self.view addSubview:self.backgroundView];

    // Deep sapphire-aurora backdrop so Liquid Glass refracts vibrant light
    _bgGradientLayer = [CAGradientLayer layer];
    _bgGradientLayer.colors = @[
        (id)[UIColor colorWithRed:0.04 green:0.09 blue:0.20 alpha:1.0].CGColor,
        (id)[UIColor colorWithRed:0.06 green:0.14 blue:0.28 alpha:1.0].CGColor,
        (id)[UIColor colorWithRed:0.08 green:0.09 blue:0.24 alpha:1.0].CGColor
    ];
    _bgGradientLayer.startPoint = CGPointMake(0.0, 0.0);
    _bgGradientLayer.endPoint = CGPointMake(1.0, 1.0);
    [self.backgroundView.layer addSublayer:_bgGradientLayer];

    _orbTopView = [[UIView alloc] initWithFrame:CGRectZero];
    _orbTopView.userInteractionEnabled = NO;
    _orbTopView.backgroundColor = [UIColor colorWithRed:0.14 green:0.74 blue:1.00 alpha:0.32];
    _orbTopView.layer.shadowColor = [UIColor colorWithRed:0.14 green:0.74 blue:1.00 alpha:1.0].CGColor;
    _orbTopView.layer.shadowOpacity = 0.85f;
    _orbTopView.layer.shadowRadius = 70.0f;
    _orbTopView.layer.shadowOffset = CGSizeZero;
    [self.backgroundView addSubview:_orbTopView];

    _orbBottomView = [[UIView alloc] initWithFrame:CGRectZero];
    _orbBottomView.userInteractionEnabled = NO;
    _orbBottomView.backgroundColor = [UIColor colorWithRed:0.48 green:0.34 blue:1.00 alpha:0.28];
    _orbBottomView.layer.shadowColor = [UIColor colorWithRed:0.48 green:0.34 blue:1.00 alpha:1.0].CGColor;
    _orbBottomView.layer.shadowOpacity = 0.85f;
    _orbBottomView.layer.shadowRadius = 75.0f;
    _orbBottomView.layer.shadowOffset = CGSizeZero;
    [self.backgroundView addSubview:_orbBottomView];

    UILayoutGuide *safeArea = self.backgroundView.safeAreaLayoutGuide;

    // ---- Top Liquid Glass HUD Position Pill ----
    _positionPill = [[UIView alloc] initWithFrame:CGRectZero];
    _positionPill.translatesAutoresizingMaskIntoConstraints = NO;
    _positionPill.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.08];
    _positionPill.layer.cornerRadius = 22.0;
    _positionPill.layer.masksToBounds = YES;
    _positionPill.layer.borderWidth = 1.0;
    _positionPill.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.30].CGColor;
    [self.backgroundView addSubview:_positionPill];

    _positionBlur = [[UIVisualEffectView alloc]
        initWithEffect:[UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemUltraThinMaterialDark]];
    _positionBlur.translatesAutoresizingMaskIntoConstraints = NO;
    _positionBlur.userInteractionEnabled = NO;
    [_positionPill addSubview:_positionBlur];

    _topLeftButton = [self dsMakePositionButtonWithSymbol:@"arrow.up.left" action:@selector(tapTopLeftButton:)];
    _topCenterButton = [self dsMakePositionButtonWithSymbol:@"arrow.up" action:@selector(tapTopCenterButton:)];
    _topRightButton = [self dsMakePositionButtonWithSymbol:@"arrow.up.right" action:@selector(tapTopRightButton:)];
    [_positionPill addSubview:_topLeftButton];
    [_positionPill addSubview:_topCenterButton];
    [_positionPill addSubview:_topRightButton];

    _positionTopConstraint = [_positionPill.topAnchor constraintEqualToAnchor:safeArea.topAnchor constant:16.0];
    [NSLayoutConstraint activateConstraints:@[
        _positionTopConstraint,
        [_positionPill.centerXAnchor constraintEqualToAnchor:safeArea.centerXAnchor],
        [_positionPill.widthAnchor constraintEqualToConstant:168.0],
        [_positionPill.heightAnchor constraintEqualToConstant:44.0],

        [_positionBlur.topAnchor constraintEqualToAnchor:_positionPill.topAnchor],
        [_positionBlur.bottomAnchor constraintEqualToAnchor:_positionPill.bottomAnchor],
        [_positionBlur.leadingAnchor constraintEqualToAnchor:_positionPill.leadingAnchor],
        [_positionBlur.trailingAnchor constraintEqualToAnchor:_positionPill.trailingAnchor],

        [_topLeftButton.leadingAnchor constraintEqualToAnchor:_positionPill.leadingAnchor constant:6.0],
        [_topLeftButton.centerYAnchor constraintEqualToAnchor:_positionPill.centerYAnchor],
        [_topLeftButton.widthAnchor constraintEqualToConstant:48.0],
        [_topLeftButton.heightAnchor constraintEqualToConstant:34.0],

        [_topCenterButton.centerXAnchor constraintEqualToAnchor:_positionPill.centerXAnchor],
        [_topCenterButton.centerYAnchor constraintEqualToAnchor:_positionPill.centerYAnchor],
        [_topCenterButton.widthAnchor constraintEqualToConstant:48.0],
        [_topCenterButton.heightAnchor constraintEqualToConstant:34.0],

        [_topRightButton.trailingAnchor constraintEqualToAnchor:_positionPill.trailingAnchor constant:-6.0],
        [_topRightButton.centerYAnchor constraintEqualToAnchor:_positionPill.centerYAnchor],
        [_topRightButton.widthAnchor constraintEqualToConstant:48.0],
        [_topRightButton.heightAnchor constraintEqualToConstant:34.0],
    ]];

    // ---- Center Hero Liquid Glass Card ----
    _heroShadowView = [[UIView alloc] initWithFrame:CGRectZero];
    _heroShadowView.translatesAutoresizingMaskIntoConstraints = NO;
    _heroShadowView.backgroundColor = UIColor.clearColor;
    _heroShadowView.layer.shadowColor = UIColor.blackColor.CGColor;
    _heroShadowView.layer.shadowOpacity = 0.36f;
    _heroShadowView.layer.shadowRadius = 26.0f;
    _heroShadowView.layer.shadowOffset = CGSizeMake(0.0, 14.0);
    [self.backgroundView addSubview:_heroShadowView];

    _heroGlassView = [[UIView alloc] initWithFrame:CGRectZero];
    _heroGlassView.translatesAutoresizingMaskIntoConstraints = NO;
    _heroGlassView.backgroundColor = [UIColor colorWithRed:0.14 green:0.18 blue:0.30 alpha:0.20];
    _heroGlassView.layer.cornerRadius = 30.0;
    _heroGlassView.layer.masksToBounds = YES;
    _heroGlassView.layer.borderWidth = 1.15;
    _heroGlassView.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.38].CGColor;
    [_heroShadowView addSubview:_heroGlassView];

    _heroBlur = [[UIVisualEffectView alloc]
        initWithEffect:[UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemUltraThinMaterialDark]];
    _heroBlur.translatesAutoresizingMaskIntoConstraints = NO;
    _heroBlur.userInteractionEnabled = NO;
    [_heroGlassView addSubview:_heroBlur];

    _heroTintLayer = [CAGradientLayer layer];
    _heroTintLayer.colors = @[
        (id)[UIColor colorWithRed:0.28 green:0.74 blue:1.00 alpha:0.16].CGColor,
        (id)[UIColor colorWithRed:0.46 green:0.42 blue:0.98 alpha:0.12].CGColor,
        (id)[UIColor colorWithRed:0.18 green:0.78 blue:0.94 alpha:0.14].CGColor
    ];
    _heroTintLayer.startPoint = CGPointMake(0.0, 0.0);
    _heroTintLayer.endPoint = CGPointMake(1.0, 1.0);
    [_heroGlassView.layer addSublayer:_heroTintLayer];

    _heroSheenLayer = [CAGradientLayer layer];
    _heroSheenLayer.colors = @[
        (id)[UIColor colorWithWhite:1.0 alpha:0.24].CGColor,
        (id)[UIColor colorWithWhite:1.0 alpha:0.05].CGColor,
        (id)[UIColor colorWithWhite:1.0 alpha:0.00].CGColor
    ];
    _heroSheenLayer.locations = @[@0.0, @0.16, @0.38];
    _heroSheenLayer.startPoint = CGPointMake(0.5, 0.0);
    _heroSheenLayer.endPoint = CGPointMake(0.5, 1.0);
    [_heroGlassView.layer addSublayer:_heroSheenLayer];

    // App Emblem
    _emblemView = [[UIView alloc] initWithFrame:CGRectZero];
    _emblemView.translatesAutoresizingMaskIntoConstraints = NO;
    _emblemView.layer.cornerRadius = 18.0;
    _emblemView.layer.masksToBounds = YES;
    _emblemView.layer.borderWidth = 1.0;
    _emblemView.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.55].CGColor;
    _emblemGradient = [CAGradientLayer layer];
    _emblemGradient.colors = @[
        (id)[UIColor colorWithRed:0.18 green:0.80 blue:1.00 alpha:0.95].CGColor,
        (id)[UIColor colorWithRed:0.32 green:0.46 blue:0.98 alpha:0.95].CGColor
    ];
    _emblemGradient.startPoint = CGPointMake(0.0, 0.0);
    _emblemGradient.endPoint = CGPointMake(1.0, 1.0);
    [_emblemView.layer addSublayer:_emblemGradient];

    _emblemIcon = [[UIImageView alloc] initWithImage:[self dsSymbol:@"bolt.fill" size:28.0 weight:UIImageSymbolWeightBold]];
    _emblemIcon.translatesAutoresizingMaskIntoConstraints = NO;
    _emblemIcon.tintColor = UIColor.whiteColor;
    _emblemIcon.contentMode = UIViewContentModeCenter;
    [_emblemView addSubview:_emblemIcon];
    [_heroGlassView addSubview:_emblemView];

    _appTitleLabel = [[UILabel alloc] init];
    _appTitleLabel.translatesAutoresizingMaskIntoConstraints = NO;
    _appTitleLabel.text = @"DarkFF";
    _appTitleLabel.textColor = UIColor.whiteColor;
    _appTitleLabel.font = [UIFont systemFontOfSize:28.0 weight:UIFontWeightBold];
    _appTitleLabel.textAlignment = NSTextAlignmentCenter;
    [_heroGlassView addSubview:_appTitleLabel];

    _appSubtitleLabel = [[UILabel alloc] init];
    _appSubtitleLabel.translatesAutoresizingMaskIntoConstraints = NO;
    _appSubtitleLabel.text = @"External HUD  •  Liquid Glass";
    _appSubtitleLabel.textColor = [UIColor colorWithWhite:1.0 alpha:0.70];
    _appSubtitleLabel.font = [UIFont systemFontOfSize:12.5 weight:UIFontWeightMedium];
    _appSubtitleLabel.textAlignment = NSTextAlignmentCenter;
    [_heroGlassView addSubview:_appSubtitleLabel];

    _statusPill = [[UIView alloc] initWithFrame:CGRectZero];
    _statusPill.translatesAutoresizingMaskIntoConstraints = NO;
    _statusPill.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.11];
    _statusPill.layer.cornerRadius = 13.0;
    _statusPill.layer.borderWidth = 0.85;
    _statusPill.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.28].CGColor;
    [_heroGlassView addSubview:_statusPill];

    _statusDot = [[UIView alloc] initWithFrame:CGRectZero];
    _statusDot.translatesAutoresizingMaskIntoConstraints = NO;
    _statusDot.backgroundColor = [UIColor colorWithRed:0.24 green:0.80 blue:1.00 alpha:1.0];
    _statusDot.layer.cornerRadius = 4.0;
    [_statusPill addSubview:_statusDot];

    _statusTextLabel = [[UILabel alloc] init];
    _statusTextLabel.translatesAutoresizingMaskIntoConstraints = NO;
    _statusTextLabel.text = @"Ready";
    _statusTextLabel.textColor = [UIColor colorWithWhite:1.0 alpha:0.92];
    _statusTextLabel.font = [UIFont systemFontOfSize:11.5 weight:UIFontWeightSemibold];
    [_statusPill addSubview:_statusTextLabel];

    // Main Liquid Glass Action Button
    _mainButton = [MainButton buttonWithType:UIButtonTypeCustom];
    _mainButton.translatesAutoresizingMaskIntoConstraints = NO;
    _mainButton.tintColor = UIColor.whiteColor;
    _mainButton.layer.cornerRadius = 27.0;
    _mainButton.layer.masksToBounds = YES;
    _mainButton.layer.borderWidth = 1.05;
    _mainButton.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.55].CGColor;
    [_mainButton setTitleColor:UIColor.whiteColor forState:UIControlStateNormal];
    _mainButton.titleLabel.font = [UIFont systemFontOfSize:18.0 weight:UIFontWeightBold];
    _mainButtonGradient = [CAGradientLayer layer];
    _mainButtonGradient.startPoint = CGPointMake(0.0, 0.0);
    _mainButtonGradient.endPoint = CGPointMake(1.0, 1.0);
    [_mainButton.layer insertSublayer:_mainButtonGradient atIndex:0];
    [_mainButton addTarget:self action:@selector(tapMainButton:) forControlEvents:UIControlEventTouchUpInside];
    [_heroGlassView addSubview:_mainButton];

    _authorLabel = [[UILabel alloc] init];
    _authorLabel.translatesAutoresizingMaskIntoConstraints = NO;
    _authorLabel.numberOfLines = 0;
    _authorLabel.textAlignment = NSTextAlignmentCenter;
    _authorLabel.textColor = [UIColor colorWithWhite:1.0 alpha:0.74];
    _authorLabel.font = [UIFont systemFontOfSize:12.5 weight:UIFontWeightRegular];
    [_heroGlassView addSubview:_authorLabel];

    UITapGestureRecognizer *authorTapGesture = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(tapAuthorLabel:)];
    _authorLabel.userInteractionEnabled = YES;
    [_authorLabel addGestureRecognizer:authorTapGesture];

    // ---- Bottom Liquid Glass Settings Pill ----
    _settingsGlassWrap = [[UIView alloc] initWithFrame:CGRectZero];
    _settingsGlassWrap.translatesAutoresizingMaskIntoConstraints = NO;
    _settingsGlassWrap.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.10];
    _settingsGlassWrap.layer.cornerRadius = 22.0;
    _settingsGlassWrap.layer.masksToBounds = YES;
    _settingsGlassWrap.layer.borderWidth = 1.0;
    _settingsGlassWrap.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.32].CGColor;
    [self.backgroundView addSubview:_settingsGlassWrap];

    _settingsBlur = [[UIVisualEffectView alloc]
        initWithEffect:[UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemUltraThinMaterialDark]];
    _settingsBlur.translatesAutoresizingMaskIntoConstraints = NO;
    _settingsBlur.userInteractionEnabled = NO;
    [_settingsGlassWrap addSubview:_settingsBlur];

    _settingsButton = [MainButton buttonWithType:UIButtonTypeCustom];
    _settingsButton.translatesAutoresizingMaskIntoConstraints = NO;
    _settingsButton.tintColor = UIColor.whiteColor;
    [_settingsButton setImage:[self dsSymbol:@"gearshape.fill" size:15.0 weight:UIImageSymbolWeightSemibold] forState:UIControlStateNormal];
    [_settingsButton setTitle:@"  Settings" forState:UIControlStateNormal];
    [_settingsButton setTitleColor:UIColor.whiteColor forState:UIControlStateNormal];
    _settingsButton.titleLabel.font = [UIFont systemFontOfSize:14.0 weight:UIFontWeightSemibold];
    [_settingsButton addTarget:self action:@selector(tapSettingsButton:) forControlEvents:UIControlEventTouchUpInside];
    [_settingsGlassWrap addSubview:_settingsButton];

    NSLayoutConstraint *heroWidthPreferred = [_heroShadowView.widthAnchor constraintEqualToAnchor:safeArea.widthAnchor multiplier:0.86];
    heroWidthPreferred.priority = UILayoutPriorityDefaultHigh;

    [NSLayoutConstraint activateConstraints:@[
        [_heroShadowView.centerXAnchor constraintEqualToAnchor:safeArea.centerXAnchor],
        [_heroShadowView.centerYAnchor constraintEqualToAnchor:safeArea.centerYAnchor constant:-6.0],
        [_heroShadowView.leadingAnchor constraintGreaterThanOrEqualToAnchor:safeArea.leadingAnchor constant:24.0],
        [_heroShadowView.trailingAnchor constraintLessThanOrEqualToAnchor:safeArea.trailingAnchor constant:-24.0],
        [_heroShadowView.widthAnchor constraintLessThanOrEqualToConstant:360.0],
        heroWidthPreferred,

        [_heroGlassView.topAnchor constraintEqualToAnchor:_heroShadowView.topAnchor],
        [_heroGlassView.bottomAnchor constraintEqualToAnchor:_heroShadowView.bottomAnchor],
        [_heroGlassView.leadingAnchor constraintEqualToAnchor:_heroShadowView.leadingAnchor],
        [_heroGlassView.trailingAnchor constraintEqualToAnchor:_heroShadowView.trailingAnchor],

        [_heroBlur.topAnchor constraintEqualToAnchor:_heroGlassView.topAnchor],
        [_heroBlur.bottomAnchor constraintEqualToAnchor:_heroGlassView.bottomAnchor],
        [_heroBlur.leadingAnchor constraintEqualToAnchor:_heroGlassView.leadingAnchor],
        [_heroBlur.trailingAnchor constraintEqualToAnchor:_heroGlassView.trailingAnchor],

        [_emblemView.topAnchor constraintEqualToAnchor:_heroGlassView.topAnchor constant:28.0],
        [_emblemView.centerXAnchor constraintEqualToAnchor:_heroGlassView.centerXAnchor],
        [_emblemView.widthAnchor constraintEqualToConstant:64.0],
        [_emblemView.heightAnchor constraintEqualToConstant:64.0],

        [_emblemIcon.centerXAnchor constraintEqualToAnchor:_emblemView.centerXAnchor],
        [_emblemIcon.centerYAnchor constraintEqualToAnchor:_emblemView.centerYAnchor],

        [_appTitleLabel.topAnchor constraintEqualToAnchor:_emblemView.bottomAnchor constant:14.0],
        [_appTitleLabel.leadingAnchor constraintEqualToAnchor:_heroGlassView.leadingAnchor constant:20.0],
        [_appTitleLabel.trailingAnchor constraintEqualToAnchor:_heroGlassView.trailingAnchor constant:-20.0],

        [_appSubtitleLabel.topAnchor constraintEqualToAnchor:_appTitleLabel.bottomAnchor constant:4.0],
        [_appSubtitleLabel.leadingAnchor constraintEqualToAnchor:_heroGlassView.leadingAnchor constant:20.0],
        [_appSubtitleLabel.trailingAnchor constraintEqualToAnchor:_heroGlassView.trailingAnchor constant:-20.0],

        [_statusPill.topAnchor constraintEqualToAnchor:_appSubtitleLabel.bottomAnchor constant:14.0],
        [_statusPill.centerXAnchor constraintEqualToAnchor:_heroGlassView.centerXAnchor],
        [_statusPill.heightAnchor constraintEqualToConstant:26.0],

        [_statusDot.leadingAnchor constraintEqualToAnchor:_statusPill.leadingAnchor constant:11.0],
        [_statusDot.centerYAnchor constraintEqualToAnchor:_statusPill.centerYAnchor],
        [_statusDot.widthAnchor constraintEqualToConstant:8.0],
        [_statusDot.heightAnchor constraintEqualToConstant:8.0],

        [_statusTextLabel.leadingAnchor constraintEqualToAnchor:_statusDot.trailingAnchor constant:7.0],
        [_statusTextLabel.trailingAnchor constraintEqualToAnchor:_statusPill.trailingAnchor constant:-12.0],
        [_statusTextLabel.centerYAnchor constraintEqualToAnchor:_statusPill.centerYAnchor],

        [_mainButton.topAnchor constraintEqualToAnchor:_statusPill.bottomAnchor constant:22.0],
        [_mainButton.leadingAnchor constraintEqualToAnchor:_heroGlassView.leadingAnchor constant:22.0],
        [_mainButton.trailingAnchor constraintEqualToAnchor:_heroGlassView.trailingAnchor constant:-22.0],
        [_mainButton.heightAnchor constraintEqualToConstant:54.0],

        [_authorLabel.topAnchor constraintEqualToAnchor:_mainButton.bottomAnchor constant:18.0],
        [_authorLabel.leadingAnchor constraintEqualToAnchor:_heroGlassView.leadingAnchor constant:20.0],
        [_authorLabel.trailingAnchor constraintEqualToAnchor:_heroGlassView.trailingAnchor constant:-20.0],
        [_authorLabel.bottomAnchor constraintEqualToAnchor:_heroGlassView.bottomAnchor constant:-24.0],

        [_settingsGlassWrap.bottomAnchor constraintEqualToAnchor:safeArea.bottomAnchor constant:-20.0],
        [_settingsGlassWrap.centerXAnchor constraintEqualToAnchor:safeArea.centerXAnchor],
        [_settingsGlassWrap.widthAnchor constraintEqualToConstant:148.0],
        [_settingsGlassWrap.heightAnchor constraintEqualToConstant:44.0],

        [_settingsBlur.topAnchor constraintEqualToAnchor:_settingsGlassWrap.topAnchor],
        [_settingsBlur.bottomAnchor constraintEqualToAnchor:_settingsGlassWrap.bottomAnchor],
        [_settingsBlur.leadingAnchor constraintEqualToAnchor:_settingsGlassWrap.leadingAnchor],
        [_settingsBlur.trailingAnchor constraintEqualToAnchor:_settingsGlassWrap.trailingAnchor],

        [_settingsButton.topAnchor constraintEqualToAnchor:_settingsGlassWrap.topAnchor],
        [_settingsButton.bottomAnchor constraintEqualToAnchor:_settingsGlassWrap.bottomAnchor],
        [_settingsButton.leadingAnchor constraintEqualToAnchor:_settingsGlassWrap.leadingAnchor],
        [_settingsButton.trailingAnchor constraintEqualToAnchor:_settingsGlassWrap.trailingAnchor],
    ]];

    [self reloadModeButtonState];
    [self verticalSizeClassUpdated];
    [self reloadMainButtonState];
}

- (void)viewDidLayoutSubviews
{
    [super viewDidLayoutSubviews];
    _supportsCenterMost = CGRectGetMinY(self.view.window.safeAreaLayoutGuide.layoutFrame) >= 51;

    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    CGRect bg = self.backgroundView.bounds;
    _bgGradientLayer.frame = bg;
    CGFloat orb1 = MIN(CGRectGetWidth(bg), CGRectGetHeight(bg)) * 0.62;
    _orbTopView.frame = CGRectMake(-orb1 * 0.25, -orb1 * 0.12, orb1, orb1);
    _orbTopView.layer.cornerRadius = orb1 * 0.5;
    CGFloat orb2 = MIN(CGRectGetWidth(bg), CGRectGetHeight(bg)) * 0.68;
    _orbBottomView.frame = CGRectMake(CGRectGetWidth(bg) - orb2 * 0.72,
                                      CGRectGetHeight(bg) - orb2 * 0.78, orb2, orb2);
    _orbBottomView.layer.cornerRadius = orb2 * 0.5;

    _heroTintLayer.frame = _heroGlassView.bounds;
    _heroSheenLayer.frame = _heroGlassView.bounds;
    _emblemGradient.frame = _emblemView.bounds;
    _mainButtonGradient.frame = _mainButton.bounds;
    [CATransaction commit];
}

- (void)viewDidLoad
{
    [super viewDidLoad];
    _impactFeedbackGenerator = [[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleMedium];
    [self registerNotifications];
}

- (void)viewDidAppear:(BOOL)animated
{
    [super viewDidAppear:animated];
    [self toggleHUDAfterLaunch];
}

- (BOOL)shouldAutorotate
{
    return NO;
}

- (UIInterfaceOrientationMask)supportedInterfaceOrientations
{
    return UIInterfaceOrientationMaskPortrait;
}

- (UIInterfaceOrientation)preferredInterfaceOrientationForPresentation
{
    return UIInterfaceOrientationPortrait;
}

- (void)toggleHUDNotificationReceived:(NSNotification *)notification
{
    NSString *toggleAction = notification.userInfo[kToggleHUDAfterLaunchNotificationActionKey];
    if (!toggleAction) {
        [self toggleHUDAfterLaunch];
    } else if ([toggleAction isEqualToString:kToggleHUDAfterLaunchNotificationActionToggleOn]) {
        [self toggleOnHUDAfterLaunch];
    } else if ([toggleAction isEqualToString:kToggleHUDAfterLaunchNotificationActionToggleOff]) {
        [self toggleOffHUDAfterLaunch];
    }
}

- (void)toggleHUDAfterLaunch
{
    if ([RootViewController shouldToggleHUDAfterLaunch]) {
        [RootViewController setShouldToggleHUDAfterLaunch:NO];
        [self tapMainButton:_mainButton];
#if !USE_DARKSWORD
        [[UIApplication sharedApplication] suspend];
#endif
    }
}

- (void)toggleOnHUDAfterLaunch
{
    if ([RootViewController shouldToggleHUDAfterLaunch]) {
        [RootViewController setShouldToggleHUDAfterLaunch:NO];
        if (!_isRemoteHUDActive) {
            [self tapMainButton:_mainButton];
        }
#if !USE_DARKSWORD
        [[UIApplication sharedApplication] suspend];
#endif
    }
}

- (void)toggleOffHUDAfterLaunch
{
    if ([RootViewController shouldToggleHUDAfterLaunch]) {
        [RootViewController setShouldToggleHUDAfterLaunch:NO];
        if (_isRemoteHUDActive) {
            [self tapMainButton:_mainButton];
        }
#if !USE_DARKSWORD
        [[UIApplication sharedApplication] suspend];
#endif
    }
}

- (void)motionEnded:(UIEventSubtype)motion withEvent:(UIEvent *)event
{
    if (motion == UIEventSubtypeMotionShake) {
        UIAlertController *alertController = [UIAlertController alertControllerWithTitle:NSLocalizedString(@"Developer Area", nil) message:NSLocalizedString(@"Choose an action below.", nil) preferredStyle:UIAlertControllerStyleAlert];
        [alertController addAction:[UIAlertAction actionWithTitle:NSLocalizedString(@"Dismiss", nil) style:UIAlertActionStyleCancel handler:nil]];
        [alertController addAction:[UIAlertAction actionWithTitle:NSLocalizedString(@"Reset Settings", nil) style:UIAlertActionStyleDefault handler:^(UIAlertAction * _Nonnull action) {
            [self resetUserDefaults];
        }]];
        [self presentViewController:alertController animated:YES completion:nil];
    }
}

- (void)resetUserDefaults
{
    NSString *bundleIdentifier = [[NSBundle mainBundle] bundleIdentifier];
    if (bundleIdentifier) {
        [GetStandardUserDefaults() removePersistentDomainForName:bundleIdentifier];
        [GetStandardUserDefaults() synchronize];
    }

    BOOL removed = [[NSFileManager defaultManager] removeItemAtPath:(JBROOT_PATH_NSSTRING(USER_DEFAULTS_PATH)) error:nil];
    if (removed)
    {
        [self setHUDEnabled:NO];
        [[UIApplication sharedApplication] terminateWithSuccess];
    }
}

- (void)loadUserDefaults:(BOOL)forceReload
{
    if (forceReload || !_userDefaults) {
        _userDefaults = [[NSDictionary dictionaryWithContentsOfFile:(JBROOT_PATH_NSSTRING(USER_DEFAULTS_PATH))] mutableCopy] ?: [NSMutableDictionary dictionary];
    }
}

- (void)saveUserDefaults
{
    if (![_userDefaults writeToFile:(JBROOT_PATH_NSSTRING(USER_DEFAULTS_PATH))
                         atomically:YES]) return;
    notify_post(NOTIFY_RELOAD_HUD);
}

- (BOOL)isLandscapeOrientation
{
    UIInterfaceOrientation orientation = self.view.window.windowScene.interfaceOrientation;
    if (orientation == UIInterfaceOrientationUnknown) {
        return CGRectGetWidth(self.view.bounds) > CGRectGetHeight(self.view.bounds);
    }
    return UIInterfaceOrientationIsLandscape(orientation);
}

- (HUDUserDefaultsKey)selectedModeKeyForCurrentOrientation
{
    return [self isLandscapeOrientation] ? HUDUserDefaultsKeySelectedModeLandscape : HUDUserDefaultsKeySelectedMode;
}

- (HUDPresetPosition)selectedModeForCurrentOrientation
{
    [self loadUserDefaults:NO];
    NSNumber *mode = [_userDefaults objectForKey:[self selectedModeKeyForCurrentOrientation]];
    return mode != nil ? (HUDPresetPosition)[mode integerValue] : HUDPresetPositionTopCenter;
}

- (void)setSelectedModeForCurrentOrientation:(HUDPresetPosition)selectedMode
{
    [self loadUserDefaults:NO];
    if ([self isLandscapeOrientation]) {
        [_userDefaults removeObjectForKey:HUDUserDefaultsKeyCurrentLandscapePositionY];
    } else {
        [_userDefaults removeObjectForKey:HUDUserDefaultsKeyCurrentPositionY];
    }
    [_userDefaults setObject:@(selectedMode) forKey:[self selectedModeKeyForCurrentOrientation]];
    [self saveUserDefaults];
}

- (BOOL)passthroughMode
{
    [self loadUserDefaults:NO];
    NSNumber *mode = [_userDefaults objectForKey:HUDUserDefaultsKeyPassthroughMode];
    return mode != nil ? [mode boolValue] : NO;
}

- (void)setPassthroughMode:(BOOL)passthroughMode
{
    [self loadUserDefaults:NO];
    [_userDefaults setObject:@(passthroughMode) forKey:HUDUserDefaultsKeyPassthroughMode];
    [self saveUserDefaults];
}

- (BOOL)singleLineMode
{
    [self loadUserDefaults:NO];
    NSNumber *mode = [_userDefaults objectForKey:HUDUserDefaultsKeySingleLineMode];
    return mode != nil ? [mode boolValue] : NO;
}

- (void)setSingleLineMode:(BOOL)singleLineMode
{
    [self loadUserDefaults:NO];
    [_userDefaults setObject:@(singleLineMode) forKey:HUDUserDefaultsKeySingleLineMode];
    [self saveUserDefaults];
}

- (BOOL)usesBitrate
{
    [self loadUserDefaults:NO];
    NSNumber *mode = [_userDefaults objectForKey:HUDUserDefaultsKeyUsesBitrate];
    return mode != nil ? [mode boolValue] : NO;
}

- (void)setUsesBitrate:(BOOL)usesBitrate
{
    [self loadUserDefaults:NO];
    [_userDefaults setObject:@(usesBitrate) forKey:HUDUserDefaultsKeyUsesBitrate];
    [self saveUserDefaults];
}

- (BOOL)usesArrowPrefixes
{
    [self loadUserDefaults:NO];
    NSNumber *mode = [_userDefaults objectForKey:HUDUserDefaultsKeyUsesArrowPrefixes];
    return mode != nil ? [mode boolValue] : NO;
}

- (void)setUsesArrowPrefixes:(BOOL)usesArrowPrefixes
{
    [self loadUserDefaults:NO];
    [_userDefaults setObject:@(usesArrowPrefixes) forKey:HUDUserDefaultsKeyUsesArrowPrefixes];
    [self saveUserDefaults];
}

- (BOOL)usesLargeFont
{
    [self loadUserDefaults:NO];
    NSNumber *mode = [_userDefaults objectForKey:HUDUserDefaultsKeyUsesLargeFont];
    return mode != nil ? [mode boolValue] : NO;
}

- (void)setUsesLargeFont:(BOOL)usesLargeFont
{
    [self loadUserDefaults:NO];
    [_userDefaults setObject:@(usesLargeFont) forKey:HUDUserDefaultsKeyUsesLargeFont];
    [self saveUserDefaults];
}

- (BOOL)usesRotation
{
    [self loadUserDefaults:NO];
    NSNumber *mode = [_userDefaults objectForKey:HUDUserDefaultsKeyUsesRotation];
    return mode != nil ? [mode boolValue] : NO;
}

- (void)setUsesRotation:(BOOL)usesRotation
{
    [self loadUserDefaults:NO];
    [_userDefaults setObject:@(usesRotation) forKey:HUDUserDefaultsKeyUsesRotation];
    [self saveUserDefaults];
}

- (BOOL)usesInvertedColor
{
    [self loadUserDefaults:NO];
    NSNumber *mode = [_userDefaults objectForKey:HUDUserDefaultsKeyUsesInvertedColor];
    return mode != nil ? [mode boolValue] : NO;
}

- (void)setUsesInvertedColor:(BOOL)usesInvertedColor
{
    [self loadUserDefaults:NO];
    [_userDefaults setObject:@(usesInvertedColor) forKey:HUDUserDefaultsKeyUsesInvertedColor];
    [self saveUserDefaults];
}

- (BOOL)keepInPlace
{
    [self loadUserDefaults:NO];
    NSNumber *mode = [_userDefaults objectForKey:HUDUserDefaultsKeyKeepInPlace];
    return mode != nil ? [mode boolValue] : NO;
}

- (void)setKeepInPlace:(BOOL)keepInPlace
{
    [self loadUserDefaults:NO];
    [_userDefaults setObject:@(keepInPlace) forKey:HUDUserDefaultsKeyKeepInPlace];
    [self saveUserDefaults];
}

- (BOOL)hideAtSnapshot
{
    [self loadUserDefaults:NO];
    NSNumber *mode = [_userDefaults objectForKey:HUDUserDefaultsKeyHideAtSnapshot];
    return mode != nil ? [mode boolValue] : NO;
}

- (void)setHideAtSnapshot:(BOOL)hideAtSnapshot
{
    [self loadUserDefaults:NO];
    [_userDefaults setObject:@(hideAtSnapshot) forKey:HUDUserDefaultsKeyHideAtSnapshot];
    [self saveUserDefaults];
}

- (BOOL)displayMode
{
    [self loadUserDefaults:NO];
    NSNumber *mode = [_userDefaults objectForKey:HUDUserDefaultsKeyDisplayMode];
    return mode != nil ? [mode boolValue] : NO;
}

- (void)setDisplayMode:(BOOL)displayMode
{
    [self loadUserDefaults:NO];
    [_userDefaults setObject:@(displayMode) forKey:HUDUserDefaultsKeyDisplayMode];
    [self saveUserDefaults];
}

- (void)reloadMainButtonState
{
    _isRemoteHUDActive = [self isHUDEnabled];

    NSString *title = _isRemoteHUDActive
        ? [NSString stringWithFormat:@"  %@", NSLocalizedString(@"Exit HUD", nil)]
        : [NSString stringWithFormat:@"  %@", NSLocalizedString(@"Open HUD", nil)];
    UIImage *icon = [self dsSymbol:(_isRemoteHUDActive ? @"stop.fill" : @"play.fill")
                              size:15.0
                            weight:UIImageSymbolWeightBold];

    __weak typeof(self) weakSelf = self;
    [UIView transitionWithView:_heroGlassView
                      duration:HUD_TRANSITION_DURATION
                       options:UIViewAnimationOptionTransitionCrossDissolve
                    animations:^{
        __strong typeof(weakSelf) s = weakSelf;
        if (!s) return;
        [s->_mainButton setTitle:title forState:UIControlStateNormal];
        [s->_mainButton setImage:icon forState:UIControlStateNormal];

        if (s->_isRemoteHUDActive) {
            s->_mainButtonGradient.colors = @[
                (id)[UIColor colorWithRed:1.00 green:0.36 blue:0.48 alpha:0.88].CGColor,
                (id)[UIColor colorWithRed:0.92 green:0.22 blue:0.42 alpha:0.86].CGColor
            ];
            s->_statusDot.backgroundColor = [UIColor colorWithRed:0.18 green:0.92 blue:0.62 alpha:1.0];
            s->_statusTextLabel.text = @"HUD Active";
        } else {
            s->_mainButtonGradient.colors = @[
                (id)[UIColor colorWithRed:0.18 green:0.78 blue:1.00 alpha:0.88].CGColor,
                (id)[UIColor colorWithRed:0.28 green:0.48 blue:0.98 alpha:0.86].CGColor
            ];
            s->_statusDot.backgroundColor = [UIColor colorWithRed:0.24 green:0.80 blue:1.00 alpha:1.0];
            s->_statusTextLabel.text = @"Ready";
        }

        NSString *bridgeError = DSBridgeCompiledIn() ? DSBridgeLastError() : @"";
        if (!s->_isRemoteHUDActive && bridgeError.length > 0) {
            s->_authorLabel.textColor = [UIColor colorWithRed:1.0 green:0.55 blue:0.55 alpha:0.95];
            s->_authorLabel.text = bridgeError;
        } else {
            s->_authorLabel.textColor = [UIColor colorWithWhite:1.0 alpha:0.74];
            if (s->_isRemoteHUDActive) {
                s->_authorLabel.text = NSLocalizedString(@"DarkPubg is running in the background.\nDo not force-quit it after enabling the HUD.", nil);
            } else {
                s->_authorLabel.text = @"DarkFF  •  Liquid Glass Edition";
            }
        }
    } completion:nil];
}

- (void)presentTopCenterMostHints
{
    if (!_isRemoteHUDActive) {
        return;
    }
    _authorLabel.text = NSLocalizedString(@"Tap that button on the center again,\nto toggle ON/OFF “Dynamic Island” mode.", nil);
}

- (BOOL)settingHighlightedWithKey:(NSString * _Nonnull)key
{
    [self loadUserDefaults:NO];
    NSNumber *mode = [_userDefaults objectForKey:key];
    return mode != nil ? [mode boolValue] : NO;
}

- (void)settingDidSelectWithKey:(NSString * _Nonnull)key
{
    BOOL highlighted = [self settingHighlightedWithKey:key];
    [_userDefaults setObject:@(!highlighted) forKey:key];
    [self saveUserDefaults];
}

- (void)reloadModeButtonState
{
    HUDPresetPosition selectedMode = [self selectedModeForCurrentOrientation];
    BOOL isLeft = (selectedMode == HUDPresetPositionTopLeft);
    BOOL isCentered = (selectedMode == HUDPresetPositionTopCenter || selectedMode == HUDPresetPositionTopCenterMost);
    BOOL isCenteredMost = (selectedMode == HUDPresetPositionTopCenterMost);
    BOOL isRight = (selectedMode == HUDPresetPositionTopRight);

    auto styleBtn = ^(UIButton *btn, BOOL active) {
        btn.selected = active;
        btn.backgroundColor = active
            ? [UIColor colorWithRed:0.22 green:0.76 blue:1.00 alpha:0.42]
            : UIColor.clearColor;
        btn.layer.borderWidth = active ? 0.85 : 0.0;
        btn.layer.borderColor = active
            ? [UIColor colorWithWhite:1.0 alpha:0.65].CGColor
            : UIColor.clearColor.CGColor;
        btn.alpha = active ? 1.0 : 0.68;
    };

    styleBtn(_topLeftButton, isLeft);
    styleBtn(_topCenterButton, isCentered);
    styleBtn(_topRightButton, isRight);

    UIImage *topCenterImage = [self dsSymbol:(isCenteredMost ? @"arrow.up.to.line" : @"arrow.up")
                                        size:14.0
                                      weight:UIImageSymbolWeightSemibold];
    [_topCenterButton setImage:topCenterImage forState:UIControlStateNormal];
}

- (void)tapAuthorLabel:(UITapGestureRecognizer *)sender
{
    (void)sender;
}

- (void)tapTopLeftButton:(UIButton *)sender
{
    (void)sender;
    [self setSelectedModeForCurrentOrientation:HUDPresetPositionTopLeft];
    [self reloadModeButtonState];
}

- (void)tapTopRightButton:(UIButton *)sender
{
    (void)sender;
    [self setSelectedModeForCurrentOrientation:HUDPresetPositionTopRight];
    [self reloadModeButtonState];
}

- (void)tapTopCenterButton:(UIButton *)sender
{
    HUDPresetPosition selectedMode = [self selectedModeForCurrentOrientation];
    BOOL isCenteredMost = (selectedMode == HUDPresetPositionTopCenterMost);
    if (!sender.isSelected || !_supportsCenterMost) {
        [self setSelectedModeForCurrentOrientation:HUDPresetPositionTopCenter];
        if (_supportsCenterMost) {
            [self presentTopCenterMostHints];
        }
    } else {
        if (isCenteredMost) {
            [self setSelectedModeForCurrentOrientation:HUDPresetPositionTopCenter];
        } else {
            [self setSelectedModeForCurrentOrientation:HUDPresetPositionTopCenterMost];
        }
    }
    [self reloadModeButtonState];
}

- (void)tapMainButton:(UIButton *)sender
{
    (void)sender;
    BOOL isNowEnabled = [self isHUDEnabled];
#if USE_DARKSWORD
    if (!isNowEnabled) {
        [self showDSProgressOverlay];
    } else {
        [self hideDSProgressOverlay];
    }
#endif
    [self setHUDEnabled:!isNowEnabled];
    isNowEnabled = !isNowEnabled;

    if (isNowEnabled)
    {
        [_impactFeedbackGenerator prepare];
        int anyToken;
        __weak typeof(self) weakSelf = self;
        notify_register_dispatch(NOTIFY_LAUNCHED_HUD, &anyToken, dispatch_get_main_queue(), ^(int token) {
            __strong typeof(weakSelf) strongSelf = weakSelf;
            notify_cancel(token);
#if USE_DARKSWORD
            [strongSelf hideDSProgressOverlay];
#endif
            [strongSelf->_impactFeedbackGenerator impactOccurred];
            [strongSelf reloadMainButtonState];
            [strongSelf.backgroundView setUserInteractionEnabled:YES];
        });

        [self.backgroundView setUserInteractionEnabled:NO];
#if !USE_DARKSWORD
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.5 * NSEC_PER_SEC)), dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
            dispatch_async(dispatch_get_main_queue(), ^{
                [self reloadMainButtonState];
                [self.backgroundView setUserInteractionEnabled:YES];
            });
        });
#endif
    }
    else
    {
        [self.backgroundView setUserInteractionEnabled:NO];
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            [self reloadMainButtonState];
            [self.backgroundView setUserInteractionEnabled:YES];
        });
    }
}

#if USE_DARKSWORD
- (void)showDSProgressOverlay
{
    if (!_dsProgressOverlay) {
        UIView *overlay = [[UIView alloc] initWithFrame:self.view.bounds];
        overlay.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        overlay.backgroundColor = [UIColor colorWithRed:0.03 green:0.06 blue:0.14 alpha:0.55];

        UIVisualEffectView *backdrop = [[UIVisualEffectView alloc]
            initWithEffect:[UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemUltraThinMaterialDark]];
        backdrop.frame = overlay.bounds;
        backdrop.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        [overlay addSubview:backdrop];

        UIView *card = [[UIView alloc] initWithFrame:CGRectZero];
        card.translatesAutoresizingMaskIntoConstraints = NO;
        card.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.12];
        card.layer.cornerRadius = 24.0;
        card.layer.masksToBounds = YES;
        card.layer.borderWidth = 1.05;
        card.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.38].CGColor;
        [overlay addSubview:card];

        UIProgressView *bar = [[UIProgressView alloc] initWithProgressViewStyle:UIProgressViewStyleBar];
        bar.translatesAutoresizingMaskIntoConstraints = NO;
        bar.progressTintColor = [UIColor colorWithRed:0.20 green:0.80 blue:1.00 alpha:1.0];
        bar.trackTintColor = [UIColor colorWithWhite:1.0 alpha:0.22];
        bar.layer.cornerRadius = 3.0;
        bar.clipsToBounds = YES;
        bar.progress = 0.0;
        [card addSubview:bar];

        UILabel *label = [[UILabel alloc] init];
        label.translatesAutoresizingMaskIntoConstraints = NO;
        label.textColor = UIColor.whiteColor;
        label.font = [UIFont monospacedDigitSystemFontOfSize:14.5 weight:UIFontWeightSemibold];
        label.textAlignment = NSTextAlignmentCenter;
        label.numberOfLines = 0;
        label.lineBreakMode = NSLineBreakByWordWrapping;
        label.text = [NSString stringWithFormat:@"%@\n0%%", NSLocalizedString(@"Initializing DarkPubg", nil)];
        [card addSubview:label];

        [NSLayoutConstraint activateConstraints:@[
            [card.centerXAnchor constraintEqualToAnchor:overlay.centerXAnchor],
            [card.centerYAnchor constraintEqualToAnchor:overlay.centerYAnchor],
            [card.leadingAnchor constraintEqualToAnchor:overlay.leadingAnchor constant:28.0],
            [card.trailingAnchor constraintEqualToAnchor:overlay.trailingAnchor constant:-28.0],

            [bar.topAnchor constraintEqualToAnchor:card.topAnchor constant:28.0],
            [bar.leadingAnchor constraintEqualToAnchor:card.leadingAnchor constant:22.0],
            [bar.trailingAnchor constraintEqualToAnchor:card.trailingAnchor constant:-22.0],
            [bar.heightAnchor constraintEqualToConstant:6.0],

            [label.topAnchor constraintEqualToAnchor:bar.bottomAnchor constant:16.0],
            [label.leadingAnchor constraintEqualToAnchor:card.leadingAnchor constant:20.0],
            [label.trailingAnchor constraintEqualToAnchor:card.trailingAnchor constant:-20.0],
            [label.bottomAnchor constraintEqualToAnchor:card.bottomAnchor constant:-24.0],
        ]];
        _dsProgressOverlay = overlay;
        _dsProgressBackdrop = backdrop;
        _dsProgressCard = card;
        _dsProgressBar = bar;
        _dsProgressLabel = label;
    }

    if (!_dsProgressOverlay.superview) [self.view addSubview:_dsProgressOverlay];
    [self.view bringSubviewToFront:_dsProgressOverlay];
    _dsProgressOverlay.hidden = NO;
    _dsProgressBar.progressTintColor = [UIColor colorWithRed:0.20 green:0.80 blue:1.00 alpha:1.0];
    _dsProgressBar.progress = 0.0;
    _dsProgressLabel.numberOfLines = 0;
    _dsProgressLabel.lineBreakMode = NSLineBreakByWordWrapping;
    _dsProgressLabel.font = [UIFont monospacedDigitSystemFontOfSize:14.5 weight:UIFontWeightSemibold];
    _dsProgressLabel.textAlignment = NSTextAlignmentCenter;
    _dsProgressLabel.text = [NSString stringWithFormat:@"%@\n0%%", NSLocalizedString(@"Initializing DarkPubg", nil)];
}

- (void)hideDSProgressOverlay
{
    _dsProgressOverlay.hidden = YES;
}

- (void)showDSFailure:(NSString *)error
{
    if (!_dsProgressOverlay) [self showDSProgressOverlay];
    if (!_dsProgressOverlay.superview) [self.view addSubview:_dsProgressOverlay];
    [self.view bringSubviewToFront:_dsProgressOverlay];
    _dsProgressOverlay.hidden = NO;
    _dsProgressBar.progress = 1.0f;
    _dsProgressBar.progressTintColor = UIColor.systemRedColor;
    _dsProgressLabel.numberOfLines = 0;
    _dsProgressLabel.lineBreakMode = NSLineBreakByWordWrapping;
    _dsProgressLabel.font = [UIFont monospacedSystemFontOfSize:13.0 weight:UIFontWeightRegular];
    _dsProgressLabel.textAlignment = NSTextAlignmentLeft;
    _dsProgressLabel.text = [NSString stringWithFormat:@"%@\n\n%@",
        NSLocalizedString(@"DarkPubg initialization failed", nil),
        error.length > 0 ? error : NSLocalizedString(@"Unknown error", nil)];
}

- (void)dsProgressDidChange:(NSNotification *)note
{
    (void)note;
    if (!DSBridgeIsRunning()) {
        if (DSBridgeHUDEnabled()) [self hideDSProgressOverlay];
        return;
    }
    double p = DSBridgeProgress();
    if (p < 0.0) p = 0.0;
    if (p > 1.0) p = 1.0;
    _dsProgressBar.progress = (float)p;
    NSString *stage = DSBridgeStage();
    if (stage.length == 0) stage = NSLocalizedString(@"Initializing DarkPubg", nil);
    _dsProgressLabel.text = [NSString stringWithFormat:@"%@\n%d%%", stage, (int)llround(p * 100.0)];
}
#endif

- (void)tapSettingsButton:(UIButton *)sender
{
    (void)sender;
    if (![_mainButton isEnabled]) return;
    TSSettingsController *settingsViewController = [[TSSettingsController alloc] init];
    settingsViewController.delegate = self;
    settingsViewController.alreadyLaunched = _isRemoteHUDActive;

    SPLarkTransitioningDelegate *transitioningDelegate = [[SPLarkTransitioningDelegate alloc] init];
    settingsViewController.transitioningDelegate = transitioningDelegate;
    settingsViewController.modalPresentationStyle = UIModalPresentationCustom;
    settingsViewController.modalPresentationCapturesStatusBarAppearance = YES;
    [self presentViewController:settingsViewController animated:YES completion:nil];
}

- (void)verticalSizeClassUpdated
{
    UIUserInterfaceSizeClass verticalClass = self.traitCollection.verticalSizeClass;
    if (verticalClass == UIUserInterfaceSizeClassCompact) {
        _settingsGlassWrap.hidden = YES;
        _positionTopConstraint.constant = 10.0;
    } else {
        _settingsGlassWrap.hidden = NO;
        _positionTopConstraint.constant = 16.0;
    }
}

- (void)traitCollectionDidChange:(UITraitCollection *)previousTraitCollection
{
    [super traitCollectionDidChange:previousTraitCollection];
    [self verticalSizeClassUpdated];
}

- (void)viewWillTransitionToSize:(CGSize)size withTransitionCoordinator:(id<UIViewControllerTransitionCoordinator>)coordinator
{
    [super viewWillTransitionToSize:size withTransitionCoordinator:coordinator];
    [coordinator animateAlongsideTransition:^(id<UIViewControllerTransitionCoordinatorContext>  _Nonnull context) {
        (void)context;
        [self reloadModeButtonState];
    } completion:nil];
}

@end
