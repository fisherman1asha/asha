import AppKit
import Network
import WebKit

// Runs with no window, no Dock icon and no focus.
@main struct PrivacyTests {
    static func spin(_ seconds: TimeInterval) { RunLoop.main.run(until: Date().addingTimeInterval(seconds)) }

    static func view(_ settings: AshaPrivacySettings, seed: UInt32, rules: WKContentRuleList? = nil) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        AshaPrivacy.applyTrackingPrevention(settings, to: configuration.websiteDataStore)
        AshaPrivacy.applyPrefetching(settings, to: configuration.preferences)
        AshaPrivacy.applyProtections(settings, to: configuration.defaultWebpagePreferences)
        configuration.userContentController.addUserScript(WKUserScript(source: AshaPrivacy.script(settings, seed: seed), injectionTime: .atDocumentStart, forMainFrameOnly: false))
        if let rules { configuration.userContentController.add(rules) }
        return WKWebView(frame: NSRect(x: 0, y: 0, width: 800, height: 600), configuration: configuration)
    }
    static func load(_ view: WKWebView, base: String) {
        view.loadHTMLString("<!doctype html><title>t</title><body><canvas id=c width=64 height=32></canvas></body>", baseURL: URL(string: base))
        spin(0.6)
    }
    static func run(_ view: WKWebView, _ script: String) -> Any? {
        var output: Any?, done = false
        view.callAsyncJavaScript(script, arguments: [:], in: nil, in: .page) { result in
            if case let .success(value) = result { output = value }
            done = true
        }
        let limit = Date().addingTimeInterval(15)
        while !done, Date() < limit { spin(0.01) }
        return output
    }

    static func main() {
        NSApplication.shared.setActivationPolicy(.prohibited)
        // Levels only add protection, and keep what the person typed in.
        var mine = AshaPrivacySettings()
        mine.proxyHost = "127.0.0.1"; mine.proxyPort = 9050; mine.keepDataSites = ["google.com"]
        let standard = AshaPrivacySettings(), strict = AshaPrivacySettings.preset(.strict, from: mine), maximum = AshaPrivacySettings.preset(.maximum, from: mine)
        // Standard: Safari and Firefox out of the box.
        precondition(standard.level == .standard && standard.keepHistory && !standard.clearDataOnQuit && !standard.resistFingerprinting)
        precondition(standard.safariProtections && standard.httpsFirst && standard.blockThirdPartyCookies && standard.stripTrackingParameters && standard.searchSuggestions)
        precondition(standard.webKitProtections & (1 << 6) != 0 && standard.webKitProtections & (1 << 8) != 0 && standard.webKitProtections & (1 << 1) != 0, "fingerprinting, links, HTTPS first")
        precondition(standard.webKitProtections & (1 << 2) == 0, "never WebKit's HTTPS-only: it fails without asking")
        precondition(standard.webKitProtections & (1 << 9) == 0, "no script blocking: it stops CDN scripts")
        precondition(!standard.trackingPrevention && strict.trackingPrevention && maximum.trackingPrevention, "Standard keeps people signed in")
        // Strict: LibreWolf's defaults that don't break sites.
        precondition(strict.resistFingerprinting && strict.clearDataOnQuit && strict.httpsOnly && !strict.searchSuggestions && !strict.dnsPrefetching && strict.keepHistory)
        precondition(!strict.blockWebRTC && !strict.blockThirdPartyScripts, "strict keeps calls")
        precondition(maximum.blockWebRTC && maximum.denyCameraAndMicrophone && maximum.fraudWarnings && !maximum.keepHistory, "maximum: calls off, no history, fraud warnings on")
        // No level breaks pages: these stay switches of their own.
        for level in [strict, maximum] {
            precondition(!level.blockThirdPartyScripts && !level.blockThirdPartyFrames && !level.blockThirdPartyFonts && !level.disableWebGL
                         && !level.disableWebAssembly && !level.disableServiceWorkers && !level.disableJavaScript, "\(level.level) breaks sites")
        }
        precondition(strict.proxyPort == 9050 && maximum.keepDataSites == ["google.com"])
        precondition(mine.keepsData(for: "accounts.google.com") && mine.keepsData(for: "google.com") && !mine.keepsData(for: "badgoogle.com"))

        let suite = "asha.privacy.tests." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = AshaPrivacyStore(defaults: defaults)
        store.choose(.maximum)
        store.set(\.blockWebRTC, false)
        precondition(store.settings.level == .custom && !store.settings.blockWebRTC && store.settings.clearDataOnQuit)
        precondition(AshaPrivacyStore(defaults: defaults).settings == store.settings, "settings persist")
        // A Maximum saved by an earlier version, with site-breaking switches on,
        // loads as today's Maximum; custom choices are left alone.
        var old = AshaPrivacySettings.preset(.maximum, from: mine)
        old.blockThirdPartyScripts = true; old.disableWebGL = true; old.fraudWarnings = false
        defaults.set(try! JSONEncoder().encode(old), forKey: "asha-browser-privacy")
        let migrated = AshaPrivacyStore(defaults: defaults).settings
        precondition(migrated == AshaPrivacySettings.preset(.maximum, from: mine) && migrated.proxyPort == 9050, "old maximum migrates")
        old.level = .custom
        defaults.set(try! JSONEncoder().encode(old), forKey: "asha-browser-privacy")
        precondition(AshaPrivacyStore(defaults: defaults).settings == old, "custom stays as chosen")
        // A record from before the newer fields keeps what it has and takes defaults for the rest.
        let earlier = #"{"level":"custom","blockThirdPartyCookies":false,"proxyHost":"10.0.0.1","proxyPort":1080,"keepDataSites":["a.com"],"httpsOnly":true}"#
        defaults.set(Data(earlier.utf8), forKey: "asha-browser-privacy")
        let read = AshaPrivacyStore(defaults: defaults).settings
        precondition(!read.blockThirdPartyCookies && read.proxyPort == 1080 && read.httpsOnly && read.keepDataSites == ["a.com"], "old values kept")
        precondition(read.safariProtections && read.httpsFirst && read.searchSuggestions, "new fields default on")

        // Addresses.
        precondition(AshaPrivacy.cleaned(URL(string: "https://a.com/p?id=7&utm_source=x&fbclid=y")!)?.absoluteString == "https://a.com/p?id=7")
        precondition(AshaPrivacy.cleaned(URL(string: "https://a.com/p?UTM_medium=x")!)?.absoluteString == "https://a.com/p")
        precondition(AshaPrivacy.cleaned(URL(string: "https://a.com/p?id=7&q=utm_source")!) == nil, "ordinary addresses stay as they are")
        precondition(AshaPrivacy.cleaned(URL(string: "https://a.com/")!) == nil)
        precondition(AshaPrivacy.httpsVersion(of: URL(string: "http://a.com/x?y=1")!)?.absoluteString == "https://a.com/x?y=1")
        precondition(AshaPrivacy.httpsVersion(of: URL(string: "https://a.com/")!) == nil)
        precondition(AshaPrivacy.httpsVersion(of: URL(string: "http://localhost:8080/")!) == nil && AshaPrivacy.httpsVersion(of: URL(string: "http://127.0.0.1/")!) == nil)

        // Every level's rules must compile in the real engine.
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try! FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let ruleStore = WKContentRuleListStore(url: folder)!
        var lists: [AshaPrivacyLevel: WKContentRuleList] = [:]
        for level in [AshaPrivacyLevel.standard, .strict, .maximum] {
            var failure: Error?, done = false
            ruleStore.compileContentRuleList(forIdentifier: level.rawValue, encodedContentRuleList: AshaPrivacy.ruleListJSON(.preset(level))!) { list, error in
                lists[level] = list; failure = error; done = true
            }
            while !done { spin(0.01) }
            if let failure { fatalError("\(level) rules: \(failure)") }
        }

        // What pages can see. With nothing on, the page is untouched.
        var nothing = AshaPrivacySettings(); nothing.sendGlobalPrivacyControl = false
        let plain = view(nothing, seed: 1)
        load(plain, base: "https://example.org/")
        precondition(run(plain, "return typeof RTCPeerConnection") as? String == "function")
        // Untouched means WebKit's own value: false where WebKit has the property. Some
        // WebKit builds (GitHub's Mac, for one) don't have it at all, and Asha adds nothing.
        if run(plain, "return 'globalPrivacyControl' in navigator") as? Bool == true {
            let gpc = run(plain, "return navigator.globalPrivacyControl")
            precondition(gpc as? Bool == false, "navigator.globalPrivacyControl is \(String(describing: gpc))")
        } else {
            print("PrivacyTests: this WebKit has no navigator.globalPrivacyControl; checked that Asha didn't add one")
        }
        let drawing = "const c = document.getElementById('c'); const x = c.getContext('2d'); x.fillStyle = '#123456'; x.fillRect(0, 0, 64, 32); x.fillStyle = '#abcdef'; x.fillText('asha', 2, 12); return c.toDataURL();"
        let plainHash = run(plain, drawing) as? String

        // Standard gets Safari's protections in the page: noisy canvas, the window as
        // the screen. Asha cleans addresses itself; WebKit's own filter needs tracking prevention.
        let tracked = URL(string: "http://127.0.0.1:8769/page.html?fbclid=abc&id=7")!
        precondition(standard.stripTrackingParameters && AshaPrivacy.cleaned(tracked)?.query == "id=7")
        var filtering = AshaPrivacySettings.preset(.standard); filtering.trackingPrevention = true
        let filtered = view(filtering, seed: 1)
        filtered.load(URLRequest(url: tracked))
        spin(2)
        precondition(run(filtered, "return location.search") as? String == "?id=7", "link tracking filtered: \(run(filtered, "return location.search") ?? "nil")")
        let safari = view(.preset(.standard), seed: 1)
        safari.load(URLRequest(url: tracked))
        spin(2)
        precondition(run(safari, "return screen.width + 'x' + screen.height") as? String == "800x600", "screen is the window")
        precondition((run(safari, drawing) as? String).map { $0 != plainHash } ?? false, "canvas is not the machine's own")
        precondition(run(safari, "return devicePixelRatio") as? Double == NSScreen.main?.backingScaleFactor ?? 2, "pixel ratio stays real")

        let hard = view(.preset(.maximum), seed: 42)
        load(hard, base: "https://example.org/")
        precondition(run(hard, "return navigator.globalPrivacyControl") as? Bool == true)
        precondition(run(hard, "return typeof RTCPeerConnection") as? String == "undefined", "WebRTC is gone")
        precondition(run(hard, "return typeof WebAssembly") as? String == "object", "maximum keeps WebAssembly")
        precondition(run(hard, "return document.createElement('canvas').getContext('webgl') !== null") as? Bool == true, "maximum keeps WebGL")
        // Switched on by hand, the heavy switches still work.
        var heavy = AshaPrivacySettings.preset(.maximum); heavy.level = .custom
        heavy.disableWebAssembly = true; heavy.disableWebGL = true; heavy.disableServiceWorkers = true
        let manual = view(heavy, seed: 42)
        load(manual, base: "https://example.org/")
        precondition(run(manual, "return typeof WebAssembly") as? String == "undefined")
        precondition(run(manual, "return document.createElement('canvas').getContext('webgl') === null") as? Bool == true)
        precondition(run(manual, "return navigator.serviceWorker === undefined") as? Bool == true)
        precondition(run(hard, "return [navigator.hardwareConcurrency, navigator.plugins.length].join()") as? String == "8,0")

        let strictView = view(.preset(.strict), seed: 42)
        load(strictView, base: "https://example.org/")
        precondition(run(strictView, "return typeof WebAssembly") as? String == "object", "strict keeps sites working")
        let first = run(strictView, drawing) as? String
        let again = run(strictView, drawing) as? String
        precondition(first != nil && first == again, "a site sees a stable canvas")
        precondition(first != plainHash, "but not the machine's own")
        load(strictView, base: "https://other.example/")
        precondition(run(strictView, drawing) as? String != first, "another site sees a different one")
        precondition(run(strictView, "const t = performance.now(); return Math.abs(t / 16.67 - Math.round(t / 16.67)) < 1e-6") as? Bool == true, "clocks are coarse")

        // Third-party scripts stop only when that switch is on; no level turns it on.
        let probe = "try { const c = new AbortController(); setTimeout(() => c.abort(), 6000); await fetch('https://example.com/', { mode: 'no-cors', signal: c.signal }); return 'loaded'; } catch (e) { return 'failed'; }"
        var scriptsOff = AshaPrivacySettings.preset(.maximum); scriptsOff.level = .custom; scriptsOff.blockThirdPartyScripts = true
        var done = false, compiled: WKContentRuleList?
        ruleStore.compileContentRuleList(forIdentifier: "scripts-off", encodedContentRuleList: AshaPrivacy.ruleListJSON(scriptsOff)!) { list, _ in compiled = list; done = true }
        while !done { spin(0.01) }
        let blockedScript = view(scriptsOff, seed: 1, rules: compiled)
        blockedScript.loadHTMLString("<!doctype html><title>t</title><script>window.ran = false</script><script src='https://code.jquery.com/jquery-3.7.1.min.js'></script>", baseURL: URL(string: "https://example.org/"))
        spin(3)
        precondition(run(blockedScript, "return typeof window.jQuery") as? String == "undefined", "a third-party script is blocked")
        let allowedScript = view(.preset(.maximum), seed: 1, rules: lists[.maximum])
        allowedScript.loadHTMLString("<!doctype html><title>t</title><script src='https://code.jquery.com/jquery-3.7.1.min.js'></script>", baseURL: URL(string: "https://example.org/"))
        spin(3)
        precondition(run(allowedScript, "return typeof window.jQuery") as? String == "function", "maximum lets it run")
        _ = probe

        // The proxy really is used: a local listener must receive the SOCKS5 greeting.
        if #available(macOS 14.0, *) {
            var proxied = false
            let listener = try! NWListener(using: .tcp, on: .any)
            listener.newConnectionHandler = { connection in
                connection.start(queue: .main)
                connection.receive(minimumIncompleteLength: 1, maximumLength: 16) { data, _, _, _ in
                    if data?.first == 0x05 { proxied = true }
                    connection.cancel()
                }
            }
            var port: UInt16 = 0
            listener.stateUpdateHandler = { state in if case .ready = state { port = listener.port?.rawValue ?? 0 } }
            listener.start(queue: .main)
            while port == 0 { spin(0.01) }
            var settings = AshaPrivacySettings(); settings.proxyHost = "127.0.0.1"; settings.proxyPort = Int(port)
            let configuration = WKWebViewConfiguration()
            let data = WKWebsiteDataStore.nonPersistent()
            data.proxyConfigurations = AshaPrivacy.proxyConfigurations(settings)
            configuration.websiteDataStore = data
            let through = WKWebView(frame: NSRect(x: 0, y: 0, width: 400, height: 300), configuration: configuration)
            through.load(URLRequest(url: URL(string: "https://example.com/")!))
            let limit = Date().addingTimeInterval(8)
            while !proxied, Date() < limit { spin(0.05) }
            precondition(proxied, "traffic must go through the proxy")
            print("proxy: SOCKS5 greeting received")
        }
        print("Privacy: levels, addresses, rules, page values, third-party blocking and proxy OK")
        exit(0)
    }
}
