import WebKit

// The part of the music player that runs in pages: it finds the track that is
// playing, reads its title, artist and cover from the Media Session API (or
// the page), drives play, pause, seek, volume and next or previous, and runs
// listening modes through Web Audio.
enum AshaMusicScript {
    static let handlerName = "ashaMusic"

    static var userScript: WKUserScript {
        WKUserScript(source: source, injectionTime: .atDocumentStart, forMainFrameOnly: false)
    }

    static func command(_ name: String, _ value: Any? = nil) -> String {
        let argument: String
        switch value {
        case let number as Double: argument = String(number)
        case let number as Int: argument = String(number)
        case let flag as Bool: argument = flag ? "true" : "false"
        case let text as String:
            let data = try? JSONSerialization.data(withJSONObject: [text])
            argument = data.flatMap { String(data: $0, encoding: .utf8) }.map { String($0.dropFirst().dropLast()) } ?? "null"
        default: argument = "undefined"
        }
        return "globalThis.__ashaMusic?.\(name)(\(argument)) ?? null"
    }

    static let source = #"""
    (() => {
      if (globalThis.__ashaMusic) return;
      const post = message => { try { webkit.messageHandlers.ashaMusic.postMessage(message); } catch (_) {} };

      // Pages register next and previous with the Media Session API; keep them.
      const handlers = {};
      try {
        const session = navigator.mediaSession;
        const original = session && session.setActionHandler && session.setActionHandler.bind(session);
        if (original) {
          session.setActionHandler = (action, handler) => {
            handlers[action] = handler;
            try { original(action, handler); } catch (_) {}
          };
        }
      } catch (_) {}

      // WebKit plays streamed media (Media Source, as on YouTube) silent through
      // Web Audio, so remember which blob: addresses are streams.
      const streams = new Set();
      try {
        const create = URL.createObjectURL;
        URL.createObjectURL = function (object) {
          const url = create.apply(this, arguments);
          try {
            if ((globalThis.MediaSource && object instanceof MediaSource) || (globalThis.ManagedMediaSource && object instanceof ManagedMediaSource)) streams.add(url);
          } catch (_) {}
          return url;
        };
      } catch (_) {}

      // Music sites often play through new Audio() that is never added to the
      // page, so every element that starts playing is remembered as well.
      const offPage = new Set();
      const mediaTypes = ['play', 'playing', 'pause', 'ended', 'loadedmetadata', 'durationchange', 'volumechange', 'seeked', 'emptied'];
      let onMedia = null;
      const remember = m => {
        if (offPage.has(m)) return;
        offPage.add(m);
        for (const type of mediaTypes) m.addEventListener(type, event => { if (!m.isConnected) onMedia?.(type, event); });
      };
      try {
        const play = HTMLMediaElement.prototype.play;
        HTMLMediaElement.prototype.play = function () { try { remember(this); } catch (_) {} return play.apply(this, arguments); };
      } catch (_) {}
      const media = () => {
        const list = [...document.querySelectorAll('video, audio')];
        for (const m of offPage) {
          if (!m.isConnected && !list.includes(m)) list.push(m);
          // Forget stopped players that left the page long ago.
          if (!m.isConnected && m.paused && !m.currentSrc && offPage.size > 20) offPage.delete(m);
        }
        return list;
      };
      let current = null;
      const pick = () => {
        const list = media().filter(m => (m.isConnected || offPage.has(m)) && (m.currentSrc || m.srcObject) && (m.duration > 1 || m.duration === Infinity));
        const playing = list.filter(m => !m.paused && !m.ended);
        const chosen = playing.sort((a, b) => (b.duration || 0) - (a.duration || 0))[0]
          || (current && list.includes(current) ? current : null)
          || list.sort((a, b) => (b.duration || 0) - (a.duration || 0))[0] || null;
        current = chosen;
        return chosen;
      };

      const artworkFrom = metadata => {
        const art = [...(metadata?.artwork || [])];
        const size = a => Math.max(...String(a.sizes || '0x0').split(/\s+/).map(s => parseInt(s, 10) || 0));
        art.sort((a, b) => size(b) - size(a));
        return art[0]?.src || '';
      };
      const youtubeID = () => {
        try {
          const url = new URL(location.href);
          if (/(^|\.)youtube\.com$/.test(url.hostname)) return url.searchParams.get('v') || (url.pathname.match(/^\/shorts\/([\w-]{6,})/) || [])[1];
          if (url.hostname === 'youtu.be') return url.pathname.slice(1);
        } catch (_) {}
        return null;
      };
      const meta = name => document.querySelector(`meta[property="${name}"], meta[name="${name}"]`)?.content || '';
      const info = () => {
        const metadata = navigator.mediaSession?.metadata;
        let title = metadata?.title || '', artist = metadata?.artist || '', album = metadata?.album || '';
        let artwork = artworkFrom(metadata);
        const id = youtubeID();
        if (id) {
          title = title || document.querySelector('h1.ytd-watch-metadata, h1.title')?.textContent?.trim() || '';
          artist = artist || document.querySelector('#owner #channel-name a, ytd-channel-name a')?.textContent?.trim() || '';
          artwork = artwork || `https://i.ytimg.com/vi/${id}/hqdefault.jpg`;
        }
        // Bandcamp tells no one what plays: its own player knows.
        if (/(^|\.)bandcamp\.com$/.test(location.hostname) || document.querySelector('#name-section .trackTitle')) {
          const text = selector => document.querySelector(selector)?.textContent?.trim() || '';
          title = title || text('.inline_player .title') || text('.track_info .title');
          artist = artist || text('#name-section [itemprop="byArtist"] a') || text('#name-section h3 span a');
          album = album || text('#name-section .trackTitle');
        }
        title = title || meta('og:title') || document.title || '';
        artwork = artwork || meta('og:image') || '';
        try { if (artwork) artwork = new URL(artwork, location.href).href; } catch (_) {}
        return { title, artist, album, artwork };
      };

      // Web Audio: a chain per element, built the first time a mode or the
      // muffler is needed. A cross-origin file without CORS would play silent
      // through Web Audio, so such elements keep their plain path.
      let context = null;
      const chains = new WeakMap();
      // "speed|effect,effect": one speed, effects on top of each other.
      let mode = 'original|', speed = 'original', effects = new Set(), muffled = false, muffleCutoff = 700;
      const setMode = value => {
        mode = String(value || 'original|');
        const [s, list] = mode.split('|');
        speed = s || 'original';
        effects = new Set((list || '').split(',').filter(Boolean));
      };
      // When Asha filters the sound itself, pages only change speed.
      let native = false;
      const canProcess = m => {
        if (m.srcObject) return false;
        const src = m.currentSrc || m.src || '';
        if (streams.has(src) || /\.m3u8(\?|$)/i.test(src)) return false;
        // Streams on iPhone reach Web Audio as silence: leave them as they are.
        if (src.startsWith('blob:')) return !window.__ashaStreamsSilentInWebAudio;
        // A file's page is a stranger to its own sound: Web Audio would get silence.
        if (src.startsWith('file:')) return false;
        if (src.startsWith('data:')) return true;
        try { if (new URL(src, location.href).origin === location.origin) return true; } catch (_) {}
        return !!m.crossOrigin;
      };
      const impulse = (ctx, seconds, decay) => {
        const length = Math.floor(ctx.sampleRate * seconds), buffer = ctx.createBuffer(2, length, ctx.sampleRate);
        for (let c = 0; c < 2; c++) {
          const data = buffer.getChannelData(c);
          for (let i = 0; i < length; i++) data[i] = (Math.random() * 2 - 1) * Math.pow(1 - i / length, decay);
        }
        return buffer;
      };
      const chain = m => {
        if (chains.has(m)) return chains.get(m);
        if (!canProcess(m)) return null;
        context = context || new AudioContext({ latencyHint: 'playback' });
        const ctx = context;
        let source;
        try { source = ctx.createMediaElementSource(m); } catch (_) { return null; }
        const n = {
          lowshelf: ctx.createBiquadFilter(), peak: ctx.createBiquadFilter(), highpass: ctx.createBiquadFilter(),
          lowpass: ctx.createBiquadFilter(), shaper: ctx.createWaveShaper(), compressor: ctx.createDynamicsCompressor(),
          panner: ctx.createStereoPanner(), lfo: ctx.createOscillator(), lfoDepth: ctx.createGain(),
          dry: ctx.createGain(), wet: ctx.createGain(), reverb: ctx.createConvolver(),
          muffler: ctx.createBiquadFilter(), output: ctx.createGain()
        };
        n.lowshelf.type = 'lowshelf'; n.lowshelf.frequency.value = 110;
        n.peak.type = 'peaking'; n.peak.frequency.value = 2600; n.peak.Q.value = 0.9;
        n.highpass.type = 'highpass'; n.highpass.frequency.value = 10;
        n.lowpass.type = 'lowpass'; n.lowpass.frequency.value = 22000;
        n.muffler.type = 'lowpass'; n.muffler.frequency.value = 22000; n.muffler.Q.value = 0.5;
        n.reverb.buffer = impulse(ctx, 2.8, 2.6);
        n.lfo.frequency.value = 0.12; n.lfo.connect(n.lfoDepth); n.lfoDepth.connect(n.panner.pan); n.lfoDepth.gain.value = 0; n.lfo.start();
        source.connect(n.lowshelf); n.lowshelf.connect(n.peak); n.peak.connect(n.highpass); n.highpass.connect(n.lowpass);
        n.lowpass.connect(n.shaper); n.shaper.connect(n.compressor); n.compressor.connect(n.panner);
        n.panner.connect(n.dry); n.panner.connect(n.reverb); n.reverb.connect(n.wet);
        n.dry.connect(n.muffler); n.wet.connect(n.muffler); n.muffler.connect(n.output); n.output.connect(ctx.destination);
        chains.set(m, n);
        configure(m, n, true);
        return n;
      };
      const curve = amount => {
        const samples = 1024, out = new Float32Array(samples);
        for (let i = 0; i < samples; i++) { const x = i * 2 / samples - 1; out[i] = amount ? Math.tanh(x * amount) / Math.tanh(amount) : x; }
        return out;
      };
      const rates = { slowed: 0.85, spedUp: 1.22 };
      const configure = (m, n, immediate) => {
        const ctx = context, t = ctx.currentTime, glide = immediate ? 0 : 0.25;
        const set = (param, value) => { param.cancelScheduledValues(t); if (glide) param.setTargetAtTime(value, t, glide / 3); else param.value = value; };
        const p = { shelf: 0, peak: 0, hp: 10, lp: 22000, drive: 0, threshold: 0, ratio: 1, depth: 0, wet: 0, dry: 1, gain: 1 };
        const room = (amount, dry = 1) => { p.wet = Math.max(p.wet, amount); p.dry = Math.min(p.dry, dry); };
        if (speed === 'slowed') { p.lp = Math.min(p.lp, 9000); }
        if (speed === 'spedUp') p.peak += 2;
        if (effects.has('reverb')) room(0.4, 0.85);
        if (effects.has('bass')) { p.shelf += 9; p.gain *= 0.82; }
        if (effects.has('vocal')) { p.peak += 5; p.hp = Math.max(p.hp, 120); p.shelf -= 2; }
        if (effects.has('muffled')) { p.lp = Math.min(p.lp, 650); p.gain *= 1.15; room(0.12); }
        if (effects.has('spatial')) { p.depth = Math.max(p.depth, 0.85); room(0.15); }
        if (effects.has('lofi')) { p.lp = Math.min(p.lp, 3400); p.hp = Math.max(p.hp, 260); p.drive = Math.max(p.drive, 2.2); p.gain *= 0.9; room(0.08); }
        if (effects.has('night')) { p.threshold = Math.min(p.threshold, -34); p.ratio = Math.max(p.ratio, 8); p.gain *= 1.6; }
        p.gain = Math.min(Math.max(p.gain, 0.5), 2);
        set(n.lowshelf.gain, p.shelf); set(n.peak.gain, p.peak); set(n.highpass.frequency, p.hp); set(n.lowpass.frequency, p.lp);
        n.shaper.curve = p.drive ? curve(p.drive) : null;
        set(n.compressor.threshold, p.threshold); set(n.compressor.ratio, p.ratio);
        set(n.lfoDepth.gain, p.depth); set(n.wet.gain, p.wet); set(n.dry.gain, p.dry); set(n.output.gain, p.gain);
        set(n.muffler.frequency, muffled ? muffleCutoff : 22000);
      };
      const applyRate = m => {
        const rate = rates[speed];
        if (rate) { m.preservesPitch = false; m.playbackRate = rate; m.__ashaRate = true; }
        else if (m.__ashaRate) { m.playbackRate = 1; m.preservesPitch = true; m.__ashaRate = false; }
      };
      const apply = () => {
        const m = pick();
        if (!m) return { effects: false };
        applyRate(m);
        const needsGraph = !native && (effects.size > 0 || speed !== 'original' || muffled);
        const n = needsGraph || chains.has(m) ? chain(m) : null;
        if (n) { configure(m, n, false); context.resume?.(); }
        // Without Web Audio the muffler can only turn the volume down.
        if (n && native) { n.output.gain.value = 1; }
        if (!n) { if (muffled && !native) { if (m.__ashaVolume == null) { m.__ashaVolume = m.volume; m.volume = m.volume * 0.35; } } else if (m.__ashaVolume != null) { m.volume = m.__ashaVolume; m.__ashaVolume = null; } }
        return { effects: !!n || !needsGraph, processing: canProcess(m) };
      };

      const state = () => {
        const m = pick();
        if (!m) return null;
        return Object.assign(info(), {
          playing: !m.paused && !m.ended, time: m.currentTime || 0, duration: isFinite(m.duration) ? m.duration : 0,
          volume: m.__ashaVolume ?? m.volume, muted: m.muted, rate: m.playbackRate,
          hasNext: !!handlers.nexttrack || !!document.querySelector('.ytp-next-button:not([aria-disabled="true"])'),
          hasPrevious: !!handlers.previoustrack, video: m instanceof HTMLVideoElement && m.videoWidth > 0,
          effects: canProcess(m), mode,
          // A plain file's address, which the iPhone can play itself with effects.
          source: /^(https?|file):/.test(m.currentSrc || '') ? m.currentSrc : '',
          ad: !!document.querySelector('.html5-video-player.ad-showing, .html5-video-player.ad-interrupting')
        });
      };

      let last = '';
      const report = force => {
        const s = state();
        const key = s ? JSON.stringify([s.title, s.artist, s.artwork, s.playing, Math.floor(s.time), s.duration, s.volume, s.muted, s.hasNext, s.mode]) : 'none';
        if (!force && key === last) return;
        last = key;
        post(s ? Object.assign({ type: 'state' }, s) : { type: 'gone' });
      };
      let timer = null;
      const schedule = () => {
        const m = pick();
        const live = m && !m.paused;
        if (live && !timer) timer = setInterval(() => report(false), 500);
        if (!live && timer) { clearInterval(timer); timer = null; }
      };
      onMedia = (type, event) => {
        if (!(event.target instanceof HTMLMediaElement)) return;
        if (type === 'playing' || type === 'play') { current = event.target; if (mode !== 'original|' || muffled) apply(); }
        schedule(); report(true);
      };
      for (const type of mediaTypes) document.addEventListener(type, event => onMedia(type, event), true);
      addEventListener('pagehide', () => post({ type: 'gone' }));

      const click = selector => { const b = document.querySelector(selector); if (b) { b.click(); return true; } return false; };
      Object.defineProperty(globalThis, '__ashaMusic', { value: Object.freeze({
        state: () => state(),
        toggle: () => { const m = pick(); if (!m) return false; if (m.paused) { m.play()?.catch?.(() => {}); } else m.pause(); return true; },
        play: () => pick()?.play()?.catch?.(() => {}) ?? null,
        pause: () => pick()?.pause() ?? null,
        seek: t => { const m = pick(); if (m && isFinite(t)) m.currentTime = Math.max(0, Math.min(t, isFinite(m.duration) ? m.duration - 0.25 : t)); return true; },
        skip: d => { const m = pick(); if (m) m.currentTime = Math.max(0, m.currentTime + d); return true; },
        volume: v => { const m = pick(); if (!m) return null; const value = Math.max(0, Math.min(1, v)); if (m.__ashaVolume != null) { m.__ashaVolume = value; m.volume = value * 0.35; } else m.volume = value; m.muted = false; return value; },
        mute: () => { const m = pick(); if (m) m.muted = !m.muted; return m?.muted ?? null; },
        next: () => { if (handlers.nexttrack) { try { handlers.nexttrack({ action: 'nexttrack' }); return true; } catch (_) {} } return click('.ytp-next-button'); },
        previous: () => {
          if (handlers.previoustrack) { try { handlers.previoustrack({ action: 'previoustrack' }); return true; } catch (_) {} }
          const m = pick(); if (m) m.currentTime = 0; return !!m;
        },
        mode: value => { setMode(value); return apply(); },
        native: on => {
          native = !!on;
          // Hand over: whatever the page did is reset to neutral.
          const m = pick();
          if (native && m && chains.has(m)) { const saved = mode, savedMuffle = muffled; setMode('original|'); muffled = false; configure(m, chains.get(m), true); setMode(saved); muffled = savedMuffle; }
          return apply();
        },
        muffle: on => { muffled = !!on; return apply(); },
        cutoff: hz => { muffleCutoff = hz; return muffled ? apply() : null; }
      }) });
    })();
    """#
}
