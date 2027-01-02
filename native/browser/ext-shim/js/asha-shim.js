// Asha's extension shim, JavaScript half. Loaded first in an extension's
// background and pages (see AshaExtShim.patch). It only adds what WebKit
// doesn't have: a namespace that is already there is left alone. Calls go to
// Asha through native messaging; Asha's events come back on a native port.
(() => {
  'use strict';
  const g = globalThis;
  if (g.__ashaShim) return;
  g.__ashaShim = true;

  const chrome = g.chrome || (g.chrome = {});
  const browser = g.browser;
  const APP = 'asha.ext-shim';
  const runtime = () => (browser && browser.runtime) || chrome.runtime;

  let lastError = null;
  const setLastError = (error) => {
    lastError = error ? { message: String((error && error.message) || error) } : null;
  };
  if (chrome.runtime && !('lastError' in chrome.runtime)) {
    try { Object.defineProperty(chrome.runtime, 'lastError', { get: () => lastError, configurable: true }); } catch (_) {}
  }

  const send = (ns, method, args) => {
    const rt = runtime();
    if (!rt || !rt.sendNativeMessage) return Promise.reject(new Error(`${ns}.${method} isn't available in Asha.`));
    return Promise.resolve(rt.sendNativeMessage(APP, { ns, method, args: JSON.parse(JSON.stringify(args)) }));
  };

  // Works both ways Chrome does: a callback as the last argument, or a promise.
  // Every function and event the shim adds says what it is, so the probe in
  // tests/ can count them honestly: 'shim' does the real thing through Asha,
  // 'stub' answers without doing anything, 'unsupported' always fails.
  const tag = (fn, kind) => { try { Object.defineProperty(fn, '__asha', { value: kind }); } catch (_) {} return fn; };
  const call = (ns, method, prepare) => tag((...args) => {
    const callback = typeof args[args.length - 1] === 'function' ? args.pop() : null;
    const promise = Promise.resolve(prepare ? prepare(...args) : args).then((ready) => send(ns, method, ready));
    if (!callback) return promise;
    promise.then((result) => { setLastError(null); callback(result); },
                 (error) => { setLastError(error); try { callback(); } finally { setLastError(null); } });
  }, 'shim');
  const value = (result) => tag((...args) => {
    const callback = typeof args[args.length - 1] === 'function' ? args.pop() : null;
    const resolved = typeof result === 'function' ? result(...args) : result;
    if (callback) { setTimeout(() => callback(resolved), 0); return; }
    return Promise.resolve(resolved);
  }, 'stub');
  const unsupported = (fn) => tag(fn, 'unsupported');

  // Events, fired from Asha's native port.
  const listeners = new Map();
  let port = null;
  const openPort = () => {
    if (port) return;
    const rt = runtime();
    if (!rt || !rt.connectNative) return;
    try {
      port = rt.connectNative(APP);
      port.onMessage.addListener((message) => {
        const set = listeners.get(`${message.ns}.${message.event}`);
        if (set) for (const fn of [...set]) { try { fn(...(message.args || [])); } catch (e) { console.error(e); } }
      });
      port.onDisconnect.addListener(() => { port = null; });
    } catch (_) { port = null; }
  };
  const event = (ns, name, native = true) => {
    const key = `${ns}.${name}`;
    if (!listeners.has(key)) listeners.set(key, new Set());
    const set = listeners.get(key);
    return {
      __asha: native ? 'shim' : 'stub',
      addListener(fn) { set.add(fn); if (native) openPort(); },
      removeListener(fn) { set.delete(fn); },
      hasListener(fn) { return set.has(fn); },
      hasListeners() { return set.size > 0; },
      _fire(...args) { for (const fn of [...set]) fn(...args); },
    };
  };
  const quiet = (ns, name) => event(ns, name, false);

  const define = (name, build) => {
    if (chrome[name]) return;
    const made = build();
    try { chrome[name] = made; } catch (_) { try { Object.defineProperty(chrome, name, { value: made, configurable: true }); } catch (_) {} }
    if (browser && !browser[name]) { try { browser[name] = made; } catch (_) {} }
  };

  // A stub that answers without doing anything, so an extension that only
  // reads or watches a setting at startup keeps running.
  const setting = (initial) => ({
    get: value({ value: initial, levelOfControl: 'controllable_by_this_extension' }),
    set: value(undefined),
    clear: value(undefined),
    onChange: quiet('setting', 'onChange'),
  });

  // Errors the extension doesn't catch go to Asha's log, so a broken
  // extension says why.
  const report = (kind, detail) => {
    const text = detail && typeof detail === 'object'
      ? `${detail.name || 'Error'}: ${detail.message || JSON.stringify(detail)}\n${(detail.stack || '').split('\n').slice(0, 3).join('\n')}`
      : String(detail);
    const where = /((?:webkit-extension|safari-web-extension):\/\/[^\s)]+?):(\d+):(\d+)/.exec(text);
    const sendIt = (snippet) => {
      try { send('log', kind, [text.slice(0, 600) + (snippet ? `\n  at: ${snippet}` : ''), String(g.location && g.location.pathname)]).catch(() => {}); } catch (_) {}
    };
    if (!where || typeof fetch !== 'function') return sendIt('');
    // The extension's own code around the error, so the log shows what it called.
    fetch(where[1]).then((r) => r.text()).then((code) => {
      const line = code.split('\n')[+where[2] - 1] || '';
      const col = +where[3];
      sendIt(line.slice(Math.max(0, col - 120), col + 80));
    }).catch(() => sendIt(''));
  };
  if (typeof g.addEventListener === 'function') {
    g.addEventListener('error', (e) => report('error', e.error || e.message));
    g.addEventListener('unhandledrejection', (e) => report('rejection', e.reason));
  }
  if (g.console && typeof g.console.error === 'function') {
    const original = g.console.error.bind(g.console);
    let sent = 0;
    g.console.error = (...args) => {
      if (sent++ < 20) report('console', args.map((a) => (a && a.message) || (typeof a === 'object' ? (() => { try { return JSON.stringify(a); } catch (_) { return String(a); } })() : String(a))).join(' '));
      return original(...args);
    };
  }

  // WebKit gives extensions both chrome.* and browser.*, which can be
  // different objects: everything below is done on both.
  const roots = [chrome, browser].filter((r, i, a) => r && typeof r === 'object' && a.indexOf(r) === i);
  const nsOf = (root, path) => path.split('.').reduce((o, k) => (o ? o[k] : undefined), root);

  // Single functions and constants WebKit lacks inside namespaces it has.
  // WebKit's namespace objects don't always take a new property, and some
  // list a member that reads as undefined. When a member can't be set on the
  // object, it is kept here, and the namespace is later replaced by a proxy
  // that answers with it (installNamespaces, at the end of this section).
  // WebKit can hand out a new namespace object on every read of
  // chrome.tabs, so what was set on one object may be gone on the next read.
  // Overrides are therefore kept by root and namespace name, and a member
  // counts as set only when a fresh read from the root shows it.
  const overrides = new Map();
  const overridesFor = (root, nsName) => {
    if (!overrides.has(root)) overrides.set(root, new Map());
    const byName = overrides.get(root);
    if (!byName.has(nsName)) byName.set(nsName, new Map());
    return byName.get(nsName);
  };
  // A proxy in front of a whole WebKit namespace broke Dark Reader and
  // others on macOS 15.8 when every namespace got one, so only these do:
  // webNavigation and webRequest for what full uBlock Origin needs, tabs and
  // windows so late listeners (Tampermonkey) reach Asha's wrapper, menus for
  // the patterns WebKit refuses.
  const PROXY_OK = new Set(['webNavigation', 'webRequest', 'tabs', 'windows', 'menus', 'contextMenus']);
  const setMember = (ns, name, made, root = null, nsName = '') => {
    const fresh = () => { try { return root && nsName ? nsOf(root, nsName) : ns; } catch (_) { return ns; } };
    const holds = () => { try { const f = fresh(); return !!f && f[name] === made; } catch (_) { return false; } };
    try { ns[name] = made; } catch (_) {}
    if (!holds()) { try { Object.defineProperty(ns, name, { value: made, configurable: true, enumerable: true, writable: true }); } catch (_) {} }
    if (!holds() && root && PROXY_OK.has(nsName)) overridesFor(root, nsName).set(name, made);
  };
  const fill = (ns, name, made, nsName = '', root = null) => {
    if (!ns) return;
    let current;
    try { current = ns[name]; } catch (_) {}
    if (current !== undefined && current !== null) return;
    setMember(ns, name, made, root, nsName);
  };
  const badgeColors = new Map();
  const setBadgeTextColor = value(({ color, tabId } = {}) => { badgeColors.set(tabId ?? -1, color); });
  const getBadgeTextColor = value(({ tabId } = {}) => badgeColors.get(tabId ?? -1) ?? [255, 255, 255, 255]);
  for (const root of roots) {
    if (root.scripting) {
      fill(root.scripting, 'ExecutionWorld', { ISOLATED: 'ISOLATED', MAIN: 'MAIN' });
      fill(root.scripting, 'StyleOrigin', { AUTHOR: 'AUTHOR', USER: 'USER' });
    }
    // Asha shows the badge text but not its colour, so the colour is only kept.
    for (const action of [root.action, root.browserAction]) {
      fill(action, 'setBadgeTextColor', setBadgeTextColor);
      fill(action, 'getBadgeTextColor', getBadgeTextColor);
    }
    if (root.tabs) fill(root.tabs, 'TAB_ID_NONE', -1);
    // WebKit's runtime.getURL('') gives nothing; Chrome gives the extension's root.
    if (root.runtime && typeof root.runtime.getURL === 'function' && !root.runtime.getURL.__ashaFixed) {
      const getURL = root.runtime.getURL.bind(root.runtime);
      const fixed = (path) => getURL(path) || ((g.location && g.location.origin ? g.location.origin + '/' : '') + String(path || '').replace(/^\//, ''));
      Object.defineProperty(fixed, '__ashaFixed', { value: true });
      try { Object.defineProperty(root.runtime, 'getURL', { configurable: true, value: fixed }); } catch (_) {}
    }
  }

  // Every event of Chrome's API (from api/chrome-api.json). In a namespace
  // WebKit has, an event WebKit lacks is added as one that never fires, so
  // an extension that listens to it at startup keeps running.
  const CHROME_EVENTS = {"action":["onClicked","onUserSettingsChanged"],"alarms":["onAlarm"],"bookmarks":["onChanged","onChildrenReordered","onCreated","onImportBegan","onImportEnded","onMoved","onRemoved"],"commands":["onCommand"],"contextMenus":["onClicked"],"cookies":["onChanged"],"debugger":["onDetach","onEvent"],"declarativeContent":["onPageChanged"],"declarativeNetRequest":["onRuleMatchedDebug"],"devtools.inspectedWindow":["onResourceAdded","onResourceContentCommitted"],"devtools.network":["onRequestFinished","onNavigated"],"devtools.performance":["onProfilingStarted","onProfilingStopped"],"downloads":["onChanged","onCreated","onErased","onDeterminingFilename"],"fontSettings":["onDefaultFixedFontSizeChanged","onDefaultFontSizeChanged","onMinimumFontSizeChanged","onFontChanged"],"gcm":["onMessage","onMessagesDeleted","onSendError"],"history":["onVisited","onVisitRemoved"],"identity":["onSignInChanged"],"idle":["onStateChanged"],"instanceID":["onTokenRefresh"],"management":["onDisabled","onUninstalled","onInstalled","onEnabled"],"notifications":["onButtonClicked","onClicked","onClosed","onPermissionLevelChanged"],"omnibox":["onInputEntered","onInputChanged","onInputStarted","onInputCancelled","onDeleteSuggestion"],"permissions":["onRemoved","onAdded"],"proxy":["onProxyError"],"readingList":["onEntryAdded","onEntryRemoved","onEntryUpdated"],"runtime":["onConnect","onConnectExternal","onConnectNative","onEnabled","onExtensionLoaded","onSuspend","onStartup","onInstalled","onSuspendCanceled","onMessage","onMessageExternal","onRestartRequired","onUpdateAvailable","onUserScriptConnect","onUserScriptMessage"],"sessions":["onChanged"],"sidePanel":["onClosed","onOpened"],"storage":["onChanged"],"system.display":["onDisplayChanged"],"system.storage":["onAttached","onDetached"],"tabCapture":["onStatusChanged"],"tabGroups":["onCreated","onMoved","onRemoved","onUpdated"],"tabs":["onHighlighted","onRemoved","onUpdated","onAttached","onMoved","onDetached","onCreated","onActivated","onReplaced","onZoomChange"],"tts":["onVoicesChanged"],"ttsEngine":["onInstallLanguageRequest","onLanguageStatusRequest","onPause","onResume","onSpeak","onSpeakWithAudioStream","onStop","onUninstallLanguageRequest"],"webNavigation":["onReferenceFragmentUpdated","onCompleted","onHistoryStateUpdated","onCreatedNavigationTarget","onTabReplaced","onBeforeNavigate","onCommitted","onDOMContentLoaded","onErrorOccurred"],"webRequest":["onActionIgnored","onBeforeRequest","onBeforeSendHeaders","onSendHeaders","onHeadersReceived","onAuthRequired","onResponseStarted","onBeforeRedirect","onCompleted","onErrorOccurred"],"windows":["onRemoved","onCreated","onFocusChanged","onBoundsChanged"]};
  for (const root of roots) {
    for (const [path, names] of Object.entries(CHROME_EVENTS)) {
      const ns = nsOf(root, path);
      if (!ns || typeof ns !== 'object') continue;
      for (const name of names) fill(ns, name, quiet(path, name), path, root);
    }
  }

  // Each event of WebKit's own gets a thin wrapper of Asha's in its namespace
  // (WebKit may hand out a fresh event object on every read, so the wrapper
  // replaces the property, not the object). The wrapper fixes two refusals:
  //  - webRequest only watches: a listener that asks to block or to see
  //    headers is added again without those options, so it still sees
  //    requests (it can't block them);
  //  - a listener that a non-persistent background adds after its first run
  //    ("can only be registered during startup"), which Chrome takes, is kept
  //    by Asha. Those events are remembered, and on every later start Asha
  //    registers one listener of its own for each right away, which hands the
  //    event to the late listeners.
  const LATE_KEY = '__ashaLateEvents';
  const late = new Map();
  const lateSet = (path) => { if (!late.has(path)) late.set(path, new Set()); return late.get(path); };
  const natives = new Map();
  const hooked = new Set();
  // A namespace or event object read earlier may be stale by the time it is
  // used, so WebKit's own objects are always read again from the root.
  const ourObjects = new WeakSet();
  const liveNative = (path) => {
    const entry = natives.get(path);
    if (!entry) return undefined;
    try {
      const v = nsOf(entry.root, entry.nsName)[entry.name];
      if (v && !ourObjects.has(v) && !v.__ashaWrapper && typeof v.addListener === 'function') return v;
    } catch (_) {}
    return entry.ev;
  };
  const hookLate = (path) => {
    const ev = liveNative(path);
    if (!ev || hooked.has(path)) return;
    hooked.add(path);
    const set = lateSet(path);
    try { ev.addListener((...args) => { let result; for (const fn of [...set]) { const r = fn(...args); if (r !== undefined) result = r; } return result; }); } catch (_) {}
  };
  const UNSUPPORTED_EXTRA = ['blocking', 'asyncBlocking', 'requestHeaders', 'responseHeaders', 'extraHeaders', 'requestBody'];
  const wrapEvent = (obj, nsName, name, root) => {
    const path = `${nsName}.${name}`;
    let ev;
    try { ev = obj[name]; } catch (_) { return; }
    if (!ev || typeof ev.addListener !== 'function' || ev.__ashaWrapper || ev.__asha) return;
    if (!natives.has(path)) natives.set(path, { root, nsName, name, ev });
    const add = (fn, rest) => {
      try { return liveNative(path).addListener(fn, ...rest); } catch (error) {
        const message = String(error && error.message);
        if (nsName === 'webRequest' && Array.isArray(rest[1]) && rest[1].some((x) => UNSUPPORTED_EXTRA.includes(x))) {
          const kept = rest[1].filter((x) => !UNSUPPORTED_EXTRA.includes(x));
          report('webRequest', `${name}: ${rest[1].join(',')} isn't supported in WebKit; listening without it`);
          return add(fn, [rest[0]].concat(kept.length ? [kept] : []));
        }
        if (!/during startup/.test(message)) throw error;
        lateSet(path).add(fn);
        if (!hooked.has(path)) {
          report('late-listener', `${path} added after startup; kept by Asha, works from the next start`);
          const store = chrome.storage && chrome.storage.local;
          if (store) store.get(LATE_KEY, (got) => {
            const list = new Set((got && got[LATE_KEY]) || []);
            if (!list.has(path)) { list.add(path); store.set({ [LATE_KEY]: [...list] }); }
          });
        }
      }
    };
    const wrapper = {
      __ashaWrapper: true,
      addListener(fn, ...rest) { return add(fn, rest); },
      removeListener(fn) { lateSet(path).delete(fn); try { return liveNative(path).removeListener(fn); } catch (_) {} },
      hasListener(fn) { if (lateSet(path).has(fn)) return true; try { return liveNative(path).hasListener(fn); } catch (_) { return false; } },
      hasListeners() { if (lateSet(path).size) return true; try { const live = liveNative(path); return live.hasListeners ? live.hasListeners() : false; } catch (_) { return false; } },
    };
    ourObjects.add(wrapper);
    // A proxy goes in front only for the namespaces in PROXY_OK.
    setMember(obj, name, wrapper, root, nsName);
  };
  const WRAPPED = ['tabs', 'windows', 'webNavigation', 'webRequest', 'runtime', 'storage', 'alarms', 'action', 'browserAction', 'contextMenus', 'menus', 'commands', 'cookies', 'permissions', 'declarativeNetRequest', 'notifications'];
  for (const root of roots) {
    for (const nsName of WRAPPED) {
      let obj;
      try { obj = root[nsName]; } catch (_) { continue; }
      if (!obj || typeof obj !== 'object') continue;
      // WebKit doesn't always list its events as properties, so Chrome's list counts too.
      const names = new Set(Object.keys(obj).concat(Object.getOwnPropertyNames(Object.getPrototypeOf(obj) || {}), CHROME_EVENTS[nsName] || []));
      for (const name of names) if (/^on[A-Z]/.test(name)) wrapEvent(obj, nsName, name, root);
    }
    // uBlock Origin calls this after changing its filters; with nothing to
    // flush in WebKit it does nothing.
    if (root.webRequest) fill(root.webRequest, 'handlerBehaviorChanged', value(() => {}), 'webRequest', root);
    // Chrome skips context-menu patterns it can't use (uBlock Origin passes
    // "abp:*" links); WebKit refuses the whole item, so those patterns go.
    for (const nsName of ['menus', 'contextMenus']) {
      const ns = root[nsName];
      if (!ns || typeof ns.create !== 'function' || ns.create.__ashaMenus) continue;
      const usable = (p) => p === '<all_urls>' || /^(\*|https?|wss?|ftp|file|data):\/\//.test(p);
      const clean = (props) => {
        if (!props || typeof props !== 'object') return props;
        const out = Object.assign({}, props);
        for (const key of ['targetUrlPatterns', 'documentUrlPatterns']) {
          if (!Array.isArray(out[key])) continue;
          const kept = out[key].filter(usable);
          if (kept.length !== out[key].length) report('menus', `${key} ${out[key].filter((p) => !usable(p)).join(',')} isn't supported in WebKit; left out`);
          // Nothing usable left: the item must still not show everywhere.
          out[key] = kept.length ? kept : ['https://asha-never.invalid/*'];
        }
        return out;
      };
      // Called on WebKit's own object: its functions refuse a proxy as "this".
      const liveNs = () => { const v = root[nsName]; return v && !ourObjects.has(v) ? v : ns; };
      const originalCreate = ns.create;
      const originalUpdate = ns.update;
      const create = (props, ...rest) => { const live = liveNs(); return (live.create && !live.create.__ashaMenus ? live.create : originalCreate).call(live, clean(props), ...rest); };
      const update = (id, props, ...rest) => { const live = liveNs(); return (live.update && live.update !== update ? live.update : originalUpdate).call(live, id, clean(props), ...rest); };
      Object.defineProperty(create, '__ashaMenus', { value: true });
      setMember(ns, 'create', create, root, nsName);
      if (typeof ns.update === 'function') setMember(ns, 'update', update, root, nsName);
    }
  }

  // The shim runs in the background when it wasn't loaded by the script tag
  // that Asha puts in the extension's pages. WebKit runs a Manifest V3 worker
  // as a background page, so "is this a worker" isn't the test.
  const fromPageTag = !!(g.document && g.document.currentScript && g.document.currentScript.hasAttribute('data-asha-page'));
  if (!fromPageTag) {
    // Registered synchronously, as WebKit requires. Storage answers too late
    // for this, so the tab and navigation events extensions most often add
    // late are always covered, plus those remembered in localStorage where the
    // background has it.
    const common = ['tabs.onUpdated', 'tabs.onRemoved', 'tabs.onActivated', 'tabs.onCreated', 'tabs.onReplaced',
      'windows.onFocusChanged', 'windows.onRemoved', 'webNavigation.onBeforeNavigate', 'webNavigation.onCommitted', 'webNavigation.onCompleted'];
    let remembered = [];
    try { remembered = JSON.parse((g.localStorage && g.localStorage.getItem(LATE_KEY)) || '[]'); } catch (_) {}
    for (const path of new Set(common.concat(remembered))) hookLate(path);
    if (chrome.storage && chrome.storage.local && g.localStorage) {
      chrome.storage.local.get(LATE_KEY, (got) => {
        try { g.localStorage.setItem(LATE_KEY, JSON.stringify((got && got[LATE_KEY]) || [])); } catch (_) {}
      });
    }
  }

  // Namespaces whose members couldn't be set directly get a proxy in their
  // place on chrome/browser; if even that can't be set, chrome and browser
  // themselves are replaced by proxies.
  // The proxy holds no namespace object of its own: every read goes to the
  // namespace WebKit hands out now, and its functions run on that object.
  const proxyFor = (root, key, ns) => {
    const extra = overridesFor(root, key);
    const live = () => { let v; try { v = root[key]; } catch (_) {} return v && !ourObjects.has(v) ? v : ns; };
    const made = new Proxy({}, {
      get(_, prop) {
        if (extra.has(prop)) return extra.get(prop);
        const target = live();
        const v = target[prop];
        return typeof v === 'function' && !v.__asha ? v.bind(target) : v;
      },
      has(_, prop) { return extra.has(prop) || prop in live(); },
      set(_, prop, v) { extra.set(prop, v); return true; },
      ownKeys() { return [...new Set(Reflect.ownKeys(live()).concat([...extra.keys()]))]; },
      getOwnPropertyDescriptor(_, prop) {
        if (extra.has(prop)) return { value: extra.get(prop), configurable: true, enumerable: true, writable: true };
        const d = Reflect.getOwnPropertyDescriptor(live(), prop);
        return d ? Object.assign({}, d, { configurable: true }) : undefined;
      },
    });
    ourObjects.add(made);
    return made;
  };
  const installNamespaces = () => {
    let how = [];
    for (const root of roots) {
      const rootExtra = new Map();
      const byName = overrides.get(root) || new Map();
      for (const [key, extra] of byName) {
        if (!extra.size || key.includes('.')) continue;
        let ns;
        try { ns = root[key]; } catch (_) { continue; }
        if (!ns) continue;
        const made = proxyFor(root, key, ns);
        try { Object.defineProperty(root, key, { value: made, configurable: true, enumerable: true, writable: true }); } catch (_) {}
        let ok = false;
        try { ok = root[key] === made; } catch (_) {}
        if (ok) how.push(key + ':namespace'); else rootExtra.set(key, made);
      }
      if (rootExtra.size) {
        const rootProxy = new Proxy(root, {
          get(target, prop) { if (rootExtra.has(prop)) return rootExtra.get(prop); return Reflect.get(target, prop, target); },
          has(target, prop) { return rootExtra.has(prop) || Reflect.has(target, prop); },
        });
        for (const name of ['chrome', 'browser']) {
          if (g[name] !== root) continue;
          try { Object.defineProperty(g, name, { value: rootProxy, configurable: true, enumerable: true, writable: true }); } catch (_) { try { g[name] = rootProxy; } catch (_) {} }
          how.push(name + (g[name] === rootProxy ? ':root' : ':FAILED') + '(' + [...rootExtra.keys()].join(',') + ')');
        }
      }
    }
    if (how.length) report('install', how.join(' '));
  };
  installNamespaces();

  // An extension's DevTools page says when the Web Inspector loaded it, so
  // the log (and the tests) can tell whether its panel can appear.
  try {
    const manifest = chrome.runtime && chrome.runtime.getManifest ? chrome.runtime.getManifest() : {};
    const page = manifest.devtools_page && '/' + String(manifest.devtools_page).replace(/^\//, '');
    if (page && g.location && g.location.pathname === page) {
      // The inspector's pages may not reach Asha directly, so the message
      // also goes to the extension's background, which passes it on.
      const tell = (text) => {
        report('devtools', text);
        try { const p = chrome.runtime.sendMessage({ __ashaLog: ['devtools', text] }); if (p && p.catch) p.catch(() => {}); } catch (_) {}
      };
      const keys = chrome.devtools ? Object.keys(chrome.devtools).join(',') : '';
      tell(`devtools page loaded, chrome.devtools ${chrome.devtools ? 'present (' + keys + ')' : 'missing'}`);
      const panels = chrome.devtools && chrome.devtools.panels;
      if (panels && typeof panels.create === 'function') {
        const create = panels.create.bind(panels);
        // Chrome lets the icon be an empty string (React DevTools passes ""),
        // WebKit refuses it: use the extension's own icon instead.
        const icons = manifest.icons || {};
        const sizes = Object.keys(icons).sort((a, b) => b - a);
        const fallbackIcon = sizes.length ? '/' + String(icons[sizes[0]]).replace(/^\//, '') : '';
        const wrapped = (title, iconPath, pagePath, callback) => {
          tell(`panel created: ${title}`);
          const icon = iconPath || fallbackIcon;
          const done = (panel) => { tell(`panel ready: ${title}`); return panel; };
          if (typeof callback === 'function') return create(title, icon, pagePath, (panel) => { done(panel); callback(panel); });
          const result = create(title, icon, pagePath);
          return result && typeof result.then === 'function' ? result.then(done) : result;
        };
        try { panels.create = wrapped; } catch (_) {}
        if (chrome.devtools.panels.create !== wrapped) tell('panels.create could not be watched');
      }
      g.addEventListener && g.addEventListener('error', (e) => tell('error: ' + (e.message || e.error)));
    } else if (page && chrome.runtime && chrome.runtime.onMessage) {
      chrome.runtime.onMessage.addListener((message) => {
        if (message && Array.isArray(message.__ashaLog)) report(String(message.__ashaLog[0]), String(message.__ashaLog[1]));
      });
    }
  } catch (_) {}

  // contextMenus is called menus in WebKit.
  if (!chrome.contextMenus && chrome.menus) { try { chrome.contextMenus = chrome.menus; } catch (_) {} }

  define('notifications', () => ({
    create: call('notifications', 'create', (id, options) =>
      typeof id === 'object' && id !== null ? ['', id] : [id || '', options || {}]),
    update: value(true),
    clear: call('notifications', 'clear'),
    getAll: value({}),
    getPermissionLevel: value('granted'),
    onClicked: event('notifications', 'onClicked'),
    onClosed: event('notifications', 'onClosed'),
    onButtonClicked: event('notifications', 'onButtonClicked'),
    onShowSettings: quiet('notifications', 'onShowSettings'),
    onPermissionLevelChanged: quiet('notifications', 'onPermissionLevelChanged'),
    TemplateType: { BASIC: 'basic', IMAGE: 'image', LIST: 'list', PROGRESS: 'progress' },
  }));

  // Asha can't fetch a blob: or data: address an extension made, so the data
  // goes to Asha itself.
  const toBase64 = async (url) => {
    const buffer = await (await fetch(url)).arrayBuffer();
    let text = '';
    const bytes = new Uint8Array(buffer);
    for (let i = 0; i < bytes.length; i += 0x8000) text += String.fromCharCode(...bytes.subarray(i, i + 0x8000));
    return btoa(text);
  };
  define('downloads', () => ({
    download: call('downloads', 'download', async (options = {}) => {
      const copy = { ...options };
      if (/^(blob|data):/.test(copy.url || '')) { copy.dataBase64 = await toBase64(copy.url); delete copy.url; }
      return [copy];
    }),
    search: value([]),
    pause: value(undefined), resume: value(undefined), cancel: value(undefined),
    erase: value([]), removeFile: value(undefined), open: value(undefined), show: value(undefined),
    showDefaultFolder: value(undefined), acceptDanger: value(undefined),
    getFileIcon: value(undefined), setShelfEnabled: value(undefined), setUiOptions: value(undefined),
    onCreated: event('downloads', 'onCreated'),
    onChanged: event('downloads', 'onChanged'),
    onErased: quiet('downloads', 'onErased'),
    onDeterminingFilename: quiet('downloads', 'onDeterminingFilename'),
  }));

  define('offscreen', () => ({
    createDocument: call('offscreen', 'createDocument', (options = {}) => [options]),
    closeDocument: call('offscreen', 'closeDocument'),
    hasDocument: call('offscreen', 'hasDocument'),
    Reason: new Proxy({}, { get: (_, key) => String(key) }),
  }));
  if (chrome.runtime && !chrome.runtime.getContexts) {
    try { chrome.runtime.getContexts = call('runtime', 'getContexts', (filter = {}) => [filter]); } catch (_) {}
  }
  if (chrome.runtime && !chrome.runtime.ContextType) {
    try { chrome.runtime.ContextType = { TAB: 'TAB', POPUP: 'POPUP', BACKGROUND: 'BACKGROUND', OFFSCREEN_DOCUMENT: 'OFFSCREEN_DOCUMENT', SIDE_PANEL: 'SIDE_PANEL' }; } catch (_) {}
  }

  define('sidePanel', () => {
    let openOnAction = false;
    const panel = {
      setOptions: call('sidePanel', 'setOptions', (options = {}) => [options]),
      getOptions: value({ enabled: true }),
      open: call('sidePanel', 'open', (options = {}) => [options]),
      setPanelBehavior: value(({ openPanelOnActionClick } = {}) => { openOnAction = !!openPanelOnActionClick; }),
      getPanelBehavior: value(() => ({ openPanelOnActionClick: openOnAction })),
    };
    const action = chrome.action || chrome.browserAction;
    if (action && action.onClicked) action.onClicked.addListener(() => { if (openOnAction) panel.open({}); });
    return panel;
  });

  define('userScripts', () => ({
    register: call('userScripts', 'register', (scripts = []) => [scripts]),
    update: call('userScripts', 'update', (scripts = []) => [scripts]),
    unregister: call('userScripts', 'unregister', (filter = {}) => [filter]),
    getScripts: call('userScripts', 'getScripts', (filter = {}) => [filter]),
    configureWorld: value(undefined),
    resetWorldConfiguration: value(undefined),
    getWorldConfigurations: value([]),
    execute: unsupported(() => Promise.reject(new Error('userScripts.execute isn\'t available in Asha.'))),
  }));
  if (chrome.runtime && !chrome.runtime.onUserScriptMessage) {
    try { chrome.runtime.onUserScriptMessage = quiet('runtime', 'onUserScriptMessage'); chrome.runtime.onUserScriptConnect = quiet('runtime', 'onUserScriptConnect'); } catch (_) {}
  }

  define('tts', () => ({
    speak: call('tts', 'speak', (text, options = {}) => [String(text), Object.fromEntries(Object.entries(options).filter(([, v]) => typeof v !== 'function'))]),
    stop: call('tts', 'stop'),
    pause: value(undefined), resume: value(undefined),
    isSpeaking: value(false),
    getVoices: call('tts', 'getVoices'),
    onVoicesChanged: quiet('tts', 'onVoicesChanged'),
  }));

  define('tabCapture', () => ({
    capture: unsupported((_options, callback) => { setLastError(new Error('Asha can\'t capture a tab\'s audio yet.')); if (callback) callback(null); setLastError(null); }),
    getMediaStreamId: unsupported(call('tabCapture', 'getMediaStreamId')),
    getCapturedTabs: value([]),
    onStatusChanged: quiet('tabCapture', 'onStatusChanged'),
  }));

  define('idle', () => ({
    queryState: value('active'), setDetectionInterval: value(undefined), getAutoLockDelay: value(0),
    onStateChanged: quiet('idle', 'onStateChanged'),
  }));

  define('history', () => ({
    search: value([]), getVisits: value([]), addUrl: value(undefined), deleteUrl: value(undefined),
    deleteRange: value(undefined), deleteAll: value(undefined),
    onVisited: quiet('history', 'onVisited'), onVisitRemoved: quiet('history', 'onVisitRemoved'),
  }));

  define('bookmarks', () => ({
    getTree: value([{ id: '0', title: '', children: [{ id: '1', parentId: '0', title: 'Bookmarks Bar', children: [] }, { id: '2', parentId: '0', title: 'Other Bookmarks', children: [] }] }]),
    get: value([]), getChildren: value([]), getRecent: value([]), getSubTree: value([]), search: value([]),
    create: value((b = {}) => ({ id: String(Date.now()), ...b })), move: value({}), update: value({}),
    remove: value(undefined), removeTree: value(undefined),
    onCreated: quiet('bookmarks', 'onCreated'), onRemoved: quiet('bookmarks', 'onRemoved'),
    onChanged: quiet('bookmarks', 'onChanged'), onMoved: quiet('bookmarks', 'onMoved'),
    onChildrenReordered: quiet('bookmarks', 'onChildrenReordered'),
    onImportBegan: quiet('bookmarks', 'onImportBegan'), onImportEnded: quiet('bookmarks', 'onImportEnded'),
  }));

  define('topSites', () => ({ get: value([]) }));
  define('sessions', () => ({
    getRecentlyClosed: value([]), getDevices: value([]), restore: value(undefined), MAX_SESSION_RESULTS: 25,
    onChanged: quiet('sessions', 'onChanged'),
  }));
  define('management', () => {
    const self = () => {
      const m = chrome.runtime && chrome.runtime.getManifest ? chrome.runtime.getManifest() : {};
      return { id: chrome.runtime && chrome.runtime.id, name: m.name, version: m.version, enabled: true, type: 'extension', installType: 'normal', mayDisable: true, permissions: m.permissions || [], hostPermissions: m.host_permissions || [] };
    };
    return {
      getSelf: value(self), getAll: value(() => [self()]), get: value(self),
      setEnabled: value(undefined), uninstallSelf: value(undefined),
      onInstalled: quiet('management', 'onInstalled'), onUninstalled: quiet('management', 'onUninstalled'),
      onEnabled: quiet('management', 'onEnabled'), onDisabled: quiet('management', 'onDisabled'),
    };
  });
  define('privacy', () => ({
    network: { networkPredictionEnabled: setting(true), webRTCIPHandlingPolicy: setting('default'), webRTCMultipleRoutesEnabled: setting(true), webRTCNonProxiedUdpEnabled: setting(true) },
    services: { alternateErrorPagesEnabled: setting(false), autofillEnabled: setting(true), passwordSavingEnabled: setting(true), safeBrowsingEnabled: setting(true), searchSuggestEnabled: setting(true), spellingServiceEnabled: setting(false), translationServiceEnabled: setting(true) },
    websites: { hyperlinkAuditingEnabled: setting(true), referrersEnabled: setting(true), thirdPartyCookiesAllowed: setting(true), doNotTrackEnabled: setting(false), protectedContentEnabled: setting(true), topicsEnabled: setting(false), fledgeEnabled: setting(false), adMeasurementEnabled: setting(false) },
  }));
  define('proxy', () => ({ settings: setting({ mode: 'system' }), onProxyError: quiet('proxy', 'onProxyError') }));
  define('contentSettings', () => {
    const one = () => ({ get: value({ setting: 'allow' }), set: value(undefined), clear: value(undefined), getResourceIdentifiers: value([]) });
    return Object.fromEntries(['cookies', 'images', 'javascript', 'location', 'plugins', 'popups', 'notifications', 'microphone', 'camera', 'automaticDownloads', 'clipboard', 'sound'].map((k) => [k, one()]));
  });
  define('fontSettings', () => ({ getFontList: value([]), getFont: value({ fontId: '' }), setFont: value(undefined), clearFont: value(undefined), getDefaultFontSize: value({ pixelSize: 16 }), onFontChanged: quiet('fontSettings', 'onFontChanged') }));
  define('power', () => ({ requestKeepAwake: value(undefined), releaseKeepAwake: value(undefined) }));
  define('browsingData', () => {
    const none = value(undefined);
    return { remove: none, removeCache: none, removeCookies: none, removeHistory: none, removeLocalStorage: none, removeDownloads: none, removeFormData: none, removePasswords: none, removeIndexedDB: none, removeServiceWorkers: none, removeCacheStorage: none, settings: value({ options: {}, dataToRemove: {}, dataRemovalPermitted: {} }) };
  });
  define('declarativeContent', () => {
    function PageStateMatcher(o) { Object.assign(this, o); }
    function ShowAction() {}
    function ShowPageAction() {}
    function SetIcon(o) { Object.assign(this, o); }
    function RequestContentScript(o) { Object.assign(this, o); }
    const rules = { addRules: value(undefined), removeRules: value(undefined), getRules: value([]) };
    return { PageStateMatcher, ShowAction, ShowPageAction, SetIcon, RequestContentScript, onPageChanged: rules };
  });
  define('identity', () => ({
    getRedirectURL: tag((path = '') => `https://${chrome.runtime && chrome.runtime.id}.chromiumapp.org/${path}`, 'shim'),
    getProfileUserInfo: value({ email: '', id: '' }),
    getAuthToken: unsupported((_d, callback) => { setLastError(new Error('Asha has no Google sign-in for extensions.')); if (callback) callback(); setLastError(null); }),
    removeCachedAuthToken: value(undefined), clearAllCachedAuthTokens: value(undefined),
    launchWebAuthFlow: unsupported(() => Promise.reject(new Error('identity.launchWebAuthFlow isn\'t available in Asha yet.'))),
    onSignInChanged: quiet('identity', 'onSignInChanged'),
  }));
  define('gcm', () => ({ register: value(''), unregister: value(undefined), send: value(''), onMessage: quiet('gcm', 'onMessage'), onMessagesDeleted: quiet('gcm', 'onMessagesDeleted'), onSendError: quiet('gcm', 'onSendError') }));
  define('instanceID', () => ({ getID: value(''), getToken: value(''), getCreationTime: value(0), deleteID: value(undefined), deleteToken: value(undefined), onTokenRefresh: quiet('instanceID', 'onTokenRefresh') }));
  define('system', () => ({
    cpu: { getInfo: value({ numOfProcessors: navigator.hardwareConcurrency || 4, archName: 'arm64', modelName: '', features: [], processors: [] }) },
    memory: { getInfo: value({ capacity: 0, availableCapacity: 0 }) },
    display: { getInfo: value([]), onDisplayChanged: quiet('system.display', 'onDisplayChanged') },
    storage: { getInfo: value([]), onAttached: quiet('system.storage', 'onAttached'), onDetached: quiet('system.storage', 'onDetached') },
  }));
  define('search', () => ({ query: value(({ text } = {}) => { if (chrome.tabs) chrome.tabs.create({ url: 'https://www.google.com/search?q=' + encodeURIComponent(text || '') }); }) }));
  define('readingList', () => ({ addEntry: value(undefined), query: value([]), removeEntry: value(undefined), updateEntry: value(undefined), onEntryAdded: quiet('readingList', 'onEntryAdded'), onEntryRemoved: quiet('readingList', 'onEntryRemoved'), onEntryUpdated: quiet('readingList', 'onEntryUpdated') }));
  define('pageCapture', () => ({ saveAsMHTML: unsupported(() => Promise.reject(new Error('pageCapture isn\'t available in Asha.'))) }));
  define('debugger', () => ({ attach: unsupported(() => Promise.reject(new Error('debugger isn\'t available in Asha.'))), detach: value(undefined), sendCommand: unsupported(() => Promise.reject(new Error('debugger isn\'t available in Asha.'))), getTargets: value([]), onEvent: quiet('debugger', 'onEvent'), onDetach: quiet('debugger', 'onDetach') }));
  define('desktopCapture', () => ({ chooseDesktopMedia: unsupported((_s, _t, callback) => { if (typeof _t === 'function') _t(''); else if (callback) callback(''); return 0; }), cancelChooseDesktopMedia: value(undefined) }));
  define('ttsEngine', () => ({ onSpeak: quiet('ttsEngine', 'onSpeak'), onStop: quiet('ttsEngine', 'onStop'), onPause: quiet('ttsEngine', 'onPause'), onResume: quiet('ttsEngine', 'onResume') }));

  // storage.session for older WebKit: kept in memory while the background lives.
  if (chrome.storage && !chrome.storage.session) {
    const data = {};
    const pick = (keys) => keys == null ? { ...data } : typeof keys === 'string' ? (keys in data ? { [keys]: data[keys] } : {})
      : Array.isArray(keys) ? Object.fromEntries(keys.filter((k) => k in data).map((k) => [k, data[k]]))
      : Object.fromEntries(Object.entries(keys).map(([k, d]) => [k, k in data ? data[k] : d]));
    try {
      chrome.storage.session = {
        get: value((keys) => pick(keys)),
        set: value((items) => { Object.assign(data, items); }),
        remove: value((keys) => { for (const k of [].concat(keys)) delete data[k]; }),
        clear: value(() => { for (const k of Object.keys(data)) delete data[k]; }),
        setAccessLevel: value(undefined),
        getBytesInUse: value(0),
        onChanged: quiet('storage.session', 'onChanged'),
      };
    } catch (_) {}
  }
})();
