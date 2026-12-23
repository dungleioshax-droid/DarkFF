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

#define HUD_TRANSITION_DURATION 0.30

static BOOL _gShouldToggleHUDAfterLaunch = NO;

// Smooth radial Gaussian-style glow texture (zero hard circle edges)
static UIImage *ds_make_radial_glow_image(UIColor *centerColor, CGFloat diameter) {
    CGSize size = CGSizeMake(diameter, diameter);
    UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithSize:size];
    return [renderer imageWithActions:^(UIGraphicsImageRendererContext *ctx) {
        CGContextRef cg = ctx.CGContext;
        CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
        CGFloat r = 0, g = 0, b = 0, a = 0;
        [centerColor getRed:&r green:&g blue:&b alpha:&a];
        NSArray *colors = @[
            (id)[UIColor colorWithRed:r green:g blue:b alpha:a].CGColor,
            (id)[UIColor colorWithRed:r green:g blue:b alpha:a * 0.42].CGColor,
            (id)[UIColor colorWithRed:r green:g blue:b alpha:a * 0.10].CGColor,
            (id)[UIColor colorWithRed:r green:g blue:b alpha:0.0].CGColor
        ];
        CGFloat locs[4] = { 0.0, 0.34, 0.68, 1.0 };
        CGGradientRef grad = CGGradientCreateWithColors(cs, (__bridge CFArrayRef)colors, locs);
        CGPoint center = CGPointMake(diameter * 0.5, diameter * 0.5);
        CGContextDrawRadialGradient(cg, grad, center, 0.0, center, diameter * 0.5, kCGGradientDrawsAfterEndLocation);
        CGGradientRelease(grad);
        CGColorSpaceRelease(cs);
    }];
}

@implementation RootViewController {
    NSMutableDictionary *_userDefaults;

    // Diffused Mesh Aurora Backdrop
    CAGradientLayer *_bgGradientLayer;
    UIImageView *_glowCyanView;
    UIImageView *_glowVioletView;
    UIImageView *_glowTealView;

    // Top minimal glass status badge
    UIView *_topBadgeWrap;
    UIVisualEffectView *_topBadgeBlur;
    UIView *_liveDot;
    UILabel *_topBadgeLabel;

    // Center Sculpted Liquid Glass Card
    UIView *_heroShadow;
    UIView *_heroGlass;
    UIVisualEffectView *_heroBlur;
    CAGradientLayer *_heroRefractLayer;
    CAGradientLayer *_heroTopSheenLayer;

    // Brand Identity inside card
    UIView *_logoOuterRing;
    UIView *_logoInnerPlate;
    CAGradientLayer *_logoPlateGradient;
    UIImageView *_logoGlyph;
    UILabel *_titleLabel;
    UILabel *_subtitleLabel;

    // Main Power Capsule Button
    UIView *_buttonGlowHalo;
    MainButton *_mainButton;
    CAGradientLayer *_mainButtonGradient;
    CAGradientLayer *_mainButtonSheen;

    // 2 Mini Glass Info Pills inside card
    UIView *_pillLeft;
    UILabel *_pillLeftTitle;
    UILabel *_pillLeftValue;
    UIView *_pillRight;
    UILabel *_pillRightTitle;
    UILabel *_pillRightValue;

    // Bottom Hint / Error Caption
    UILabel *_hintLabel;

    BOOL _isRemoteHUDActive;
    BOOL _hasStartedAmbientAnim;
    HUDRootViewController *_localHUDRootViewController;
    UIImpactFeedbackGenerator *_impactFeedbackGenerator;
#if USE_DARKSWORD
    UIView *_dsProgressOverlay;
    UIVisualEffectView *_dsProgressBackdrop;
    UIView *_dsProgressCard;
    UIProgressView *_dsProgressBar;
    UILabel *_dsProgressPercentLabel;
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
        (void)token;
        [self loadUserDefaults:YES];
        [self reloadMainButtonState];
#if USE_DARKSWORD
        if (DSBridgeLastError().length > 0) {
            [self showDSFailure:DSBridgeLastError()];
            [self.backgroundView setUserInteractionEnabled:YES];
        }
#endif
    });

    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(toggleHUDNotificationReceived:)
                                                 name:kToggleHUDAfterLaunchNotificationName
                                               object:nil];

#if USE_DARKSWORD
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(dsProgressDidChange:)
                                                 name:DSBridgeProgressNotification
                                               object:nil];
#endif
}

- (UIImage *)dsSymbol:(NSString *)name size:(CGFloat)pt weight:(UIImageSymbolWeight)weight
{
    UIImage *img = [UIImage systemImageNamed:name];
    if (!img) return nil;
    UIImageSymbolConfiguration *cfg = [UIImageSymbolConfiguration configurationWithPointSize:pt weight:weight];
    return [[img imageByApplyingSymbolConfiguration:cfg] imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
}

- (UIView *)dsMakeMiniInfoPillWithTitle:(NSString *)title
                                  value:(NSString *)value
                             outTitle:(UILabel * __strong *)outTitle
                             outValue:(UILabel * __strong *)outValue
{
    UIView *pill = [[UIView alloc] initWithFrame:CGRectZero];
    pill.translatesAutoresizingMaskIntoConstraints = NO;
    pill.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.075];
    pill.layer.cornerRadius = 16.0;
    pill.layer.cornerCurve = kCACornerCurveContinuous;
    pill.layer.borderWidth = 0.85;
    pill.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.20].CGColor;

    UILabel *tLbl = [[UILabel alloc] init];
    tLbl.translatesAutoresizingMaskIntoConstraints = NO;
    tLbl.text = title;
    tLbl.textColor = [UIColor colorWithWhite:1.0 alpha:0.54];
    tLbl.font = [UIFont systemFontOfSize:10.0 weight:UIFontWeightSemibold];
    tLbl.textAlignment = NSTextAlignmentCenter;
    [pill addSubview:tLbl];

    UILabel *vLbl = [[UILabel alloc] init];
    vLbl.translatesAutoresizingMaskIntoConstraints = NO;
    vLbl.text = value;
    vLbl.textColor = [UIColor colorWithWhite:1.0 alpha:0.95];
    vLbl.font = [UIFont systemFontOfSize:13.0 weight:UIFontWeightSemibold];
    vLbl.textAlignment = NSTextAlignmentCenter;
    [pill addSubview:vLbl];

    [NSLayoutConstraint activateConstraints:@[
        [tLbl.topAnchor constraintEqualToAnchor:pill.topAnchor constant:10.0],
        [tLbl.leadingAnchor constraintEqualToAnchor:pill.leadingAnchor constant:8.0],
        [tLbl.trailingAnchor constraintEqualToAnchor:pill.trailingAnchor constant:-8.0],
        [vLbl.topAnchor constraintEqualToAnchor:tLbl.bottomAnchor constant:3.0],
        [vLbl.leadingAnchor constraintEqualToAnchor:pill.leadingAnchor constant:8.0],
        [vLbl.trailingAnchor constraintEqualToAnchor:pill.trailingAnchor constant:-8.0],
        [vLbl.bottomAnchor constraintEqualToAnchor:pill.bottomAnchor constant:-10.0],
    ]];

    if (outTitle) *outTitle = tLbl;
    if (outValue) *outValue = vLbl;
    return pill;
}

- (void)loadView
{
    CGRect bounds = UIScreen.mainScreen.bounds;

    self.view = [[UIView alloc] initWithFrame:bounds];
    self.view.backgroundColor = [UIColor colorWithRed:0.03 green:0.05 blue:0.12 alpha:1.0];

    self.backgroundView = [[UIView alloc] initWithFrame:bounds];
    self.backgroundView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    self.backgroundView.clipsToBounds = YES;
    [self.view addSubview:self.backgroundView];

    // ---- Silky Diffused Aurora Mesh Backdrop ----
    _bgGradientLayer = [CAGradientLayer layer];
    _bgGradientLayer.colors = @[
        (id)[UIColor colorWithRed:0.03 green:0.06 blue:0.14 alpha:1.0].CGColor,
        (id)[UIColor colorWithRed:0.05 green:0.10 blue:0.22 alpha:1.0].CGColor,
        (id)[UIColor colorWithRed:0.04 green:0.05 blue:0.15 alpha:1.0].CGColor
    ];
    _bgGradientLayer.startPoint = CGPointMake(0.1, 0.0);
    _bgGradientLayer.endPoint = CGPointMake(0.9, 1.0);
    [self.backgroundView.layer addSublayer:_bgGradientLayer];

    _glowCyanView = [[UIImageView alloc] initWithImage:ds_make_radial_glow_image(
        [UIColor colorWithRed:0.16 green:0.74 blue:1.00 alpha:0.52], 320.0)];
    _glowCyanView.userInteractionEnabled = NO;
    [self.backgroundView addSubview:_glowCyanView];

    _glowVioletView = [[UIImageView alloc] initWithImage:ds_make_radial_glow_image(
        [UIColor colorWithRed:0.52 green:0.34 blue:1.00 alpha:0.46], 340.0)];
    _glowVioletView.userInteractionEnabled = NO;
    [self.backgroundView addSubview:_glowVioletView];

    _glowTealView = [[UIImageView alloc] initWithImage:ds_make_radial_glow_image(
        [UIColor colorWithRed:0.06 green:0.86 blue:0.76 alpha:0.30], 280.0)];
    _glowTealView.userInteractionEnabled = NO;
    [self.backgroundView addSubview:_glowTealView];

    UILayoutGuide *safeArea = self.backgroundView.safeAreaLayoutGuide;

    // ---- Top Minimal Liquid Glass Status Pill ----
    _topBadgeWrap = [[UIView alloc] initWithFrame:CGRectZero];
    _topBadgeWrap.translatesAutoresizingMaskIntoConstraints = NO;
    _topBadgeWrap.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.08];
    _topBadgeWrap.layer.cornerRadius = 16.0;
    _topBadgeWrap.layer.cornerCurve = kCACornerCurveContinuous;
    _topBadgeWrap.layer.masksToBounds = YES;
    _topBadgeWrap.layer.borderWidth = 0.85;
    _topBadgeWrap.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.26].CGColor;
    [self.backgroundView addSubview:_topBadgeWrap];

    _topBadgeBlur = [[UIVisualEffectView alloc]
        initWithEffect:[UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemUltraThinMaterialDark]];
    _topBadgeBlur.translatesAutoresizingMaskIntoConstraints = NO;
    _topBadgeBlur.userInteractionEnabled = NO;
    [_topBadgeWrap addSubview:_topBadgeBlur];

    _liveDot = [[UIView alloc] initWithFrame:CGRectZero];
    _liveDot.translatesAutoresizingMaskIntoConstraints = NO;
    _liveDot.backgroundColor = [UIColor colorWithRed:0.24 green:0.80 blue:1.0 alpha:1.0];
    _liveDot.layer.cornerRadius = 4.0;
    [_topBadgeWrap addSubview:_liveDot];

    _topBadgeLabel = [[UILabel alloc] init];
    _topBadgeLabel.translatesAutoresizingMaskIntoConstraints = NO;
    _topBadgeLabel.text = @"DARKFF  •  READY";
    _topBadgeLabel.textColor = [UIColor colorWithWhite:1.0 alpha:0.90];
    _topBadgeLabel.font = [UIFont systemFontOfSize:11.0 weight:UIFontWeightBold];
    [_topBadgeWrap addSubview:_topBadgeLabel];

    // ---- Center Sculpted Liquid Glass Card ----
    _heroShadow = [[UIView alloc] initWithFrame:CGRectZero];
    _heroShadow.translatesAutoresizingMaskIntoConstraints = NO;
    _heroShadow.backgroundColor = UIColor.clearColor;
    _heroShadow.layer.shadowColor = UIColor.blackColor.CGColor;
    _heroShadow.layer.shadowOpacity = 0.40f;
    _heroShadow.layer.shadowRadius = 30.0f;
    _heroShadow.layer.shadowOffset = CGSizeMake(0.0, 16.0);
    [self.backgroundView addSubview:_heroShadow];

    _heroGlass = [[UIView alloc] initWithFrame:CGRectZero];
    _heroGlass.translatesAutoresizingMaskIntoConstraints = NO;
    _heroGlass.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.065];
    _heroGlass.layer.cornerRadius = 34.0;
    _heroGlass.layer.cornerCurve = kCACornerCurveContinuous;
    _heroGlass.layer.masksToBounds = YES;
    _heroGlass.layer.borderWidth = 1.1;
    _heroGlass.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.34].CGColor;
    [_heroShadow addSubview:_heroGlass];

    _heroBlur = [[UIVisualEffectView alloc]
        initWithEffect:[UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemUltraThinMaterialDark]];
    _heroBlur.translatesAutoresizingMaskIntoConstraints = NO;
    _heroBlur.userInteractionEnabled = NO;
    [_heroGlass addSubview:_heroBlur];

    _heroRefractLayer = [CAGradientLayer layer];
    _heroRefractLayer.colors = @[
        (id)[UIColor colorWithRed:0.35 green:0.78 blue:1.00 alpha:0.14].CGColor,
        (id)[UIColor colorWithRed:0.54 green:0.44 blue:1.00 alpha:0.08].CGColor,
        (id)[UIColor colorWithRed:0.14 green:0.82 blue:0.92 alpha:0.12].CGColor
    ];
    _heroRefractLayer.startPoint = CGPointMake(0.0, 0.0);
    _heroRefractLayer.endPoint = CGPointMake(1.0, 1.0);
    [_heroGlass.layer addSublayer:_heroRefractLayer];

    _heroTopSheenLayer = [CAGradientLayer layer];
    _heroTopSheenLayer.colors = @[
        (id)[UIColor colorWithWhite:1.0 alpha:0.25].CGColor,
        (id)[UIColor colorWithWhite:1.0 alpha:0.05].CGColor,
        (id)[UIColor colorWithWhite:1.0 alpha:0.00].CGColor
    ];
    _heroTopSheenLayer.locations = @[@0.0, @0.16, @0.38];
    _heroTopSheenLayer.startPoint = CGPointMake(0.5, 0.0);
    _heroTopSheenLayer.endPoint = CGPointMake(0.5, 1.0);
    [_heroGlass.layer addSublayer:_heroTopSheenLayer];

    // Sculpted Concentric Glass Emblem
    _logoOuterRing = [[UIView alloc] initWithFrame:CGRectZero];
    _logoOuterRing.translatesAutoresizingMaskIntoConstraints = NO;
    _logoOuterRing.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.09];
    _logoOuterRing.layer.cornerRadius = 24.0;
    _logoOuterRing.layer.cornerCurve = kCACornerCurveContinuous;
    _logoOuterRing.layer.borderWidth = 1.0;
    _logoOuterRing.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.32].CGColor;
    [_heroGlass addSubview:_logoOuterRing];

    _logoInnerPlate = [[UIView alloc] initWithFrame:CGRectZero];
    _logoInnerPlate.translatesAutoresizingMaskIntoConstraints = NO;
    _logoInnerPlate.layer.cornerRadius = 18.0;
    _logoInnerPlate.layer.cornerCurve = kCACornerCurveContinuous;
    _logoInnerPlate.layer.masksToBounds = YES;
    _logoInnerPlate.layer.borderWidth = 0.9;
    _logoInnerPlate.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.55].CGColor;
    _logoPlateGradient = [CAGradientLayer layer];
    _logoPlateGradient.colors = @[
        (id)[UIColor colorWithRed:0.18 green:0.80 blue:1.00 alpha:0.95].CGColor,
        (id)[UIColor colorWithRed:0.36 green:0.44 blue:0.98 alpha:0.95].CGColor
    ];
    _logoPlateGradient.startPoint = CGPointMake(0.0, 0.0);
    _logoPlateGradient.endPoint = CGPointMake(1.0, 1.0);
    [_logoInnerPlate.layer addSublayer:_logoPlateGradient];
    [_logoOuterRing addSubview:_logoInnerPlate];

    _logoGlyph = [[UIImageView alloc] initWithImage:[self dsSymbol:@"scope" size:28.0 weight:UIImageSymbolWeightBold]];
    _logoGlyph.translatesAutoresizingMaskIntoConstraints = NO;
    _logoGlyph.tintColor = UIColor.whiteColor;
    _logoGlyph.contentMode = UIViewContentModeCenter;
    [_logoInnerPlate addSubview:_logoGlyph];

    _titleLabel = [[UILabel alloc] init];
    _titleLabel.translatesAutoresizingMaskIntoConstraints = NO;
    _titleLabel.text = @"DarkFF";
    _titleLabel.textColor = UIColor.whiteColor;
    _titleLabel.font = [UIFont systemFontOfSize:34.0 weight:UIFontWeightBold];
    _titleLabel.textAlignment = NSTextAlignmentCenter;
    [_heroGlass addSubview:_titleLabel];

    _subtitleLabel = [[UILabel alloc] init];
    _subtitleLabel.translatesAutoresizingMaskIntoConstraints = NO;
    _subtitleLabel.text = @"Liquid Glass Overlay";
    _subtitleLabel.textColor = [UIColor colorWithWhite:1.0 alpha:0.66];
    _subtitleLabel.font = [UIFont systemFontOfSize:13.5 weight:UIFontWeightMedium];
    _subtitleLabel.textAlignment = NSTextAlignmentCenter;
    [_heroGlass addSubview:_subtitleLabel];

    // Glowing Main Power Capsule
    _buttonGlowHalo = [[UIView alloc] initWithFrame:CGRectZero];
    _buttonGlowHalo.translatesAutoresizingMaskIntoConstraints = NO;
    _buttonGlowHalo.userInteractionEnabled = NO;
    _buttonGlowHalo.backgroundColor = [UIColor colorWithRed:0.18 green:0.78 blue:1.00 alpha:0.32];
    _buttonGlowHalo.layer.cornerRadius = 29.0;
    _buttonGlowHalo.layer.shadowColor = [UIColor colorWithRed:0.18 green:0.78 blue:1.00 alpha:1.0].CGColor;
    _buttonGlowHalo.layer.shadowOpacity = 0.55f;
    _buttonGlowHalo.layer.shadowRadius = 18.0f;
    _buttonGlowHalo.layer.shadowOffset = CGSizeMake(0.0, 6.0);
    [_heroGlass addSubview:_buttonGlowHalo];

    _mainButton = [MainButton buttonWithType:UIButtonTypeCustom];
    _mainButton.translatesAutoresizingMaskIntoConstraints = NO;
    _mainButton.tintColor = UIColor.whiteColor;
    _mainButton.layer.cornerRadius = 29.0;
    _mainButton.layer.cornerCurve = kCACornerCurveContinuous;
    _mainButton.layer.masksToBounds = YES;
    _mainButton.layer.borderWidth = 1.1;
    _mainButton.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.62].CGColor;
    [_mainButton setTitleColor:UIColor.whiteColor forState:UIControlStateNormal];
    _mainButton.titleLabel.font = [UIFont systemFontOfSize:18.0 weight:UIFontWeightBold];

    _mainButtonGradient = [CAGradientLayer layer];
    _mainButtonGradient.startPoint = CGPointMake(0.0, 0.0);
    _mainButtonGradient.endPoint = CGPointMake(1.0, 1.0);
    [_mainButton.layer insertSublayer:_mainButtonGradient atIndex:0];

    _mainButtonSheen = [CAGradientLayer layer];
    _mainButtonSheen.colors = @[
        (id)[UIColor colorWithWhite:1.0 alpha:0.30].CGColor,
        (id)[UIColor colorWithWhite:1.0 alpha:0.00].CGColor
    ];
    _mainButtonSheen.locations = @[@0.0, @0.55];
    _mainButtonSheen.startPoint = CGPointMake(0.5, 0.0);
    _mainButtonSheen.endPoint = CGPointMake(0.5, 1.0);
    [_mainButton.layer insertSublayer:_mainButtonSheen atIndex:1];

    [_mainButton addTarget:self action:@selector(tapMainButton:) forControlEvents:UIControlEventTouchUpInside];
    [_heroGlass addSubview:_mainButton];

    // 2 Mini Liquid Glass Info Pills
    _pillLeft = [self dsMakeMiniInfoPillWithTitle:@"STATUS" value:@"Standby"
                                         outTitle:&_pillLeftTitle outValue:&_pillLeftValue];
    _pillRight = [self dsMakeMiniInfoPillWithTitle:@"ENGINE" value:@"External"
                                          outTitle:&_pillRightTitle outValue:&_pillRightValue];
    [_heroGlass addSubview:_pillLeft];
    [_heroGlass addSubview:_pillRight];

    // Bottom Minimal Hint Label
    _hintLabel = [[UILabel alloc] init];
    _hintLabel.translatesAutoresizingMaskIntoConstraints = NO;
    _hintLabel.numberOfLines = 0;
    _hintLabel.textAlignment = NSTextAlignmentCenter;
    _hintLabel.textColor = [UIColor colorWithWhite:1.0 alpha:0.58];
    _hintLabel.font = [UIFont systemFontOfSize:12.5 weight:UIFontWeightMedium];
    [self.backgroundView addSubview:_hintLabel];

    NSLayoutConstraint *heroWidthPref = [_heroShadow.widthAnchor constraintEqualToAnchor:safeArea.widthAnchor multiplier:0.86];
    heroWidthPref.priority = UILayoutPriorityDefaultHigh;

    [NSLayoutConstraint activateConstraints:@[
        [_topBadgeWrap.topAnchor constraintEqualToAnchor:safeArea.topAnchor constant:18.0],
        [_topBadgeWrap.centerXAnchor constraintEqualToAnchor:safeArea.centerXAnchor],
        [_topBadgeWrap.heightAnchor constraintEqualToConstant:32.0],

        [_topBadgeBlur.topAnchor constraintEqualToAnchor:_topBadgeWrap.topAnchor],
        [_topBadgeBlur.bottomAnchor constraintEqualToAnchor:_topBadgeWrap.bottomAnchor],
        [_topBadgeBlur.leadingAnchor constraintEqualToAnchor:_topBadgeWrap.leadingAnchor],
        [_topBadgeBlur.trailingAnchor constraintEqualToAnchor:_topBadgeWrap.trailingAnchor],

        [_liveDot.leadingAnchor constraintEqualToAnchor:_topBadgeWrap.leadingAnchor constant:13.0],
        [_liveDot.centerYAnchor constraintEqualToAnchor:_topBadgeWrap.centerYAnchor],
        [_liveDot.widthAnchor constraintEqualToConstant:8.0],
        [_liveDot.heightAnchor constraintEqualToConstant:8.0],

        [_topBadgeLabel.leadingAnchor constraintEqualToAnchor:_liveDot.trailingAnchor constant:8.0],
        [_topBadgeLabel.trailingAnchor constraintEqualToAnchor:_topBadgeWrap.trailingAnchor constant:-14.0],
        [_topBadgeLabel.centerYAnchor constraintEqualToAnchor:_topBadgeWrap.centerYAnchor],

        [_heroShadow.centerXAnchor constraintEqualToAnchor:safeArea.centerXAnchor],
        [_heroShadow.centerYAnchor constraintEqualToAnchor:safeArea.centerYAnchor constant:-4.0],
        [_heroShadow.leadingAnchor constraintGreaterThanOrEqualToAnchor:safeArea.leadingAnchor constant:24.0],
        [_heroShadow.trailingAnchor constraintLessThanOrEqualToAnchor:safeArea.trailingAnchor constant:-24.0],
        [_heroShadow.widthAnchor constraintLessThanOrEqualToConstant:356.0],
        heroWidthPref,

        [_heroGlass.topAnchor constraintEqualToAnchor:_heroShadow.topAnchor],
        [_heroGlass.bottomAnchor constraintEqualToAnchor:_heroShadow.bottomAnchor],
        [_heroGlass.leadingAnchor constraintEqualToAnchor:_heroShadow.leadingAnchor],
        [_heroGlass.trailingAnchor constraintEqualToAnchor:_heroShadow.trailingAnchor],

        [_heroBlur.topAnchor constraintEqualToAnchor:_heroGlass.topAnchor],
        [_heroBlur.bottomAnchor constraintEqualToAnchor:_heroGlass.bottomAnchor],
        [_heroBlur.leadingAnchor constraintEqualToAnchor:_heroGlass.leadingAnchor],
        [_heroBlur.trailingAnchor constraintEqualToAnchor:_heroGlass.trailingAnchor],

        [_logoOuterRing.topAnchor constraintEqualToAnchor:_heroGlass.topAnchor constant:32.0],
        [_logoOuterRing.centerXAnchor constraintEqualToAnchor:_heroGlass.centerXAnchor],
        [_logoOuterRing.widthAnchor constraintEqualToConstant:82.0],
        [_logoOuterRing.heightAnchor constraintEqualToConstant:82.0],

        [_logoInnerPlate.centerXAnchor constraintEqualToAnchor:_logoOuterRing.centerXAnchor],
        [_logoInnerPlate.centerYAnchor constraintEqualToAnchor:_logoOuterRing.centerYAnchor],
        [_logoInnerPlate.widthAnchor constraintEqualToConstant:64.0],
        [_logoInnerPlate.heightAnchor constraintEqualToConstant:64.0],

        [_logoGlyph.centerXAnchor constraintEqualToAnchor:_logoInnerPlate.centerXAnchor],
        [_logoGlyph.centerYAnchor constraintEqualToAnchor:_logoInnerPlate.centerYAnchor],

        [_titleLabel.topAnchor constraintEqualToAnchor:_logoOuterRing.bottomAnchor constant:16.0],
        [_titleLabel.leadingAnchor constraintEqualToAnchor:_heroGlass.leadingAnchor constant:22.0],
        [_titleLabel.trailingAnchor constraintEqualToAnchor:_heroGlass.trailingAnchor constant:-22.0],

        [_subtitleLabel.topAnchor constraintEqualToAnchor:_titleLabel.bottomAnchor constant:4.0],
        [_subtitleLabel.leadingAnchor constraintEqualToAnchor:_heroGlass.leadingAnchor constant:22.0],
        [_subtitleLabel.trailingAnchor constraintEqualToAnchor:_heroGlass.trailingAnchor constant:-22.0],

        [_mainButton.topAnchor constraintEqualToAnchor:_subtitleLabel.bottomAnchor constant:26.0],
        [_mainButton.leadingAnchor constraintEqualToAnchor:_heroGlass.leadingAnchor constant:22.0],
        [_mainButton.trailingAnchor constraintEqualToAnchor:_heroGlass.trailingAnchor constant:-22.0],
        [_mainButton.heightAnchor constraintEqualToConstant:58.0],

        [_buttonGlowHalo.topAnchor constraintEqualToAnchor:_mainButton.topAnchor],
        [_buttonGlowHalo.bottomAnchor constraintEqualToAnchor:_mainButton.bottomAnchor],
        [_buttonGlowHalo.leadingAnchor constraintEqualToAnchor:_mainButton.leadingAnchor],
        [_buttonGlowHalo.trailingAnchor constraintEqualToAnchor:_mainButton.trailingAnchor],

        [_pillLeft.topAnchor constraintEqualToAnchor:_mainButton.bottomAnchor constant:18.0],
        [_pillLeft.leadingAnchor constraintEqualToAnchor:_heroGlass.leadingAnchor constant:22.0],
        [_pillLeft.bottomAnchor constraintEqualToAnchor:_heroGlass.bottomAnchor constant:-24.0],

        [_pillRight.topAnchor constraintEqualToAnchor:_pillLeft.topAnchor],
        [_pillRight.leadingAnchor constraintEqualToAnchor:_pillLeft.trailingAnchor constant:10.0],
        [_pillRight.trailingAnchor constraintEqualToAnchor:_heroGlass.trailingAnchor constant:-22.0],
        [_pillRight.widthAnchor constraintEqualToAnchor:_pillLeft.widthAnchor],
        [_pillRight.bottomAnchor constraintEqualToAnchor:_pillLeft.bottomAnchor],

        [_hintLabel.bottomAnchor constraintEqualToAnchor:safeArea.bottomAnchor constant:-22.0],
        [_hintLabel.leadingAnchor constraintEqualToAnchor:safeArea.leadingAnchor constant:32.0],
        [_hintLabel.trailingAnchor constraintEqualToAnchor:safeArea.trailingAnchor constant:-32.0],
    ]];

    [self reloadMainButtonState];
}

- (void)dsStartAmbientGlowAnimations
{
    if (_hasStartedAmbientAnim) return;
    _hasStartedAmbientAnim = YES;

    CABasicAnimation *drift1 = [CABasicAnimation animationWithKeyPath:@"transform.translation"];
    drift1.fromValue = [NSValue valueWithCGSize:CGSizeMake(-18.0, -12.0)];
    drift1.toValue = [NSValue valueWithCGSize:CGSizeMake(22.0, 18.0)];
    drift1.duration = 9.0;
    drift1.autoreverses = YES;
    drift1.repeatCount = HUGE_VALF;
    drift1.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut];
    [_glowCyanView.layer addAnimation:drift1 forKey:@"dsDrift1"];

    CABasicAnimation *drift2 = [CABasicAnimation animationWithKeyPath:@"transform.translation"];
    drift2.fromValue = [NSValue valueWithCGSize:CGSizeMake(16.0, 14.0)];
    drift2.toValue = [NSValue valueWithCGSize:CGSizeMake(-20.0, -16.0)];
    drift2.duration = 11.0;
    drift2.autoreverses = YES;
    drift2.repeatCount = HUGE_VALF;
    drift2.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut];
    [_glowVioletView.layer addAnimation:drift2 forKey:@"dsDrift2"];
}

- (void)viewDidLayoutSubviews
{
    [super viewDidLayoutSubviews];
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    CGRect bg = self.backgroundView.bounds;
    CGFloat w = CGRectGetWidth(bg);
    CGFloat h = CGRectGetHeight(bg);
    _bgGradientLayer.frame = bg;

    CGFloat d1 = MAX(w, h) * 0.72;
    _glowCyanView.frame = CGRectMake(-d1 * 0.28, -d1 * 0.16, d1, d1);
    CGFloat d2 = MAX(w, h) * 0.76;
    _glowVioletView.frame = CGRectMake(w - d2 * 0.70, h - d2 * 0.72, d2, d2);
    CGFloat d3 = MAX(w, h) * 0.56;
    _glowTealView.frame = CGRectMake(w * 0.12, h * 0.42, d3, d3);

    _heroRefractLayer.frame = _heroGlass.bounds;
    _heroTopSheenLayer.frame = _heroGlass.bounds;
    _logoPlateGradient.frame = _logoInnerPlate.bounds;
    _mainButtonGradient.frame = _mainButton.bounds;
    _mainButtonSheen.frame = _mainButton.bounds;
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
    [self dsStartAmbientGlowAnimations];
    [self toggleHUDAfterLaunch];
}

- (BOOL)shouldAutorotate { return NO; }
- (UIInterfaceOrientationMask)supportedInterfaceOrientations { return UIInterfaceOrientationMaskPortrait; }
- (UIInterfaceOrientation)preferredInterfaceOrientationForPresentation { return UIInterfaceOrientationPortrait; }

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
            (void)action;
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
    if (removed) {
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

// Protocol conformance stubs (TrollSpeed settings UI removed)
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

- (void)reloadMainButtonState
{
    _isRemoteHUDActive = [self isHUDEnabled];

    NSString *title = _isRemoteHUDActive
        ? [NSString stringWithFormat:@"  %@", NSLocalizedString(@"Exit HUD", nil)]
        : [NSString stringWithFormat:@"  %@", NSLocalizedString(@"Open HUD", nil)];
    UIImage *icon = [self dsSymbol:(_isRemoteHUDActive ? @"stop.fill" : @"power")
                              size:17.0
                            weight:UIImageSymbolWeightBold];

    __weak typeof(self) weakSelf = self;
    [UIView transitionWithView:_heroGlass
                      duration:HUD_TRANSITION_DURATION
                       options:UIViewAnimationOptionTransitionCrossDissolve
                    animations:^{
        __strong typeof(weakSelf) s = weakSelf;
        if (!s) return;
        [s->_mainButton setTitle:title forState:UIControlStateNormal];
        [s->_mainButton setImage:icon forState:UIControlStateNormal];

        if (s->_isRemoteHUDActive) {
            UIColor *rose = [UIColor colorWithRed:1.00 green:0.32 blue:0.46 alpha:1.0];
            s->_mainButtonGradient.colors = @[
                (id)[UIColor colorWithRed:1.00 green:0.38 blue:0.50 alpha:0.92].CGColor,
                (id)[UIColor colorWithRed:0.90 green:0.20 blue:0.42 alpha:0.90].CGColor
            ];
            s->_buttonGlowHalo.backgroundColor = [rose colorWithAlphaComponent:0.32];
            s->_buttonGlowHalo.layer.shadowColor = rose.CGColor;
            s->_liveDot.backgroundColor = [UIColor colorWithRed:0.18 green:0.92 blue:0.62 alpha:1.0];
            s->_topBadgeLabel.text = @"DARKFF  •  ACTIVE";
            s->_pillLeftValue.text = @"Running";
            s->_pillLeftValue.textColor = [UIColor colorWithRed:0.30 green:0.96 blue:0.70 alpha:1.0];
        } else {
            UIColor *cyan = [UIColor colorWithRed:0.18 green:0.78 blue:1.00 alpha:1.0];
            s->_mainButtonGradient.colors = @[
                (id)[UIColor colorWithRed:0.18 green:0.80 blue:1.00 alpha:0.92].CGColor,
                (id)[UIColor colorWithRed:0.28 green:0.46 blue:0.98 alpha:0.90].CGColor
            ];
            s->_buttonGlowHalo.backgroundColor = [cyan colorWithAlphaComponent:0.32];
            s->_buttonGlowHalo.layer.shadowColor = cyan.CGColor;
            s->_liveDot.backgroundColor = cyan;
            s->_topBadgeLabel.text = @"DARKFF  •  READY";
            s->_pillLeftValue.text = @"Standby";
            s->_pillLeftValue.textColor = [UIColor colorWithWhite:1.0 alpha:0.94];
        }

        NSString *bridgeError = DSBridgeCompiledIn() ? DSBridgeLastError() : @"";
        if (!s->_isRemoteHUDActive && bridgeError.length > 0) {
            s->_hintLabel.textColor = [UIColor colorWithRed:1.0 green:0.55 blue:0.55 alpha:0.95];
            s->_hintLabel.text = bridgeError;
        } else {
            s->_hintLabel.textColor = [UIColor colorWithWhite:1.0 alpha:0.58];
            if (s->_isRemoteHUDActive) {
                s->_hintLabel.text = NSLocalizedString(@"DarkPubg is running in the background.\nDo not force-quit it after enabling the HUD.", nil);
            } else {
                s->_hintLabel.text = @"Tap Open HUD to launch the floating overlay.";
            }
        }
    } completion:nil];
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

    if (isNowEnabled) {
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
    } else {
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
        overlay.backgroundColor = [UIColor colorWithRed:0.02 green:0.05 blue:0.12 alpha:0.52];

        UIVisualEffectView *backdrop = [[UIVisualEffectView alloc]
            initWithEffect:[UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemUltraThinMaterialDark]];
        backdrop.frame = overlay.bounds;
        backdrop.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
        [overlay addSubview:backdrop];

        UIView *card = [[UIView alloc] initWithFrame:CGRectZero];
        card.translatesAutoresizingMaskIntoConstraints = NO;
        card.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.11];
        card.layer.cornerRadius = 26.0;
        card.layer.cornerCurve = kCACornerCurveContinuous;
        card.layer.masksToBounds = YES;
        card.layer.borderWidth = 1.05;
        card.layer.borderColor = [UIColor colorWithWhite:1.0 alpha:0.36].CGColor;
        [overlay addSubview:card];

        UILabel *pctLabel = [[UILabel alloc] init];
        pctLabel.translatesAutoresizingMaskIntoConstraints = NO;
        pctLabel.textColor = UIColor.whiteColor;
        pctLabel.font = [UIFont monospacedDigitSystemFontOfSize:28.0 weight:UIFontWeightBold];
        pctLabel.textAlignment = NSTextAlignmentCenter;
        pctLabel.text = @"0%";
        [card addSubview:pctLabel];

        UIProgressView *bar = [[UIProgressView alloc] initWithProgressViewStyle:UIProgressViewStyleBar];
        bar.translatesAutoresizingMaskIntoConstraints = NO;
        bar.progressTintColor = [UIColor colorWithRed:0.20 green:0.80 blue:1.00 alpha:1.0];
        bar.trackTintColor = [UIColor colorWithWhite:1.0 alpha:0.20];
        bar.layer.cornerRadius = 3.5;
        bar.clipsToBounds = YES;
        bar.progress = 0.0;
        [card addSubview:bar];

        UILabel *label = [[UILabel alloc] init];
        label.translatesAutoresizingMaskIntoConstraints = NO;
        label.textColor = [UIColor colorWithWhite:1.0 alpha:0.78];
        label.font = [UIFont systemFontOfSize:13.5 weight:UIFontWeightMedium];
        label.textAlignment = NSTextAlignmentCenter;
        label.numberOfLines = 0;
        label.lineBreakMode = NSLineBreakByWordWrapping;
        label.text = NSLocalizedString(@"Initializing DarkPubg", nil);
        [card addSubview:label];

        [NSLayoutConstraint activateConstraints:@[
            [card.centerXAnchor constraintEqualToAnchor:overlay.centerXAnchor],
            [card.centerYAnchor constraintEqualToAnchor:overlay.centerYAnchor],
            [card.leadingAnchor constraintEqualToAnchor:overlay.leadingAnchor constant:28.0],
            [card.trailingAnchor constraintEqualToAnchor:overlay.trailingAnchor constant:-28.0],

            [pctLabel.topAnchor constraintEqualToAnchor:card.topAnchor constant:24.0],
            [pctLabel.leadingAnchor constraintEqualToAnchor:card.leadingAnchor constant:20.0],
            [pctLabel.trailingAnchor constraintEqualToAnchor:card.trailingAnchor constant:-20.0],

            [bar.topAnchor constraintEqualToAnchor:pctLabel.bottomAnchor constant:14.0],
            [bar.leadingAnchor constraintEqualToAnchor:card.leadingAnchor constant:24.0],
            [bar.trailingAnchor constraintEqualToAnchor:card.trailingAnchor constant:-24.0],
            [bar.heightAnchor constraintEqualToConstant:7.0],

            [label.topAnchor constraintEqualToAnchor:bar.bottomAnchor constant:14.0],
            [label.leadingAnchor constraintEqualToAnchor:card.leadingAnchor constant:20.0],
            [label.trailingAnchor constraintEqualToAnchor:card.trailingAnchor constant:-20.0],
            [label.bottomAnchor constraintEqualToAnchor:card.bottomAnchor constant:-24.0],
        ]];
        _dsProgressOverlay = overlay;
        _dsProgressBackdrop = backdrop;
        _dsProgressCard = card;
        _dsProgressPercentLabel = pctLabel;
        _dsProgressBar = bar;
        _dsProgressLabel = label;
    }

    if (!_dsProgressOverlay.superview) [self.view addSubview:_dsProgressOverlay];
    [self.view bringSubviewToFront:_dsProgressOverlay];
    _dsProgressOverlay.hidden = NO;
    _dsProgressBar.progressTintColor = [UIColor colorWithRed:0.20 green:0.80 blue:1.00 alpha:1.0];
    _dsProgressBar.progress = 0.0;
    _dsProgressPercentLabel.hidden = NO;
    _dsProgressPercentLabel.text = @"0%";
    _dsProgressLabel.font = [UIFont systemFontOfSize:13.5 weight:UIFontWeightMedium];
    _dsProgressLabel.textAlignment = NSTextAlignmentCenter;
    _dsProgressLabel.text = NSLocalizedString(@"Initializing DarkPubg", nil);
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
    _dsProgressPercentLabel.hidden = YES;
    _dsProgressLabel.font = [UIFont monospacedSystemFontOfSize:12.5 weight:UIFontWeightRegular];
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
    _dsProgressPercentLabel.text = [NSString stringWithFormat:@"%d%%", (int)llround(p * 100.0)];
    NSString *stage = DSBridgeStage();
    if (stage.length == 0) stage = NSLocalizedString(@"Initializing DarkPubg", nil);
    _dsProgressLabel.text = stage;
}
#endif

@end
