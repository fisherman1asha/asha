import WebKit

// Picture in Picture for any page video: a button at the right edge of a video
// under the pointer, a menu shortcut, and an automatic floating window when the
// tab with a playing video is left. Pages cannot opt out with
// disablePictureInPicture, the same as in Firefox.
enum AshaPictureInPicture {
    static let handlerName = "ashaPictureInPicture"
    static let changed = Notification.Name("AshaPictureInPictureSettingsChanged")
    private static let buttonKey = "asha-browser-pip-button"
    private static let tabSwitchKey = "asha-browser-pip-tab-switch"

    static var showsVideoButton: Bool {
        get { UserDefaults.standard.object(forKey: buttonKey) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: buttonKey); NotificationCenter.default.post(name: changed, object: nil) }
    }

    // Off until asked for: leaving a video for another tab mostly means wanting its sound alone.
    static var entersOnTabSwitch: Bool {
        get { UserDefaults.standard.object(forKey: tabSwitchKey) as? Bool ?? false }
        set { UserDefaults.standard.set(newValue, forKey: tabSwitchKey) }
    }

    // WKWebView on macOS keeps Picture in Picture off unless this WebKit
    // preference is set; Safari sets the same one.
    static func enable(on configuration: WKWebViewConfiguration) {
        let preferences = configuration.preferences
        guard preferences.responds(to: NSSelectorFromString("_setAllowsPictureInPictureMediaPlayback:")) else { return }
        preferences.setValue(true, forKey: "allowsPictureInPictureMediaPlayback")
    }

    static var userScript: WKUserScript {
        WKUserScript(source: script, injectionTime: .atDocumentStart, forMainFrameOnly: false)
    }

    // Each returns "entered", "exited" or "none". Native code runs them with
    // evaluateJavaScript, which WebKit counts as a user action, so the request
    // is allowed without a click in the page.
    static let toggleScript = "globalThis.__ashaPip?.toggle() ?? 'none'"
    static let autoEnterScript = "globalThis.__ashaPip?.autoEnter() ?? 'none'"
    static let autoExitScript = "globalThis.__ashaPip?.autoExit() ?? 'none'"
    static let exitScript = "globalThis.__ashaPip?.exit() ?? 'none'"
    static func buttonScript(_ shown: Bool) -> String { "globalThis.__ashaPip?.setButton(\(shown)) ?? false" }

    private static var script: String {
        source
            .replacingOccurrences(of: "__ASHA_SHOW_BUTTON__", with: showsVideoButton ? "true" : "false")
            .replacingOccurrences(of: "__ASHA_LABEL__", with: ashaText("Picture in Picture").replacingOccurrences(of: "'", with: "\\'"))
    }

    private static let source = #"""
    (() => {
      if (globalThis.__ashaPip) return;
      const post = message => { try { webkit.messageHandlers.ashaPictureInPicture.postMessage(message); } catch (_) {} };
      let showButton = __ASHA_SHOW_BUTTON__;
      const label = '__ASHA_LABEL__';
      const automatic = new WeakSet();
      const videos = () => [...document.querySelectorAll('video')];
      const pipVideo = () => document.pictureInPictureElement
        || videos().find(v => v.webkitPresentationMode === 'picture-in-picture') || null;
      const playing = v => !v.paused && !v.ended && v.readyState > 2;
      const audible = v => !v.muted && v.volume > 0;
      const visibleArea = v => {
        const r = v.getBoundingClientRect();
        const w = Math.min(r.right, innerWidth) - Math.max(r.left, 0);
        const h = Math.min(r.bottom, innerHeight) - Math.max(r.top, 0);
        return w > 0 && h > 0 ? w * h : 0;
      };
      // Short loops and small clips are decoration, not something to watch.
      const watchable = v => {
        if (!v.isConnected || v.readyState < 1 || !v.videoWidth) return false;
        const r = v.getBoundingClientRect();
        if (r.width < 160 || r.height < 90) return false;
        return !(isFinite(v.duration) && v.duration < 30);
      };
      const best = list => list.sort((a, b) => visibleArea(b) - visibleArea(a))[0] || null;

      const enter = video => {
        video.removeAttribute('disablePictureInPicture');
        try { video.disablePictureInPicture = false; } catch (_) {}
        try {
          const request = video.requestPictureInPicture();
          request?.catch?.(() => { try { video.webkitSetPresentationMode('picture-in-picture'); } catch (_) {} });
        } catch (_) {
          try { video.webkitSetPresentationMode('picture-in-picture'); } catch (_) { return false; }
        }
        return true;
      };
      const exit = () => {
        const video = pipVideo();
        if (!video) return 'none';
        if (document.pictureInPictureElement) document.exitPictureInPicture().catch(() => {});
        else try { video.webkitSetPresentationMode('inline'); } catch (_) {}
        return 'exited';
      };
      const toggle = () => {
        if (pipVideo()) return exit();
        const candidates = videos().filter(v => v.readyState >= 1 && v.videoWidth);
        const video = best(candidates.filter(playing)) || best(candidates.filter(v => visibleArea(v) > 0)) || best(candidates);
        return video && enter(video) ? 'entered' : 'none';
      };
      const autoEnter = () => {
        if (pipVideo()) return 'none';
        const video = best(videos().filter(v => playing(v) && audible(v) && watchable(v)));
        if (!video || !enter(video)) return 'none';
        automatic.add(video);
        return 'entered';
      };
      const autoExit = () => {
        const video = pipVideo();
        return video && automatic.has(video) ? exit() : 'none';
      };

      let reported = null;
      const report = () => {
        const video = pipVideo();
        const active = !!video;
        if (active === reported) return;
        reported = active;
        if (!active) videos().forEach(v => automatic.delete(v));
        post({ pip: active, playing: video ? playing(video) : videos().some(playing) });
        if (active) hide();
      };
      for (const type of ['enterpictureinpicture', 'leavepictureinpicture', 'webkitpresentationmodechanged']) {
        document.addEventListener(type, () => setTimeout(report, 0), true);
      }
      document.addEventListener('playing', event => {
        if (event.target instanceof HTMLVideoElement) post({ media: true });
      }, true);
      addEventListener('pagehide', () => { if (reported) post({ pip: false, playing: false }); reported = null; });

      // The button lives in a closed shadow root at the top of the page so site
      // styles and overlays above the video cannot hide or restyle it.
      let host = null, button = null, target = null, frame = 0;
      const svg = (name, attrs) => {
        const node = document.createElementNS('http://www.w3.org/2000/svg', name);
        for (const key in attrs) node.setAttribute(key, attrs[key]);
        return node;
      };
      const build = () => {
        host = document.createElement('asha-pip-button');
        host.style.cssText = 'all:initial;position:fixed;z-index:2147483647;display:none;left:0;top:0;';
        const root = host.attachShadow({ mode: 'closed' });
        button = document.createElement('button');
        button.type = 'button';
        button.title = label;
        button.setAttribute('aria-label', label);
        Object.assign(button.style, {
          all: 'initial', boxSizing: 'border-box', display: 'flex', alignItems: 'center', justifyContent: 'center',
          width: '40px', height: '30px', borderRadius: '8px', cursor: 'pointer',
          background: 'rgba(20,20,22,0.78)', color: '#fff', opacity: '0', transition: 'opacity 120ms ease, background 120ms ease',
          webkitBackdropFilter: 'blur(12px)', backdropFilter: 'blur(12px)'
        });
        const icon = svg('svg', { width: '20', height: '16', viewBox: '0 0 20 16', fill: 'none', 'aria-hidden': 'true' });
        icon.append(
          svg('rect', { x: '1', y: '1', width: '18', height: '14', rx: '2.5', stroke: 'currentColor', 'stroke-width': '1.6' }),
          svg('rect', { x: '9.5', y: '7.5', width: '7', height: '5', rx: '1', fill: 'currentColor' })
        );
        button.append(icon);
        button.addEventListener('mouseenter', () => { button.style.background = 'rgba(0,0,0,0.92)'; });
        button.addEventListener('mouseleave', () => { button.style.background = 'rgba(20,20,22,0.78)'; });
        for (const type of ['pointerdown', 'pointerup', 'mousedown', 'mouseup', 'dblclick', 'contextmenu']) {
          host.addEventListener(type, event => { event.stopPropagation(); if (type !== 'contextmenu') event.preventDefault(); });
        }
        host.addEventListener('click', event => {
          event.preventDefault(); event.stopPropagation();
          const video = target;
          hide();
          if (video) enter(video);
        });
        root.append(button);
      };
      const hide = () => {
        target = null;
        if (host) { host.style.display = 'none'; button.style.opacity = '0'; }
      };
      const place = video => {
        if (!host) build();
        if (!host.isConnected) { if (!document.documentElement) return; document.documentElement.append(host); }
        const r = video.getBoundingClientRect();
        const top = Math.min(Math.max(r.top + r.height / 2 - 15, r.top + 6, 4), innerHeight - 34);
        const left = Math.min(r.right, innerWidth) - 48;
        host.style.top = `${top}px`;
        host.style.left = `${Math.max(left, r.left + 6)}px`;
        host.style.display = 'block';
        button.style.opacity = '1';
        target = video;
      };
      const videoAt = (x, y) => {
        let found = null, area = 0;
        for (const v of videos()) {
          const r = v.getBoundingClientRect();
          if (x < r.left || x > r.right || y < r.top || y > r.bottom || !watchable(v)) continue;
          const a = r.width * r.height;
          if (a > area) { found = v; area = a; }
        }
        return found;
      };
      // At most one hit test every 40 ms, always including the last position.
      let last = 0, pointer = null;
      const update = () => {
        frame = 0; last = Date.now();
        if (!pointer) return;
        if (document.fullscreenElement || document.webkitFullscreenElement || pipVideo()) { hide(); return; }
        const video = videoAt(pointer.x, pointer.y);
        if (video) place(video); else hide();
      };
      const onMove = event => {
        if (!showButton) return;
        pointer = { x: event.clientX, y: event.clientY };
        if (frame) return;
        const wait = 40 - (Date.now() - last);
        if (wait <= 0) update(); else frame = setTimeout(update, wait);
      };
      addEventListener('pointermove', onMove, { capture: true, passive: true });
      addEventListener('scroll', () => hide(), { capture: true, passive: true });
      document.addEventListener('mouseleave', () => hide());
      addEventListener('blur', () => hide());

      Object.defineProperty(globalThis, '__ashaPip', {
        value: Object.freeze({
          toggle, autoEnter, autoExit, exit,
          setButton: value => { showButton = value === true; if (!showButton) hide(); return showButton; }
        })
      });
    })();
    """#
}

final class AshaPictureInPictureHandler: NSObject, WKScriptMessageHandler {
    var onChange: ((WKWebView, _ active: Bool, _ playing: Bool) -> Void)?
    var onMedia: ((WKWebView, WKFrameInfo) -> Void)?

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let view = message.webView, let body = message.body as? [String: Any] else { return }
        if let active = body["pip"] as? Bool {
            onChange?(view, active, body["playing"] as? Bool ?? false)
        } else if body["media"] as? Bool == true {
            onMedia?(view, message.frameInfo)
        }
    }
}
