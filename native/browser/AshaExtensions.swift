import AppKit
import CryptoKit
import WebKit

// Chrome and Firefox extensions in WebKit, through Apple's WKWebExtension.
// An extension is a folder with manifest.json, or a .crx, .xpi or .zip that is
// unpacked into Asha's own Extensions folder. They are loaded again at launch
// and run in every normal window; private windows have none.

// What extensions may know and do in a browser window.
struct AshaExtensionTabInfo: Equatable {
    var id: UUID
    var url: URL
    var title: String
    var loading: Bool
}

protocol AshaExtensionHost: AnyObject {
    var extensionWindow: NSWindow? { get }
    // Where the menu of extensions hangs from.
    var extensionAnchor: NSView? { get }
    // Where every extension opens.
    var extensionPanel: AshaExtensionPanel { get }
    func extensionShowPanel(_ show: Bool)
    var extensionTabs: [AshaExtensionTabInfo] { get }
    var extensionActiveTab: UUID? { get }
    func extensionView(of tab: UUID) -> WKWebView?
    func extensionOpen(_ url: URL?, active: Bool) -> UUID?
    func extensionLoad(_ url: URL, in tab: UUID)
    func extensionSelect(_ tab: UUID)
    func extensionClose(_ tab: UUID)
}

// A tab as extensions see it. One object for as long as the tab lives: WebKit tells tabs apart by it.
@available(macOS 15.4, *)
@MainActor
final class AshaExtensionTab: NSObject, WKWebExtensionTab {
    let id: UUID
    weak var place: AshaExtensionPlace?
    init(id: UUID, place: AshaExtensionPlace) { self.id = id; self.place = place }

    private var host: AshaExtensionHost? { place?.host }
    var info: AshaExtensionTabInfo? { host?.extensionTabs.first { $0.id == id } }

    func window(for context: WKWebExtensionContext) -> (any WKWebExtensionWindow)? { place }
    func indexInWindow(for context: WKWebExtensionContext) -> Int { host?.extensionTabs.firstIndex { $0.id == id } ?? NSNotFound }
    func webView(for context: WKWebExtensionContext) -> WKWebView? { host?.extensionView(of: id) }
    func title(for context: WKWebExtensionContext) -> String? { info?.title }
    func url(for context: WKWebExtensionContext) -> URL? { info?.url }
    func isLoadingComplete(for context: WKWebExtensionContext) -> Bool { !(info?.loading ?? false) }
    func isSelected(for context: WKWebExtensionContext) -> Bool { host?.extensionActiveTab == id }
    func isPinned(for context: WKWebExtensionContext) -> Bool { false }
    func size(for context: WKWebExtensionContext) -> CGSize { host?.extensionView(of: id)?.bounds.size ?? .zero }
    func zoomFactor(for context: WKWebExtensionContext) -> Double { Double(host?.extensionView(of: id)?.pageZoom ?? 1) }

    func setZoomFactor(_ zoomFactor: Double, for context: WKWebExtensionContext, completionHandler: @escaping ((any Error)?) -> Void) {
        host?.extensionView(of: id)?.pageZoom = CGFloat(zoomFactor)
        completionHandler(nil)
    }
    func loadURL(_ url: URL, for context: WKWebExtensionContext, completionHandler: @escaping ((any Error)?) -> Void) {
        host?.extensionLoad(url, in: id)
        completionHandler(nil)
    }
    func reload(fromOrigin: Bool, for context: WKWebExtensionContext, completionHandler: @escaping ((any Error)?) -> Void) {
        let view = host?.extensionView(of: id)
        _ = fromOrigin ? view?.reloadFromOrigin() : view?.reload()
        completionHandler(nil)
    }
    func goBack(for context: WKWebExtensionContext, completionHandler: @escaping ((any Error)?) -> Void) {
        host?.extensionView(of: id)?.goBack()
        completionHandler(nil)
    }
    func goForward(for context: WKWebExtensionContext, completionHandler: @escaping ((any Error)?) -> Void) {
        host?.extensionView(of: id)?.goForward()
        completionHandler(nil)
    }
    func activate(for context: WKWebExtensionContext, completionHandler: @escaping ((any Error)?) -> Void) {
        host?.extensionSelect(id)
        completionHandler(nil)
    }
    func close(for context: WKWebExtensionContext, completionHandler: @escaping ((any Error)?) -> Void) {
        host?.extensionClose(id)
        completionHandler(nil)
    }
}

// A browser window as extensions see it, and what they were last told about it.
@available(macOS 15.4, *)
@MainActor
final class AshaExtensionPlace: NSObject, WKWebExtensionWindow {
    weak var host: AshaExtensionHost?
    fileprivate var tabs: [UUID: AshaExtensionTab] = [:]
    fileprivate var told: [AshaExtensionTabInfo] = []
    fileprivate var toldActive: UUID?
    init(_ host: AshaExtensionHost) { self.host = host }

    fileprivate func tab(_ id: UUID) -> AshaExtensionTab {
        if let tab = tabs[id] { return tab }
        let tab = AshaExtensionTab(id: id, place: self)
        tabs[id] = tab
        return tab
    }

    func tabs(for context: WKWebExtensionContext) -> [any WKWebExtensionTab] { (host?.extensionTabs ?? []).map { tab($0.id) } }
    func activeTab(for context: WKWebExtensionContext) -> (any WKWebExtensionTab)? { host?.extensionActiveTab.map { tab($0) } }
    func windowType(for context: WKWebExtensionContext) -> WKWebExtension.WindowType { .normal }
    func windowState(for context: WKWebExtensionContext) -> WKWebExtension.WindowState {
        guard let window = host?.extensionWindow else { return .normal }
        return window.isMiniaturized ? .minimized : window.styleMask.contains(.fullScreen) ? .fullscreen : window.isZoomed ? .maximized : .normal
    }
    func isPrivate(for context: WKWebExtensionContext) -> Bool { false }
    func screenFrame(for context: WKWebExtensionContext) -> CGRect { host?.extensionWindow?.screen?.frame ?? .null }
    func frame(for context: WKWebExtensionContext) -> CGRect { host?.extensionWindow?.frame ?? .null }
    func focus(for context: WKWebExtensionContext, completionHandler: @escaping ((any Error)?) -> Void) {
        host?.extensionWindow?.makeKeyAndOrderFront(nil)
        completionHandler(nil)
    }
    func close(for context: WKWebExtensionContext, completionHandler: @escaping ((any Error)?) -> Void) {
        host?.extensionWindow?.performClose(nil)
        completionHandler(nil)
    }
}

@available(macOS 15.4, *)
@MainActor
final class AshaExtensions: NSObject, WKWebExtensionControllerDelegate {
    static let shared = AshaExtensions()
    static let changed = Notification.Name("AshaExtensionsChanged")
    private static let savedKey = "asha-extensions", offKey = "asha-extensions-off"

    let controller = WKWebExtensionController()
    private(set) var contexts: [WKWebExtensionContext] = []
    private var folders: [ObjectIdentifier: URL] = [:]
    private var places: [AshaExtensionPlace] = []
    private var pages: [AshaExtensionPage] = []

    static var folder: URL {
        // Beside chrome.css and Scripts: everything of Asha's in one folder.
        let url = AshaChromeStyles.shared.folder.appendingPathComponent("Extensions", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private var saved: [String] {
        get { UserDefaults.standard.stringArray(forKey: Self.savedKey) ?? [] }
        set { UserDefaults.standard.set(newValue, forKey: Self.savedKey) }
    }
    // Turned off, but kept with everything they remember.
    private var off: [String] {
        get { UserDefaults.standard.stringArray(forKey: Self.offKey) ?? [] }
        set { UserDefaults.standard.set(newValue, forKey: Self.offKey) }
    }
    var isEmpty: Bool { saved.isEmpty }

    override init() {
        super.init()
        controller.delegate = self
        for path in saved where !off.contains(path) {
            Task {
                do { let name = try await self.load(folder: URL(fileURLWithPath: path), asks: false); NSLog("Asha extension loaded: %@", name ?? path) }
                catch { NSLog("Asha extension failed: %@ %@", path, String(describing: error)) }
            }
        }
        NotificationCenter.default.addObserver(forName: NSWindow.didBecomeKeyNotification, object: nil, queue: .main) { [weak self] note in
            let window = note.object as? NSWindow
            MainActor.assumeIsolated {
                guard let self, let place = self.places.first(where: { $0.host?.extensionWindow === window }) else { return }
                self.controller.didFocusWindow(place)
            }
        }
    }

    func install(on configuration: WKWebViewConfiguration) {
        configuration.webExtensionController = controller
    }

    // MARK: Windows and tabs

    // Called whenever a window's tabs may have changed: extensions hear only what did.
    func update(_ host: AshaExtensionHost) {
        places.removeAll { $0.host == nil }
        let place: AshaExtensionPlace
        if let known = places.first(where: { $0.host === host }) { place = known } else {
            place = AshaExtensionPlace(host)
            places.append(place)
            controller.didOpenWindow(place)
        }
        let now = host.extensionTabs, active = host.extensionActiveTab
        guard now != place.told || active != place.toldActive else { return }
        let before = Dictionary(place.told.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let ids = Set(now.map(\.id))
        for old in place.told where !ids.contains(old.id) {
            controller.didCloseTab(place.tab(old.id), windowIsClosing: false)
            place.tabs[old.id] = nil
        }
        for tab in now where before[tab.id] == nil { controller.didOpenTab(place.tab(tab.id)) }
        if let active, active != place.toldActive {
            // What it says is about the tab it was opened on.
            if place.toldActive != nil, let owner = host.extensionPanel.owner, owner != AshaControl.owner { host.extensionShowPanel(false) }
            let last = place.toldActive.flatMap { ids.contains($0) ? place.tab($0) : nil }
            controller.didActivateTab(place.tab(active), previousActiveTab: last)
        }
        for tab in now {
            guard let old = before[tab.id], old != tab else { continue }
            var what: WKWebExtension.TabChangedProperties = []
            if old.url != tab.url { what.insert(.URL) }
            if old.title != tab.title { what.insert(.title) }
            if old.loading != tab.loading { what.insert(.loading) }
            controller.didChangeTabProperties(what, for: place.tab(tab.id))
        }
        place.told = now
        place.toldActive = active
    }

    func closed(_ host: AshaExtensionHost) {
        guard let place = places.first(where: { $0.host === host }) else { return }
        for tab in place.told { controller.didCloseTab(place.tab(tab.id), windowIsClosing: true) }
        controller.didCloseWindow(place)
        places.removeAll { $0 === place }
    }

    private var front: AshaExtensionPlace? {
        places.first { $0.host?.extensionWindow?.isKeyWindow == true } ?? places.first { $0.host?.extensionWindow?.isMainWindow == true } ?? places.first
    }

    // MARK: Adding and removing

    // A folder as it is; a package is unpacked first. Returns the extension's name, or nothing when the person changed their mind.
    @discardableResult
    func add(_ url: URL, id: String? = nil) async throws -> String? {
        var isFolder: ObjCBool = false
        FileManager.default.fileExists(atPath: url.path, isDirectory: &isFolder)
        let folder = isFolder.boolValue ? url : try Self.unpack(url)
        if let id { try? id.write(to: folder.appendingPathComponent(".asha-id"), atomically: true, encoding: .utf8) }
        // The same one again is an update: it takes the old one's place and memory.
        let old = saved.map { URL(fileURLWithPath: $0) }.filter { $0.path != folder.path && Self.identity(of: $0) == Self.identity(of: folder) }
        guard let name = try await load(folder: folder, asks: true, replacing: old) else {
            if !isFolder.boolValue { Self.discard(folder) }
            return nil
        }
        return name
    }

    // Its id in the store, or its folder's name: the extension's storage is kept under it,
    // so it must be the same at every launch.
    static func identity(of folder: URL) -> String {
        if let id = (try? String(contentsOf: folder.appendingPathComponent(".asha-id"), encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines), !id.isEmpty { return id }
        return "asha." + folder.lastPathComponent
    }

    static func address(of identity: String) -> URL? {
        var bytes = Array(SHA256.hash(data: Data(identity.utf8)).prefix(16))
        bytes[6] = bytes[6] & 0x0f | 0x40
        bytes[8] = bytes[8] & 0x3f | 0x80
        let hex = bytes.map { String(format: "%02x", $0) }.joined()
        func part(_ from: Int, _ count: Int) -> Substring { hex.dropFirst(from).prefix(count) }
        return URL(string: "webkit-extension://\(part(0, 8))-\(part(8, 4))-\(part(12, 4))-\(part(16, 4))-\(part(20, 12))")
    }

    @discardableResult
    private func load(folder: URL, asks: Bool, replacing old: [URL] = []) async throws -> String? {
        let manifest = folder.appendingPathComponent("manifest.json")
        guard FileManager.default.fileExists(atPath: manifest.path) else {
            throw NSError(domain: "Asha", code: 1, userInfo: [NSLocalizedDescriptionKey: ashaText("There is no manifest.json in it, so it isn't an extension.")])
        }
        let webExtension = try await WKWebExtension(resourceBaseURL: folder)
        let name = webExtension.displayName ?? folder.lastPathComponent
        if asks, old.isEmpty, !consent(to: webExtension, name: name) { return nil }
        let context = WKWebExtensionContext(for: webExtension)
        let identity = Self.identity(of: folder)
        context.uniqueIdentifier = identity
        if let address = Self.address(of: identity) { context.baseURL = address }
        // The person agreed to what its manifest asks for.
        for permission in webExtension.requestedPermissions { context.setPermissionStatus(.grantedExplicitly, for: permission) }
        for pattern in webExtension.allRequestedMatchPatterns { context.setPermissionStatus(.grantedExplicitly, for: pattern) }
        context.isInspectable = true
        for url in old { forget(url) }
        // Loaded twice, one would push the other out of its storage.
        for twin in contexts where twin.uniqueIdentifier == identity { unload(twin) }
        try controller.load(context)
        contexts.append(context)
        folders[ObjectIdentifier(context)] = folder
        if !saved.contains(folder.path) { saved.append(folder.path) }
        off.removeAll { $0 == folder.path }
        for error in context.errors { NSLog("Asha extension %@: %@", name, error.localizedDescription) }
        NotificationCenter.default.post(name: Self.changed, object: nil)
        return name
    }

    private func consent(to webExtension: WKWebExtension, name: String) -> Bool {
        let alert = NSAlert()
        alert.messageText = ashaText("Add %@?", name)
        var lines: [String] = []
        let sites = webExtension.allRequestedMatchPatterns
        if sites.contains(where: { $0.matchesAllHosts || $0.matchesAllURLs }) { lines.append(ashaText("It will see and change every page you open, passwords you type included.")) }
        else if !sites.isEmpty { lines.append(ashaText("It will see and change: %@", sites.compactMap(\.host).sorted().prefix(8).joined(separator: ", "))) }
        let missing = Self.missing(in: webExtension)
        if !missing.isEmpty { lines.append(ashaText("WebKit can't give it: %@. Some of it may not work.", missing.joined(separator: ", "))) }
        alert.informativeText = lines.joined(separator: "\n\n")
        if let icon = webExtension.icon(for: CGSize(width: 64, height: 64)) { alert.icon = icon }
        alert.addButton(withTitle: ashaText("Add"))
        alert.addButton(withTitle: ashaText("Cancel"))
        return alert.runModal() == .alertFirstButtonReturn
    }

    // Permissions of its manifest that WebKit has nothing behind.
    static let known: Set<String> = ["activeTab", "alarms", "clipboardWrite", "contextMenus", "cookies", "declarativeNetRequest", "declarativeNetRequestFeedback",
                                     "declarativeNetRequestWithHostAccess", "menus", "nativeMessaging", "scripting", "storage", "tabs", "unlimitedStorage", "webNavigation", "webRequest"]
    static func missing(in webExtension: WKWebExtension) -> [String] {
        let asked = webExtension.manifest["permissions"] as? [Any] ?? []
        return Array(Set(asked.compactMap { $0 as? String }.filter { !$0.contains("/") && !$0.contains("<") && !known.contains($0) })).sorted()
    }

    private func unload(_ context: WKWebExtensionContext) {
        closePanels(of: context)
        for page in pages where page.url.host == context.baseURL.host { page.window.close() }
        try? controller.unload(context)
        contexts.removeAll { $0 === context }
        folders[ObjectIdentifier(context)] = nil
    }

    // Only what Asha unpacked itself goes; the person's own folder stays where it is.
    private static func discard(_ url: URL) {
        var top = url.standardizedFileURL
        let base = folder.standardizedFileURL.path
        guard top.path.hasPrefix(base + "/") else { return }
        while top.deletingLastPathComponent().path != base { top.deleteLastPathComponent() }
        try? FileManager.default.trashItem(at: top, resultingItemURL: nil)
    }

    private func forget(_ url: URL) {
        for context in contexts where folders[ObjectIdentifier(context)]?.path == url.path { unload(context) }
        saved.removeAll { $0 == url.path }
        off.removeAll { $0 == url.path }
        Self.discard(url)
    }

    func removeAll() {
        for path in saved { forget(URL(fileURLWithPath: path)) }
        NotificationCenter.default.post(name: Self.changed, object: nil)
    }

    // MARK: The puzzle button's menu

    func showMenu(from anchor: NSView, page: URL?) {
        let menu = NSMenu()
        let tab = front.flatMap { place in place.host?.extensionActiveTab.map { place.tab($0) } }
        for context in contexts {
            let action = context.action(for: tab)
            let name = context.webExtension.displayName ?? ""
            let badge = action?.badgeText ?? ""
            let item = self.item(name, #selector(run(_:)), context)
            item.isEnabled = action?.isEnabled ?? true
            if !badge.isEmpty { item.badge = NSMenuItemBadge(string: badge) }
            item.image = action?.icon(for: CGSize(width: 18, height: 18)) ?? context.webExtension.icon(for: CGSize(width: 18, height: 18))
            item.image?.size = NSSize(width: 18, height: 18)
            menu.addItem(item)
            // With Option held, the same row leads to its settings.
            let more = self.item(name, nil, nil)
            more.isAlternate = true
            more.keyEquivalentModifierMask = .option
            more.image = item.image
            more.submenu = settings(of: context)
            menu.addItem(more)
        }
        let sleeping = saved.filter { off.contains($0) }
        if !contexts.isEmpty || !sleeping.isEmpty { menu.addItem(.separator()) }
        if !contexts.isEmpty {
            let manage = NSMenuItem(title: ashaText("Manage"), action: nil, keyEquivalent: "")
            let list = NSMenu()
            for context in contexts {
                let row = NSMenuItem(title: context.webExtension.displayName ?? "", action: nil, keyEquivalent: "")
                row.submenu = settings(of: context)
                list.addItem(row)
            }
            manage.submenu = list
            menu.addItem(manage)
        }
        for path in sleeping { menu.addItem(item(ashaText("Turn On %@", Self.name(at: path)), #selector(turnOn(_:)), path)) }
        if let page, ["chromewebstore.google.com", "chrome.google.com", "addons.mozilla.org"].contains(page.host ?? "") {
            menu.addItem(item(ashaText("Add the One on This Page"), #selector(addFromPage(_:)), page))
        }
        menu.addItem(item(ashaText("Find Extensions"), #selector(openStore(_:)), nil))
        menu.addItem(item(ashaText("Add Extension…"), #selector(addFile(_:)), nil))
        menu.autoenablesItems = false
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: anchor.isFlipped ? anchor.bounds.maxY + 6 : -6), in: anchor)
    }

    private func item(_ title: String, _ action: Selector?, _ object: Any?) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        item.representedObject = object
        return item
    }

    private func settings(of context: WKWebExtensionContext) -> NSMenu {
        let menu = NSMenu()
        if context.optionsPageURL != nil { menu.addItem(item(ashaText("Settings"), #selector(openOptions(_:)), context)) }
        menu.addItem(item(ashaText("Turn Off"), #selector(turnOff(_:)), context))
        menu.addItem(item(ashaText("Remove"), #selector(remove(_:)), context))
        let missing = Self.missing(in: context.webExtension), errors = context.errors.map(\.localizedDescription)
        if !missing.isEmpty || !errors.isEmpty { menu.addItem(item(ashaText("What Doesn't Work"), #selector(explain(_:)), context)) }
        return menu
    }

    private static func name(at path: String) -> String {
        let file = URL(fileURLWithPath: path).appendingPathComponent("manifest.json")
        let json = (try? Data(contentsOf: file)).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
        let name = json?["name"] as? String ?? ""
        // "__MSG_name__" stands for a translation; the folder says it well enough.
        return name.isEmpty || name.hasPrefix("__MSG") ? URL(fileURLWithPath: path).lastPathComponent : name
    }

    @objc private func run(_ sender: NSMenuItem) {
        guard let context = sender.representedObject as? WKWebExtensionContext else { return }
        // Chosen again, it closes.
        if let host = front?.host, host.extensionPanel.owner == context.uniqueIdentifier { host.extensionShowPanel(false); return }
        let tab = front.flatMap { place in place.host?.extensionActiveTab.map { place.tab($0) } }
        if let tab { context.userGesturePerformed(in: tab) }
        context.performAction(for: tab)
    }
    @objc private func openOptions(_ sender: NSMenuItem) {
        guard let context = sender.representedObject as? WKWebExtensionContext, let url = context.optionsPageURL else { return }
        open(url, of: context)
    }
    @objc private func turnOff(_ sender: NSMenuItem) {
        guard let context = sender.representedObject as? WKWebExtensionContext, let folder = folders[ObjectIdentifier(context)] else { return }
        off.append(folder.path)
        unload(context)
        NotificationCenter.default.post(name: Self.changed, object: nil)
    }
    @objc private func turnOn(_ sender: NSMenuItem) {
        guard let path = sender.representedObject as? String else { return }
        Task { do { try await load(folder: URL(fileURLWithPath: path), asks: false) } catch { say(ashaText("The extension wasn't added"), error.localizedDescription) } }
    }
    @objc private func remove(_ sender: NSMenuItem) {
        guard let context = sender.representedObject as? WKWebExtensionContext, let folder = folders[ObjectIdentifier(context)] else { return }
        forget(folder)
        NotificationCenter.default.post(name: Self.changed, object: nil)
    }
    @objc private func explain(_ sender: NSMenuItem) {
        guard let context = sender.representedObject as? WKWebExtensionContext else { return }
        let missing = Self.missing(in: context.webExtension)
        let lines = (missing.isEmpty ? [] : [ashaText("WebKit can't give it: %@. Some of it may not work.", missing.joined(separator: ", "))]) + context.errors.prefix(8).map(\.localizedDescription)
        say(context.webExtension.displayName ?? "", lines.joined(separator: "\n\n"))
    }
    @objc private func addFromPage(_ sender: NSMenuItem) {
        guard let page = sender.representedObject as? URL else { return }
        installFromStore(page: page, in: front?.host?.extensionWindow)
    }
    @objc private func openStore(_ sender: NSMenuItem) { _ = front?.host?.extensionOpen(URL(string: "https://chromewebstore.google.com/"), active: true) }
    @objc private func addFile(_ sender: NSMenuItem) { chooseAndAdd(in: front?.host?.extensionWindow) }

    private func say(_ title: String, _ text: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = text
        alert.runModal()
    }

    // An extension's own page needs the extension's own web view, so it gets a window.
    private func open(_ url: URL, of context: WKWebExtensionContext) {
        if let page = pages.first(where: { $0.url == url && $0.window.isVisible }) { return page.window.makeKeyAndOrderFront(nil) }
        guard let configuration = context.webViewConfiguration else { return }
        let page = AshaExtensionPage(url, title: context.webExtension.displayName ?? "", configuration: configuration) { [weak self] in self?.follow($0, of: context) }
        page.closed = { [weak self] page in self?.pages.removeAll { $0 === page } }
        pages.append(page)
    }

    private func follow(_ url: URL, of context: WKWebExtensionContext) {
        if url.scheme == context.baseURL.scheme { open(url, of: context) } else { _ = front?.host?.extensionOpen(url, active: true) }
    }

    private func closePanels(of context: WKWebExtensionContext) {
        for place in places where place.host?.extensionPanel.owner == context.uniqueIdentifier { place.host?.extensionShowPanel(false) }
    }

    // MARK: What extensions ask the browser for

    func webExtensionController(_ controller: WKWebExtensionController, openWindowsFor extensionContext: WKWebExtensionContext) -> [any WKWebExtensionWindow] {
        let first = front
        return (first.map { [$0] } ?? []) + places.filter { $0 !== first && $0.host != nil }
    }

    func webExtensionController(_ controller: WKWebExtensionController, focusedWindowFor extensionContext: WKWebExtensionContext) -> (any WKWebExtensionWindow)? { front }

    func webExtensionController(_ controller: WKWebExtensionController, openNewTabUsing configuration: WKWebExtension.TabConfiguration, for extensionContext: WKWebExtensionContext,
                                completionHandler: @escaping ((any WKWebExtensionTab)?, (any Error)?) -> Void) {
        if let url = configuration.url, url.scheme == extensionContext.baseURL.scheme { open(url, of: extensionContext); completionHandler(nil, nil); return }
        guard let place = (configuration.window as? AshaExtensionPlace) ?? front, let host = place.host, let id = host.extensionOpen(configuration.url, active: configuration.shouldBeActive) else {
            completionHandler(nil, nil); return
        }
        completionHandler(place.tab(id), nil)
    }

    func webExtensionController(_ controller: WKWebExtensionController, openNewWindowUsing configuration: WKWebExtension.WindowConfiguration, for extensionContext: WKWebExtensionContext,
                                completionHandler: @escaping ((any WKWebExtensionWindow)?, (any Error)?) -> Void) {
        // Extensions open windows for their own pages; a site opens as a tab.
        for url in configuration.tabURLs {
            if url.scheme == extensionContext.baseURL.scheme { open(url, of: extensionContext) } else { _ = front?.host?.extensionOpen(url, active: true) }
        }
        completionHandler(front, nil)
    }

    func webExtensionController(_ controller: WKWebExtensionController, openOptionsPageFor extensionContext: WKWebExtensionContext, completionHandler: @escaping ((any Error)?) -> Void) {
        if let url = extensionContext.optionsPageURL { open(url, of: extensionContext) }
        completionHandler(nil)
    }

    func webExtensionController(_ controller: WKWebExtensionController, promptForPermissions permissions: Set<WKWebExtension.Permission>, in tab: (any WKWebExtensionTab)?,
                                for extensionContext: WKWebExtensionContext, completionHandler: @escaping (Set<WKWebExtension.Permission>, Date?) -> Void) {
        completionHandler(allow(extensionContext, permissions.map(\.rawValue)) ? permissions : [], nil)
    }

    func webExtensionController(_ controller: WKWebExtensionController, promptForPermissionToAccess urls: Set<URL>, in tab: (any WKWebExtensionTab)?,
                                for extensionContext: WKWebExtensionContext, completionHandler: @escaping (Set<URL>, Date?) -> Void) {
        completionHandler(allow(extensionContext, urls.compactMap(\.host)) ? urls : [], nil)
    }

    func webExtensionController(_ controller: WKWebExtensionController, promptForPermissionMatchPatterns matchPatterns: Set<WKWebExtension.MatchPattern>, in tab: (any WKWebExtensionTab)?,
                                for extensionContext: WKWebExtensionContext, completionHandler: @escaping (Set<WKWebExtension.MatchPattern>, Date?) -> Void) {
        completionHandler(allow(extensionContext, matchPatterns.map(\.string)) ? matchPatterns : [], nil)
    }

    private func allow(_ context: WKWebExtensionContext, _ what: [String]) -> Bool {
        let alert = NSAlert()
        alert.messageText = ashaText("%@ asks for more", context.webExtension.displayName ?? "")
        alert.informativeText = Array(Set(what)).sorted().prefix(12).joined(separator: "\n")
        alert.addButton(withTitle: ashaText("Allow"))
        alert.addButton(withTitle: ashaText("Don't Allow"))
        return alert.runModal() == .alertFirstButtonReturn
    }

    func webExtensionController(_ controller: WKWebExtensionController, presentActionPopup action: WKWebExtension.Action, for context: WKWebExtensionContext,
                                completionHandler: @escaping ((any Error)?) -> Void) {
        // WebKit's own window takes any size the extension likes; the page goes to the panel instead.
        let url = action.popupWebView?.url
        action.closePopup()
        guard let url, let configuration = context.webViewConfiguration, let host = front?.host else { completionHandler(nil); return }
        host.extensionPanel.show(url, owner: context.uniqueIdentifier, name: context.webExtension.displayName ?? "",
                                 image: action.icon(for: CGSize(width: 20, height: 20)) ?? context.webExtension.icon(for: CGSize(width: 20, height: 20)),
                                 configuration: configuration) { [weak self] in self?.follow($0, of: context) }
        host.extensionShowPanel(true)
        completionHandler(nil)
    }

    // .crx has a header before its zip; unzip skips it, as it does for .xpi and .zip.
    private static func unpack(_ file: URL) throws -> URL {
        let target = folder.appendingPathComponent(file.deletingPathExtension().lastPathComponent + "-" + String(UUID().uuidString.prefix(6)), isDirectory: true)
        try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
        let unzip = Process()
        unzip.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
        unzip.arguments = ["-qq", "-o", file.path, "-d", target.path]
        unzip.standardOutput = FileHandle.nullDevice
        unzip.standardError = FileHandle.nullDevice
        try unzip.run()
        unzip.waitUntilExit()
        // A package may keep everything in one folder inside.
        let inside = (try? FileManager.default.contentsOfDirectory(at: target, includingPropertiesForKeys: nil)) ?? []
        if !FileManager.default.fileExists(atPath: target.appendingPathComponent("manifest.json").path),
           inside.count == 1, FileManager.default.fileExists(atPath: inside[0].appendingPathComponent("manifest.json").path) {
            return inside[0]
        }
        return target
    }

    // The extension's name for good, the same after an update.
    static func storeID(of page: URL) -> String? {
        if let id = page.pathComponents.last(where: { $0.count == 32 && $0.allSatisfy { ("a"..."p").contains($0) } }) { return id }
        guard let index = page.pathComponents.firstIndex(of: "addon"), index + 1 < page.pathComponents.count else { return nil }
        return "firefox." + page.pathComponents[index + 1]
    }

    // The store's download for an extension page on Chrome Web Store or
    // addons.mozilla.org; nil for any other page.
    static func storeDownload(for page: URL) async -> URL? {
        guard let host = page.host?.lowercased() else { return nil }
        if host == "chromewebstore.google.com" || host == "chrome.google.com" {
            // The extension's id is the last 32-letter part of the address.
            guard let id = page.pathComponents.last(where: { $0.count == 32 && $0.allSatisfy { ("a"..."p").contains($0) } }) else { return nil }
            return URL(string: "https://clients2.google.com/service/update2/crx?response=redirect&prodversion=150.0&acceptformat=crx2,crx3&x=id%3D\(id)%26uc")
        }
        if host == "addons.mozilla.org" {
            let parts = page.pathComponents
            guard let index = parts.firstIndex(of: "addon"), index + 1 < parts.count,
                  let api = URL(string: "https://addons.mozilla.org/api/v5/addons/addon/\(parts[index + 1])/"),
                  let (data, _) = try? await URLSession.shared.data(from: api),
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let version = json["current_version"] as? [String: Any], let file = version["file"] as? [String: Any],
                  let address = file["url"] as? String else { return nil }
            return URL(string: address)
        }
        return nil
    }

    // Downloads the extension of the store page in front into Extensions and adds it.
    func installFromStore(page: URL, in window: NSWindow?) {
        Task {
            let alert = NSAlert()
            do {
                guard let download = await Self.storeDownload(for: page) else {
                    throw NSError(domain: "Asha", code: 2, userInfo: [NSLocalizedDescriptionKey: ashaText("Open an extension's page on Chrome Web Store or addons.mozilla.org first.")])
                }
                let (temporary, response) = try await URLSession.shared.download(from: download)
                guard (response as? HTTPURLResponse)?.statusCode ?? 200 < 400 else { throw URLError(.badServerResponse) }
                let package = Self.folder.appendingPathComponent((page.pathComponents.dropLast().last ?? "extension") + (page.host?.contains("mozilla") == true ? ".xpi" : ".crx"))
                try? FileManager.default.removeItem(at: package)
                try FileManager.default.moveItem(at: temporary, to: package)
                let name = try await add(package, id: Self.storeID(of: page))
                try? FileManager.default.removeItem(at: package)
                guard let name else { return }
                alert.messageText = ashaText("%@ is added", name)
                alert.informativeText = ashaText("It works on pages you open or reload now.")
            } catch {
                alert.messageText = ashaText("The extension wasn't added")
                alert.informativeText = error.localizedDescription
            }
            if let window { await alert.beginSheetModal(for: window) } else { alert.runModal() }
        }
    }

    // Asks where the extension is, adds it, and says how it went.
    func chooseAndAdd(in window: NSWindow?) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = false
        panel.title = ashaText("Add Extension")
        panel.message = ashaText("A folder with manifest.json, or a .crx, .xpi or .zip file.")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        Task {
            let alert = NSAlert()
            do {
                guard let name = try await add(url) else { return }
                alert.messageText = ashaText("%@ is added", name)
                alert.informativeText = ashaText("It works on pages you open or reload now.")
            } catch {
                alert.messageText = ashaText("The extension wasn't added")
                alert.informativeText = error.localizedDescription
            }
            if let window { await alert.beginSheetModal(for: window) } else { alert.runModal() }
        }
    }
}

// What a web page of an extension may ask of the browser.
@MainActor
final class AshaExtensionWeb: NSObject, WKNavigationDelegate, WKUIDelegate {
    var openLink: ((URL) -> Void)?
    var loaded: (() -> Void)?
    var closed: (() -> Void)?

    // Sites linked from the page open in the browser.
    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        if navigationAction.targetFrame?.isMainFrame ?? false, let target = navigationAction.request.url, ["http", "https"].contains(target.scheme ?? "") {
            openLink?(target)
            decisionHandler(.cancel); return
        }
        decisionHandler(.allow)
    }
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { loaded?() }
    func webViewDidClose(_ webView: WKWebView) { closed?() }

    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if let target = navigationAction.request.url { openLink?(target) }
        return nil
    }

    func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping () -> Void) {
        let alert = NSAlert()
        alert.messageText = message
        alert.runModal()
        completionHandler()
    }
    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (Bool) -> Void) {
        let alert = NSAlert()
        alert.messageText = message
        alert.addButton(withTitle: "OK")
        alert.addButton(withTitle: ashaText("Cancel"))
        completionHandler(alert.runModal() == .alertFirstButtonReturn)
    }
    func webView(_ webView: WKWebView, runOpenPanelWith parameters: WKOpenPanelParameters, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping ([URL]?) -> Void) {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = parameters.allowsMultipleSelection
        panel.canChooseDirectories = parameters.allowsDirectories
        completionHandler(panel.runModal() == .OK ? panel.urls : nil)
    }
}

// The one place where every extension opens: beside the player, always the same width
// and the full height, whatever size the extension asked for.
@MainActor
final class AshaExtensionPanel: AshaGlassView {
    static let width: CGFloat = 360

    private let icon = NSImageView(), title = NSTextField(labelWithString: "")
    private let closeButton = NSButton()
    private let body = NSView()
    private let web = AshaExtensionWeb()
    private var view: WKWebView?
    // Whose page it shows.
    private(set) var owner: String?
    var onClose: (() -> Void)?

    override init(frame: NSRect) {
        super.init(frame: frame)
        material = .sidebar
        blendingMode = .withinWindow
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        layer?.masksToBounds = true
        title.font = .systemFont(ofSize: 13, weight: .semibold)
        title.lineBreakMode = .byTruncatingTail
        title.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        closeButton.isBordered = false
        closeButton.imagePosition = .imageOnly
        closeButton.image = NSImage(systemSymbolName: "xmark", accessibilityDescription: ashaText("Close"))
        closeButton.toolTip = ashaText("Close")
        closeButton.target = self
        closeButton.action = #selector(close)
        body.wantsLayer = true
        body.layer?.cornerRadius = 12
        body.layer?.cornerCurve = .continuous
        body.layer?.masksToBounds = true
        for view in [icon, title, closeButton, body] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        // The content keeps its width while the panel slides open.
        NSLayoutConstraint.activate([
            icon.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14),
            icon.topAnchor.constraint(equalTo: topAnchor, constant: 12),
            icon.widthAnchor.constraint(equalToConstant: 20), icon.heightAnchor.constraint(equalToConstant: 20),
            title.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 8),
            title.centerYAnchor.constraint(equalTo: icon.centerYAnchor),
            title.trailingAnchor.constraint(lessThanOrEqualTo: closeButton.leadingAnchor, constant: -8),
            closeButton.centerYAnchor.constraint(equalTo: icon.centerYAnchor),
            closeButton.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Self.width - 36),
            closeButton.widthAnchor.constraint(equalToConstant: 24), closeButton.heightAnchor.constraint(equalToConstant: 24),
            body.topAnchor.constraint(equalTo: icon.bottomAnchor, constant: 10),
            body.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            body.widthAnchor.constraint(equalToConstant: Self.width - 16),
            body.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -8)
        ])
        web.loaded = { [weak self] in
            self?.fit()
            // Many draw themselves after loading.
            for delay in [0.3, 1.2] { DispatchQueue.main.asyncAfter(deadline: .now() + delay) { self?.fit() } }
        }
        web.closed = { [weak self] in self?.onClose?() }
    }
    required init?(coder: NSCoder) { fatalError() }

    func apply(_ palette: AshaPalette) {
        title.textColor = palette.text
        closeButton.contentTintColor = palette.secondary
    }

    func show(_ url: URL, owner: String, name: String, image: NSImage?, configuration: WKWebViewConfiguration, openLink: @escaping (URL) -> Void) {
        clear()
        self.owner = owner
        title.stringValue = name
        icon.image = image
        web.openLink = openLink
        let view = WKWebView(frame: body.bounds, configuration: configuration)
        view.translatesAutoresizingMaskIntoConstraints = false
        if #available(macOS 13.3, *) { view.isInspectable = true }
        view.navigationDelegate = web
        view.uiDelegate = web
        body.addSubview(view)
        NSLayoutConstraint.activate([
            view.topAnchor.constraint(equalTo: body.topAnchor), view.bottomAnchor.constraint(equalTo: body.bottomAnchor),
            view.leadingAnchor.constraint(equalTo: body.leadingAnchor), view.trailingAnchor.constraint(equalTo: body.trailingAnchor)
        ])
        self.view = view
        if url.isFileURL { view.loadFileURL(url, allowingReadAccessTo: url.deletingLastPathComponent()) } else { view.load(URLRequest(url: url)) }
        window?.makeFirstResponder(view)
    }

    // For Asha's own page in it.
    func tell(_ script: String) { view?.evaluateJavaScript(script) { _, _ in } }

    func clear() {
        view?.stopLoading()
        view?.removeFromSuperview()
        view = nil
        owner = nil
    }

    // Wider than the panel is drawn smaller; narrower stands in the middle.
    private func fit() {
        guard let view, owner != AshaControl.owner else { return }
        view.evaluateJavaScript("""
        (() => {
          const root = document.documentElement, body = document.body;
          if (!body) return 1;
          if (root.scrollWidth > innerWidth + 1) return innerWidth / root.scrollWidth;
          if (body.offsetWidth && body.offsetWidth < innerWidth - 1) { body.style.marginLeft = "auto"; body.style.marginRight = "auto"; }
          return 1;
        })()
        """) { [weak self, weak view] result, _ in
            guard let view, self?.view === view, let scale = result as? Double, scale < 0.995 else { return }
            view.pageZoom = max(0.45, view.pageZoom * CGFloat(scale))
        }
    }

    @objc private func close() { onClose?() }
}

// A page of an extension, such as its settings, in a window of its own.
@available(macOS 15.4, *)
@MainActor
final class AshaExtensionPage: NSObject, NSWindowDelegate {
    let url: URL
    let window: NSWindow
    private let view: WKWebView
    private let web = AshaExtensionWeb()
    var closed: ((AshaExtensionPage) -> Void)?

    init(_ url: URL, title: String, configuration: WKWebViewConfiguration, openLink: @escaping (URL) -> Void) {
        self.url = url
        view = WKWebView(frame: NSRect(x: 0, y: 0, width: 900, height: 680), configuration: configuration)
        window = NSWindow(contentRect: view.frame, styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: false)
        super.init()
        window.title = title
        window.isReleasedWhenClosed = false
        window.contentView = view
        window.delegate = self
        view.isInspectable = true
        web.openLink = openLink
        web.closed = { [weak self] in self?.window.close() }
        view.navigationDelegate = web
        view.uiDelegate = web
        view.load(URLRequest(url: url))
        window.center()
        window.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) { closed?(self) }
}
