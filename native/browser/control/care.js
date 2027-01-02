// Small kindnesses on every page, done where the person can see them and take them back.
// Boxes a shop ticked for you are unticked; shouting about "14 people looking" is said quietly; a
// pale "no" becomes as readable as the "yes" beside it; a long text you typed is kept in case the
// page loses it. Nothing is pressed for the person, nothing is hidden, and nothing read here leaves the Mac.
(() => {
  if (globalThis.__ashaCare || !/^https?:$/.test(location.protocol)) return;
  let on = { honest: false, drafts: false, quiet: false }, say = t => t, post = () => {}, kept = {}, clock = 0, seen = new WeakSet(), undone = false;
  const clean = t => String(t || "").replace(/\s+/g, " ").trim();
  const there = e => e.isConnected && (!e.checkVisibility || e.checkVisibility());
  const make = (tag, props = {}, ...inside) => { const e = Object.assign(document.createElement(tag), props); e.append(...inside); return e };

  // ---- the pigeon's few words at the bottom of the page
  let host = null, leaving = 0;
  const bubble = (text, buttons = [], ms = 9000) => {
    shut();
    host = document.createElement("div");
    host.style.cssText = "all:initial;position:fixed;left:18px;bottom:18px;z-index:2147483646";
    const root = host.attachShadow({ mode: "closed" }), sheet = new CSSStyleSheet();
    sheet.replaceSync(":host{all:initial}div{display:flex;gap:10px;align-items:center;flex-wrap:wrap;max-width:min(460px,calc(100vw - 36px));box-sizing:border-box;font:14px/1.4 -apple-system,system-ui,sans-serif;color:#f4f4f4;background:#1c1d21;border:1px solid #ffffff22;border-radius:16px;padding:11px 14px;box-shadow:0 10px 34px #0007}span{flex:1 1 180px}button{font:600 13px -apple-system,system-ui;color:#111;background:#ffd24a;border:0;border-radius:12px;padding:7px 12px}button+button{color:#f4f4f4;background:#ffffff1f}button:focus-visible{outline:2px solid #fff;outline-offset:2px}");
    root.adoptedStyleSheets = [sheet];
    const line = make("span", { role: "status" });
    root.append(make("div", {}, line, ...buttons.map(([label, act]) => make("button", { type: "button", textContent: label, onclick: ev => { ev.stopPropagation(); shut(); act() }, onmousedown: ev => ev.preventDefault() }))));
    document.documentElement.append(host);
    requestAnimationFrame(() => { line.textContent = "🐦 " + text });
    leaving = setTimeout(shut, ms);
  };
  const shut = () => { clearTimeout(leaving); host?.remove(); host = null };

  // ---- boxes ticked for you
  const MARKETING = /newsletter|special offers?|(exclusive|latest|marketing|promotional|partner) (offers?|deals?|emails?|news|updates?|communications?)|promotions?\b|marketing|third.part(y|ies)|(send|email|text) me|keep me (posted|updated|informed)|subscribe|рассылк|получать (новост|предлож|акци|рекл|письм|спец)|рекламн|розсилк|отримувати (новин|пропоз|акці|рекл|лист)|offres? (commerciales?|promotionnelles?|sp[eé]ciales?|de nos partenaires)|partenaires|lettre d.information|recevoir (des|les|par|nos)|werbung|angebote erhalten|ofertas|boletín/i;
  const NEEDED = /terms|conditions of|privacy policy|i (have read|accept)|remember|stay signed|keep me (signed|logged)|\bage\b|\b18\b|do not|don.t|opt.?out|запомнить|услови|соглас[^а-я]*на обработк|не (хочу|получать|присыл)|запам|умов|не (хочу|отрим|надсил)|conditions g[eé]n[eé]rales|se souvenir|rester connect|ne (pas|souhaite)|nicht/i;
  const SETTINGS = /settings|preferences|notification|subscriptions?|account|profile|options|настройк|param[eè]tres|unsubscribe/i;
  const named = box => clean([...(box.labels || [])].map(l => l.textContent).join(" ") || box.getAttribute("aria-label") || (box.parentElement?.textContent.length < 400 ? box.parentElement.textContent : "")).slice(0, 400);
  const boxes = () => {
    // In the person's own settings a tick is theirs.
    if (undone || SETTINGS.test(location.pathname)) return;
    const off = [];
    for (const box of document.querySelectorAll("input[type=checkbox]")) {
      if (seen.has(box)) continue;
      seen.add(box);
      if (!box.checked || box.disabled || box.required || touched.has(box) || !box.form && !box.closest("form,[role=form],[role=dialog],main")) continue;
      const text = named(box);
      if (!MARKETING.test(text) || NEEDED.test(text)) continue;
      box.click();
      if (!box.checked) off.push(box);
    }
    if (off.length) bubble(say(off.length === 1 ? "Someone ticked a box for you: “send me ads”. I unticked it." : "Someone ticked boxes for you: “send me ads”. I unticked them."), [[say("Put it back"), () => { undone = true; for (const b of off) if (b.isConnected && !b.checked) b.click() }]]);
  };
  const touched = new WeakSet();

  // ---- pressure, said quietly
  const PRESSURE = /\b\d+\s+(other\s+)?(people|persons?|customers|shoppers|travell?ers|guests|users)\s+(are\s+|is\s+|have\s+)?(currently\s+|also\s+|just\s+)?(viewing|looking|watching|bought|booked|added)|in\s+\d+\s+(people.s\s+)?(carts|baskets)|selling\s+(out\s+)?fast|almost\s+(gone|sold out)|hurry[,! ]|don.t\s+miss\s+out|last\s+chance|\d+\s+(человек|людей|покупател\S+|пользовател\S+)\s+(сейчас\s+)?(смотр\S+|просматрив\S+|купил\S*|добавил\S*)|(успей|торопи)\S*|последний\s+шанс|быстро\s+раскуп\S+|\d+\s+(людей|осіб|покупц\S+)\s+(зараз\s+)?(перегляда\S+|дивл\S+|купил\S+)|встигни|\d+\s+personnes?\s+(regardent|consultent|ont\s+achet\S+)|d[eé]p[eê]chez|derni[eè]re\s+chance/i;
  const quiet = root => {
    const walk = document.createTreeWalker(root, NodeFilter.SHOW_TEXT);
    let n, looked = 0;
    while ((n = walk.nextNode()) && looked++ < 6000) {
      const t = n.data; if (t.length < 6 || t.length > 160 || !PRESSURE.test(t)) continue;
      let e = n.parentElement;
      if (!e || /^(SCRIPT|STYLE|TEXTAREA|TITLE|NOSCRIPT)$/.test(e.nodeName) || e.closest("article p, [contenteditable], a[href], button, h1") || e.textContent.length > 200) continue;
      for (const [k, v] of [["opacity", ".5"], ["animation", "none"], ["color", "inherit"], ["background", "none"], ["font-weight", "400"], ["text-transform", "none"]]) e.style.setProperty(k, v, "important");
      e.title = say("The pigeon wouldn't rush because of this.");
    }
  };

  // ---- a "no" as easy to read as the "yes"
  const NO = /^(no[,.]? thanks?|no thank you|not now|reject( all)?( cookies)?|decline( all)?|deny( all)?|refuse( all)?|(continue|proceed) without (accepting|agreeing)|(use )?(only )?(necessary|essential)( cookies)?( only)?|skip|maybe later|нет[,.]? спасибо|не сейчас|отклонить( вс[её])?|отказаться|только необходимые|пропустить|ні[,.]? дякую|не зараз|відхилити( все| всі)?|відмовитися|лише необхідні|(tout )?refuser( tout)?|continuer sans accepter|non[,.]? merci|plus tard|(alle )?ablehnen|nein[,.]? danke)$/i;
  const YES = /accept|agree|allow|yes|subscribe|sign ?up|continue|get |claim|принять|соглас|разреш|да\b|подпис|прийняти|погодж|дозвол|accepter|autoriser|oui|akzeptieren|zustimmen/i;
  const light = c => { const m = /rgba?\(([\d.]+)[, ]+([\d.]+)[, ]+([\d.]+)(?:[,/ ]+([\d.]+))?/.exec(c); if (!m || m[4] === "0") return null; const f = v => (v /= 255) <= .03928 ? v / 12.92 : ((v + .055) / 1.055) ** 2.4; return .2126 * f(+m[1]) + .7152 * f(+m[2]) + .0722 * f(+m[3]) };
  const ground = e => { for (; e; e = e.parentElement) { const l = light(getComputedStyle(e).backgroundColor); if (l != null) return l } return 1 };
  const fair = root => {
    for (const no of root.querySelectorAll("button, a, [role=button], span, div")) {
      const t = clean(no.textContent); if (t.length > 40 || !NO.test(t) || seen.has(no) || !there(no) || no.querySelector("button, a, [role=button], input") || /^(SPAN|DIV)$/.test(no.nodeName) && getComputedStyle(no).cursor !== "pointer") continue;
      seen.add(no);
      let box = no.parentElement, yes = null;
      for (let i = 0; i < 6 && box && !yes; i++, box = box.parentElement) yes = [...box.querySelectorAll("button, a, [role=button]")].find(b => b !== no && !b.contains(no) && there(b) && clean(b.textContent).length < 60 && YES.test(clean(b.textContent)) && !NO.test(clean(b.textContent)));
      if (!yes) continue;
      const a = getComputedStyle(no), b = getComputedStyle(yes), back = ground(no), ink = light(a.color) ?? back, contrast = (Math.max(back, ink) + .05) / (Math.min(back, ink) + .05);
      const small = parseFloat(a.fontSize) < parseFloat(b.fontSize) * .92, faint = contrast < 4.5 || +a.opacity < .85;
      if (!small && !faint) continue;
      const set = (k, v) => no.style.setProperty(k, v, "important");
      if (small) set("font-size", b.fontSize);
      if (faint) { set("opacity", "1"); set("color", back > .18 ? "#111" : "#fff"); set("visibility", "visible") }
      set("text-decoration", "underline"); set("text-underline-offset", "3px");
    }
  };

  // ---- a free trial, about to begin
  const START = /(start|try|begin|get|claim|activate).{0,24}(free|trial)|free trial|trial starten|(начать|активировать|попробовать|оформить).{0,30}(бесплатн|пробн)|(почати|активувати|спробувати).{0,30}(безкоштовн|пробн)|(commencer|essayer|d[eé]marrer|profiter).{0,30}(essai|gratuit)|essai gratuit/i;
  const LENGTH = [/(\d{1,3})[\s-]*(day|week|month)s?[\s-]*(free|trial)/i, /free[^.!?\n]{0,30}?(\d{1,3})[\s-]*(day|week|month)/i, /trial[^.!?\n]{0,30}?(\d{1,3})[\s-]*(day|week|month)/i, /(\d{1,3})[\s-]*(дн|день|дня|недел|месяц)[^.!?\n]{0,20}(бесплатн|пробн)/i, /(бесплатн|пробн)[^.!?\n]{0,30}?(\d{1,3})[\s-]*(дн|день|недел|месяц)/i, /(\d{1,3})[\s-]*(дн|день|тижд|місяц)[^.!?\n]{0,20}(безкоштовн|пробн)/i, /(\d{1,3})[\s-]*(jour|semaine|mois)s?[^.!?\n]{0,20}(gratuit|essai)/i, /(essai|gratuit)[^.!?\n]{0,30}?(\d{1,3})[\s-]*(jour|semaine|mois)/i];
  const lasting = text => { for (const re of LENGTH) { const m = re.exec(text); if (!m) continue; const n = +m.slice(1).find(x => /^\d+$/.test(x)), unit = m.slice(1).find(x => /^(day|week|month|дн|день|дня|недел|месяц|тижд|місяц|jour|semaine|mois)/i.test(x)) || "day"; const days = n * (/^(week|недел|тижд|semaine)/i.test(unit) ? 7 : /^(month|месяц|місяц|mois)/i.test(unit) ? 30 : 1); if (days > 0 && days <= 366) return days } return 0 };
  const trial = ev => {
    const b = ev.composedPath().find(e => e.matches?.("button, a, [role=button], input[type=submit]")); if (!b || !ev.isTrusted) return;
    const label = clean(b.value || b.textContent || b.getAttribute("aria-label")); if (label.length > 80 || !START.test(label)) return;
    const near = b.closest("form, section, [role=dialog], main") || document.body, days = lasting(label) || lasting(clean(near.textContent).slice(0, 6000)) || lasting(clean(document.body.textContent).slice(0, 60000));
    if (days) post({ kind: "trial", days });
  };

  // ---- the long text the page may lose
  const SECRET = /seed|mnemonic|recovery|private.?key|secret|passphrase|password|token|card|cvc|cvv|iban|\botp\b|one.time|парол|ключ|фраз|карт/i;
  const field = e => e?.localName === "textarea" || e?.isContentEditable && e.closest("[contenteditable]") === e || e?.localName === "input" && /^(text|)$/.test(e.type) ? e : e?.isContentEditable ? e.closest("[contenteditable]") : null;
  const about = e => [e.name, e.id, e.getAttribute("aria-label"), e.getAttribute("placeholder"), e.getAttribute("autocomplete"), ...[...(e.labels || [])].map(l => l.textContent)].join(" ");
  const place = e => { const all = [...document.querySelectorAll(e.localName === "textarea" ? "textarea" : e.localName === "input" ? "input" : "[contenteditable]")]; return location.pathname + "|" + clean(e.name || e.getAttribute("aria-label") || e.getAttribute("placeholder") || e.localName).slice(0, 60) + "|" + all.indexOf(e) };
  const text = e => "value" in e && e.localName !== "div" ? e.value : e.innerText;
  let last = new WeakMap(), saving = 0, waiting = null;
  const typed = ev => {
    const e = field(ev.composedPath()[0]); if (!e || !ev.isTrusted || SECRET.test(about(e)) || e.closest("[data-asha-awake]")) return;
    const now = text(e), key = place(e);
    // From long to nothing while the page stands: it was sent, or thrown away on purpose.
    if (!clean(now) && (last.get(e) || "").length >= 60) { last.set(e, ""); delete kept[key]; waiting = null; post({ kind: "forget", key }); return }
    last.set(e, now);
    if (clean(now).length < 60) return;
    waiting = { kind: "keep", key, text: now.slice(0, 50000) }; kept[key] = waiting.text;
    if (!saving) saving = setTimeout(flush, 1200);
  };
  const flush = () => { clearTimeout(saving); saving = 0; if (waiting) post(waiting); waiting = null };
  const offered = new WeakSet();
  const offer = ev => {
    const e = field(ev.composedPath()[0]); if (!e || offered.has(e)) return;
    const key = place(e), was = kept[key]; if (!was || clean(text(e)).length > 3) return;
    offered.add(e);
    // It stands on the page: then it was sent, not lost.
    if (clean(document.body.textContent).includes(clean(was).slice(0, 60))) { delete kept[key]; post({ kind: "forget", key }); return }
    bubble(say("The page lost your text. I didn't.") + " “" + clean(was).slice(0, 44) + "…”", [[say("Bring it back"), () => back(e, was)], [say("Forget it"), () => { delete kept[key]; post({ kind: "forget", key }) }]], 30000);
  };
  const back = (e, was) => {
    e.focus();
    if (e.isContentEditable) { getSelection().selectAllChildren(e); if (!document.execCommand("insertText", false, was)) e.textContent = was; return }
    Object.getOwnPropertyDescriptor(e.localName === "textarea" ? HTMLTextAreaElement.prototype : HTMLInputElement.prototype, "value").set.call(e, was);
    e.dispatchEvent(new InputEvent("input", { bubbles: true, composed: true, inputType: "insertText" })); e.dispatchEvent(new Event("change", { bubbles: true }));
    last.set(e, was);
  };

  // ---- windows nobody asked for
  // Only what comes by itself, over the page, and wants something for the site: cookies (answered "no" with the
  // site's own button), a newsletter, its app, a sign-in, a bell. What a click opened is the person's, and stays.
  const NAGS = "#credential_picker_container,#credential_picker_iframe,iframe[src*='accounts.google.com/gsi/iframe'],#onesignal-slidedown-container,.onesignal-slidedown-container,#webpush-onsite,#wps_popup,.pushowl-overlay,.klaviyo-form[role=dialog],.needsclick.kl-private-reset-css-Xuajs1,#attentive_overlay,.privy-popup-container,#hs-overlay-cta,.sumome-react-wysiwyg-popup-container,.mc-modal,.mc-modal-bg,.smartbanner,#branch-banner-iframe,.branch-banner-is-active>iframe";
  const DECLINE = ["#onetrust-reject-all-handler", "#CybotCookiebotDialogBodyButtonDecline", "#didomi-notice-disagree-button", ".didomi-continue-without-agreeing", "#axeptio_btn_dismiss", "#tarteaucitronAllDenied2", ".cky-btn-reject", ".cmplz-deny", "#cookiescript_reject", ".osano-cm-denyAll", "[data-testid=uc-deny-all-button]", ".fc-cta-do-not-consent", ".qc-cmp2-summary-buttons button[mode=secondary]", "button.iubenda-cs-reject-btn", ".truste-button3", "#truste-consent-required", ".sp_choice_type_13", ".ch2-deny-all-btn", "#wt-cli-reject-btn", ".cc-deny", ".cookie-notice-reject"];
  const COOKIES = /cookie|gdpr|consent|privacy choices|файл\S* (cookie|куки)|куки|traceurs|confidentialit[eé]|datenschutz/i;
  const ASKS = /newsletter|subscribe|sign ?up|(get|save|claim|unlock).{0,24}(% off|discount|offer)|\d+ ?% off|first order|join (our|the|us)|(download|get|open|use|install|try|better in|continue in).{0,24}\bapp\b|(allow|enable|turn on|get|receive|send you).{0,16}notifications|(log|sign) ?in to (continue|see|get)|don.t miss|подпи[шс]|рассылк|скидк|(скачай|открой|установи|открыть|перейти).{0,24}приложени|(разреш|включ|получа).{0,20}уведомлен|розсилк|знижк|застосун|сповіщен|inscri(vez|ption)|abonnez|t[eé]l[eé]charge.{0,16}appli|remise|rabatt/i;
  const OWN = /password|пароль|card number|номер карты|checkout|order summary|captcha|verify you are|not a robot|18\+|your age|over 18|старше 18|delete|удалить|unsaved|leave this page/i;
  const CLOSE = /^(×|✕|✖|x|close|dismiss|not now|no,? thanks?|maybe later|later|skip|закрыть|не сейчас|нет,? спасибо|позже|закрити|не зараз|fermer|plus tard|non,? merci|schlie(ß|ss)en)$/i;
  let handled = new WeakSet(), lastTouch = -1e9;
  const over = e => { for (let p = e, i = 0; p && p !== document.body && i < 5; p = p.parentElement, i++) { const s = getComputedStyle(p); if (s.position === "fixed" || s.position === "sticky" || s.position === "absolute" && +s.zIndex > 99) return p } return null };
  const freed = () => { for (const e of [document.documentElement, document.body]) { const s = getComputedStyle(e); if (s.overflowY === "hidden" || s.position === "fixed") { e.style.setProperty("overflow", "auto", "important"); if (s.position === "fixed") e.style.setProperty("position", "static", "important") } } };
  const closeOf = box => [...box.querySelectorAll("button, a, [role=button], span, svg, div")].find(b => { if (!there(b)) return false; const label = clean(b.getAttribute("aria-label") || b.getAttribute("title") || (b.children.length < 3 ? b.textContent : "")); return label.length < 24 && CLOSE.test(label) || /^(BUTTON|A)$/.test(b.nodeName) && /(^|[-_ ])(close|dismiss)([-_ ]|$)/i.test(b.className + " " + b.id + " " + (b.dataset?.testid || "")) });
  // The likely ones stand on top at a few points of the window; looking there is cheaper than at everything.
  const survey = () => { const met = new Set(); for (const [x, y] of [[.5, .5], [.5, .92], [.5, .06], [.9, .9], [.1, .9], [.9, .12], [.5, .3]]) for (const e of document.elementsFromPoint(innerWidth * x, innerHeight * y).slice(0, 4)) { const box = over(e); if (box) met.add(box) } return met };
  let stood = new WeakSet();
  // What was there before a click may still go; what came after it was called for.
  const touch = () => { lastTouch = performance.now(); if (!document.body) return; for (const box of survey()) stood.add(box); for (const ms of [700, 1600, 2600]) setTimeout(() => { if (!clock) look() }, ms) };
  const calm = () => {
    if (!document.body) return;
    const met = survey();
    if (performance.now() - lastTouch < 2500) { for (const box of met) if (!stood.has(box)) handled.add(box); return }
    for (const css of DECLINE) { const b = document.querySelector(css); if (b && there(b) && !handled.has(b)) { handled.add(b); b.click(); return } }
    for (const e of document.querySelectorAll(NAGS)) if (!handled.has(e)) { handled.add(e); e.style.setProperty("display", "none", "important"); freed() }
    for (const box of met) {
      if (handled.has(box) || box === host || box.closest("nav, header") && !box.matches("[role=dialog]") || box.querySelector("video, textarea, [contenteditable]") || box.contains(document.activeElement) && document.activeElement !== document.body) continue;
      const text = clean(box.innerText).slice(0, 2400);
      if (text.length < 12 || text.length > 2200 || OWN.test(text) || box.querySelector("input[type=password]")) continue;
      if (COOKIES.test(text)) {
        const no = [...box.querySelectorAll("button, a, [role=button]")].find(b => there(b) && clean(b.textContent).length < 40 && NO.test(clean(b.textContent)));
        // With no "no" on it, it is only put out of sight: nothing is agreed to.
        handled.add(box); no ? no.click() : (box.style.setProperty("display", "none", "important"), freed());
        continue;
      }
      if (!ASKS.test(text)) continue;
      const area = box.getBoundingClientRect(), wide = area.width * area.height > innerWidth * innerHeight * .9;
      // A page that is all sign-in is a sign-in page, not a window over one.
      if (wide && document.body.innerText.length < text.length * 1.5 + 200) continue;
      handled.add(box);
      const x = closeOf(box); x ? x.click() : 0;
      setTimeout(() => { if (box.isConnected && there(box)) box.style.setProperty("display", "none", "important"); freed() }, x ? 700 : 0);
    }
  };

  const look = () => { clock = 0; if (!document.body) return; if (on.quiet) try { calm() } catch {} if (on.honest) try { boxes(); fair(document); quiet(document.body) } catch {} };
  const start = (what, words, send) => {
    on = what; say = t => words?.[t] || t; post = m => { try { return send(m) } catch {} };
    if (on.honest) {
      addEventListener("change", ev => { if (ev.isTrusted && ev.target?.type === "checkbox") touched.add(ev.target) }, true);
      addEventListener("click", trial, true);
    }
    if (on.quiet) for (const e of ["pointerdown", "keydown"]) addEventListener(e, ev => { if (ev.isTrusted) touch() }, true);
    if (on.honest || on.quiet) {
      const soon = () => { if (!clock) clock = setTimeout(look, on.quiet ? 350 : 900) };
      const watch = () => { soon(); new MutationObserver(soon).observe(document.documentElement, { childList: true, subtree: true }) };
      document.readyState === "loading" ? addEventListener("DOMContentLoaded", watch, { once: true }) : watch();
    }
    if (on.drafts) { addEventListener("input", typed, true); addEventListener("focusin", offer, true); addEventListener("pagehide", flush);
      addEventListener("submit", ev => { flush(); for (const e of ev.target?.querySelectorAll?.("textarea, input, [contenteditable]") || []) { const key = place(e); if (kept[key]) post({ kind: "sent", key }) } }, true);
      Promise.resolve(post({ kind: "hello" })).then(lost => { kept = { ...lost, ...kept }; const e = document.activeElement; if (e && field(e)) offer({ composedPath: () => [e] }) }, () => {}) }
  };
  Object.defineProperty(globalThis, "__ashaCare", { value: Object.freeze({ start, look, lasting }) });
})();
