import AppKit
import AVFoundation
import NaturalLanguage
import WebKit

// What Asha adds on top of WKWebExtension so that Chrome extensions do their job.
//
// WKWebExtension runs the extension (background, content scripts, storage,
// declarativeNetRequest), but leaves two things to the app:
//  1. Tabs and windows. Without objects that stand for them, chrome.tabs.query
//     finds nothing, a click on the extension's button has no tab to act on,
//     and its popup is never shown.
//  2. APIs WebKit doesn't have at all (notifications, downloads, offscreen,
//     sidePanel, userScripts, tts and others). An extension that calls one of
//     them at startup dies with a TypeError before it does anything.
//
// This file does both. The JavaScript half (js/asha-shim.js) is put into the
// extension's background and pages by `patch(folder:)`; it defines the
// missing namespaces and sends their calls here through native messaging.
// Nothing in this file knows about Asha's own window code: the app (or a test)
// tells it about web views with register/unregister/setActive, or lets
// AshaExtShimAsha.swift find them.
@available(macOS 15.4, *)
@MainActor
final class AshaExtShim: NSObject, WKWebExtensionControllerDelegate {
    static let nativeAppID = "asha.ext-shim"
    nonisolated static let patchVersion = "6"

    let controller: WKWebExtensionController

    // The app's hooks. Each has a default that works without the app.
    /// Opens a page in a new tab of the app and returns its web view, or nil to
    /// let the shim open its own small window.
    var openTabHandler: ((URL) -> WKWebView?)?
    /// Shows a notification: id, title, message.
    var notificationPresenter: ((String, String, String) -> Void)?
    /// Shows an action's popup. Default: a popover under the window's top right corner.
    var popupPresenter: ((WKWebExtension.Action) -> Void)?
    /// Asks the person about permissions an extension asks for while it runs.
    /// Default: granted, as AshaExtensions grants what the manifest asks for.
    var permissionPrompt: ((WKWebExtensionContext, [String]) -> Bool)?
    var downloadsFolder: URL = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first
        ?? FileManager.default.temporaryDirectory

    /// The controller's delegate from before the shim took over. Whatever it
    /// answers itself wins, so the app can take any part back.
    weak var appDelegate: (any WKWebExtensionControllerDelegate)?

    /// What extensions did through the shim, newest last. Tests read it.
    private(set) var log: [String] = []

    private(set) var tabs: [AshaExtTab] = []
    private var windows: [ObjectIdentifier: AshaExtWindow] = [:]
    private var activeByWindow: [ObjectIdentifier: AshaExtTab] = [:]
    private var ownWindows: [NSWindow] = []
    private var ports: [String: [WKWebExtension.MessagePort]] = [:]
    private var offscreen: [String: WKWebView] = [:]
    private var sidePanelPaths: [String: String] = [:]
    private var userScripts: [String: [[String: Any]]] = [:]
    private var userScriptGeneration = 0
    private var downloadID = 0
    private let speech = AVSpeechSynthesizer()

    init(controller: WKWebExtensionController) {
        self.controller = controller
        super.init()
    }

    func note(_ line: String) {
        log.append(line)
        if log.count > 500 { log.removeFirst(100) }
        NSLog("Asha ext-shim: %@", line)
    }

    // MARK: Tabs and windows the app tells about

    @discardableResult
    func register(webView: WKWebView, in window: NSWindow?) -> AshaExtTab {
        if let tab = tabs.first(where: { $0.webView === webView }) {
            if tab.nsWindow !== window, let window { tab.nsWindow = window; _ = extWindow(for: window) }
            return tab
        }
        tabs.removeAll { $0.webView == nil }
        let tab = AshaExtTab(webView: webView, window: window, shim: self)
        tabs.append(tab)
        if let window { _ = extWindow(for: window) }
        controller.didOpenTab(tab)
        applyUserScripts(to: tab)
        if let window, activeByWindow[ObjectIdentifier(window)] == nil { setActive(tab) }
        return tab
    }

    func unregister(webView: WKWebView) {
        guard let index = tabs.firstIndex(where: { $0.webView === webView }) else { return }
        let tab = tabs.remove(at: index)
        if let window = tab.nsWindow, activeByWindow[ObjectIdentifier(window)] === tab {
            activeByWindow[ObjectIdentifier(window)] = nil
        }
        controller.didCloseTab(tab, windowIsClosing: false)
    }

    func setActive(_ tab: AshaExtTab) {
        guard let window = tab.nsWindow else { return }
        let key = ObjectIdentifier(window)
        let previous = activeByWindow[key]
        guard previous !== tab else { return }
        activeByWindow[key] = tab
        controller.didActivateTab(tab, previousActiveTab: previous)
        if let previous { controller.didDeselectTabs([previous]) }
        controller.didSelectTabs([tab])
    }

    func tab(for webView: WKWebView) -> AshaExtTab? { tabs.first { $0.webView === webView } }

    func tabs(in window: NSWindow?) -> [AshaExtTab] { tabs.filter { $0.webView != nil && $0.nsWindow === window } }

    func activeTab(in window: NSWindow?) -> AshaExtTab? {
        guard let window else { return nil }
        if let tab = activeByWindow[ObjectIdentifier(window)], tab.webView != nil { return tab }
        return tabs(in: window).first
    }

    func extWindow(for window: NSWindow?) -> AshaExtWindow? {
        guard let window else { return nil }
        let key = ObjectIdentifier(window)
        if let known = windows[key], known.window != nil { return known }
        let made = AshaExtWindow(window: window, shim: self)
        windows[key] = made
        controller.didOpenWindow(made)
        return made
    }

    func windowClosed(_ window: NSWindow) {
        let key = ObjectIdentifier(window)
        for tab in tabs where tab.nsWindow === window { controller.didCloseTab(tab, windowIsClosing: true) }
        tabs.removeAll { $0.nsWindow === window }
        activeByWindow[key] = nil
        if let known = windows.removeValue(forKey: key) { controller.didCloseWindow(known) }
    }

    private var orderedWindows: [AshaExtWindow] {
        let order = NSApp.orderedWindows
        return windows.values.filter { $0.window != nil && !tabs(in: $0.window).isEmpty }
            .sorted { (order.firstIndex(of: $0.window!) ?? .max) < (order.firstIndex(of: $1.window!) ?? .max) }
    }

    func tabChanged(_ tab: AshaExtTab, _ properties: WKWebExtension.TabChangedProperties) {
        controller.didChangeTabProperties(properties, for: tab)
        if properties.contains(.loading), tab.webView?.isLoading == true { applyUserScripts(to: tab) }
    }

    func closeTab(_ tab: AshaExtTab) {
        guard let webView = tab.webView else { return }
        unregister(webView: webView)
        if let window = webView.window, ownWindows.contains(window) { window.close() }
        else { webView.removeFromSuperview() }
        note("tabs.remove \(webView.url?.absoluteString ?? "")")
    }

    // A page in a new tab: the app's, or a small window of the shim's own.
    func openPage(_ url: URL?, active: Bool = true) -> AshaExtTab? {
        let target = url ?? URL(string: "about:blank")!
        note("tabs.create \(target.absoluteString)")
        if let webView = openTabHandler?(target) {
            let tab = register(webView: webView, in: webView.window)
            if active { setActive(tab) }
            return tab
        }
        let configuration = controller.extensionContext(for: target)?.webViewConfiguration ?? {
            let made = WKWebViewConfiguration()
            made.webExtensionController = controller
            return made
        }()
        let webView = WKWebView(frame: NSRect(x: 0, y: 0, width: 1100, height: 800), configuration: configuration)
        let window = NSWindow(contentRect: webView.frame, styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = webView
        window.title = target.host ?? "Asha"
        ownWindows.append(window)
        NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: window, queue: .main) { [weak self] note in
            MainActor.assumeIsolated {
                guard let self, let window = note.object as? NSWindow else { return }
                self.windowClosed(window)
                self.ownWindows.removeAll { $0 === window }
            }
        }
        if active { window.makeKeyAndOrderFront(nil) } else { window.orderBack(nil) }
        webView.load(URLRequest(url: target))
        let tab = register(webView: webView, in: window)
        if active { setActive(tab) }
        return tab
    }

    func resolve(_ path: String, in context: WKWebExtensionContext) -> URL {
        if let absolute = URL(string: path), absolute.scheme != nil { return absolute }
        let trimmed = path.hasPrefix("/") ? String(path.dropFirst()) : path
        return URL(string: trimmed, relativeTo: context.baseURL)?.absoluteURL ?? context.baseURL
    }

    // MARK: WKWebExtensionControllerDelegate

    func webExtensionController(_ controller: WKWebExtensionController, openWindowsFor extensionContext: WKWebExtensionContext) -> [any WKWebExtensionWindow] {
        if let answer = appDelegate?.webExtensionController?(controller, openWindowsFor: extensionContext) { return answer }
        return orderedWindows
    }

    func webExtensionController(_ controller: WKWebExtensionController, focusedWindowFor extensionContext: WKWebExtensionContext) -> (any WKWebExtensionWindow)? {
        if let answer = appDelegate?.webExtensionController?(controller, focusedWindowFor: extensionContext) { return answer }
        if let key = NSApp.keyWindow, !tabs(in: key).isEmpty { return extWindow(for: key) }
        return orderedWindows.first
    }

    func webExtensionController(_ controller: WKWebExtensionController, openNewTabUsing configuration: WKWebExtension.TabConfiguration, for extensionContext: WKWebExtensionContext, completionHandler: @escaping ((any WKWebExtensionTab)?, (any Error)?) -> Void) {
        if appDelegate?.webExtensionController?(controller, openNewTabUsing: configuration, for: extensionContext, completionHandler: completionHandler) != nil { return }
        completionHandler(openPage(configuration.url, active: configuration.shouldBeActive), nil)
    }

    func webExtensionController(_ controller: WKWebExtensionController, openNewWindowUsing configuration: WKWebExtension.WindowConfiguration, for extensionContext: WKWebExtensionContext, completionHandler: @escaping ((any WKWebExtensionWindow)?, (any Error)?) -> Void) {
        if appDelegate?.webExtensionController?(controller, openNewWindowUsing: configuration, for: extensionContext, completionHandler: completionHandler) != nil { return }
        let urls = configuration.tabURLs.isEmpty ? [URL(string: "about:blank")!] : configuration.tabURLs
        var first: AshaExtTab?
        for url in urls {
            let tab = openPage(url, active: configuration.shouldBeFocused)
            if first == nil { first = tab }
        }
        completionHandler(first.flatMap { extWindow(for: $0.nsWindow) }, nil)
    }

    func webExtensionController(_ controller: WKWebExtensionController, openOptionsPageFor extensionContext: WKWebExtensionContext, completionHandler: @escaping ((any Error)?) -> Void) {
        if appDelegate?.webExtensionController?(controller, openOptionsPageFor: extensionContext, completionHandler: completionHandler) != nil { return }
        guard let url = extensionContext.optionsPageURL else {
            completionHandler(NSError(domain: "Asha", code: 10, userInfo: [NSLocalizedDescriptionKey: "This extension has no options page."]))
            return
        }
        _ = openPage(url)
        completionHandler(nil)
    }

    func webExtensionController(_ controller: WKWebExtensionController, promptForPermissions permissions: Set<WKWebExtension.Permission>, in tab: (any WKWebExtensionTab)?, for extensionContext: WKWebExtensionContext, completionHandler: @escaping (Set<WKWebExtension.Permission>, Date?) -> Void) {
        if appDelegate?.webExtensionController?(controller, promptForPermissions: permissions, in: tab, for: extensionContext, completionHandler: completionHandler) != nil { return }
        let yes = permissionPrompt?(extensionContext, permissions.map(\.rawValue)) ?? true
        note("permissions.request \(permissions.map(\.rawValue).sorted().joined(separator: ",")) -> \(yes)")
        completionHandler(yes ? permissions : [], nil)
    }

    func webExtensionController(_ controller: WKWebExtensionController, promptForPermissionToAccess urls: Set<URL>, in tab: (any WKWebExtensionTab)?, for extensionContext: WKWebExtensionContext, completionHandler: @escaping (Set<URL>, Date?) -> Void) {
        if appDelegate?.webExtensionController?(controller, promptForPermissionToAccess: urls, in: tab, for: extensionContext, completionHandler: completionHandler) != nil { return }
        let yes = permissionPrompt?(extensionContext, urls.map(\.absoluteString)) ?? true
        completionHandler(yes ? urls : [], nil)
    }

    func webExtensionController(_ controller: WKWebExtensionController, promptForPermissionMatchPatterns matchPatterns: Set<WKWebExtension.MatchPattern>, in tab: (any WKWebExtensionTab)?, for extensionContext: WKWebExtensionContext, completionHandler: @escaping (Set<WKWebExtension.MatchPattern>, Date?) -> Void) {
        if appDelegate?.webExtensionController?(controller, promptForPermissionMatchPatterns: matchPatterns, in: tab, for: extensionContext, completionHandler: completionHandler) != nil { return }
        let yes = permissionPrompt?(extensionContext, matchPatterns.map(\.string)) ?? true
        completionHandler(yes ? matchPatterns : [], nil)
    }

    func webExtensionController(_ controller: WKWebExtensionController, presentActionPopup action: WKWebExtension.Action, for context: WKWebExtensionContext, completionHandler: @escaping ((any Error)?) -> Void) {
        if appDelegate?.webExtensionController?(controller, presentActionPopup: action, for: context, completionHandler: completionHandler) != nil { return }
        note("action.popup \(context.webExtension.displayName ?? "")")
        if let popupPresenter {
            popupPresenter(action)
        } else if let popover = action.popupPopover, let view = NSApp.keyWindow?.contentView ?? NSApp.mainWindow?.contentView {
            let anchor = NSRect(x: view.bounds.maxX - 60, y: view.isFlipped ? view.bounds.minY + 8 : view.bounds.maxY - 8, width: 1, height: 1)
            popover.show(relativeTo: anchor, of: view, preferredEdge: view.isFlipped ? .maxY : .minY)
        } else {
            completionHandler(NSError(domain: "Asha", code: 11, userInfo: [NSLocalizedDescriptionKey: "There is no window to show the popup in."]))
            return
        }
        completionHandler(nil)
    }

    func webExtensionController(_ controller: WKWebExtensionController, sendMessage message: Any, toApplicationWithIdentifier applicationIdentifier: String?, for extensionContext: WKWebExtensionContext, replyHandler: @escaping (Any?, (any Error)?) -> Void) {
        if applicationIdentifier != Self.nativeAppID,
           appDelegate?.webExtensionController?(controller, sendMessage: message, toApplicationWithIdentifier: applicationIdentifier, for: extensionContext, replyHandler: replyHandler) != nil { return }
        guard let call = message as? [String: Any], let ns = call["ns"] as? String, let method = call["method"] as? String else {
            replyHandler(nil, NSError(domain: "Asha", code: 12, userInfo: [NSLocalizedDescriptionKey: "Asha only answers its own shim's messages."]))
            return
        }
        let args = call["args"] as? [Any] ?? []
        Task { @MainActor in
            do { replyHandler(try await self.handle(ns: ns, method: method, args: args, context: extensionContext), nil) }
            catch { replyHandler(nil, error) }
        }
    }

    func webExtensionController(_ controller: WKWebExtensionController, connectUsing port: WKWebExtension.MessagePort, for extensionContext: WKWebExtensionContext, completionHandler: @escaping ((any Error)?) -> Void) {
        if port.applicationIdentifier != Self.nativeAppID,
           appDelegate?.webExtensionController?(controller, connectUsing: port, for: extensionContext, completionHandler: completionHandler) != nil { return }
        let key = extensionContext.uniqueIdentifier
        ports[key, default: []].append(port)
        port.disconnectHandler = { [weak self, weak port] _ in
            MainActor.assumeIsolated { self?.ports[key]?.removeAll { $0 === port } }
        }
        completionHandler(nil)
    }

    // An event for the extension's listeners (notifications.onClicked and the like).
    func emit(_ context: WKWebExtensionContext, _ ns: String, _ event: String, _ args: [Any]) {
        for port in ports[context.uniqueIdentifier] ?? [] where !port.isDisconnected {
            port.sendMessage(["ns": ns, "event": event, "args": args], completionHandler: nil)
        }
    }

    // MARK: The missing APIs

    private func fail(_ text: String) -> NSError {
        NSError(domain: "Asha", code: 20, userInfo: [NSLocalizedDescriptionKey: text])
    }

    func handle(ns: String, method: String, args: [Any], context: WKWebExtensionContext) async throws -> Any? {
        let first = args.first as? [String: Any] ?? [:]
        switch (ns, method) {
        case ("notifications", "create"):
            let id = (args.first as? String).flatMap { $0.isEmpty ? nil : $0 } ?? UUID().uuidString
            let options = (args.count > 1 ? args[1] : args.first) as? [String: Any] ?? [:]
            let title = options["title"] as? String ?? context.webExtension.displayName ?? ""
            let message = options["message"] as? String ?? ""
            note("notifications.create \(title): \(message)")
            notificationPresenter?(id, title, message)
            return id
        case ("notifications", "clear"):
            return true

        case ("downloads", "download"):
            downloadID += 1
            let id = downloadID
            let name = (first["filename"] as? String).map { ($0 as NSString).lastPathComponent }
            var data: Data?
            var suggested = name
            if let base64 = first["dataBase64"] as? String {
                data = Data(base64Encoded: base64)
            } else if let text = first["url"] as? String, let url = URL(string: text) {
                let (temporary, response) = try await URLSession.shared.download(from: url)
                data = try Data(contentsOf: temporary)
                if suggested == nil { suggested = response.suggestedFilename }
            }
            guard let data else { throw fail("Nothing to download.") }
            try FileManager.default.createDirectory(at: downloadsFolder, withIntermediateDirectories: true)
            var target = downloadsFolder.appendingPathComponent(suggested ?? "download")
            var n = 1
            while FileManager.default.fileExists(atPath: target.path) {
                let base = ((suggested ?? "download") as NSString).deletingPathExtension
                let ext = ((suggested ?? "download") as NSString).pathExtension
                target = downloadsFolder.appendingPathComponent("\(base) (\(n))" + (ext.isEmpty ? "" : ".\(ext)"))
                n += 1
            }
            try data.write(to: target)
            note("downloads.ok \(target.lastPathComponent) \(data.count)")
            emit(context, "downloads", "onChanged", [["id": id, "state": ["current": "complete"], "filename": ["current": target.path]]])
            return id

        case ("offscreen", "createDocument"):
            let key = context.uniqueIdentifier
            if offscreen[key] != nil { throw fail("Only a single offscreen document may be created.") }
            guard let path = first["url"] as? String, let configuration = context.webViewConfiguration else { throw fail("No offscreen page.") }
            let webView = WKWebView(frame: NSRect(x: 0, y: 0, width: 800, height: 600), configuration: configuration)
            offscreen[key] = webView
            let url = resolve(path, in: context)
            webView.load(URLRequest(url: url))
            note("offscreen.create \(url.path)")
            // Chrome resolves once the document has loaded.
            for _ in 0..<100 where webView.isLoading || webView.url == nil { try await Task.sleep(nanoseconds: 50_000_000) }
            return nil
        case ("offscreen", "closeDocument"):
            offscreen.removeValue(forKey: context.uniqueIdentifier)?.load(URLRequest(url: URL(string: "about:blank")!))
            return nil
        case ("offscreen", "hasDocument"):
            return offscreen[context.uniqueIdentifier] != nil
        case ("runtime", "getContexts"):
            guard let page = offscreen[context.uniqueIdentifier] else { return [] as [Any] }
            return [["contextType": "OFFSCREEN_DOCUMENT", "documentUrl": page.url?.absoluteString ?? "", "incognito": false]]

        case ("sidePanel", "setOptions"):
            if let path = first["path"] as? String { sidePanelPaths[context.uniqueIdentifier] = path }
            return nil
        case ("sidePanel", "open"):
            let manifestPath = (context.webExtension.manifest["side_panel"] as? [String: Any])?["default_path"] as? String
            guard let path = sidePanelPaths[context.uniqueIdentifier] ?? manifestPath else { throw fail("This extension has no side panel.") }
            _ = openPage(resolve(path, in: context))
            return nil

        case ("userScripts", "register"), ("userScripts", "update"):
            var list = userScripts[context.uniqueIdentifier] ?? []
            for item in (args.first as? [[String: Any]] ?? []) {
                let id = item["id"] as? String ?? UUID().uuidString
                if let index = list.firstIndex(where: { $0["id"] as? String == id }) {
                    if method == "register" { throw fail("Duplicate script ID '\(id)'.") }
                    list[index].merge(item) { $1 }
                } else if method == "register" {
                    list.append(item)
                }
            }
            userScripts[context.uniqueIdentifier] = list
            note("userScripts.\(method) \(list.count)")
            reapplyUserScripts()
            return nil
        case ("userScripts", "unregister"):
            let ids = first["ids"] as? [String]
            userScripts[context.uniqueIdentifier] = ids == nil ? [] : (userScripts[context.uniqueIdentifier] ?? []).filter { !ids!.contains($0["id"] as? String ?? "") }
            reapplyUserScripts()
            return nil
        case ("userScripts", "getScripts"):
            let ids = first["ids"] as? [String]
            return (userScripts[context.uniqueIdentifier] ?? []).filter { ids == nil || ids!.contains($0["id"] as? String ?? "") }

        case ("tts", "speak"):
            let text = args.first as? String ?? ""
            let options = args.count > 1 ? args[1] as? [String: Any] ?? [:] : [:]
            if options["enqueue"] as? Bool != true { speech.stopSpeaking(at: .immediate) }
            let utterance = AVSpeechUtterance(string: text)
            if let rate = options["rate"] as? Double { utterance.rate = Float(min(max(rate, 0.1), 10) / 2) * AVSpeechUtteranceDefaultSpeechRate * 2 }
            if let lang = options["lang"] as? String { utterance.voice = AVSpeechSynthesisVoice(language: lang) }
            speech.speak(utterance)
            note("tts.speak \(text.prefix(40))")
            return nil
        case ("tts", "stop"):
            speech.stopSpeaking(at: .immediate)
            return nil
        case ("tts", "getVoices"):
            return AVSpeechSynthesisVoice.speechVoices().map { ["voiceName": $0.name, "lang": $0.language, "remote": false] }

        case ("log", _):
            note("js.\(method) \(context.webExtension.displayName ?? ""): \(args.compactMap { $0 as? String }.joined(separator: " @ "))")
            return nil

        case ("tabCapture", _), ("desktopCapture", _):
            note("\(ns).\(method) unsupported")
            throw fail("Asha can't capture a tab's audio or video yet.")

        default:
            note("\(ns).\(method) unknown")
            throw fail("\(ns).\(method) isn't available in Asha.")
        }
    }

    // MARK: userScripts

    // Old scripts can't be taken out of a page's WKUserContentController without
    // removing Asha's own, so every script carries the generation it was added
    // in, and a page runs only the newest generation's scripts.
    private func reapplyUserScripts() {
        userScriptGeneration += 1
        for tab in tabs { tab.userScriptGeneration = -1; applyUserScripts(to: tab) }
    }

    private func applyUserScripts(to tab: AshaExtTab) {
        guard let webView = tab.webView, tab.userScriptGeneration != userScriptGeneration else { return }
        tab.userScriptGeneration = userScriptGeneration
        let generation = userScriptGeneration
        let all = userScripts.flatMap { key, list in list.map { (key, $0) } }
        guard !all.isEmpty else { return }
        for (key, script) in all {
            guard let context = controller.extensionContexts.first(where: { $0.uniqueIdentifier == key }) else { continue }
            var code = ""
            for part in script["js"] as? [[String: Any]] ?? [] {
                if let source = part["code"] as? String { code += source + "\n" }
                else if let file = part["file"] as? String, let text = try? String(contentsOf: resolve(file, in: context), encoding: .utf8) { code += text + "\n" }
            }
            let matches = script["matches"] as? [String] ?? []
            let excludes = script["excludeMatches"] as? [String] ?? []
            let runAt = script["runAt"] as? String ?? "document_idle"
            let wrapper = Self.userScriptWrapper(code: code, matches: matches, excludes: excludes, generation: generation, runAt: runAt)
            let world: WKContentWorld = (script["world"] as? String) == "MAIN" ? .page : .world(name: "asha-userscripts")
            webView.configuration.userContentController.addUserScript(WKUserScript(source: wrapper, injectionTime: .atDocumentStart, forMainFrameOnly: !(script["allFrames"] as? Bool ?? false), in: world))
        }
        note("userScripts.applied \(all.count) gen \(generation)")
    }

    static func userScriptWrapper(code: String, matches: [String], excludes: [String], generation: Int, runAt: String) -> String {
        func json(_ value: Any) -> String { String(data: (try? JSONSerialization.data(withJSONObject: value)) ?? Data("[]".utf8), encoding: .utf8) ?? "[]" }
        return """
        (() => {
          const matches = \(json(matches)), excludes = \(json(excludes)), gen = \(generation);
          const toRegExp = (p) => {
            if (p === '<all_urls>') return /^(https?|file|ftp):/;
            const m = /^(\\*|https?|file|ftp|wss?):\\/\\/([^/]*)(\\/.*)?$/.exec(p);
            if (!m) return /$^/;
            const esc = (s) => s.replace(/[.+?^${}()|[\\]\\\\]/g, '\\\\$&').replace(/\\*/g, '.*');
            const scheme = m[1] === '*' ? '(https?)' : m[1];
            const host = m[2] === '*' ? '[^/]*' : m[2].startsWith('*.') ? '([^/]*\\\\.)?' + esc(m[2].slice(2)) : esc(m[2]);
            return new RegExp('^' + scheme + '://' + host + (m[3] ? esc(m[3]) : '/') + '$');
          };
          const url = location.href;
          if (!matches.some((p) => toRegExp(p).test(url)) || excludes.some((p) => toRegExp(p).test(url))) return;
          const q = (globalThis.__ashaUserScripts ||= { gen: 0, list: [] });
          if (gen > q.gen) { q.gen = gen; q.list = []; }
          if (gen < q.gen) return;
          const run = () => { if (gen === q.gen) { try {
        \(code)
          } catch (e) { console.error('Asha userscript', e); } } };
          if (\(json([runAt]))[0] === 'document_start') setTimeout(run, 0);
          else if (document.readyState === 'loading') document.addEventListener('DOMContentLoaded', run, { once: true });
          else setTimeout(run, 0);
        })();
        """
    }

    // MARK: Putting the JavaScript half into an extension

    /// Copies asha-shim.js into an unpacked extension and loads it before the
    /// extension's own background and pages. Changes the folder in place;
    /// returns false when it was already done. The extension's own files are
    /// not changed, only its manifest.json and the <head> of its HTML pages.
    @discardableResult
    nonisolated static func patch(folder: URL, shimScript: URL) throws -> Bool {
        let fm = FileManager.default
        let shimFolder = folder.appendingPathComponent("asha-shim", isDirectory: true)
        let marker = shimFolder.appendingPathComponent("version")
        let script = try Data(contentsOf: shimScript)
        if let done = try? String(contentsOf: marker, encoding: .utf8), done == patchVersion,
           (try? Data(contentsOf: shimFolder.appendingPathComponent("asha-shim.js"))) == script { return false }
        let manifestURL = folder.appendingPathComponent("manifest.json")
        guard var manifest = try JSONSerialization.jsonObject(with: Data(contentsOf: manifestURL)) as? [String: Any] else {
            throw NSError(domain: "Asha", code: 30, userInfo: [NSLocalizedDescriptionKey: "manifest.json isn't an object."])
        }
        try fm.createDirectory(at: shimFolder, withIntermediateDirectories: true)
        try script.write(to: shimFolder.appendingPathComponent("asha-shim.js"))

        var permissions = manifest["permissions"] as? [Any] ?? []
        if !permissions.contains(where: { $0 as? String == "nativeMessaging" }) { permissions.append("nativeMessaging") }
        manifest["permissions"] = permissions

        if var background = manifest["background"] as? [String: Any] {
            // Version 1 moved the worker into asha-shim/, which broke relative
            // importScripts; put the extension's own worker back first.
            if background["service_worker"] as? String == "asha-shim/worker.js",
               let old = try? String(contentsOf: shimFolder.appendingPathComponent("worker.js"), encoding: .utf8),
               let path = old.components(separatedBy: "\"").dropLast().last {
                background["service_worker"] = String(path.drop { $0 == "/" })
            }
            if let worker = background["service_worker"] as? String {
                // The shim goes at the top of the extension's own worker file, so the
                // worker keeps its address and its relative imports still resolve.
                let file = folder.appendingPathComponent(worker.hasPrefix("/") ? String(worker.dropFirst()) : worker)
                if var code = try? String(contentsOf: file, encoding: .utf8), !code.contains("/asha-shim/asha-shim.js") {
                    let line = background["type"] as? String == "module"
                        ? "import \"/asha-shim/asha-shim.js\";\n"
                        : "importScripts(\"/asha-shim/asha-shim.js\");\n"
                    // After a "use strict" at the very start, so the worker stays strict.
                    if let directive = code.range(of: "^\\s*(['\"])use strict\\1;?", options: .regularExpression) {
                        code.insert(contentsOf: "\n" + line, at: directive.upperBound)
                    } else {
                        code = line + code
                    }
                    try code.write(to: file, atomically: true, encoding: .utf8)
                }
            } else if var scripts = background["scripts"] as? [String], scripts.first != "asha-shim/asha-shim.js" {
                scripts.insert("asha-shim/asha-shim.js", at: 0)
                background["scripts"] = scripts
            }
            manifest["background"] = background
        }
        let out = try JSONSerialization.data(withJSONObject: manifest, options: [.prettyPrinted])
        try out.write(to: manifestURL)

        // Every page of the extension: popup, options, offscreen, side panel, new tab.
        let tag = "<script src=\"/asha-shim/asha-shim.js\" data-asha-page></script>"
        let oldTag = "<script src=\"/asha-shim/asha-shim.js\"></script>"
        if let walker = fm.enumerator(at: folder, includingPropertiesForKeys: nil) {
            for case let file as URL in walker where ["html", "htm"].contains(file.pathExtension.lowercased()) {
                guard var text = try? String(contentsOf: file, encoding: .utf8), !text.contains(tag) else { continue }
                text = text.replacingOccurrences(of: oldTag, with: "")
                if let head = text.range(of: "<head[^>]*>", options: [.regularExpression, .caseInsensitive]) {
                    text.insert(contentsOf: tag, at: head.upperBound)
                } else if let html = text.range(of: "<html[^>]*>", options: [.regularExpression, .caseInsensitive]) {
                    text.insert(contentsOf: tag, at: html.upperBound)
                } else {
                    text = tag + text
                }
                try? text.write(to: file, atomically: true, encoding: .utf8)
            }
        }
        try patchVersion.write(to: marker, atomically: true, encoding: .utf8)
        return true
    }
}

// A tab as extensions see it: one web view.
@available(macOS 15.4, *)
@MainActor
final class AshaExtTab: NSObject, WKWebExtensionTab {
    weak var webView: WKWebView?
    weak var nsWindow: NSWindow?
    unowned let shim: AshaExtShim
    var userScriptGeneration = 0
    private var observations: [NSKeyValueObservation] = []

    init(webView: WKWebView, window: NSWindow?, shim: AshaExtShim) {
        self.webView = webView
        self.nsWindow = window
        self.shim = shim
        super.init()
        observations = [
            webView.observe(\.url) { [weak self] _, _ in Self.changed(self, .URL) },
            webView.observe(\.title) { [weak self] _, _ in Self.changed(self, .loading) },
            webView.observe(\.isLoading) { [weak self] _, _ in Self.changed(self, .loading) },
        ]
    }

    private nonisolated static func changed(_ tab: AshaExtTab?, _ properties: WKWebExtension.TabChangedProperties) {
        DispatchQueue.main.async { MainActor.assumeIsolated { if let tab { tab.shim.tabChanged(tab, properties) } } }
    }

    func window(for context: WKWebExtensionContext) -> (any WKWebExtensionWindow)? { shim.extWindow(for: nsWindow) }
    func indexInWindow(for context: WKWebExtensionContext) -> Int { shim.tabs(in: nsWindow).firstIndex { $0 === self } ?? 0 }
    func webView(for context: WKWebExtensionContext) -> WKWebView? { webView }
    func title(for context: WKWebExtensionContext) -> String? { webView?.title }
    func url(for context: WKWebExtensionContext) -> URL? { webView?.url }
    func isLoadingComplete(for context: WKWebExtensionContext) -> Bool { !(webView?.isLoading ?? false) }
    func isSelected(for context: WKWebExtensionContext) -> Bool { shim.activeTab(in: nsWindow) === self }
    func size(for context: WKWebExtensionContext) -> CGSize { webView?.bounds.size ?? .zero }
    func zoomFactor(for context: WKWebExtensionContext) -> Double { Double(webView?.pageZoom ?? 1) }
    func shouldGrantPermissionsOnUserGesture(for context: WKWebExtensionContext) -> Bool { true }

    func setZoomFactor(_ zoomFactor: Double, for context: WKWebExtensionContext, completionHandler: @escaping ((any Error)?) -> Void) {
        webView?.pageZoom = CGFloat(zoomFactor)
        completionHandler(nil)
    }

    func loadURL(_ url: URL, for context: WKWebExtensionContext, completionHandler: @escaping ((any Error)?) -> Void) {
        shim.note("tabs.update \(url.absoluteString)")
        webView?.load(URLRequest(url: url))
        completionHandler(nil)
    }

    func reload(fromOrigin: Bool, for context: WKWebExtensionContext, completionHandler: @escaping ((any Error)?) -> Void) {
        if fromOrigin { webView?.reloadFromOrigin() } else { webView?.reload() }
        completionHandler(nil)
    }

    func goBack(for context: WKWebExtensionContext, completionHandler: @escaping ((any Error)?) -> Void) {
        webView?.goBack()
        completionHandler(nil)
    }

    func goForward(for context: WKWebExtensionContext, completionHandler: @escaping ((any Error)?) -> Void) {
        webView?.goForward()
        completionHandler(nil)
    }

    func activate(for context: WKWebExtensionContext, completionHandler: @escaping ((any Error)?) -> Void) {
        nsWindow?.makeKeyAndOrderFront(nil)
        shim.setActive(self)
        completionHandler(nil)
    }

    func setSelected(_ selected: Bool, for context: WKWebExtensionContext, completionHandler: @escaping ((any Error)?) -> Void) {
        if selected { shim.setActive(self) }
        completionHandler(nil)
    }

    func close(for context: WKWebExtensionContext, completionHandler: @escaping ((any Error)?) -> Void) {
        shim.closeTab(self)
        completionHandler(nil)
    }

    // tabs.detectLanguage: the language the page says it is in, else the
    // language most of its text is in, as macOS recognizes it.
    func detectWebpageLocale(for context: WKWebExtensionContext, completionHandler: @escaping (Locale?, (any Error)?) -> Void) {
        guard let webView else { completionHandler(nil, NSError(domain: "Asha", code: 41)); return }
        webView.evaluateJavaScript("[document.documentElement.lang || '', (document.body ? document.body.innerText : '').slice(0, 3000)]") { result, error in
            let parts = result as? [String] ?? []
            var language = parts.first ?? ""
            if language.isEmpty, parts.count > 1, !parts[1].isEmpty {
                let recognizer = NLLanguageRecognizer()
                recognizer.processString(parts[1])
                language = recognizer.dominantLanguage?.rawValue ?? ""
            }
            completionHandler(language.isEmpty ? nil : Locale(identifier: language), language.isEmpty ? error : nil)
        }
    }

    func takeSnapshot(using configuration: WKSnapshotConfiguration, for context: WKWebExtensionContext, completionHandler: @escaping (NSImage?, (any Error)?) -> Void) {
        guard let webView else { completionHandler(nil, NSError(domain: "Asha", code: 40)); return }
        shim.note("tabs.captureVisibleTab")
        webView.takeSnapshot(with: configuration) { image, error in completionHandler(image, error) }
    }
}

// A window as extensions see it: one of the app's NSWindows.
@available(macOS 15.4, *)
@MainActor
final class AshaExtWindow: NSObject, WKWebExtensionWindow {
    weak var window: NSWindow?
    unowned let shim: AshaExtShim

    init(window: NSWindow, shim: AshaExtShim) {
        self.window = window
        self.shim = shim
    }

    func tabs(for context: WKWebExtensionContext) -> [any WKWebExtensionTab] { shim.tabs(in: window) }
    func activeTab(for context: WKWebExtensionContext) -> (any WKWebExtensionTab)? { shim.activeTab(in: window) }
    func windowType(for context: WKWebExtensionContext) -> WKWebExtension.WindowType { .normal }
    func isPrivate(for context: WKWebExtensionContext) -> Bool { false }
    func frame(for context: WKWebExtensionContext) -> CGRect { window?.frame ?? .zero }
    func screenFrame(for context: WKWebExtensionContext) -> CGRect { window?.screen?.frame ?? NSScreen.main?.frame ?? .zero }

    func windowState(for context: WKWebExtensionContext) -> WKWebExtension.WindowState {
        guard let window else { return .normal }
        if window.isMiniaturized { return .minimized }
        if window.styleMask.contains(.fullScreen) { return .fullscreen }
        return .normal
    }

    func focus(for context: WKWebExtensionContext, completionHandler: @escaping ((any Error)?) -> Void) {
        window?.makeKeyAndOrderFront(nil)
        completionHandler(nil)
    }

    func close(for context: WKWebExtensionContext, completionHandler: @escaping ((any Error)?) -> Void) {
        window?.performClose(nil)
        completionHandler(nil)
    }

    func setFrame(_ frame: CGRect, for context: WKWebExtensionContext, completionHandler: @escaping ((any Error)?) -> Void) {
        window?.setFrame(frame, display: true)
        completionHandler(nil)
    }
}
