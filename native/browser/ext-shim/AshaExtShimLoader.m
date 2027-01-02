#import <AppKit/AppKit.h>

// Starts Asha's extension shim when the app launches, so neither
// AshaBrowser.swift nor AshaExtensions.swift has to call it. The Swift side is
// AshaExtShimBoot in AshaExtShimAsha.swift.
@interface AshaExtShimLoader : NSObject
@end

@implementation AshaExtShimLoader

+ (void)load {
    NSNotificationCenter *center = NSNotificationCenter.defaultCenter;
    // Before AshaExtensions loads the saved extensions: they get patched first.
    [center addObserverForName:NSApplicationWillFinishLaunchingNotification object:nil queue:nil usingBlock:^(NSNotification *note) {
        Class boot = NSClassFromString(@"AshaExtShimBoot");
        if ([boot respondsToSelector:@selector(willFinishLaunching)]) [boot performSelector:@selector(willFinishLaunching)];
    }];
    [center addObserverForName:NSApplicationDidFinishLaunchingNotification object:nil queue:nil usingBlock:^(NSNotification *note) {
        // After Asha's own launch work, which builds the menu and the first window.
        dispatch_async(dispatch_get_main_queue(), ^{
            Class boot = NSClassFromString(@"AshaExtShimBoot");
            if ([boot respondsToSelector:@selector(didFinishLaunching)]) [boot performSelector:@selector(didFinishLaunching)];
        });
    }];
}

@end
