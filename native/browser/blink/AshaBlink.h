// Asha's Blink engine: Chromium through CEF, behind a small Objective-C
// interface that the Swift browser uses the way it uses WKWebView.
// Built without CEF (no native/browser/vendor/cef), Blink reports itself
// unavailable and Asha stays on WebKit.

#import <AppKit/AppKit.h>

NS_ASSUME_NONNULL_BEGIN

// Chromium needs to know when the application is inside -sendEvent:.
@interface AshaApplication : NSApplication
@end

@interface AshaBlinkEngine : NSObject
// The engine ships inside this build of the app.
@property (class, readonly) BOOL isAvailable;
@property (class, readonly) BOOL isRunning;
@property (class, readonly) NSString *version;
// Starts Chromium once, keeping cookies and site data in the folder given.
+ (BOOL)startWithDataDirectory:(NSString *)path error:(NSString *_Nullable *_Nullable)error;
// Closes every page and stops Chromium; called as the app quits.
+ (void)shutdown;
// Deletes every cookie whose domain `keep` refuses; nothing when Blink isn't running.
+ (void)deleteCookiesKeeping:(BOOL (^)(NSString *domain))keep completion:(void (^)(void))completion;
// Every cookie Blink holds, HttpOnly and session cookies included; empty when it isn't running.
+ (void)readCookies:(void (^)(NSArray<NSHTTPCookie *> *cookies))completion NS_SWIFT_NAME(readCookies(_:));
// Stores the cookies in Blink and saves them to disk, then reports how many it took.
+ (void)writeCookies:(NSArray<NSHTTPCookie *> *)cookies completion:(void (^)(NSInteger written))completion NS_SWIFT_NAME(writeCookies(_:completion:));
@end

@class AshaBlinkView;

@protocol AshaBlinkViewDelegate <NSObject>
// Address, title, loading state or history changed.
- (void)blinkViewDidChange:(AshaBlinkView *)view;
// A link asked for a new tab or window.
- (void)blinkView:(AshaBlinkView *)view openURL:(NSURL *)url inBackground:(BOOL)background;
// The frame script told Asha something, from the page or a frame inside it.
- (void)blinkView:(AshaBlinkView *)view pageSaid:(NSString *)message NS_SWIFT_NAME(blinkView(_:pageSaid:));
@end

@interface AshaBlinkView : NSView
- (instancetype)initWithURL:(NSURL *)url NS_DESIGNATED_INITIALIZER;
- (instancetype)initWithFrame:(NSRect)frameRect NS_UNAVAILABLE;
- (nullable instancetype)initWithCoder:(NSCoder *)coder NS_UNAVAILABLE;

// Runs at the start of every document, frames included. In it, tell(text) reaches -blinkView:pageSaid:.
@property (class, nonatomic, copy, nullable) NSString *frameScript;
@property (nonatomic, weak, nullable) id<AshaBlinkViewDelegate> delegate;
@property (nonatomic, readonly, nullable) NSURL *currentURL;
@property (nonatomic, readonly, copy) NSString *title;
@property (nonatomic, readonly) BOOL isLoading;
@property (nonatomic, readonly) BOOL canGoBack;
@property (nonatomic, readonly) BOOL canGoForward;
@property (nonatomic, readonly) double progress;
// 1 is 100%; kept across the sites the page visits.
@property (nonatomic) double zoomFactor;

- (void)loadURL:(NSURL *)url;
- (void)goBack;
- (void)goForward;
- (void)reload;
- (void)stopLoading;
- (void)focusPage;
// Chromium's developer tools for this page in their own window, or brought forward.
- (void)showDevTools;
// Runs a script in the page. The completion gets {"ok": value} or {"error": text}
// as JSON, or nil when the page went away or took longer than 20 seconds.
- (void)evaluateJavaScript:(NSString *)script completion:(void (^)(NSString *_Nullable json))completion;
// Ends the page; the view can't be used afterwards.
- (void)close;
@end

NS_ASSUME_NONNULL_END
