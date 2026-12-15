import AppKit
import ObjectiveC

// Guards against AppKit/WebKit system UI that can abort the whole process.
enum AshaSystemGuards {
    private static var installed = false

    static func install() {
        guard !installed else { return }
        installed = true
        // browser://flags can bring autocorrection back, at the person's risk.
        if !AshaFlags.launchValue(AshaFlags.autocorrection, default: false) { disableCorrectionPanel() }
    }

    // On macOS 27 the autocorrection bubble (NSCorrectionPanel) is a remote
    // view; attaching it to a browser window can raise an Objective-C
    // exception inside NSPerformVisuallyAtomicChange, which AppKit rethrows
    // and the process aborts. The exception cannot be caught from Swift, so
    // the bubble is never shown: WebKit stops autocorrecting while typing, and
    // spelling underlines and the context menu suggestions keep working.
    private static func disableCorrectionPanel() {
        UserDefaults.standard.register(defaults: ["WebAutomaticSpellingCorrectionEnabled": false])

        typealias Show6 = @convention(block) (AnyObject, Int, NSString, NSArray, NSRect, NSView, AnyObject?) -> Void
        typealias Show7 = @convention(block) (AnyObject, Int, NSRange, NSString, NSArray, NSRect, NSView, AnyObject?) -> Void
        typealias Show9 = @convention(block) (AnyObject, Int, NSRange, NSString, NSArray, NSRect, NSView, AnyObject?, AnyObject?, AnyObject?) -> Void
        let noop6: Show6 = { _, _, _, _, _, _, _ in }
        let noop7: Show7 = { _, _, _, _, _, _, _, _ in }
        let noop9: Show9 = { _, _, _, _, _, _, _, _, _, _ in }
        let replacements: [(String, AnyObject)] = [
            ("showCorrectionIndicatorOfType:primaryString:alternativeStrings:forStringInRect:view:completionHandler:", noop6 as AnyObject),
            ("showCorrectionIndicatorOfType:range:primaryString:alternativeStrings:forStringInRect:view:completionHandler:", noop7 as AnyObject),
            ("showCorrectionIndicatorOfType:range:primaryString:alternativeStrings:forStringInRect:view:auxiliaryButtonImage:auxiliaryButtonHandler:completionHandler:", noop9 as AnyObject)
        ]
        for (name, block) in replacements {
            guard let method = class_getInstanceMethod(NSSpellChecker.self, NSSelectorFromString(name)) else { continue }
            method_setImplementation(method, imp_implementationWithBlock(block))
        }
    }
}
