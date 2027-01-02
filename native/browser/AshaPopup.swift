import AppKit
import WebKit

// The dialogs a page may open. Each hangs on the page's own window and names the site that
// speaks, so a page cannot pass its words off as Asha's. A tab nobody is looking at gets "no".
@MainActor
enum AshaPageDialogs {
    enum Kind { case alert, confirm, prompt(String) }
    // Pages the person has asked to be quiet, by the site they were on.
    private static let quiet = NSMapTable<WKWebView, NSString>.weakToStrongObjects()
    private static var last: (view: ObjectIdentifier, at: Date)?

    static func files(_ parameters: WKOpenPanelParameters, in view: WKWebView, done: @escaping ([URL]?) -> Void) {
        guard let window = view.window else { done(nil); return }
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = parameters.allowsMultipleSelection
        panel.canChooseDirectories = parameters.allowsDirectories
        panel.canChooseFiles = true
        panel.beginSheetModal(for: window) { answer in done(answer == .OK ? panel.urls : nil) }
    }

    static func ask(_ message: String, from frame: WKFrameInfo, in view: WKWebView, kind: Kind, done: @escaping (Bool, String) -> Void) {
        let site = frame.securityOrigin.host
        guard let window = view.window, quiet.object(forKey: view)?.isEqual(to: site) != true else { done(false, ""); return }
        let alert = NSAlert()
        alert.messageText = site.isEmpty ? ashaText("This page says") : site
        alert.informativeText = message.count > 1500 ? String(message.prefix(1500)) + "…" : message
        alert.addButton(withTitle: ashaText("OK"))
        var field: NSTextField?
        if case .alert = kind {} else { alert.addButton(withTitle: ashaText("Cancel")) }
        if case .prompt(let text) = kind {
            let box = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
            box.stringValue = text
            alert.accessoryView = box
            alert.window.initialFirstResponder = box
            field = box
        }
        // A page that asks again at once may be holding the person here.
        if let last, last.view == ObjectIdentifier(view), Date().timeIntervalSince(last.at) < 5 {
            alert.showsSuppressionButton = true
            alert.suppressionButton?.title = ashaText("Don't let this page ask again")
        }
        alert.beginSheetModal(for: window) { answer in
            last = (ObjectIdentifier(view), Date())
            if alert.suppressionButton?.state == .on { quiet.setObject(site as NSString, forKey: view) }
            done(answer == .alertFirstButtonReturn, field?.stringValue ?? "")
        }
    }
}

// A window a page opens with its own size, such as a sign-in form. It keeps its link
// to the opener, shares the opener's configuration, and shows its host as the title
// so a page cannot pass itself off as another site.
final class AshaPopupWindow: NSObject, WKNavigationDelegate, WKUIDelegate, NSWindowDelegate {
    private static var open = Set<AshaPopupWindow>()
    private let window: NSWindow
    let webView: WKWebView
    private var addressObserver: NSKeyValueObservation?

    init(configuration: WKWebViewConfiguration, features: WKWindowFeatures, parent: NSWindow?) {
        let size = NSSize(width: max(200, min(1600, features.width?.doubleValue ?? 500)),
                          height: max(150, min(1200, features.height?.doubleValue ?? 600)))
        webView = WKWebView(frame: NSRect(origin: .zero, size: size), configuration: configuration)
        window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        super.init()
        window.isReleasedWhenClosed = false
        window.contentView = webView
        window.delegate = self
        webView.navigationDelegate = self
        webView.uiDelegate = self
        addressObserver = webView.observe(\.url, options: .initial) { [weak self] view, _ in
            self?.window.title = view.url?.host ?? ""
        }
        if let parent {
            window.setFrameTopLeftPoint(NSPoint(x: parent.frame.minX + 60, y: parent.frame.maxY - 60))
        } else {
            window.center()
        }
        Self.open.insert(self)
        window.makeKeyAndOrderFront(nil)
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        let scheme = action.request.url?.scheme?.lowercased() ?? ""
        decisionHandler(["http", "https", "about", "blob", "data"].contains(scheme) ? .allow : .cancel)
    }

    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        AshaPopupWindow(configuration: configuration, features: windowFeatures, parent: window).webView
    }

    // What a page asks the person for: a file, a yes, a word.
    func webView(_ webView: WKWebView, runOpenPanelWith parameters: WKOpenPanelParameters, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping ([URL]?) -> Void) {
        AshaPageDialogs.files(parameters, in: webView, done: completionHandler)
    }

    func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping () -> Void) {
        AshaPageDialogs.ask(message, from: frame, in: webView, kind: .alert) { _, _ in completionHandler() }
    }

    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (Bool) -> Void) {
        AshaPageDialogs.ask(message, from: frame, in: webView, kind: .confirm) { yes, _ in completionHandler(yes) }
    }

    func webView(_ webView: WKWebView, runJavaScriptTextInputPanelWithPrompt prompt: String, defaultText: String?, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (String?) -> Void) {
        AshaPageDialogs.ask(prompt, from: frame, in: webView, kind: .prompt(defaultText ?? "")) { yes, text in completionHandler(yes ? text : nil) }
    }

    func webViewDidClose(_ webView: WKWebView) { window.close() }

    func windowWillClose(_ notification: Notification) { Self.open.remove(self) }
}
