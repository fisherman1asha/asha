import AppKit
import WebKit

// Which engine shows web pages. WebKit is the default and the only one in
// private windows; Blink is Chromium, for sites built for Chrome alone and,
// later, Chrome's extensions. Each engine has its own profile, but switching
// carries the cookies across, so sites stay signed in.
enum AshaEngine: String, CaseIterable {
    case webkit, blink

    private static let key = "asha-browser-engine"
    static let didChange = Notification.Name("AshaEngineDidChange")

    static var current: AshaEngine {
        get {
            let saved = AshaEngine(rawValue: UserDefaults.standard.string(forKey: key) ?? "") ?? .webkit
            return saved == .blink && !AshaBlinkEngine.isAvailable ? .webkit : saved
        }
        set {
            let old = current
            guard newValue != old else { return }
            UserDefaults.standard.set(newValue.rawValue, forKey: key)
            // Pages reload in the new engine once its cookies are in place.
            carryCookies(from: old, to: newValue) { NotificationCenter.default.post(name: didChange, object: nil) }
        }
    }

    var title: String {
        switch self {
        case .webkit: return ashaText("WebKit")
        case .blink: return ashaText("Blink (Chromium)")
        }
    }

    // Sites whose music or video is protected or needs codecs this Chromium lacks.
    // WebKit plays them, so they open there even when Blink is chosen.
    private static let protectedSites = [
        "soundcloud.com", "spotify.com", "deezer.com", "tidal.com", "music.apple.com", "tv.apple.com", "netflix.com",
        "disneyplus.com", "primevideo.com", "max.com", "hbomax.com", "hulu.com", "paramountplus.com", "crunchyroll.com",
        "canalplus.com", "megogo.net", "sweet.tv", "twitch.tv"
    ]
    static var foundNeedingWebKit: Set<String> = []

    static func needsWebKit(_ url: URL) -> Bool {
        guard let host = url.host?.lowercased() else { return false }
        return foundNeedingWebKit.contains(host) || protectedSites.contains { host == $0 || host.hasSuffix("." + $0) }
    }

    // Answers "webkit" when a player meets protected media or a format it can't read.
    // Not when a file is missing, and not when a site only asks what is supported.
    static let mediaWatchScript = """
    (window.__ashaMediaWatch ||= new Promise(done => {
      document.addEventListener('encrypted', () => done('webkit'), true);
      document.addEventListener('error', event => {
        const media = event.target, fault = media instanceof HTMLMediaElement && media.error;
        if (fault && /DEMUXER|DECODER|codec/i.test(fault.message || '')) done('webkit');
      }, true);
    }))
    """

    static var blinkDataDirectory: URL {
        (ProcessInfo.processInfo.environment["ASHA_SUPPORT_DIR"].map { URL(fileURLWithPath: $0, isDirectory: true) }
            ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Asha Browser", isDirectory: true).resolvingSymlinksInPath())
            .appendingPathComponent("Blink", isDirectory: true)
    }

    // After Chromium has stopped. With no site kept, all of Blink's data goes;
    // otherwise the cookies of other sites are already gone, and the cache and
    // history go here, while kept sites stay signed in.
    static func clearBlinkFiles(keepingSites: Bool) {
        let files = FileManager.default
        guard keepingSites else { try? files.removeItem(at: blinkDataDirectory); return }
        let profile = blinkDataDirectory.appendingPathComponent("Default", isDirectory: true)
        for name in ["Cache", "Code Cache", "GPUCache", "DawnGraphiteCache", "DawnWebGPUCache", "Service Worker/CacheStorage",
                     "History", "History-journal", "Visited Links", "Top Sites", "Top Sites-journal", "Favicons", "Favicons-journal",
                     "Shortcuts", "Shortcuts-journal", "Sessions", "Session Storage"] {
            try? files.removeItem(at: profile.appendingPathComponent(name))
        }
    }

    // Copies every cookie, HttpOnly and session ones too, from one engine to
    // the other; the other engine's own cookies stay unless the same one comes
    // over. Site storage and caches stay with their engine.
    static func carryCookies(from source: AshaEngine, to target: AshaEngine, done: @escaping () -> Void) {
        var finished = false
        let finish = {
            guard !finished else { return }
            finished = true
            done()
        }
        // The switch never waits on an engine that doesn't answer.
        DispatchQueue.main.asyncAfter(deadline: .now() + 8, execute: finish)
        guard source != target, startBlink() else { finish(); return }
        let webkit = WKWebsiteDataStore.default().httpCookieStore
        if source == .webkit {
            webkit.getAllCookies { cookies in
                AshaBlinkEngine.writeCookies(cookies) { _ in finish() }
            }
        } else {
            AshaBlinkEngine.readCookies { cookies in
                let group = DispatchGroup()
                for cookie in cookies where (cookie.expiresDate?.timeIntervalSinceNow ?? 1) > 0 {
                    group.enter()
                    webkit.setCookie(cookie) { group.leave() }
                }
                group.notify(queue: .main, execute: finish)
            }
        }
    }

    // Starts Chromium on first use, so WebKit-only sessions never load it.
    static func startBlink() -> Bool {
        if AshaBlinkEngine.isRunning { return true }
        var error: NSString?
        if AshaBlinkEngine.start(withDataDirectory: blinkDataDirectory.path, error: &error) { return true }
        NSLog("Asha: Blink didn't start: %@", (error as String?) ?? "unknown error")
        return false
    }
}
