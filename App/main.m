#import <GameController/GameController.h>
#import <QuartzCore/QuartzCore.h>
#import <UIKit/UIKit.h>
#import <dlfcn.h>

static NSString *const StartURL = @"https://nfsu2.xyz/";

static BOOL IsGameURL(NSURL *url) {
    return [url.scheme.lowercaseString isEqualToString:@"https"] &&
        ([@[@"nfsu2.xyz", @"www.nfsu2.xyz"] containsObject:url.host.lowercaseString ?: @""]);
}

// WebKit is present on some tvOS builds, but its WebView is not a public tvOS API.
@protocol BrowserRuntime
- (instancetype)initWithFrame:(CGRect)frame configuration:(id)configuration;
- (instancetype)initWithSource:(NSString *)source injectionTime:(NSInteger)time forMainFrameOnly:(BOOL)mainFrame;
- (void)addUserScript:(id)script;
- (id)userContentController;
- (void)setNavigationDelegate:(id)delegate;
- (id)loadRequest:(NSURLRequest *)request;
- (id)reload;
- (void)evaluateJavaScript:(NSString *)script completionHandler:(void (^)(id, NSError *))completion;
- (void)callAsyncJavaScript:(NSString *)script arguments:(NSDictionary *)arguments
                   inFrame:(id)frame inContentWorld:(id)world completionHandler:(void (^)(id, NSError *))completion;
+ (id)pageWorld;
- (NSURL *)URL;
- (NSURLRequest *)request;
- (id)targetFrame;
- (BOOL)isMainFrame;
@end

@interface InputView : UIView
@end
@implementation InputView
- (BOOL)canBecomeFirstResponder { return YES; }
- (BOOL)canBecomeFocused { return YES; }
@end

@interface GameViewController : GCEventViewController
@end

@implementation GameViewController {
    UIView<BrowserRuntime> *_browser;
    UILabel *_hint;
    UILabel *_diagnostics;
    UIView *_cursor;
    CADisplayLink *_clock;
    CGPoint _position;
    NSData *_lastPad;
    GCController *_padController;
    GCController *_remoteController;
    BOOL _ready;
    BOOL _gameMode;
    BOOL _needsClick;
    BOOL _navigationDirty;
    BOOL _inputInFlight;
    BOOL _diagnosing;
    BOOL _padA;
    BOOL _padView;
    BOOL _padY;
    BOOL _remoteA;
    BOOL _remotePlay;
    NSUInteger _loadGeneration;
    NSUInteger _hintGeneration;
    CFTimeInterval _lastDiagnosticToggle;
    CFTimeInterval _lastClick;
}

- (void)loadView {
    self.view = [InputView new];
    self.view.backgroundColor = UIColor.blackColor;
}

- (NSArray<id<UIFocusEnvironment>> *)preferredFocusEnvironments {
    return @[self.view];
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.controllerUserInteractionEnabled = NO;
    _position = CGPointMake(0.5, 0.5);

    _cursor = [UIView new];
    _cursor.bounds = CGRectMake(0, 0, 24, 24);
    _cursor.layer.cornerRadius = 12;
    _cursor.layer.borderWidth = 3;
    _cursor.layer.borderColor = UIColor.whiteColor.CGColor;
    _cursor.backgroundColor = [UIColor colorWithWhite:0 alpha:0.6];
    _cursor.userInteractionEnabled = NO;
    _cursor.hidden = YES;
    [self.view addSubview:_cursor];

    _hint = [self addBannerAtTop:YES];
    _diagnostics = [self addBannerAtTop:NO];
    _diagnostics.hidden = YES;

    if (![self installWebView]) {
        [self showHint:@"Diese tvOS-Version stellt der App keinen WebView bereit." persistent:YES];
        return;
    }
    [self openGame];
}

- (UILabel *)addBannerAtTop:(BOOL)top {
    UILabel *label = [UILabel new];
    label.textColor = UIColor.whiteColor;
    label.backgroundColor = [UIColor colorWithWhite:0.08 alpha:0.94];
    label.font = [UIFont systemFontOfSize:28 weight:UIFontWeightMedium];
    label.textAlignment = NSTextAlignmentCenter;
    label.numberOfLines = 0;
    label.layer.cornerRadius = 12;
    label.layer.masksToBounds = YES;
    label.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:label];
    UILayoutGuide *safe = self.view.safeAreaLayoutGuide;
    NSLayoutConstraint *edge = top
        ? [label.topAnchor constraintEqualToAnchor:safe.topAnchor constant:12]
        : [label.bottomAnchor constraintEqualToAnchor:safe.bottomAnchor constant:-12];
    [NSLayoutConstraint activateConstraints:@[
        edge, [label.leadingAnchor constraintEqualToAnchor:safe.leadingAnchor constant:20],
        [label.trailingAnchor constraintEqualToAnchor:safe.trailingAnchor constant:-20],
        [label.heightAnchor constraintGreaterThanOrEqualToConstant:62]
    ]];
    return label;
}

- (BOOL)installWebView {
    dlopen("/System/Library/Frameworks/WebKit.framework/WebKit", RTLD_LAZY | RTLD_LOCAL);
    Class browserClass = NSClassFromString(@"WKWebView");
    id<BrowserRuntime> config = [NSClassFromString(@"WKWebViewConfiguration") new];
    id<BrowserRuntime> scriptObject = [NSClassFromString(@"WKUserScript") alloc];
    NSURL *scriptURL = [NSBundle.mainBundle URLForResource:@"BrowserBridge" withExtension:@"js"];
    NSString *source = scriptURL ? [NSString stringWithContentsOfURL:scriptURL encoding:NSUTF8StringEncoding error:NULL] : nil;
    if (!browserClass || !config || !scriptObject || !source) return NO;

    // Injection time 0 is document start.
    id script = [scriptObject initWithSource:source injectionTime:0 forMainFrameOnly:YES];
    [[config userContentController] addUserScript:script];
    _browser = [(id<BrowserRuntime>)[browserClass alloc] initWithFrame:self.view.bounds configuration:config];
    if (!_browser) return NO;
    _browser.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    _browser.userInteractionEnabled = NO;
    [_browser setNavigationDelegate:self];
    [self.view insertSubview:_browser atIndex:0];
    return YES;
}

- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    [self.view becomeFirstResponder];
    if (!_browser || _clock) return;
    _clock = [CADisplayLink displayLinkWithTarget:self selector:@selector(pollInputs:)];
    _clock.preferredFramesPerSecond = 60;
    [_clock addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];
}

- (void)viewDidDisappear:(BOOL)animated {
    [_clock invalidate];
    _clock = nil;
    [super viewDidDisappear:animated];
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    [self updateCursor];
}

- (void)openGame {
    _ready = NO;
    _gameMode = NO;
    _cursor.hidden = YES;
    _diagnostics.hidden = YES;
    [self showHint:@"nfsu2.xyz wird geladen …" persistent:YES];
    [_browser loadRequest:[NSURLRequest requestWithURL:[NSURL URLWithString:StartURL]]];
}

- (void)showHint:(NSString *)message persistent:(BOOL)persistent {
    NSUInteger generation = ++_hintGeneration;
    _hint.text = message;
    _hint.hidden = NO;
    if (persistent) return;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 5 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        if (generation == self->_hintGeneration) self->_hint.hidden = YES;
    });
}

- (void)webView:(id)webView decidePolicyForNavigationAction:(id<BrowserRuntime>)action
 decisionHandler:(void (^)(NSInteger))decisionHandler {
    NSURLRequest *request = [action request];
    id<BrowserRuntime> frame = [action targetFrame];
    BOOL allowed = IsGameURL(request.URL);
    if (!frame) {
        decisionHandler(0);
        if (allowed) [_browser loadRequest:request];
        return;
    }
    decisionHandler(allowed || ![frame isMainFrame] ? 1 : 0);
}

- (void)webView:(id)webView didStartProvisionalNavigation:(id)navigation {
    ++_loadGeneration;
    _ready = NO;
    _cursor.hidden = YES;
    _diagnosing = NO;
    _diagnostics.hidden = YES;
    _inputInFlight = NO;
    _lastPad = nil;
    _needsClick = NO;
}

- (void)webView:(id)webView didFinishNavigation:(id)navigation {
    _ready = IsGameURL([_browser URL]);
    _cursor.hidden = !_ready || _gameMode;
    [self showHint:@"Siri Remote: Wischen und klicken · Play/Pause: WebGPU\nXbox: Stick und A · Ansicht: Spielmodus" persistent:NO];
}

- (void)webView:(id)webView didFailProvisionalNavigation:(id)navigation withError:(NSError *)error {
    if (error.code == NSURLErrorCancelled && [error.domain isEqualToString:NSURLErrorDomain]) return;
    [self showHint:[NSString stringWithFormat:@"Website konnte nicht geladen werden. Play/Pause lädt neu.\n%@", error.localizedDescription]
       persistent:YES];
}

- (void)webView:(id)webView didFailNavigation:(id)navigation withError:(NSError *)error {
    [self webView:webView didFailProvisionalNavigation:navigation withError:error];
}

- (void)webViewWebContentProcessDidTerminate:(id)webView {
    [self webView:webView didStartProvisionalNavigation:nil];
    _cursor.hidden = YES;
    [self showHint:@"Webprozess beendet. Drücke Play/Pause, um die Website neu zu öffnen." persistent:YES];
}

- (void)toggleGameMode {
    if (!_ready) return;
    _gameMode = !_gameMode;
    _needsClick = NO;
    _cursor.hidden = _gameMode;
    _navigationDirty = !_gameMode;
    [self showHint:_gameMode
        ? @"Spielmodus · Xbox-Ansichtstaste zurück zum Mauszeiger"
        : @"Mauszeiger · Linker Stick bewegt · A klickt · Rechter Stick scrollt" persistent:NO];
}

- (void)updateCursor {
    _cursor.center = CGPointMake(_position.x * CGRectGetWidth(self.view.bounds),
                                 _position.y * CGRectGetHeight(self.view.bounds));
}

- (void)moveX:(CGFloat)x y:(CGFloat)y {
    if (x == 0 && y == 0) return;
    _position.x = fmin(0.995, fmax(0.005, _position.x + x));
    _position.y = fmin(0.995, fmax(0.005, _position.y + y));
    _navigationDirty = YES;
    [self updateCursor];
}

- (void)queueClick {
    CFTimeInterval now = CACurrentMediaTime();
    if (now - _lastClick < 0.14 || _gameMode || !_ready) return;
    _lastClick = now;
    _needsClick = YES;
}

static NSArray *Button(GCControllerButtonInput *button) {
    return @[@(button.value), @(button.isPressed)];
}

static CGFloat Stick(CGFloat value) {
    return fabs(value) < 0.14 ? 0 : value;
}

- (void)pollInputs:(CADisplayLink *)clock {
    GCController *padController = nil;
    GCController *remoteController = nil;
    for (GCController *controller in GCController.controllers) {
        if (!padController && controller.extendedGamepad) padController = controller;
        if (!remoteController && controller.microGamepad && !controller.extendedGamepad) remoteController = controller;
    }
    if (remoteController != _remoteController) {
        _remoteController = remoteController;
        _remoteController.microGamepad.reportsAbsoluteDpadValues = NO;
        _remoteA = NO;
        _remotePlay = NO;
    }
    if (padController != _padController) {
        _padController = padController;
        _padA = NO;
        _padView = NO;
        _padY = NO;
        if (!padController && _gameMode) [self toggleGameMode];
    }

    GCExtendedGamepad *pad = _padController.extendedGamepad;
    GCMicroGamepad *remote = _remoteController.microGamepad;
    BOOL a = pad.buttonA.isPressed;
    BOOL view = pad.buttonOptions.isPressed;
    BOOL y = pad.buttonY.isPressed;
    BOOL remoteA = remote.buttonA.isPressed;
    BOOL remotePlay = remote.buttonX.isPressed;
    if (view && !_padView) [self toggleGameMode];
    if ((y && !_padY && !_gameMode) || (remotePlay && !_remotePlay)) [self toggleDiagnostics];
    if ((a && !_padA) || (remoteA && !_remoteA)) [self queueClick];
    _padA = a;
    _padView = view;
    _padY = y;
    _remoteA = remoteA;
    _remotePlay = remotePlay;
    if (!_ready) return;

    CGFloat time = fmin(0.05, clock.targetTimestamp - clock.timestamp);
    CGFloat scroll = 0;
    if (!_gameMode) {
        CGFloat x = Stick(pad.leftThumbstick.xAxis.value) + pad.dpad.xAxis.value + Stick(remote.dpad.xAxis.value);
        CGFloat up = Stick(pad.leftThumbstick.yAxis.value) + pad.dpad.yAxis.value + Stick(remote.dpad.yAxis.value);
        [self moveX:x * time * 0.58 y:-up * time * 0.86];
        scroll = -Stick(pad.rightThumbstick.yAxis.value) * time * 950;
    }
    if (_inputInFlight) return;

    NSMutableString *script = [NSMutableString string];
    if (!_gameMode && (_navigationDirty || _needsClick || scroll != 0)) {
        [script appendFormat:@"window.NFSU2TV?.navigate(%.5f,%.5f,%.2f,%@);",
         _position.x, _position.y, scroll, _needsClick ? @"true" : @"false"];
        _navigationDirty = NO;
        _needsClick = NO;
    }

    id state = NSNull.null;
    if (_gameMode && pad) {
        state = @{
            @"axes": @[@(pad.leftThumbstick.xAxis.value), @(-pad.leftThumbstick.yAxis.value),
                       @(pad.rightThumbstick.xAxis.value), @(-pad.rightThumbstick.yAxis.value)],
            @"buttons": @[Button(pad.buttonA), Button(pad.buttonB), Button(pad.buttonX), Button(pad.buttonY),
                          Button(pad.leftShoulder), Button(pad.rightShoulder), Button(pad.leftTrigger), Button(pad.rightTrigger),
                          Button(nil), Button(pad.buttonMenu), Button(pad.leftThumbstickButton), Button(pad.rightThumbstickButton),
                          Button(pad.dpad.up), Button(pad.dpad.down), Button(pad.dpad.left), Button(pad.dpad.right), Button(pad.buttonHome)]
        };
    }
    NSData *encoded = [NSJSONSerialization dataWithJSONObject:state options:NSJSONWritingFragmentsAllowed | NSJSONWritingSortedKeys error:NULL];
    if (encoded && ![encoded isEqualToData:_lastPad]) {
        _lastPad = encoded;
        NSString *json = [[NSString alloc] initWithData:encoded encoding:NSUTF8StringEncoding];
        [script appendFormat:@"window.NFSU2TV?.updateController(%@);", json];
    }
    if (!script.length) return;
    _inputInFlight = YES;
    NSUInteger generation = _loadGeneration;
    [_browser evaluateJavaScript:script completionHandler:^(__unused id result, NSError *error) {
        if (generation != self->_loadGeneration) return;
        self->_inputInFlight = NO;
        if (error) self->_lastPad = nil;
    }];
}

- (void)pressesBegan:(NSSet<UIPress *> *)presses withEvent:(UIPressesEvent *)event {
    NSMutableSet<UIPress *> *unhandled = [presses mutableCopy];
    for (UIPress *press in presses) {
        switch (press.type) {
            case UIPressTypePlayPause:
                [self toggleDiagnostics];
                break;
            case UIPressTypeSelect:
                if (_gameMode) continue;
                [self queueClick];
                break;
            case UIPressTypeUpArrow:
                [self moveX:0 y:-0.035];
                break;
            case UIPressTypeDownArrow:
                [self moveX:0 y:0.035];
                break;
            case UIPressTypeLeftArrow:
                [self moveX:-0.022 y:0];
                break;
            case UIPressTypeRightArrow:
                [self moveX:0.022 y:0];
                break;
            default:
                continue;
        }
        [unhandled removeObject:press];
    }
    if (unhandled.count) [super pressesBegan:unhandled withEvent:event];
}

static NSString *Status(NSNumber *value) {
    return value == nil ? @"unbekannt" : (value.boolValue ? @"ja" : @"nein");
}

- (void)toggleDiagnostics {
    CFTimeInterval now = CACurrentMediaTime();
    if (now - _lastDiagnosticToggle < 0.3 || !_browser) return;
    _lastDiagnosticToggle = now;
    if (!_ready) {
        [self openGame];
        return;
    }
    _diagnostics.hidden = !_diagnostics.hidden;
    if (_diagnostics.hidden || _diagnosing) return;

    _diagnosing = YES;
    _diagnostics.text = @"WebGPU wird auf diesem Apple TV geprüft …";
    NSUInteger generation = _loadGeneration;
    Class<BrowserRuntime> world = (Class<BrowserRuntime>)NSClassFromString(@"WKContentWorld");
    SEL asyncSelector = @selector(callAsyncJavaScript:arguments:inFrame:inContentWorld:completionHandler:);
    if (!world || ![_browser respondsToSelector:asyncSelector]) {
        _diagnosing = NO;
        _diagnostics.text = @"Dieser WebView unterstützt den asynchronen GPU-Test nicht.";
        return;
    }

    [_browser callAsyncJavaScript:@"return await window.NFSU2TV?.diagnostics()"
                         arguments:@{} inFrame:nil inContentWorld:[world pageWorld]
                 completionHandler:^(id result, NSError *error) {
        if (generation != self->_loadGeneration) return;
        self->_diagnosing = NO;
        if (error || ![result isKindOfClass:NSDictionary.class]) {
            self->_diagnostics.text = error.localizedDescription ?: @"Diagnose konnte auf dieser Seite nicht starten.";
            return;
        }
        NSDictionary *data = result;
        if ([data[@"timeout"] boolValue]) {
            self->_diagnostics.text = @"Der WebGPU-Test hat nach 5 Sekunden keine Antwort erhalten.";
            return;
        }
        id fallback = data[@"fallback"];
        self->_diagnostics.text = [NSString stringWithFormat:
            @"WebGPU %@ · Adapter %@ · Gerät %@ · GPU-Befehl ausgeführt %@\nFallback-Adapter %@ · Isolierter Kontext %@ · Gemeinsamer Speicher %@\nController im Browser %@ · Controller-Brücke %@%@",
            Status(data[@"webGPU"]), Status(data[@"adapter"]), Status(data[@"device"]), Status(data[@"executed"]),
            Status([fallback isKindOfClass:NSNumber.class] ? fallback : nil),
            Status(data[@"isolated"]), Status(data[@"sharedMemory"]),
            Status(data[@"nativeController"]), Status(data[@"controllerBridge"]),
            data[@"error"] ? [@"\n" stringByAppendingString:data[@"error"]] : @""];
    }];
}
@end

@interface SceneDelegate : UIResponder <UIWindowSceneDelegate>
@property (nonatomic, strong) UIWindow *window;
@end

@implementation SceneDelegate
- (void)scene:(UIScene *)scene willConnectToSession:(UISceneSession *)session
      options:(UISceneConnectionOptions *)connectionOptions {
    if (![scene isKindOfClass:UIWindowScene.class]) return;
    self.window = [[UIWindow alloc] initWithWindowScene:(UIWindowScene *)scene];
    self.window.rootViewController = [GameViewController new];
    [self.window makeKeyAndVisible];
}
@end

@interface AppDelegate : UIResponder <UIApplicationDelegate>
@end
@implementation AppDelegate
@end

int main(int argc, char **argv) {
    @autoreleasepool {
        return UIApplicationMain(argc, argv, nil, NSStringFromClass(AppDelegate.class));
    }
}
