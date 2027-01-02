import AppKit
import WebKit

// Developer tools for WebKit pages: WebKit's own Web Inspector (the one Safari
// has), opened from Asha instead of only from a page's context menu.
//
// Apple's public API (WKWebView.isInspectable) only lets Safari's Develop menu
// attach to a page. Opening the inspector inside the app, picking an element
// and showing the console go through WebKit's _WKInspector, which Apple
// doesn't document. It has been in WebKit since macOS 10.14.4 with the same
// methods; if a macOS release removes it, every call here checks first and
// falls back to the old behaviour instead of crashing.
enum AshaDevTools {
    enum Action: String {
        case show, showConsole, toggleElementSelection, close
    }

    private static func inspector(of webView: WKWebView) -> NSObject? {
        guard webView.responds(to: NSSelectorFromString("_inspector")) else { return nil }
        return webView.value(forKey: "_inspector") as? NSObject
    }

    /// WebKit opens its inspector only when "developer extras" are on, the
    /// same switch that adds Inspect Element to a page's context menu.
    static func enableDeveloperExtras(_ webView: WKWebView) {
        let preferences = webView.configuration.preferences
        if preferences.responds(to: NSSelectorFromString("_setDeveloperExtrasEnabled:")) {
            preferences.setValue(true, forKey: "developerExtrasEnabled")
        }
    }

    /// True when this macOS's WebKit has the in-app inspector.
    static func isAvailable(for webView: WKWebView) -> Bool {
        guard let inspector = inspector(of: webView) else { return false }
        return inspector.responds(to: NSSelectorFromString("show"))
    }

    static func isVisible(for webView: WKWebView) -> Bool {
        guard let inspector = inspector(of: webView), inspector.responds(to: NSSelectorFromString("isVisible")) else { return false }
        return (inspector.value(forKey: "isVisible") as? Bool) ?? false
    }

    /// Runs one of the inspector's actions. Returns false when WebKit lacks it.
    @discardableResult
    static func perform(_ action: Action, on webView: WKWebView) -> Bool {
        if #available(macOS 13.3, *) { webView.isInspectable = true }
        enableDeveloperExtras(webView)
        guard let inspector = inspector(of: webView) else { return false }
        let selector = NSSelectorFromString(action.rawValue)
        guard inspector.responds(to: selector) else { return false }
        if action != .show, action != .close, !isVisible(for: webView) {
            inspector.perform(NSSelectorFromString("show"))
        }
        inspector.perform(selector)
        return true
    }
}
