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

  // WebKit's webRequest only watches requests: a listener that asks to block
  // or to see headers is refused, and the extension's setup stops there. Such a
  // listener is added again without those options, so it still sees requests
  // (it can't block them), and Asha's log says so.
  const webRequest = chrome.webRequest;
  if (webRequest) {
    for (const name of Object.keys(webRequest).concat(Object.getOwnPropertyNames(Object.getPrototypeOf(webRequest) || {}))) {
      let ev;
      try { ev = webRequest[name]; } catch (_) { continue; }
      if (!ev || typeof ev.addListener !== 'function' || ev.__ashaWrapped) continue;
      const add = ev.addListener.bind(ev);
      try {
        Object.defineProperty(ev, 'addListener', { configurable: true, value: (fn, filter, extra) => {
          try { return add(fn, filter, extra); } catch (error) {
            if (!Array.isArray(extra)) throw error;
            const kept = extra.filter((x) => !['blocking', 'asyncBlocking', 'requestHeaders', 'responseHeaders', 'extraHeaders', 'requestBody'].includes(x));
            report('webRequest', `${name}: ${extra.join(',')} isn't supported in WebKit; listening without it`);
            return add(fn, filter, kept.length ? kept : undefined);
          }
        } });
        Object.defineProperty(ev, '__ashaWrapped', { value: true });
      } catch (_) {}
    }
  }

  // Single functions and constants WebKit lacks inside namespaces it has.
  const fill = (ns, name, made) => {
    if (!ns || name in ns) return;
    try { ns[name] = made; } catch (_) { try { Object.defineProperty(ns, name, { value: made, configurable: true }); } catch (_) {} }
  };
  if (chrome.scripting) {
    fill(chrome.scripting, 'ExecutionWorld', { ISOLATED: 'ISOLATED', MAIN: 'MAIN' });
    fill(chrome.scripting, 'StyleOrigin', { AUTHOR: 'AUTHOR', USER: 'USER' });
  }
  for (const action of [chrome.action, chrome.browserAction]) {
    if (!action) continue;
    // Asha shows the badge text but not its colour, so the colour is only kept.
    const colors = new Map();
    fill(action, 'setBadgeTextColor', value(({ color, tabId } = {}) => { colors.set(tabId ?? -1, color); }));
    fill(action, 'getBadgeTextColor', value(({ tabId } = {}) => colors.get(tabId ?? -1) ?? [255, 255, 255, 255]));
  }
  if (chrome.tabs) {
    // Asha's tab answers this natively (AshaExtTab.detectWebpageLocale); older
    // WebKit has no tabs.detectLanguage at all.
    fill(chrome.tabs, 'TAB_ID_NONE', -1);
  }
  // WebKit's runtime.getURL('') gives nothing; Chrome gives the extension's root.
  if (chrome.runtime && typeof chrome.runtime.getURL === 'function') {
    const getURL = chrome.runtime.getURL.bind(chrome.runtime);
    const root = () => (g.location && g.location.origin ? g.location.origin + '/' : '');
    const fixed = (path) => { const url = getURL(path); return url || (root() + String(path || '').replace(/^\//, '')); };
    try { Object.defineProperty(chrome.runtime, 'getURL', { configurable: true, value: fixed }); } catch (_) {}
    if (browser && browser.runtime && browser.runtime !== chrome.runtime) { try { Object.defineProperty(browser.runtime, 'getURL', { configurable: true, value: fixed }); } catch (_) {} }
  }

  // WebKit refuses a listener that a non-persistent background adds after its
  // first run ("can only be registered during startup"); Chrome takes it. The
  // shim keeps such listeners itself. The events they were for are remembered,
  // and on every later start the shim registers one listener of its own for
  // each of them right away, which hands the event to the late listeners.
  const LATE_KEY = '__ashaLateEvents';
  const late = new Map();
  const lateEvent = (path) => {
    if (late.has(path)) return late.get(path);
    const set = new Set();
    late.set(path, set);
    return set;
  };
  const eventAt = (path) => path.split('.').reduce((o, k) => (o ? o[k] : undefined), chrome);
  const hookLate = (path) => {
    const ev = eventAt(path);
    const set = lateEvent(path);
    if (!ev || ev.__ashaLate) return;
    try {
      ev.__ashaLateAdd.call(ev, (...args) => { let result; for (const fn of set) { const r = fn(...args); if (r !== undefined) result = r; } return result; });
    } catch (_) {}
    Object.defineProperty(ev, '__ashaLate', { value: true });
  };
  const wrapLate = (path, ev) => {
    if (!ev || typeof ev.addListener !== 'function' || ev.__ashaLateAdd) return;
    const add = ev.addListener;
    const remove = ev.removeListener;
    try {
      Object.defineProperty(ev, '__ashaLateAdd', { value: add });
      Object.defineProperty(ev, 'addListener', { configurable: true, value(fn, ...rest) {
        try { return add.call(this, fn, ...rest); } catch (error) {
          if (!/during startup/.test(String(error && error.message))) throw error;
          lateEvent(path).add(fn);
          if (!ev.__ashaLate) {
            report('late-listener', `${path} added after startup; kept by Asha, works from the next start`);
            chrome.storage && chrome.storage.local && chrome.storage.local.get(LATE_KEY, (got) => {
              const list = new Set((got && got[LATE_KEY]) || []);
              if (!list.has(path)) { list.add(path); chrome.storage.local.set({ [LATE_KEY]: [...list] }); }
            });
          }
        }
      } });
      if (typeof remove === 'function') Object.defineProperty(ev, 'removeListener', { configurable: true, value(fn) { lateEvent(path).delete(fn); try { return remove.call(this, fn); } catch (_) {} } });
    } catch (_) {}
  };
  // The shim runs in the background when it wasn't loaded by the script tag
  // that Asha puts in the extension's pages. WebKit runs a Manifest V3 worker
  // as a background page, so "is this a worker" isn't the test.
  const fromPageTag = !!(g.document && g.document.currentScript && g.document.currentScript.hasAttribute('data-asha-page'));
  if (!fromPageTag) {
    for (const ns of ['tabs', 'windows', 'webNavigation', 'runtime', 'storage', 'alarms', 'action', 'browserAction', 'contextMenus', 'menus', 'commands', 'cookies', 'webRequest', 'permissions', 'scripting', 'declarativeNetRequest']) {
      let obj;
      try { obj = chrome[ns]; } catch (_) { continue; }
      if (!obj) continue;
      for (const name of Object.keys(obj).concat(Object.getOwnPropertyNames(Object.getPrototypeOf(obj) || {}))) {
        if (!/^on[A-Z]/.test(name)) continue;
        let ev;
        try { ev = obj[name]; } catch (_) { continue; }
        wrapLate(`${ns}.${name}`, ev);
      }
    }
    // Registered synchronously, as WebKit requires. A worker can't read the
    // remembered list in time (storage answers later), so the tab and
    // navigation events that extensions most often add late are always
    // covered; a background page also gets every event remembered before.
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

  // Every event of Chrome's API (from api/chrome-api.json). In a namespace
  // WebKit has, an event WebKit lacks is added as one that never fires, so
  // an extension that listens to it at startup keeps running.
  const CHROME_EVENTS = {"action":["onClicked","onUserSettingsChanged"],"alarms":["onAlarm"],"bookmarks":["onChanged","onChildrenReordered","onCreated","onImportBegan","onImportEnded","onMoved","onRemoved"],"commands":["onCommand"],"contextMenus":["onClicked"],"cookies":["onChanged"],"debugger":["onDetach","onEvent"],"declarativeContent":["onPageChanged"],"declarativeNetRequest":["onRuleMatchedDebug"],"devtools.inspectedWindow":["onResourceAdded","onResourceContentCommitted"],"devtools.network":["onRequestFinished","onNavigated"],"devtools.performance":["onProfilingStarted","onProfilingStopped"],"downloads":["onChanged","onCreated","onErased","onDeterminingFilename"],"fontSettings":["onDefaultFixedFontSizeChanged","onDefaultFontSizeChanged","onMinimumFontSizeChanged","onFontChanged"],"gcm":["onMessage","onMessagesDeleted","onSendError"],"history":["onVisited","onVisitRemoved"],"identity":["onSignInChanged"],"idle":["onStateChanged"],"instanceID":["onTokenRefresh"],"management":["onDisabled","onUninstalled","onInstalled","onEnabled"],"notifications":["onButtonClicked","onClicked","onClosed","onPermissionLevelChanged"],"omnibox":["onInputEntered","onInputChanged","onInputStarted","onInputCancelled","onDeleteSuggestion"],"permissions":["onRemoved","onAdded"],"proxy":["onProxyError"],"readingList":["onEntryAdded","onEntryRemoved","onEntryUpdated"],"runtime":["onConnect","onConnectExternal","onConnectNative","onEnabled","onExtensionLoaded","onSuspend","onStartup","onInstalled","onSuspendCanceled","onMessage","onMessageExternal","onRestartRequired","onUpdateAvailable","onUserScriptConnect","onUserScriptMessage"],"sessions":["onChanged"],"sidePanel":["onClosed","onOpened"],"storage":["onChanged"],"system.display":["onDisplayChanged"],"system.storage":["onAttached","onDetached"],"tabCapture":["onStatusChanged"],"tabGroups":["onCreated","onMoved","onRemoved","onUpdated"],"tabs":["onHighlighted","onRemoved","onUpdated","onAttached","onMoved","onDetached","onCreated","onActivated","onReplaced","onZoomChange"],"tts":["onVoicesChanged"],"ttsEngine":["onInstallLanguageRequest","onLanguageStatusRequest","onPause","onResume","onSpeak","onSpeakWithAudioStream","onStop","onUninstallLanguageRequest"],"webNavigation":["onReferenceFragmentUpdated","onCompleted","onHistoryStateUpdated","onCreatedNavigationTarget","onTabReplaced","onBeforeNavigate","onCommitted","onDOMContentLoaded","onErrorOccurred"],"webRequest":["onActionIgnored","onBeforeRequest","onBeforeSendHeaders","onSendHeaders","onHeadersReceived","onAuthRequired","onResponseStarted","onBeforeRedirect","onCompleted","onErrorOccurred"],"windows":["onRemoved","onCreated","onFocusChanged","onBoundsChanged"]};
  for (const [path, names] of Object.entries(CHROME_EVENTS)) {
    const ns = path.split('.').reduce((o, k) => (o ? o[k] : undefined), chrome);
    if (!ns || typeof ns !== 'object') continue;
    for (const name of names) fill(ns, name, quiet(path, name));
  }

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
