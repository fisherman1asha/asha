import AppKit
import WebKit

// The pigeon made of letters. pigeon/letters.html draws him in two places: the first
// launch, a white terminal where he introduces himself and asks what he needs to know,
// and the start page, where he is made of the time or of whatever is being typed. The
// page has no network, cookies or storage; everything it learns arrives here.
final class AshaLettersView: NSView, WKScriptMessageHandler, WKNavigationDelegate {
    // Clicks work, but typing stays with the address field while he is on the start page.
    private final class Page: WKWebView {
        var takesTyping = false
        override var acceptsFirstResponder: Bool { takesTyping }
    }

    // Weak, since the page's controller would otherwise keep this view forever.
    private final class Relay: NSObject, WKScriptMessageHandler {
        weak var owner: AshaLettersView?
        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
            owner?.userContentController(controller, didReceive: message)
        }
    }

    private static let nameKey = "asha-user-name"
    static var userName: String {
        get { UserDefaults.standard.string(forKey: nameKey) ?? "" }
        set { UserDefaults.standard.set(String(newValue.filter { !$0.isNewline }.prefix(24)), forKey: nameKey) }
    }

    static var pageURL: URL? { Bundle.main.url(forResource: "letters", withExtension: "html", subdirectory: "pigeon") }

    // How many tabs are open, for the pigeon's New Year address. The number and nothing else.
    static var openTabs = 0

    var onMessage: ((String, Any) -> Void)?
    private let web: Page
    private let file: URL
    private var setup: [String: Any]
    private var loaded = false
    private var crashes = 0

    init?(_ setup: [String: Any]) {
        guard let file = Self.pageURL else { return nil }
        self.file = file
        self.setup = setup
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.preferences.javaScriptCanOpenWindowsAutomatically = false
        web = Page(frame: .zero, configuration: configuration)
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        let relay = Relay()
        relay.owner = self
        configuration.userContentController.add(relay, name: "asha")
        web.takesTyping = setup["mode"] as? String != "home"
        web.navigationDelegate = self
        web.setValue(false, forKey: "drawsBackground")
        web.underPageBackgroundColor = .clear
        web.allowsMagnification = false
        web.allowsBackForwardNavigationGestures = false
        web.allowsLinkPreview = false
        web.translatesAutoresizingMaskIntoConstraints = false
        addSubview(web)
        NSLayoutConstraint.activate([
            web.topAnchor.constraint(equalTo: topAnchor), web.bottomAnchor.constraint(equalTo: bottomAnchor),
            web.leadingAnchor.constraint(equalTo: leadingAnchor), web.trailingAnchor.constraint(equalTo: trailingAnchor)
        ])
        if !web.takesTyping { NotificationCenter.default.addObserver(self, selector: #selector(reported), name: AshaReport.changed, object: nil) }
        NotificationCenter.default.addObserver(self, selector: #selector(updated), name: AshaUpdate.changed, object: nil)
        load()
    }
    required init?(coder: NSCoder) { fatalError() }

    // The report came while the start page was open.
    @objc private func reported() { if window != nil { call("report", AshaReport.shared.page()) } }

    @objc private func updated() { if window != nil { call("update", AshaUpdate.shared.forPage()) } }

    private func load() {
        loaded = false
        let controller = web.configuration.userContentController
        controller.removeAllUserScripts()
        controller.addUserScript(WKUserScript(source: "self.ASHA = \(Self.json(setup));", injectionTime: .atDocumentStart, forMainFrameOnly: true))
        web.loadFileURL(file, allowingReadAccessTo: file.deletingLastPathComponent())
    }

    static func json(_ value: Any) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: value, options: [.fragmentsAllowed]) else { return "null" }
        return String(decoding: data, as: UTF8.self)
    }

    // One of the page's own functions, with plain data.
    func call(_ function: String, _ value: Any) {
        guard loaded else { return }
        web.evaluateJavaScript("self.asha?.\(function)(\(Self.json(value)))", completionHandler: nil)
    }

    // The same view on a new tab: new colors, a new flight.
    func dress(_ setup: [String: Any]) {
        self.setup = setup
        if loaded { call("dress", setup) } else { load() }
    }

    func focusPage() { window?.makeFirstResponder(web) }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.webView === web, message.frameInfo.isMainFrame, let body = message.body as? [String: Any],
              let type = body["type"] as? String, let value = body["value"] else { return }
        onMessage?(type, value)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { loaded = true }

    // The page is his alone: nothing in it can lead anywhere else.
    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        let url = navigationAction.request.url
        decisionHandler(url?.isFileURL == true && url?.path == file.path ? .allow : .cancel)
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        crashes += 1
        if crashes <= 2 { load() }
    }

    // MARK: Start page

    private static var home: AshaLettersView?

    private static func homeSetup() -> [String: Any] {
        let palette = AshaThemeStore.shared.selected.palette
        return ["mode": "home", "language": AshaLanguage.current.rawValue, "name": userName, "sources": [String](),
                "report": AshaReport.shared.page(), "update": AshaUpdate.shared.forPage(), "bedtime": AshaFlags.shared.isEnabled(AshaFlags.bedtime),
                "tabs": openTabs,
                "colors": ["bg": "transparent", "ink": css(palette.text), "dim": css(palette.secondary)]]
    }

    private static func css(_ color: NSColor) -> String {
        guard let rgb = color.usingColorSpace(.sRGB) else { return "#0b0b0c" }
        let parts = [rgb.redComponent, rgb.greenComponent, rgb.blueComponent].map { String(Int(($0 * 255).rounded())) }
        return "rgba(\(parts.joined(separator: ",")),\(rgb.alphaComponent))"
    }

    // One pigeon moves from tab to tab, so a new tab costs no new process. A second
    // window showing the start page at the same time gets its own.
    static func homePage(isPrivate: Bool) -> AshaLettersView? {
        var setup = homeSetup()
        // A private window tells nothing about what the user follows.
        if isPrivate { setup["report"] = ["kind": "hidden"]; setup["tabs"] = 0 }
        if let home, home.window == nil {
            home.removeFromSuperview()
            home.dress(setup)
            return home
        }
        let made = AshaLettersView(setup)
        if home == nil { home = made }
        return made
    }
}

// The first launch, over the whole browser window. Shown once; Help brings it back.
final class AshaWelcome {
    static let shared = AshaWelcome()
    private static let seenKey = "asha-letters-welcome-seen"
    private var view: AshaLettersView?
    private var sources: [AshaImportSource] = []
    private var done: (() -> Void)?
    // Nil: no pigeon on the start page. Empty: he is still getting up.
    private var line: ((NSView) -> [String: Any]?)?

    var wasSeen: Bool { UserDefaults.standard.bool(forKey: Self.seenKey) }
    private static var systemIsRussian: Bool { AshaLanguage.systemLanguage?.hasPrefix("ru") == true }

    // False when there is nowhere to show it.
    @discardableResult
    func show(over window: NSWindow?, line: ((NSView) -> [String: Any]?)? = nil, done: @escaping () -> Void) -> Bool {
        guard view == nil, let window, let content = window.contentView else { return view != nil }
        // He greets in English, or in Russian on a Russian Mac, whatever was chosen before:
        // the language is his first question.
        let dark = AshaThemeStore.systemIsDark
        guard let made = AshaLettersView(["mode": "welcome", "language": Self.systemIsRussian ? "ru" : "en", "sources": [String](),
                                          "colors": dark ? ["bg": "#0b0b0c", "ink": "#f6f6f4", "dim": "#a2a2a8"] : [String: String]()]) else { return false }
        made.wantsLayer = true
        made.layer?.backgroundColor = (dark ? NSColor(ashaHex: 0x0B0B0C) : .white).cgColor
        made.onMessage = { [weak self] in self?.received($0, $1) }
        content.addSubview(made, positioned: .above, relativeTo: nil)
        NSLayoutConstraint.activate([
            made.topAnchor.constraint(equalTo: content.topAnchor), made.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            made.leadingAnchor.constraint(equalTo: content.leadingAnchor), made.trailingAnchor.constraint(equalTo: content.trailingAnchor)
        ])
        view = made
        self.done = done
        self.line = line
        made.focusPage()
        return true
    }

    private func received(_ type: String, _ value: Any) {
        switch type {
        case "language":
            if let chosen = (value as? String).flatMap(AshaLanguage.init(rawValue:)) { AshaLanguage.saved = chosen }
        case "name":
            if let name = value as? String { AshaLettersView.userName = name }
        case "engine":
            if let engine = (value as? String).flatMap(AshaEngine.init(rawValue:)) { AshaEngine.current = engine }
        case "sources": findBrowsers()
        case "import":
            if let index = (value as? NSNumber)?.intValue { bringOver(index) }
        case "pigeon":
            AshaFlags.shared.set(AshaFlags.pigeon, to: (value as? NSNumber)?.boolValue ?? true)
        case "finish": (value as? NSNumber)?.boolValue == true ? close() : land()
        default: break
        }
    }

    private func findBrowsers() {
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            // The rare ones wait in File › Import: here a newcomer looks for a name they know.
            let found = Array(AshaImporter.sources().filter { !["Helium", "Thorium", "Comet", "Chromium", "Waterfox", "Floorp"].contains($0.browser) }.prefix(8))
            DispatchQueue.main.async {
                self?.sources = found
                self?.view?.call("sources", found.map(\.name))
            }
        }
    }

    private func bringOver(_ index: Int) {
        guard sources.indices.contains(index) else { view?.call("imported", ["error": "empty"]); return }
        let source = sources[index]
        AshaImportWindow.bring(source, over: view?.window) { [weak self] read in
            switch read {
            case let .success(batch):
                _ = AshaImporter.apply(batch)
                AshaImportWindow.openTabs?(batch.tabs, source.browser)
                // What was there, so a second import doesn't claim the browser was empty.
                self?.view?.call("imported", ["bookmarks": batch.bookmarks.count, "history": batch.history.count, "tabs": batch.tabs.count])
            case let .failure(error):
                self?.view?.call("imported", ["error": error as? AshaImportError == .noAccess ? "access" : "empty"])
            }
        }
    }

    // The bar he became slides to where the start page has its line, and only then does the
    // black go: one thing moves, instead of one screen replacing another.
    private func land() {
        guard let view, let line, AshaLanguage.saved == AshaLanguage.current, let ready = done else { close(); return }
        ready()
        done = nil
        var tries = 0
        func look() {
            guard self.view === view, let place = line(view) else { close(); return }
            if place.isEmpty, tries < 30 {
                tries += 1
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.05, execute: look)
                return
            }
            guard !place.isEmpty else { close(); return }
            view.call("land", place)
            DispatchQueue.main.asyncAfter(deadline: .now() + (NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0 : 0.5)) { [weak self] in self?.close() }
        }
        look()
    }

    private func close() {
        guard let view else { return }
        self.view = nil
        UserDefaults.standard.set(true, forKey: Self.seenKey)
        // Skipped before the question about the language: the Mac's own answers it.
        if UserDefaults.standard.string(forKey: "asha-browser-language") == nil { AshaLanguage.saved = Self.systemIsRussian ? .russian : .english }
        let done = done
        self.done = nil
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0 : 0.35
            view.animator().alphaValue = 0
        }, completionHandler: {
            view.removeFromSuperview()
            // The interface speaks one language from launch to quit.
            if AshaLanguage.saved != AshaLanguage.current { AshaLanguage.relaunch(); return }
            done?()
        })
    }
}
