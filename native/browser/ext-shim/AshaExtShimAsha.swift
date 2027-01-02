import AppKit
import UserNotifications
import WebKit

// Connects AshaExtShim to Asha without changing AshaBrowser.swift or
// AshaExtensions.swift (another agent works there). It:
//  - puts asha-shim.js into every added extension's folder before WebKit
//    loads it (at launch for saved ones; a new one is reloaded once);
//  - becomes the controller's delegate, keeping AshaExtensions as the first
//    one asked, so anything AshaExtensions answers itself still wins;
//  - finds Asha's web views in its windows and tells extensions about them
//    as tabs, the visible one as the active tab;
//  - adds an Extensions menu: a click on an extension there is a click on
//    its toolbar button (popup, or chrome.action.onClicked).
// AshaExtShimLoader.m starts it; nothing else in Asha has to call it.
@objc(AshaExtShimBoot)
final class AshaExtShimBoot: NSObject {
    @objc static func willFinishLaunching() {
        if #available(macOS 15.4, *) { MainActor.assumeIsolated { AshaExtShimAsha.patchSavedFolders() } }
    }

    @objc static func didFinishLaunching() {
        if #available(macOS 15.4, *) { MainActor.assumeIsolated { AshaExtShimAsha.shared.start() } }
    }
}

@available(macOS 15.4, *)
@MainActor
final class AshaExtShimAsha: NSObject, NSMenuDelegate {
    static let shared = AshaExtShimAsha()
    // The key AshaExtensions keeps its folders under; only read here.
    private static let savedKey = "asha-extensions"

    static var script: URL? { Bundle.main.url(forResource: "asha-shim", withExtension: "js", subdirectory: "ext-shim") }
    private static var saved: [String] { UserDefaults.standard.stringArray(forKey: savedKey) ?? [] }

    private(set) var shim: AshaExtShim!
    private var timer: Timer?
    private var known: Set<String> = []
    private var reloaded: [String: WKWebExtensionContext] = [:]
    private let menuItem = NSMenuItem(title: "Extensions", action: nil, keyEquivalent: "")
    private var notificationsAllowed: Bool?
    private var devToolsHooked = false
    private var originalDevTools: (target: AnyObject?, action: Selector?) = (nil, nil)

    static func patchSavedFolders() {
        guard let script else { NSLog("Asha ext-shim: asha-shim.js isn't in the app"); return }
        for path in saved {
            do { try AshaExtShim.patch(folder: URL(fileURLWithPath: path), shimScript: script) }
            catch { NSLog("Asha ext-shim: couldn't prepare %@: %@", path, String(describing: error)) }
        }
    }

    func start() {
        guard shim == nil else { return }
        let controller = AshaExtensions.shared.controller
        let made = AshaExtShim(controller: controller)
        made.appDelegate = controller.delegate
        controller.delegate = made
        made.openTabHandler = { [weak self] url in self?.openInAsha(url) }
        made.notificationPresenter = { [weak self] id, title, message in self?.notify(id: id, title: title, message: message) }
        made.permissionPrompt = { context, items in
            let alert = NSAlert()
            alert.messageText = ashaText("%@ asks for more access", context.webExtension.displayName ?? "")
            alert.informativeText = items.sorted().joined(separator: "\n")
            alert.addButton(withTitle: ashaText("Allow"))
            alert.addButton(withTitle: ashaText("Don't Allow"))
            return alert.runModal() == .alertFirstButtonReturn
        }
        shim = made
        known = Set(Self.saved)
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.savedChanged() }
        }
        let menu = NSMenu(title: menuItem.title)
        menu.delegate = self
        menuItem.submenu = menu
        tick()
    }

    // MARK: Tabs

    private func webViews(in view: NSView, into list: inout [WKWebView]) {
        if let webView = view as? WKWebView {
            list.append(webView)
            return
        }
        for sub in view.subviews { webViews(in: sub, into: &list) }
    }

    private func tick() {
        let controller = shim.controller
        for window in NSApp.windows where window.isVisible && !String(describing: type(of: window)).contains("Popover") {
            guard let content = window.contentView else { continue }
            var found: [WKWebView] = []
            webViews(in: content, into: &found)
            let ours = found.filter { $0.configuration.webExtensionController === controller }
            for webView in ours { shim.register(webView: webView, in: window) }
            // The tab in front is the visible web view with the largest area.
            let visible = ours.filter { !$0.isHiddenOrHasHiddenAncestor && $0.visibleRect.width > 50 }
            if let front = visible.max(by: { $0.visibleRect.width * $0.visibleRect.height < $1.visibleRect.width * $1.visibleRect.height }),
               let tab = shim.tab(for: front) {
                shim.setActive(tab)
            }
        }
        hookDeveloperTools()
        if let main = NSApp.mainMenu, main.index(of: menuItem) < 0 {
            let windowMenu = main.items.firstIndex { $0.submenu == NSApp.windowsMenu }
            main.insertItem(menuItem, at: windowMenu ?? max(0, main.items.count - 1))
        }
    }

    // Opens the page in a new Asha tab, as a link from another app would, and
    // returns that tab's web view. Pages of the extension itself, which Asha's
    // tabs don't open, go to the shim's own window.
    private func openInAsha(_ url: URL) -> WKWebView? {
        guard ["http", "https"].contains(url.scheme ?? ""), let delegate = NSApp.delegate else { return nil }
        var before: [WKWebView] = []
        for window in NSApp.windows { if let content = window.contentView { webViews(in: content, into: &before) } }
        delegate.application?(NSApp, open: [url])
        var after: [WKWebView] = []
        for window in NSApp.windows { if let content = window.contentView { webViews(in: content, into: &after) } }
        return after.first { new in !before.contains { $0 === new } && new.configuration.webExtensionController === shim.controller }
    }

    // MARK: Developer tools

    // View › Developer Tools (Option-Command-I) opens WebKit's Web Inspector
    // for a WebKit page instead of telling how to find it; a Blink page keeps
    // Chromium's DevTools. Inspect Element and JavaScript Console go next to it.
    private func hookDeveloperTools() {
        guard !devToolsHooked, let main = NSApp.mainMenu else { return }
        for top in main.items {
            guard let menu = top.submenu,
                  let item = menu.items.first(where: { $0.keyEquivalent == "i" && $0.keyEquivalentModifierMask.contains([.command, .option]) }) else { continue }
            originalDevTools = (item.target, item.action)
            item.target = self
            item.action = #selector(developerTools(_:))
            let index = menu.index(of: item)
            let inspect = NSMenuItem(title: ashaText("Inspect Element"), action: #selector(inspectElement(_:)), keyEquivalent: "c")
            inspect.keyEquivalentModifierMask = [.command, .option]
            inspect.target = self
            let console = NSMenuItem(title: ashaText("JavaScript Console"), action: #selector(javaScriptConsole(_:)), keyEquivalent: "")
            console.target = self
            menu.insertItem(inspect, at: index + 1)
            menu.insertItem(console, at: index + 2)
            devToolsHooked = true
            return
        }
    }

    private func hasVisibleBlink(_ view: NSView) -> Bool {
        if String(describing: type(of: view)).contains("AshaBlinkView"), !view.isHiddenOrHasHiddenAncestor, view.visibleRect.width > 50 { return true }
        return view.subviews.contains { hasVisibleBlink($0) }
    }

    private var frontWebKitView: WKWebView? {
        guard let window = NSApp.keyWindow ?? NSApp.mainWindow, let content = window.contentView, !hasVisibleBlink(content) else { return nil }
        return shim.activeTab(in: window)?.webView
    }

    private func runOriginal(_ sender: Any?) {
        if let action = originalDevTools.action { NSApp.sendAction(action, to: originalDevTools.target, from: sender) }
    }

    @objc private func developerTools(_ sender: Any?) {
        if let webView = frontWebKitView, AshaDevTools.perform(.show, on: webView) { return }
        runOriginal(sender)
    }

    @objc private func inspectElement(_ sender: Any?) {
        if let webView = frontWebKitView, AshaDevTools.perform(.toggleElementSelection, on: webView) { return }
        runOriginal(sender)
    }

    @objc private func javaScriptConsole(_ sender: Any?) {
        if let webView = frontWebKitView, AshaDevTools.perform(.showConsole, on: webView) { return }
        runOriginal(sender)
    }

    // MARK: Extensions added while Asha runs

    private func savedChanged() {
        let now = Set(Self.saved)
        guard now != known else { return }
        let added = now.subtracting(known)
        known = now
        if now.isEmpty {
            // AshaExtensions removed everything; the copies loaded here go too.
            for context in reloaded.values { try? shim.controller.unload(context) }
            reloaded.removeAll()
            return
        }
        guard let script = Self.script else { return }
        for path in added {
            let folder = URL(fileURLWithPath: path)
            guard (try? AshaExtShim.patch(folder: folder, shimScript: script)) == true else { continue }
            Task { await self.reload(folder: folder) }
        }
    }

    // WebKit read the extension before it was patched: load it again.
    private func reload(folder: URL) async {
        guard let fresh = try? await WKWebExtension(resourceBaseURL: folder) else { return }
        let controller = shim.controller
        if let old = controller.extensionContexts.first(where: { context in
            !reloaded.values.contains { $0 === context }
                && context.webExtension.displayName == fresh.displayName
                && context.webExtension.version == fresh.version
        }) {
            try? controller.unload(old)
        }
        let context = WKWebExtensionContext(for: fresh)
        for permission in fresh.requestedPermissions { context.setPermissionStatus(.grantedExplicitly, for: permission) }
        for pattern in fresh.allRequestedMatchPatterns { context.setPermissionStatus(.grantedExplicitly, for: pattern) }
        context.isInspectable = true
        do {
            try controller.load(context)
            reloaded[folder.path] = context
            for tab in shim.tabs { context.didOpenTab(tab) }
        } catch {
            NSLog("Asha ext-shim: reload failed %@", String(describing: error))
        }
    }

    // MARK: Notifications

    private func notify(id: String, title: String, message: String) {
        let center = UNUserNotificationCenter.current()
        let send = {
            let content = UNMutableNotificationContent()
            content.title = title
            content.body = message
            center.add(UNNotificationRequest(identifier: id, content: content, trigger: nil))
        }
        if notificationsAllowed == true { send(); return }
        center.requestAuthorization(options: [.alert, .sound]) { granted, _ in
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    self.notificationsAllowed = granted
                    if granted { send() }
                }
            }
        }
    }

    // MARK: Extensions menu

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let contexts = shim.controller.extensionContexts.sorted { ($0.webExtension.displayName ?? "") < ($1.webExtension.displayName ?? "") }
        if contexts.isEmpty {
            menu.addItem(withTitle: ashaText("No extensions"), action: nil, keyEquivalent: "")
            return
        }
        let front = shim.activeTab(in: NSApp.keyWindow ?? NSApp.mainWindow)
        for context in contexts {
            let badge = context.action(for: front)?.badgeText ?? ""
            let title = (context.webExtension.displayName ?? "?") + (badge.isEmpty ? "" : "  (\(badge))")
            let item = NSMenuItem(title: title, action: #selector(click(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = context
            item.image = context.action(for: front)?.icon(for: NSSize(width: 16, height: 16))
            item.isEnabled = context.action(for: front)?.isEnabled ?? true
            menu.addItem(item)
            if context.optionsPageURL != nil {
                let options = NSMenuItem(title: "    " + ashaText("Options"), action: #selector(options(_:)), keyEquivalent: "")
                options.target = self
                options.representedObject = context
                menu.addItem(options)
            }
        }
    }

    @objc private func click(_ sender: NSMenuItem) {
        guard let context = sender.representedObject as? WKWebExtensionContext else { return }
        let front = shim.activeTab(in: NSApp.keyWindow ?? NSApp.mainWindow)
        if let front { context.userGesturePerformed(in: front) }
        context.performAction(for: front)
    }

    @objc private func options(_ sender: NSMenuItem) {
        guard let context = sender.representedObject as? WKWebExtensionContext, let url = context.optionsPageURL else { return }
        _ = shim.openPage(url)
    }
}
