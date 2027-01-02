import AppKit
import WebKit

// Runs each of the 20 extensions in WebKit and checks that it did its job on a
// page, not only that it loaded. Two modes:
//   baseline  WKWebExtension as Asha uses it today (no tabs, no popups, no shim)
//   shim      the same plus native/browser/ext-shim
// Usage: runner <mode> <extensions-folder> <list.tsv> <shim.js> <probe-folder> <out-folder> [only-key]
// One JSON line per extension goes to <out-folder>/results-<mode>.jsonl.

let args = CommandLine.arguments
guard args.count >= 7 else {
    FileHandle.standardError.write("usage: runner <baseline|shim> <extensions> <list.tsv> <shim.js> <probe> <out> [key]\n".data(using: .utf8)!)
    exit(2)
}

let fixtures = "http://127.0.0.1:8765"

struct Spec {
    let key: String
    let id: String
    let name: String
}

@available(macOS 15.4, *)
@MainActor
final class Env {
    let mode: String
    let controller: WKWebExtensionController
    let context: WKWebExtensionContext?
    let shim: AshaExtShim?
    let window: NSWindow
    let webView: WKWebView
    let popupWindow: NSWindow
    var popup: WKWebExtension.Action?

    init(mode: String, controller: WKWebExtensionController, context: WKWebExtensionContext?, shim: AshaExtShim?) {
        self.mode = mode
        self.controller = controller
        self.context = context
        self.shim = shim
        let configuration = WKWebViewConfiguration()
        configuration.webExtensionController = controller
        // Pages and the extension's chrome.cookies must see the same cookies,
        // as in Asha, where both use the default store.
        configuration.websiteDataStore = controller.configuration.defaultWebsiteDataStore
        configuration.applicationNameForUserAgent = "Version/18.4 Safari/605.1.15"
        configuration.mediaTypesRequiringUserActionForPlayback = []
        webView = WKWebView(frame: NSRect(x: 0, y: 0, width: 1280, height: 860), configuration: configuration)
        window = NSWindow(contentRect: webView.frame, styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = webView
        window.title = "Asha extension test"
        window.makeKeyAndOrderFront(nil)
        popupWindow = NSWindow(contentRect: NSRect(x: 900, y: 100, width: 420, height: 640), styleMask: [.titled], backing: .buffered, defer: false)
        popupWindow.isReleasedWhenClosed = false
        if let shim {
            shim.register(webView: webView, in: window)
            shim.popupPresenter = { [weak self] action in
                guard let self else { return }
                self.popup = action
                if let popupView = action.popupWebView {
                    popupView.frame = self.popupWindow.contentView?.bounds ?? popupView.frame
                    self.popupWindow.contentView = popupView
                    self.popupWindow.orderFront(nil)
                }
            }
        }
    }

    func close() {
        if let shim { shim.windowClosed(window) }
        popup?.closePopup()
        window.close()
        popupWindow.close()
    }

    func sleep(_ seconds: Double) async { try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000)) }

    func load(_ address: String) async {
        let url = URL(string: address.hasPrefix("http") ? address : fixtures + address)!
        for attempt in 0..<2 {
            webView.load(URLRequest(url: url))
            // Wait until this page, not the one before it, has loaded.
            for _ in 0..<80 {
                await sleep(0.25)
                if !webView.isLoading, webView.url?.host == url.host, webView.url?.path == url.path { return }
            }
            if attempt == 0 { print("reloading \(url.absoluteString) (url now \(webView.url?.absoluteString ?? "none"))") }
        }
    }

    // Runs an expression that returns {ok, detail} in a web view.
    func check(_ expression: String, in view: WKWebView? = nil) async -> (Bool, String) {
        let js = "(() => { try { const r = (() => { \(expression) })(); return JSON.stringify(r || {ok:false, detail:'no result'}); } catch (e) { return JSON.stringify({ok:false, detail:'error: ' + e}); } })()"
        guard let text = try? await (view ?? webView).evaluateJavaScript(js) as? String,
              let object = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any] else { return (false, "page didn't answer") }
        return (object["ok"] as? Bool ?? false, "\(object["detail"] ?? "")")
    }

    func waitFor(_ expression: String, seconds: Double, in view: WKWebView? = nil) async -> (Bool, String) {
        var last = (false, "")
        let end = Date().addingTimeInterval(seconds)
        repeat {
            last = await check(expression, in: view)
            if last.0 { return last }
            await sleep(0.5)
        } while Date() < end
        return last
    }

    var tab: AshaExtTab? { shim?.tab(for: webView) }

    // A click on the extension's button, as Asha's Extensions menu does it:
    // the click is a user gesture, which grants activeTab for this tab.
    func clickButton() {
        guard let context else { return }
        if let tab { context.userGesturePerformed(in: tab) }
        context.performAction(for: tab)
    }

    var openedTabs: [WKWebView] {
        (shim?.tabs ?? []).compactMap(\.webView).filter { $0 !== webView }
    }

    var log: [String] { shim?.log ?? [] }

    func badge() -> String {
        guard let context else { return "" }
        let perTab = context.action(for: tab)?.badgeText ?? ""
        return perTab.isEmpty ? (context.action(for: nil)?.badgeText ?? "") : perTab
    }
}

@available(macOS 15.4, *)
@MainActor
func runTest(_ key: String, _ env: Env) async -> (Bool, String) {
    let adCheck = "return { ok: window.adState === 'blocked', detail: 'ad script ' + window.adState };"
    switch key {
    case "control":
        await env.load("/ads.html")
        return await env.waitFor("return { ok: window.adState === 'loaded', detail: 'ad script ' + window.adState };", seconds: 15)

    case "ubol", "adguard", "abp", "ghostery":
        await env.load("/ads.html")
        var result = await env.waitFor("if (window.adState === 'pending') return {ok:false, detail:'pending'}; " + adCheck, seconds: 12)
        if !result.0 {
            // Rule sets can take a moment after the first start.
            await env.sleep(6)
            await env.load("/ads.html")
            result = await env.waitFor("if (window.adState === 'pending') return {ok:false, detail:'pending'}; " + adCheck, seconds: 12)
        }
        return result

    case "ubo":
        // Full uBlock Origin: network blocking and element hiding, told apart.
        await env.load("/ads.html")
        await env.sleep(8)
        await env.load("/ads.html")
        return await env.waitFor("""
            if (window.adState === 'pending') return {ok:false, detail:'pending'};
            const slot = document.getElementById('ad-slot'); const hidden = !slot || getComputedStyle(slot).display === 'none';
            return { ok: window.adState === 'blocked', detail: 'ad script ' + window.adState + ', ad element hidden ' + hidden };
            """, seconds: 15)

    case "darkreader":
        await env.load("/plain.html")
        return await env.waitFor("""
            const bg = (e) => getComputedStyle(e).backgroundColor;
            const lum = (c) => { const m = c.match(/[\\d.]+/g) || []; if (m.length >= 4 && +m[3] === 0) return null; return (0.2126*m[0] + 0.7152*m[1] + 0.0722*m[2]) / 255; };
            const l = lum(bg(document.body)) ?? lum(bg(document.documentElement)) ?? 1;
            return { ok: !!document.querySelector('style.darkreader') && l < 0.4, detail: 'background ' + bg(document.body) + ', darkreader styles ' + document.querySelectorAll('style.darkreader').length };
            """, seconds: 15)

    case "react":
        await env.load("/react.html")
        return await env.waitFor("const h = window.__REACT_DEVTOOLS_GLOBAL_HOOK__; return { ok: !!h && !!h.renderers && h.renderers.size > 0, detail: h ? 'hook, renderers ' + (h.renderers ? h.renderers.size : '-') : 'no hook' };", seconds: 15)

    case "devtools":
        // React DevTools' panel in WebKit's Web Inspector, opened as Asha's
        // Developer Tools menu opens it.
        await env.load("/react.html")
        _ = await env.waitFor("return { ok: !!window.__REACT_DEVTOOLS_GLOBAL_HOOK__, detail: '' };", seconds: 10)
        let available = AshaDevTools.isAvailable(for: env.webView)
        let windowsBefore = NSApp.windows.filter(\.isVisible).count
        let opened = AshaDevTools.perform(.show, on: env.webView)
        var visibleAt = -1.0
        let start = Date()
        while Date().timeIntervalSince(start) < 25 {
            if visibleAt < 0, AshaDevTools.isVisible(for: env.webView) { visibleAt = Date().timeIntervalSince(start) }
            let lines = env.log.filter { $0.hasPrefix("js.devtools") }
            if lines.contains(where: { $0.contains("panel created") }) { return (true, "inspector opened; " + lines.joined(separator: "; ")) }
            await env.sleep(0.5)
        }
        let windowsAfter = NSApp.windows.filter(\.isVisible).count
        let lines = env.log.filter { $0.hasPrefix("js.devtools") }
        return (false, "inspector available \(available), opened \(opened), visible after \(visibleAt < 0 ? "never" : String(format: "%.1fs", visibleAt)), windows \(windowsBefore)->\(windowsAfter); " + (lines.isEmpty ? "React's DevTools page never loaded" : lines.joined(separator: "; ")))

    case "vue":
        await env.load("/vue.html")
        return await env.waitFor("const h = window.__VUE_DEVTOOLS_GLOBAL_HOOK__; return { ok: !!h, detail: h ? 'hook: ' + Object.keys(h).slice(0, 6).join(',') : 'no hook' };", seconds: 15)

    case "redux":
        await env.load("/redux.html")
        return await env.waitFor("return { ok: typeof window.__REDUX_DEVTOOLS_EXTENSION__ === 'function' || typeof window.__REDUX_DEVTOOLS_EXTENSION_COMPOSE__ === 'function', detail: typeof window.__REDUX_DEVTOOLS_EXTENSION__ };", seconds: 15)

    case "jsonformatter":
        await env.load("/data.json")
        return await env.waitFor("""
            const b = document.body; if (!b) return {ok:false, detail:'no body'};
            const plain = b.children.length === 1 && b.firstElementChild.tagName === 'PRE' && !document.querySelector('style, link[rel=stylesheet]');
            return { ok: !plain, detail: b.innerHTML.slice(0, 160) };
            """, seconds: 12)

    case "vsc":
        await env.load("/video.html")
        return await env.waitFor("return { ok: !!document.querySelector('.vsc-controller, vsc-controller'), detail: document.body.innerHTML.slice(0, 160) };", seconds: 15)

    case "idcac":
        await env.load("/cookies.html")
        return await env.waitFor("""
            const hidden = (id) => { const e = document.getElementById(id); if (!e) return true; const s = getComputedStyle(e); return s.display === 'none' || s.visibility === 'hidden' || +s.opacity === 0 || e.getBoundingClientRect().height === 0; };
            const a = hidden('cookie-law-info-bar'), b = hidden('cookie-notice');
            return { ok: a || b, detail: 'cookie-law-info-bar hidden ' + a + ', cookie-notice hidden ' + b };
            """, seconds: 15)

    case "wappalyzer":
        await env.load("/wordpress.html")
        let end = Date().addingTimeInterval(25)
        while Date() < end {
            let badge = env.badge()
            if !badge.isEmpty && badge != "0" { return (true, "badge \(badge)") }
            await env.sleep(0.5)
        }
        return (false, "no badge")

    case "pip":
        await env.load("/video.html")
        await env.sleep(2)
        env.clickButton()
        return await env.waitFor("const v = document.querySelector('video'); return { ok: !!document.pictureInPictureElement || (v && v.hasAttribute('__pip__')), detail: 'pip ' + !!document.pictureInPictureElement + ', marked ' + (v && v.hasAttribute('__pip__')) };", seconds: 12)

    case "gofullpage":
        await env.load("/long.html")
        env.clickButton()
        let end = Date().addingTimeInterval(40)
        while Date() < end {
            if let page = env.openedTabs.first(where: { $0.url?.scheme?.contains("extension") == true }) {
                let shots = env.log.filter { $0 == "tabs.captureVisibleTab" }.count
                let image = await env.waitFor("const i = [...document.querySelectorAll('img, canvas')].find(e => (e.naturalWidth || e.width) > 100); return { ok: !!i, detail: 'images ' + document.querySelectorAll('img, canvas').length };", seconds: 15, in: page)
                return (image.0 && shots > 0, "opened \(page.url?.lastPathComponent ?? ""), captures \(shots), \(image.1)")
            }
            await env.sleep(0.5)
        }
        return (false, "no capture page opened; captures \(env.log.filter { $0 == "tabs.captureVisibleTab" }.count)")

    case "onetab":
        await env.load("/plain.html")
        env.clickButton()
        let end = Date().addingTimeInterval(20)
        while Date() < end {
            if let page = env.openedTabs.first(where: { $0.url?.scheme?.contains("extension") == true }) {
                return await env.waitFor("return { ok: document.body.innerText.includes('Asha plain page') || document.body.innerHTML.includes('127.0.0.1'), detail: document.body.innerText.slice(0, 120) };", seconds: 12, in: page)
            }
            await env.sleep(0.5)
        }
        return (false, "no OneTab page opened")

    case "cookieeditor":
        await env.load("/plain.html")
        env.clickButton()
        let end = Date().addingTimeInterval(10)
        while Date() < end && env.popup?.popupWebView == nil { await env.sleep(0.3) }
        guard let popup = env.popup?.popupWebView else { return (false, "popup wasn't shown") }
        // Cookie-Editor asks for access to the site first, as in Chrome: press "This site".
        _ = await env.waitFor("""
            const b = [...document.querySelectorAll('button, a, [role=button]')].find(e => /^\\s*this site\\s*$/i.test(e.textContent));
            if (b) b.click();
            return { ok: !!b || document.body.innerText.includes('asha_test'), detail: b ? 'pressed This site' : 'no request button' };
            """, seconds: 6, in: popup)
        return await env.waitFor("return { ok: document.body.innerText.includes('asha_test'), detail: document.body.innerText.replace(/\\s+/g, ' ').slice(0, 300) };", seconds: 12, in: popup)

    case "tampermonkey":
        await env.load("/hello.user.js")
        let end = Date().addingTimeInterval(20)
        var install: WKWebView?
        while Date() < end && install == nil {
            install = env.openedTabs.first(where: { $0.url?.scheme?.contains("extension") == true })
                ?? (env.webView.url?.scheme?.contains("extension") == true ? env.webView : nil)
            if install == nil { await env.sleep(0.5) }
        }
        guard let install else { return (false, "no install page for the userscript") }
        _ = await env.waitFor("""
            const b = [...document.querySelectorAll('button, input[type=button], input[type=submit], .button')].find(e => /install|установ/i.test(e.value || e.textContent));
            if (b) b.click();
            return { ok: !!b, detail: b ? 'clicked' : 'no install button' };
            """, seconds: 12, in: install)
        await env.sleep(3)
        await env.load("/plain.html")
        return await env.waitFor("return { ok: document.documentElement.getAttribute('data-asha-userscript') === 'ran', detail: 'userscript ' + document.documentElement.getAttribute('data-asha-userscript') };", seconds: 10)

    case "volumemaster":
        await env.load("/video.html")
        await env.sleep(2)
        env.clickButton()
        let end = Date().addingTimeInterval(10)
        while Date() < end && env.popup?.popupWebView == nil { await env.sleep(0.3) }
        guard let popup = env.popup?.popupWebView else { return (false, "popup wasn't shown") }
        _ = await env.waitFor("""
            const r = document.querySelector('input[type=range]');
            if (r) { r.value = r.max || 600; r.dispatchEvent(new Event('input', {bubbles:true})); r.dispatchEvent(new Event('change', {bubbles:true})); }
            return { ok: !!r, detail: r ? 'slider set' : 'no slider' };
            """, seconds: 8, in: popup)
        await env.sleep(4)
        let captured = env.log.contains { $0.hasPrefix("tabCapture") && !$0.contains("unsupported") }
        return (captured, captured ? "tab audio captured" : "tab audio not captured: \(env.log.filter { $0.contains("Capture") || $0.contains("offscreen") }.joined(separator: "; "))")

    case "ryd":
        await env.load("https://www.youtube.com/watch?v=dQw4w9WgXcQ")
        return await env.waitFor("""
            const els = [...document.querySelectorAll('#segmented-dislike-button, dislike-button-view-model, #dislike-button, .ryd-tooltip')];
            const t = els.map(e => e.innerText.trim()).join(' | ');
            return { ok: els.some(e => /\\d/.test(e.innerText)), detail: els.length ? 'dislike: ' + t.slice(0, 60) : 'no dislike button on the page' };
            """, seconds: 35)

    case "gtranslate":
        await env.load("/translate.html")
        await env.sleep(2)
        return await env.waitFor("""
            const p = document.getElementById('t'); const r = document.createRange(); r.selectNodeContents(p);
            const s = getSelection(); s.removeAllRanges(); s.addRange(r);
            const b = p.getBoundingClientRect();
            for (const type of ['mousedown', 'mouseup', 'click']) p.dispatchEvent(new MouseEvent(type, { bubbles: true, clientX: b.right - 5, clientY: b.bottom - 5 }));
            const bubble = document.querySelector('#gtx-trans, [id^=gtx-], .gtx-bubble, [class*=gtx]');
            return { ok: !!bubble, detail: bubble ? 'translate button shown' : 'no translate button' };
            """, seconds: 10)

    default:
        return (false, "no test for \(key)")
    }
}

@available(macOS 15.4, *)
@MainActor
func grantAll(_ context: WKWebExtensionContext) {
    for permission in context.webExtension.requestedPermissions { context.setPermissionStatus(.grantedExplicitly, for: permission) }
    for pattern in context.webExtension.allRequestedMatchPatterns { context.setPermissionStatus(.grantedExplicitly, for: pattern) }
}

@available(macOS 15.4, *)
@MainActor
func copyFresh(_ source: URL, to target: URL) throws {
    let fm = FileManager.default
    try? fm.removeItem(at: target)
    try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
    try fm.copyItem(at: source, to: target)
}

@available(macOS 15.4, *)
@MainActor
func run() async {
    let mode = args[1]
    let extensions = URL(fileURLWithPath: args[2])
    let list = (try? String(contentsOfFile: args[3], encoding: .utf8)) ?? ""
    let shimScript = URL(fileURLWithPath: args[4])
    let probe = URL(fileURLWithPath: args[5])
    let out = URL(fileURLWithPath: args[6])
    let only = args.count > 7 ? args[7] : nil
    let work = FileManager.default.temporaryDirectory.appendingPathComponent("asha-ext-\(mode)")
    try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)

    let specs: [Spec] = [Spec(key: "control", id: "", name: "Control: no extension")] + list.split(separator: "\n").compactMap { line in
        let parts = line.split(separator: "\t").map(String.init)
        guard parts.count >= 3, !line.hasPrefix("#") else { return nil }
        return Spec(key: parts[0], id: parts[1], name: parts[2])
    }

    // Which chrome.* APIs this WebKit has, seen from an extension page.
    if only == nil || only == "probe" {
        do {
            let folder = work.appendingPathComponent("probe")
            try copyFresh(probe, to: folder)
            if mode == "shim" { try AshaExtShim.patch(folder: folder, shimScript: shimScript) }
            let controller = WKWebExtensionController(configuration: .nonPersistent())
            let shim = mode == "shim" ? AshaExtShim(controller: controller) : nil
            controller.delegate = shim
            let context = WKWebExtensionContext(for: try await WKWebExtension(resourceBaseURL: folder))
            grantAll(context)
            try controller.load(context)
            if let configuration = context.webViewConfiguration {
                let view = WKWebView(frame: NSRect(x: 0, y: 0, width: 400, height: 300), configuration: configuration)
                view.load(URLRequest(url: context.baseURL.appendingPathComponent("probe.html")))
                for _ in 0..<40 where view.isLoading || view.url == nil { try? await Task.sleep(nanoseconds: 100_000_000) }
                try? await Task.sleep(nanoseconds: 500_000_000)
                let surface = (try? await view.evaluateJavaScript("window.ashaSurface()") as? String) ?? "{}"
                try surface.write(to: out.appendingPathComponent("surface-\(mode).json"), atomically: true, encoding: .utf8)
                print("probe: \(surface.count) bytes")
            }
            try? controller.unload(context)
        } catch {
            print("probe failed: \(error)")
        }
    }

    var lines: [String] = []
    for spec in specs where only != "probe" && (only == nil || only == spec.key) {
        let started = Date()
        var record: [String: Any] = ["key": spec.key, "id": spec.id, "name": spec.name, "mode": mode]
        let controller = WKWebExtensionController(configuration: .nonPersistent())
        let shim = mode == "shim" ? AshaExtShim(controller: controller) : nil
        shim?.downloadsFolder = work.appendingPathComponent("downloads-\(spec.key)")
        controller.delegate = shim
        var context: WKWebExtensionContext?
        do {
            if !spec.id.isEmpty {
                let source = extensions.appendingPathComponent(spec.id)
                guard FileManager.default.fileExists(atPath: source.appendingPathComponent("manifest.json").path) else {
                    throw NSError(domain: "test", code: 1, userInfo: [NSLocalizedDescriptionKey: "not downloaded"])
                }
                let folder = work.appendingPathComponent(spec.key)
                try copyFresh(source, to: folder)
                if mode == "shim" { try AshaExtShim.patch(folder: folder, shimScript: shimScript) }
                let made = WKWebExtensionContext(for: try await WKWebExtension(resourceBaseURL: folder))
                grantAll(made)
                made.isInspectable = true
                try controller.load(made)
                context = made
                record["version"] = made.webExtension.version ?? ""
                record["manifest_version"] = made.webExtension.manifestVersion
            }
            let env = Env(mode: mode, controller: controller, context: context, shim: shim)
            if let context {
                // The background may never report back; don't wait more than 15 seconds.
                var finished = false
                context.loadBackgroundContent { error in
                    finished = true
                    if let error { record["background_error"] = error.localizedDescription }
                }
                for _ in 0..<60 where !finished { await env.sleep(0.25) }
                if !finished { record["background_error"] = "background didn't start in 15 s" }
                await env.sleep(4)
            }
            var (ok, detail) = await runTest(spec.key, env)
            if !ok, let shim, !shim.log.isEmpty {
                detail += " [shim: " + shim.log.suffix(4).joined(separator: " / ").replacingOccurrences(of: "\n", with: " ").prefix(400) + "]"
            }
            record["ok"] = ok
            record["detail"] = detail
            env.close()
        } catch {
            record["ok"] = false
            record["detail"] = "didn't load: \(error.localizedDescription)"
        }
        if let context {
            record["errors"] = context.errors.prefix(8).map { ($0 as NSError).localizedDescription }
            try? controller.unload(context)
        }
        record["shim_log"] = shim?.log.suffix(20) ?? []
        record["seconds"] = Int(Date().timeIntervalSince(started))
        let data = try! JSONSerialization.data(withJSONObject: record, options: [.sortedKeys])
        let line = String(data: data, encoding: .utf8)!
        lines.append(line)
        print("\(mode) \(spec.key): \((record["ok"] as? Bool) == true ? "OK  " : "FAIL") \(record["detail"] ?? "")")
        fflush(stdout)
    }
    if !lines.isEmpty { try? (lines.joined(separator: "\n") + "\n").write(to: out.appendingPathComponent("results-\(mode)\(only.map { "-" + $0 } ?? "").jsonl"), atomically: true, encoding: .utf8) }
}

let app = NSApplication.shared
app.setActivationPolicy(.regular)
Task { @MainActor in
    if #available(macOS 15.4, *) { await run() } else { print("needs macOS 15.4") }
    exit(0)
}
app.run()
