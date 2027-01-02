#import "AshaBlink.h"

#include <cmath>

#if ASHA_HAS_CEF
#include <crt_externs.h>

#include "include/cef_app.h"
#include "include/cef_application_mac.h"
#include "include/cef_browser.h"
#include "include/cef_client.h"
#include "include/cef_cookie.h"
#include "include/cef_version.h"
#include "include/wrapper/cef_library_loader.h"
#endif

#pragma mark - Application

#if ASHA_HAS_CEF
@interface AshaApplication () <CefAppProtocol>
@end
#endif

@implementation AshaApplication {
    BOOL _handlingSendEvent;
}

- (BOOL)isHandlingSendEvent { return _handlingSendEvent; }
- (void)setHandlingSendEvent:(BOOL)handlingSendEvent { _handlingSendEvent = handlingSendEvent; }

- (void)sendEvent:(NSEvent *)event {
#if ASHA_HAS_CEF
    CefScopedSendingEvent sending;
#endif
    [super sendEvent:event];
}

@end

#if ASHA_HAS_CEF

#pragma mark - Message loop

// Chromium runs inside AppKit's run loop: it asks for work through
// OnScheduleMessagePumpWork, and a timer makes sure it is never starved.
namespace {

CefScopedLibraryLoader *gLibrary = nullptr;
bool gRunning = false;
bool gInWork = false;
bool gWorkAgain = false;
NSTimer *gPumpTimer = nil;
int gOpenBrowsers = 0;
NSHashTable<AshaBlinkView *> *gViews = nil;

constexpr int64_t kLongestWaitMs = 1000 / 30;

void DoWork();

void ScheduleWork(int64_t delayMs) {
    [gPumpTimer invalidate];
    gPumpTimer = nil;
    if (!gRunning) return;
    if (delayMs <= 0) {
        dispatch_async(dispatch_get_main_queue(), ^{ DoWork(); });
        return;
    }
    NSTimeInterval seconds = (double)std::min(delayMs, kLongestWaitMs) / 1000.0;
    gPumpTimer = [NSTimer timerWithTimeInterval:seconds repeats:NO block:^(NSTimer *) { DoWork(); }];
    // Common modes: pages keep running while a menu is open or a window is dragged.
    [[NSRunLoop mainRunLoop] addTimer:gPumpTimer forMode:NSRunLoopCommonModes];
}

void DoWork() {
    if (!gRunning) return;
    if (gInWork) { gWorkAgain = true; return; }
    gInWork = true;
    [gPumpTimer invalidate];
    gPumpTimer = nil;
    CefDoMessageLoopWork();
    gInWork = false;
    if (gWorkAgain) { gWorkAgain = false; ScheduleWork(0); }
    else if (!gPumpTimer) { ScheduleWork(kLongestWaitMs); }
}

class AshaCefApp : public CefApp, public CefBrowserProcessHandler {
public:
    CefRefPtr<CefBrowserProcessHandler> GetBrowserProcessHandler() override { return this; }

    void OnBeforeCommandLineProcessing(const CefString &processType, CefRefPtr<CefCommandLine> commandLine) override {
        // Cookies are encrypted with a key kept in the login keychain. An ad-hoc
        // signed build changes identity on every build, so macOS would ask for the
        // keychain password each time; a fixed key avoids that until Asha is signed.
        commandLine->AppendSwitch("use-mock-keychain");
        // Chromium otherwise tags its frames with the display's profile and macOS
        // converts them again: video and photos came out washed out.
        commandLine->AppendSwitchWithValue("force-color-profile", "srgb");
    }

    void OnScheduleMessagePumpWork(int64_t delayMs) override {
        dispatch_async(dispatch_get_main_queue(), ^{ ScheduleWork(delayMs); });
    }

    IMPLEMENT_REFCOUNTING(AshaCefApp);
};

NSString *Ns(const CefString &value) {
    std::string utf8 = value.ToString();
    return [[NSString alloc] initWithBytes:utf8.data() length:utf8.size() encoding:NSUTF8StringEncoding] ?: @"";
}

double ChromiumZoomLevel(double factor) {
    // Chromium's zoom level is a power of 1.2: 0 is 100%.
    return std::log(std::max(0.25, std::min(5.0, factor))) / std::log(1.2);
}

}  // namespace

#pragma mark - Page client

@interface AshaBlinkView ()
- (void)browserCreated:(CefRefPtr<CefBrowser>)browser;
- (void)browserClosed;
- (void)addressChanged:(NSString *)address;
- (void)titleChanged:(NSString *)title;
- (void)loadingChanged:(BOOL)loading back:(BOOL)back forward:(BOOL)forward;
- (void)progressChanged:(double)progress;
- (void)mainFrameStarted;
- (void)openRequested:(NSString *)address background:(BOOL)background;
- (BOOL)consoleMessage:(NSString *)message;
@end

namespace {

// Marks console lines that are really messages from the frame script.
NSString *TellPrefix() {
    static NSString *prefix = [NSString stringWithFormat:@"asha-page-%@:", NSUUID.UUID.UUIDString];
    return prefix;
}

class AshaClient : public CefClient,
                   public CefLifeSpanHandler,
                   public CefDisplayHandler,
                   public CefLoadHandler,
                   public CefRequestHandler {
public:
    explicit AshaClient(AshaBlinkView *view) : view_(view) {}

    CefRefPtr<CefLifeSpanHandler> GetLifeSpanHandler() override { return this; }
    CefRefPtr<CefDisplayHandler> GetDisplayHandler() override { return this; }
    CefRefPtr<CefLoadHandler> GetLoadHandler() override { return this; }
    CefRefPtr<CefRequestHandler> GetRequestHandler() override { return this; }

    void OnAfterCreated(CefRefPtr<CefBrowser> browser) override {
        gOpenBrowsers++;
        [view_ browserCreated:browser];
    }

    void OnBeforeClose(CefRefPtr<CefBrowser> browser) override {
        gOpenBrowsers--;
        [view_ browserClosed];
    }

    // New windows open as Asha tabs instead of bare Chromium windows.
    bool OnBeforePopup(CefRefPtr<CefBrowser>, CefRefPtr<CefFrame>, int, const CefString &targetURL, const CefString &,
                       WindowOpenDisposition disposition, bool, const CefPopupFeatures &, CefWindowInfo &,
                       CefRefPtr<CefClient> &, CefBrowserSettings &, CefRefPtr<CefDictionaryValue> &, bool *) override {
        Open(targetURL, disposition);
        return true;
    }

    // ⌘-click and the middle button.
    bool OnOpenURLFromTab(CefRefPtr<CefBrowser>, CefRefPtr<CefFrame>, const CefString &targetURL,
                          WindowOpenDisposition disposition, bool) override {
        if (disposition == CEF_WOD_CURRENT_TAB) return false;
        Open(targetURL, disposition);
        return true;
    }

    void OnAddressChange(CefRefPtr<CefBrowser>, CefRefPtr<CefFrame> frame, const CefString &url) override {
        if (frame->IsMain()) [view_ addressChanged:Ns(url)];
    }

    void OnTitleChange(CefRefPtr<CefBrowser>, const CefString &title) override { [view_ titleChanged:Ns(title)]; }

    // Answers to evaluateJavaScript come back as console lines, kept out of the console.
    bool OnConsoleMessage(CefRefPtr<CefBrowser>, cef_log_severity_t, const CefString &message, const CefString &, int) override {
        return [view_ consoleMessage:Ns(message)];
    }

    void OnLoadingProgressChange(CefRefPtr<CefBrowser>, double progress) override { [view_ progressChanged:progress]; }

    void OnLoadingStateChange(CefRefPtr<CefBrowser>, bool isLoading, bool canGoBack, bool canGoForward) override {
        [view_ loadingChanged:isLoading back:canGoBack forward:canGoForward];
    }

    void OnLoadStart(CefRefPtr<CefBrowser>, CefRefPtr<CefFrame> frame, TransitionType) override {
        if (frame->IsMain()) [view_ mainFrameStarted];
        if (NSString *script = AshaBlinkView.frameScript) {
            NSString *code = [NSString stringWithFormat:@"{ const log = console.log.bind(console), tell = text => log('%@' + text);\n%@\n}", TellPrefix(), script];
            frame->ExecuteJavaScript(code.UTF8String, "", 0);
        }
    }

private:
    void Open(const CefString &url, WindowOpenDisposition disposition) {
        [view_ openRequested:Ns(url) background:disposition == CEF_WOD_NEW_BACKGROUND_TAB];
    }

    __weak AshaBlinkView *view_;

    IMPLEMENT_REFCOUNTING(AshaClient);
};

// Deletes the cookies of sites the user doesn't keep. Chromium drops the
// visitor when the walk is over, which is when the completion runs.
class AshaCookieSweeper : public CefCookieVisitor {
public:
    AshaCookieSweeper(BOOL (^keep)(NSString *), void (^done)(void)) : keep_(keep), done_(done) {}
    ~AshaCookieSweeper() override {
        void (^done)(void) = done_;
        dispatch_async(dispatch_get_main_queue(), ^{ done(); });
    }
    bool Visit(const CefCookie &cookie, int, int, bool &deleteCookie) override {
        NSString *domain = Ns(CefString(&cookie.domain));
        while ([domain hasPrefix:@"."]) domain = [domain substringFromIndex:1];
        deleteCookie = !keep_(domain);
        return true;
    }
private:
    BOOL (^keep_)(NSString *);
    void (^done_)(void);
    IMPLEMENT_REFCOUNTING(AshaCookieSweeper);
};

// Cookies cross between the engines as NSHTTPCookie, the form WebKit uses.
NSDate *DateFromBase(cef_basetime_t base) {
    cef_time_t time;
    time_t seconds = 0;
    if (!cef_time_from_basetime(base, &time) || !cef_time_to_timet(&time, &seconds)) return nil;
    return [NSDate dateWithTimeIntervalSince1970:seconds];
}

NSHTTPCookie *CookieFromCef(const CefCookie &cookie) {
    NSMutableDictionary<NSHTTPCookiePropertyKey, id> *properties = [NSMutableDictionary dictionary];
    properties[NSHTTPCookieName] = Ns(CefString(&cookie.name));
    properties[NSHTTPCookieValue] = Ns(CefString(&cookie.value));
    properties[NSHTTPCookieDomain] = Ns(CefString(&cookie.domain));
    NSString *path = Ns(CefString(&cookie.path));
    properties[NSHTTPCookiePath] = path.length ? path : @"/";
    if (cookie.secure) properties[NSHTTPCookieSecure] = @"TRUE";
    if (cookie.httponly) properties[@"HttpOnly"] = @"TRUE";
    if (cookie.has_expires) {
        NSDate *expires = DateFromBase(cookie.expires);
        if (expires) properties[NSHTTPCookieExpires] = expires;
    } else {
        properties[NSHTTPCookieDiscard] = @"TRUE";
    }
    if (cookie.same_site == CEF_COOKIE_SAME_SITE_LAX_MODE) properties[NSHTTPCookieSameSitePolicy] = NSHTTPCookieSameSiteLax;
    if (cookie.same_site == CEF_COOKIE_SAME_SITE_STRICT_MODE) properties[NSHTTPCookieSameSitePolicy] = NSHTTPCookieSameSiteStrict;
    return [NSHTTPCookie cookieWithProperties:properties];
}

class AshaCookieCollector : public CefCookieVisitor {
public:
    explicit AshaCookieCollector(void (^done)(NSArray<NSHTTPCookie *> *)) : done_(done), cookies_([NSMutableArray array]) {}
    ~AshaCookieCollector() override {
        void (^done)(NSArray<NSHTTPCookie *> *) = done_;
        NSArray<NSHTTPCookie *> *cookies = [cookies_ copy];
        dispatch_async(dispatch_get_main_queue(), ^{ done(cookies); });
    }
    bool Visit(const CefCookie &cookie, int, int, bool &) override {
        NSHTTPCookie *converted = CookieFromCef(cookie);
        if (converted) [cookies_ addObject:converted];
        return true;
    }
private:
    void (^done_)(NSArray<NSHTTPCookie *> *);
    NSMutableArray<NSHTTPCookie *> *cookies_;
    IMPLEMENT_REFCOUNTING(AshaCookieCollector);
};

class AshaCookieWritten : public CefSetCookieCallback {
public:
    explicit AshaCookieWritten(void (^done)(bool)) : done_(done) {}
    void OnComplete(bool success) override { done_(success); }
private:
    void (^done_)(bool);
    IMPLEMENT_REFCOUNTING(AshaCookieWritten);
};

class AshaCookiesFlushed : public CefCompletionCallback {
public:
    explicit AshaCookiesFlushed(void (^done)(void)) : done_(done) {}
    void OnComplete() override {
        void (^done)(void) = done_;
        dispatch_async(dispatch_get_main_queue(), ^{ done(); });
    }
private:
    void (^done_)(void);
    IMPLEMENT_REFCOUNTING(AshaCookiesFlushed);
};

}  // namespace

#endif  // ASHA_HAS_CEF

#pragma mark - Engine

@implementation AshaBlinkEngine

+ (NSString *)frameworkPath {
    return [NSBundle.mainBundle.privateFrameworksPath stringByAppendingPathComponent:@"Chromium Embedded Framework.framework"];
}

+ (BOOL)isAvailable {
#if ASHA_HAS_CEF
    return [NSFileManager.defaultManager fileExistsAtPath:[[self frameworkPath] stringByAppendingPathComponent:@"Chromium Embedded Framework"]];
#else
    return NO;
#endif
}

+ (BOOL)isRunning {
#if ASHA_HAS_CEF
    return gRunning;
#else
    return NO;
#endif
}

+ (NSString *)version {
#if ASHA_HAS_CEF
    return [NSString stringWithFormat:@"Chromium %d.%d.%d.%d", CHROME_VERSION_MAJOR, CHROME_VERSION_MINOR, CHROME_VERSION_BUILD, CHROME_VERSION_PATCH];
#else
    return @"";
#endif
}

+ (BOOL)startWithDataDirectory:(NSString *)path error:(NSString **)error {
#if ASHA_HAS_CEF
    if (gRunning) return YES;
    if (!self.isAvailable) {
        if (error) *error = @"This build of Asha doesn't include the Blink engine.";
        return NO;
    }
    if (!gLibrary) {
        gLibrary = new CefScopedLibraryLoader();
        if (!gLibrary->LoadInMain()) {
            delete gLibrary;
            gLibrary = nullptr;
            if (error) *error = @"The Blink engine couldn't be loaded.";
            return NO;
        }
    }
    [NSFileManager.defaultManager createDirectoryAtPath:path withIntermediateDirectories:YES attributes:nil error:nil];

    CefMainArgs args(*_NSGetArgc(), *_NSGetArgv());
    CefSettings settings;
    settings.external_message_pump = true;
    settings.persist_session_cookies = true;
    settings.background_color = CefColorSetARGB(255, 255, 255, 255);
    settings.log_severity = LOGSEVERITY_WARNING;
    CefString(&settings.root_cache_path) = path.UTF8String;
    CefString(&settings.cache_path) = [path stringByAppendingPathComponent:@"Default"].UTF8String;
    CefString(&settings.log_file) = [path stringByAppendingPathComponent:@"blink.log"].UTF8String;
    NSString *helper = [NSBundle.mainBundle.privateFrameworksPath stringByAppendingPathComponent:@"AshaBrowser Helper.app/Contents/MacOS/AshaBrowser Helper"];
    CefString(&settings.browser_subprocess_path) = helper.UTF8String;
    NSString *language = NSLocale.preferredLanguages.firstObject;
    if (language) CefString(&settings.locale) = language.UTF8String;

    CefRefPtr<AshaCefApp> app(new AshaCefApp());
    if (!CefInitialize(args, settings, app, nullptr)) {
        if (error) *error = @"The Blink engine didn't start.";
        return NO;
    }
    gRunning = true;
    gViews = [NSHashTable weakObjectsHashTable];
    ScheduleWork(0);
    return YES;
#else
    if (error) *error = @"This build of Asha doesn't include the Blink engine.";
    return NO;
#endif
}

+ (void)deleteCookiesKeeping:(BOOL (^)(NSString *))keep completion:(void (^)(void))completion {
#if ASHA_HAS_CEF
    CefRefPtr<CefCookieManager> manager = gRunning ? CefCookieManager::GetGlobalManager(nullptr) : nullptr;
    if (!manager || !manager->VisitAllCookies(new AshaCookieSweeper(keep, completion))) completion();
#else
    completion();
#endif
}

+ (void)readCookies:(void (^)(NSArray<NSHTTPCookie *> *))completion {
#if ASHA_HAS_CEF
    CefRefPtr<CefCookieManager> manager = gRunning ? CefCookieManager::GetGlobalManager(nullptr) : nullptr;
    if (!manager || !manager->VisitAllCookies(new AshaCookieCollector(completion))) completion(@[]);
#else
    completion(@[]);
#endif
}

+ (void)writeCookies:(NSArray<NSHTTPCookie *> *)cookies completion:(void (^)(NSInteger))completion {
#if ASHA_HAS_CEF
    CefRefPtr<CefCookieManager> manager = gRunning ? CefCookieManager::GetGlobalManager(nullptr) : nullptr;
    if (!manager) { completion(0); return; }
    dispatch_group_t group = dispatch_group_create();
    __block NSInteger written = 0;
    NSObject *lock = [NSObject new];
    for (NSHTTPCookie *cookie in cookies) {
        if (cookie.expiresDate && cookie.expiresDate.timeIntervalSinceNow <= 0) continue;
        // A leading dot is a cookie for the domain and its subdomains; without
        // one it belongs to that host alone, which Chromium marks by no domain.
        NSString *host = cookie.domain;
        while ([host hasPrefix:@"."]) host = [host substringFromIndex:1];
        if (!host.length) continue;
        NSString *url = [NSString stringWithFormat:@"%@://%@%@", cookie.isSecure ? @"https" : @"http", host, cookie.path.length ? cookie.path : @"/"];
        CefCookie converted;
        CefString(&converted.name) = (cookie.name).UTF8String;
        CefString(&converted.value) = (cookie.value).UTF8String;
        if ([cookie.domain hasPrefix:@"."]) CefString(&converted.domain) = (cookie.domain).UTF8String;
        CefString(&converted.path) = (cookie.path.length ? cookie.path : @"/").UTF8String;
        converted.secure = cookie.isSecure;
        converted.httponly = cookie.isHTTPOnly;
        if (cookie.expiresDate) {
            cef_time_t time;
            cef_basetime_t base;
            if (cef_time_from_timet((time_t)cookie.expiresDate.timeIntervalSince1970, &time) && cef_time_to_basetime(&time, &base)) {
                converted.has_expires = true;
                converted.expires = base;
            }
        }
        if ([cookie.sameSitePolicy isEqualToString:NSHTTPCookieSameSiteLax]) converted.same_site = CEF_COOKIE_SAME_SITE_LAX_MODE;
        else if ([cookie.sameSitePolicy isEqualToString:NSHTTPCookieSameSiteStrict]) converted.same_site = CEF_COOKIE_SAME_SITE_STRICT_MODE;
        else converted.same_site = cookie.isSecure ? CEF_COOKIE_SAME_SITE_NO_RESTRICTION : CEF_COOKIE_SAME_SITE_UNSPECIFIED;
        dispatch_group_enter(group);
        bool started = manager->SetCookie(CefString(url.UTF8String), converted, new AshaCookieWritten(^(bool success) {
            if (success) { @synchronized (lock) { written += 1; } }
            dispatch_group_leave(group);
        }));
        if (!started) dispatch_group_leave(group);
    }
    dispatch_group_notify(group, dispatch_get_main_queue(), ^{
        // Saved to disk before the pages that need them reload.
        if (!manager->FlushStore(new AshaCookiesFlushed(^{ completion(written); }))) completion(written);
    });
#else
    completion(0);
#endif
}

+ (void)shutdown {
#if ASHA_HAS_CEF
    if (!gRunning) return;
    for (AshaBlinkView *view in gViews.allObjects) [view close];
    // Pages close asynchronously; give them a moment to save their state.
    NSDate *deadline = [NSDate dateWithTimeIntervalSinceNow:2];
    while (gOpenBrowsers > 0 && deadline.timeIntervalSinceNow > 0) {
        CefDoMessageLoopWork();
        [NSThread sleepForTimeInterval:0.01];
    }
    [gPumpTimer invalidate];
    gPumpTimer = nil;
    gRunning = false;
    CefShutdown();
#endif
}

@end

#pragma mark - Page view

@implementation AshaBlinkView {
#if ASHA_HAS_CEF
    CefRefPtr<CefBrowser> _browser;
    CefRefPtr<AshaClient> _client;
#endif
    NSURL *_initialURL;
    NSURL *_pendingURL;
    NSURL *_currentURL;
    NSString *_title;
    NSString *_answerPrefix;
    NSMutableDictionary<NSNumber *, void (^)(NSString *)> *_answers;
    NSInteger _nextAnswer;
    BOOL _creating;
    BOOL _closed;
}

static NSString *gFrameScript;
+ (NSString *)frameScript { return gFrameScript; }
+ (void)setFrameScript:(NSString *)script { gFrameScript = [script copy]; }

- (instancetype)initWithURL:(NSURL *)url {
    self = [super initWithFrame:NSZeroRect];
    if (self) {
        _initialURL = url;
        _currentURL = url;
        _title = @"";
        _zoomFactor = 1;
        self.wantsLayer = YES;
        // Shown until Chromium's first frame arrives.
        self.layer.backgroundColor = NSColor.blackColor.CGColor;
#if ASHA_HAS_CEF
        [gViews addObject:self];
#endif
    }
    return self;
}

- (NSURL *)currentURL { return _currentURL; }
- (NSString *)title { return _title; }

- (void)viewDidMoveToWindow {
    [super viewDidMoveToWindow];
#if ASHA_HAS_CEF
    if (self.window && !_browser && !_creating && !_closed && gRunning) [self createBrowser];
    if (_browser) _browser->GetHost()->WasHidden(self.window == nil);
#endif
}

- (void)resizeSubviewsWithOldSize:(NSSize)oldSize {
    // Chromium's own view fills the page area.
    for (NSView *view in self.subviews) view.frame = self.bounds;
}

- (BOOL)acceptsFirstResponder { return YES; }

- (BOOL)becomeFirstResponder {
    [self focusPage];
    return YES;
}

#if ASHA_HAS_CEF
- (void)createBrowser {
    _creating = YES;
    _client = new AshaClient(self);
    CefWindowInfo info;
    NSRect bounds = self.bounds;
    info.SetAsChild((__bridge void *)self, CefRect(0, 0, (int)bounds.size.width, (int)bounds.size.height));
    CefBrowserSettings settings;
    // An opaque base colour: without it Chromium leaves the canvas behind a
    // page transparent, and a dark-scheme page lost its background.
    settings.background_color = CefColorSetARGB(255, 255, 255, 255);
    NSURL *url = _pendingURL ?: _initialURL;
    _pendingURL = nil;
    CefBrowserHost::CreateBrowser(info, _client, url.absoluteString.UTF8String, settings, nullptr, nullptr);
}

- (void)browserCreated:(CefRefPtr<CefBrowser>)browser {
    _creating = NO;
    _browser = browser;
    [self resizeSubviewsWithOldSize:self.bounds.size];
    if (_closed) { browser->GetHost()->CloseBrowser(true); return; }
    [self applyZoom];
    if (_pendingURL) {
        NSURL *url = _pendingURL;
        _pendingURL = nil;
        [self loadURL:url];
    }
    if (!self.window) browser->GetHost()->WasHidden(true);
}

- (void)browserClosed {
    _browser = nullptr;
    _client = nullptr;
}

- (void)applyZoom {
    if (_browser) _browser->GetHost()->SetZoomLevel(ChromiumZoomLevel(_zoomFactor));
}
#endif

- (void)addressChanged:(NSString *)address {
    NSURL *url = [NSURL URLWithString:address];
    if (url) _currentURL = url;
    [self.delegate blinkViewDidChange:self];
}

- (void)titleChanged:(NSString *)title {
    _title = [title copy];
    [self.delegate blinkViewDidChange:self];
}

- (void)loadingChanged:(BOOL)loading back:(BOOL)back forward:(BOOL)forward {
    _isLoading = loading;
    _canGoBack = back;
    _canGoForward = forward;
    if (!loading) _progress = 1;
    [self.delegate blinkViewDidChange:self];
}

- (void)progressChanged:(double)progress {
    _progress = progress;
    [self.delegate blinkViewDidChange:self];
}

// Chromium keeps zoom per site; Asha's zoom follows the page to every site.
- (void)mainFrameStarted {
#if ASHA_HAS_CEF
    [self applyZoom];
#endif
}

- (void)openRequested:(NSString *)address background:(BOOL)background {
    NSURL *url = [NSURL URLWithString:address];
    if (url) [self.delegate blinkView:self openURL:url inBackground:background];
}

- (void)setZoomFactor:(double)zoomFactor {
    _zoomFactor = zoomFactor;
#if ASHA_HAS_CEF
    [self applyZoom];
#endif
}

- (void)loadURL:(NSURL *)url {
    _currentURL = url;
#if ASHA_HAS_CEF
    if (!_browser) { _pendingURL = url; return; }
    _browser->GetMainFrame()->LoadURL(url.absoluteString.UTF8String);
#endif
}

- (void)goBack {
#if ASHA_HAS_CEF
    if (_browser) _browser->GoBack();
#endif
}

- (void)goForward {
#if ASHA_HAS_CEF
    if (_browser) _browser->GoForward();
#endif
}

- (void)reload {
#if ASHA_HAS_CEF
    if (_browser) _browser->Reload();
#endif
}

- (void)stopLoading {
#if ASHA_HAS_CEF
    if (_browser) _browser->StopLoad();
#endif
}

- (void)showDevTools {
#if ASHA_HAS_CEF
    if (!_browser) return;
    CefWindowInfo info;
    CefBrowserSettings settings;
    // No client of the page's own: the tools' title and links stay out of the tab.
    _browser->GetHost()->ShowDevTools(info, nullptr, settings, CefPoint());
#endif
}

- (void)focusPage {
#if ASHA_HAS_CEF
    if (_browser) _browser->GetHost()->SetFocus(true);
#endif
}

// The script, an expression put in the page as it is (eval would fail on
// pages whose security policy forbids it). Its value, awaited when it is a promise, as JSON, comes back as a
// console line that starts with a prefix only this view knows.
- (void)evaluateJavaScript:(NSString *)script completion:(void (^)(NSString *_Nullable))completion {
#if ASHA_HAS_CEF
    if (!_browser || _closed) { completion(nil); return; }
    if (!_answerPrefix) {
        _answerPrefix = [NSString stringWithFormat:@"asha-answer-%@:", NSUUID.UUID.UUIDString];
        _answers = [NSMutableDictionary dictionary];
    }
    NSNumber *key = @(++_nextAnswer);
    _answers[key] = [completion copy];
    NSData *quoted = [NSJSONSerialization dataWithJSONObject:@[_answerPrefix] options:0 error:nil];
    NSString *prefix = [[NSString alloc] initWithData:quoted encoding:NSUTF8StringEncoding];
    NSString *code = [NSString stringWithFormat:
        @"(async () => { let value; try { value = { ok: await (%@\n) }; } catch (error) { value = { error: String(error) }; }"
         " console.log(%@[0] + %ld + ':' + JSON.stringify(value)); })();",
        script, prefix, (long)key.integerValue];
    _browser->GetMainFrame()->ExecuteJavaScript(code.UTF8String, "", 0);
    __weak AshaBlinkView *weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 20 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        AshaBlinkView *view = weakSelf;
        if (!view) return;
        void (^pending)(NSString *) = view->_answers[key];
        if (!pending) return;
        [view->_answers removeObjectForKey:key];
        pending(nil);
    });
#else
    completion(nil);
#endif
}

- (BOOL)consoleMessage:(NSString *)message {
#if ASHA_HAS_CEF
    if ([message hasPrefix:TellPrefix()]) {
        NSString *said = [message substringFromIndex:TellPrefix().length];
        // Not from inside Chromium's own call: the answer may close this page.
        dispatch_async(dispatch_get_main_queue(), ^{ if (!self->_closed) [self.delegate blinkView:self pageSaid:said]; });
        return YES;
    }
#endif
    if (!_answerPrefix || ![message hasPrefix:_answerPrefix]) return NO;
    NSString *rest = [message substringFromIndex:_answerPrefix.length];
    NSRange colon = [rest rangeOfString:@":"];
    if (colon.location == NSNotFound) return YES;
    NSNumber *key = @([rest substringToIndex:colon.location].integerValue);
    void (^completion)(NSString *) = _answers[key];
    if (!completion) return YES;
    [_answers removeObjectForKey:key];
    completion([rest substringFromIndex:colon.location + 1]);
    return YES;
}

- (void)close {
    if (_closed) return;
    _closed = YES;
    self.delegate = nil;
    for (void (^completion)(NSString *) in _answers.allValues) completion(nil);
    [_answers removeAllObjects];
#if ASHA_HAS_CEF
    if (_browser) _browser->GetHost()->CloseBrowser(true);
#endif
}

@end
