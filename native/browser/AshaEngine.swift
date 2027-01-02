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
    // Sites found out on the way, by host, with the day Asha forgets them: a site
    // may drop its protection, and a later Chromium may learn to play it.
    private static let foundKey = "asha-browser-webkit-sites"
    private static var foundNow: Set<String> = []

    static func needsWebKit(_ url: URL, in defaults: UserDefaults = .standard) -> Bool {
        guard let host = url.host?.lowercased() else { return false }
        if protectedSites.contains(where: { host == $0 || host.hasSuffix("." + $0) }) { return true }
        let site = AshaPageZoom.site(host)
        return foundNow.contains(site) || ((defaults.dictionary(forKey: foundKey) as? [String: Double])?[site] ?? 0) > Date().timeIntervalSince1970
    }

    // Protected media is a trait of the site; a refusal or a missing codec can be
    // one page's, so those are kept for a week. Without history, only until Asha quits.
    static func remember(_ host: String, because reason: String, keeps: Bool, in defaults: UserDefaults = .standard) {
        let site = AshaPageZoom.site(host)
        foundNow.insert(site)
        guard keeps else { return }
        let now = Date().timeIntervalSince1970
        var all = (defaults.dictionary(forKey: foundKey) as? [String: Double] ?? [:]).filter { $0.value > now }
        all[site] = max(all[site] ?? 0, now + (reason == "protected" ? 90 : 7) * 86_400)
        defaults.set(all, forKey: foundKey)
    }

    static func forgetFoundSites(in defaults: UserDefaults = .standard) {
        foundNow = []
        defaults.removeObject(forKey: foundKey)
    }

    // Runs in every Blink page and frame as it starts, and tells Asha when a player
    // there needs a key or a codec this Chromium lacks. A site that only asks what is
    // supported, as YouTube does, stays: a refusal counts when the person had just
    // pressed something, the page has a player, and six seconds later nothing plays.
    static let mediaWatchScript = """
    if (!window.__ashaMediaWatch) {
      Object.defineProperty(window, '__ashaMediaWatch', { value: true });
      const top = () => location.ancestorOrigins?.length ? new URL(location.ancestorOrigins[location.ancestorOrigins.length - 1]).host : location.host;
      const locked = /widevine|playready|fairplay|apple\\.fps/i;
      let said = false, hasKey = false, player = false, lastPlayed = 0;
      const say = why => { if (!said) { said = true; try { tell(why + ' ' + top()); } catch {} } };
      const ask = navigator.requestMediaKeySystemAccess;
      const seen = new WeakSet();
      const encrypted = () => {
        if (hasKey || !ask) return;
        ask.call(navigator, 'com.widevine.alpha', [{ initDataTypes: ['cenc'], audioCapabilities: [{ contentType: 'audio/mp4; codecs="mp4a.40.2"' }] }])
          .then(() => { hasKey = true; }, fault => { if (fault?.name === 'NotSupportedError') say('protected'); });
      };
      const failed = event => {
        const media = event.target, fault = media instanceof HTMLMediaElement && media.error;
        if (fault && /DEMUXER|DECODER|codec/i.test(fault.message || '')) say('codec');
      };
      const played = () => { lastPlayed = Date.now(); };
      document.addEventListener('encrypted', encrypted, true);
      document.addEventListener('error', failed, true);
      document.addEventListener('playing', played, true);
      // Players often keep their audio element off the page, where its events don't reach the document.
      const play = HTMLMediaElement.prototype.play;
      HTMLMediaElement.prototype.play = new Proxy(play, { apply(target, media, args) {
        player = true;
        if (media instanceof HTMLMediaElement && !media.isConnected && !seen.has(media)) {
          seen.add(media);
          media.addEventListener('encrypted', encrypted);
          media.addEventListener('error', failed);
          media.addEventListener('playing', played);
        }
        return Reflect.apply(target, media, args);
      } });
      if (ask) Navigator.prototype.requestMediaKeySystemAccess = new Proxy(ask, { apply(target, self, args) {
        const answer = Reflect.apply(target, self, args), pressed = navigator.userActivation?.isActive;
        if (locked.test(String(args[0]))) answer.then(() => { hasKey = true; }, fault => {
          if (!pressed || fault?.name !== 'NotSupportedError') return;
          const since = Date.now();
          setTimeout(() => {
            if (hasKey || lastPlayed >= since || !(player || document.querySelector('video, audio'))) return;
            if ([...document.querySelectorAll('video, audio')].some(media => !media.paused && media.currentTime > 0)) return;
            say('refused');
          }, 6000);
        });
        return answer;
      } });
    }
    """

    // "protected www.site.com": why, and the site in the address bar when it happened.
    static func mediaNews(_ message: String) -> (reason: String, host: String)? {
        let parts = message.split(separator: " ")
        guard parts.count == 2, ["protected", "refused", "codec"].contains(String(parts[0])) else { return nil }
        return (String(parts[0]), parts[1].split(separator: ":")[0].lowercased())
    }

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

    // One site's cookies from Blink to WebKit, as it moves there, so it stays signed in.
    static func carryCookies(of host: String, done: @escaping () -> Void) {
        var finished = false
        let finish = {
            guard !finished else { return }
            finished = true
            done()
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2, execute: finish)
        let site = AshaPageZoom.site(host)
        AshaBlinkEngine.readCookies { cookies in
            let group = DispatchGroup()
            let store = WKWebsiteDataStore.default().httpCookieStore
            for cookie in cookies where belongs(cookie.domain, to: site) && (cookie.expiresDate?.timeIntervalSinceNow ?? 1) > 0 {
                group.enter()
                store.setCookie(cookie) { group.leave() }
            }
            group.notify(queue: .main, execute: finish)
        }
    }

    // Cookies the site can read, and those of its other parts, such as accounts.site.com.
    static func belongs(_ domain: String, to site: String) -> Bool {
        let domain = domain.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
        return domain == site || domain.hasSuffix("." + site) || (domain.contains(".") && site.hasSuffix("." + domain))
    }

    // Starts Chromium on first use, so WebKit-only sessions never load it.
    static func startBlink() -> Bool {
        if AshaBlinkEngine.isRunning { return true }
        var error: NSString?
        AshaBlinkView.frameScript = mediaWatchScript
        if AshaBlinkEngine.start(withDataDirectory: blinkDataDirectory.path, error: &error) { return true }
        NSLog("Asha: Blink didn't start: %@", (error as String?) ?? "unknown error")
        return false
    }
}
