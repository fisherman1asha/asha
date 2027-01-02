// UBIVATOR TERMINATOR JS ENGINE: the war on sites that work against the person who came to them.
// It counts what Asha's own view kept away, shuts autoplay, and draws a curtain over ads with the
// site's own Skip button left in place. It never looks at what is watched: only numbers leave the page.
(() => {
  if (globalThis.__ashaBattle) return;
  const RU = { rick: "рикроллов предотвращено", saved: "Я спас тебя от рикролла.", thanks: "Благодари Asha.", back: "Спасибо, Asha", want: "Нет, я хочу Рика", hp: "жив", level: "уровень", shorts: "Shorts уничтожено", suggestions: "советов отбито", ads: "реклам закрыто крыльями", seconds: "секунд рекламы в тишине", autoplay: "автозапусков остановлено",
    curtain: "Голубь закрыл рекламу крыльями", wait: "Проматываю без звука. YouTube упирается и держит видео, обычно до 20 секунд.", down: "повержен. Но он поднимается, и теперь он злой", close: "Обратно в бой", since: "в бою с",
    boot: ["загрузка KILLINATOR", "загрузка RAZRUSHATOR", "проверка, что галактики на месте", "голубь надевает шлем"], ok: "ОК", beak: "клюв не помещается", target: "цель", go: "Ужинать будем в аду.",
    said: { shorts: ["Ещё один Shorts. Был.", "Вертикальное видео? Горизонтальная могила.", "Палец устал листать? А и не надо."], suggestions: ["«Вам понравится». Нам не понравилось.", "Он советовал. Мы не спрашивали."], ads: ["Крылья закрыты. Кино для голубей окончено.", "Креветки по 3,99 подождут."], autoplay: ["«Следующее видео через 5…» Нет.", "Автозапуск выключен. Вечер спасён."] } };
  const EN = { rick: "rickrolls prevented", saved: "I saved you from a rickroll.", thanks: "Thank Asha.", back: "Thank you, Asha", want: "No, I want Rick", hp: "alive", level: "level", shorts: "Shorts destroyed", suggestions: "suggestions repelled", ads: "ads behind the wings", seconds: "seconds of ads in silence", autoplay: "autoplays stopped",
    curtain: "The pigeon has its wings over the ad", wait: "Running through it without sound. YouTube holds the video back, usually up to 20 seconds.", down: "is down. But it gets up again, and now it is angry", close: "Back to battle", since: "at war since",
    boot: ["loading KILLINATOR", "loading RAZRUSHATOR", "checking the galaxies are in place", "the pigeon puts on a helmet"], ok: "OK", beak: "the beak doesn't fit", target: "target", go: "Tonight we dine in hell.",
    said: { shorts: ["One more Short. Was.", "Vertical video? Horizontal grave."], suggestions: ["“You may like this.” We didn't.", "It suggested. Nobody asked."], ads: ["Wings closed.", "The shrimp can wait."], autoplay: ["“Up next in 5…” No.", "Autoplay is off. Evening saved."] } };
  const HARM = { rick: 100, shorts: 2, suggestions: 1, ads: 25, seconds: 1, autoplay: 50 }, KEYS = Object.keys(HARM), LIFE = 1000;
  const make = (tag, props = {}, ...inside) => { const e = Object.assign(document.createElement(tag), props); e.append(...inside.flat().filter(x => x != null && x !== false)); return e };
  const all = css => { if (!css) return []; try { return [...document.querySelectorAll(css)] } catch { return [] } };
  const seen = e => e.isConnected && (!e.checkVisibility || e.checkVisibility());
  let spec = null, total = {}, words = EN, mail = () => {}, clock = 0, watcher = null, sheet = null, met = new Set(), unsent = {}, sentAt = 0, spoke = 0, ad = null, muted = null, fast = null, shield = false, second = 0, off = 0, bar = null, curtain = null;
  const harm = () => KEYS.reduce((n, k) => n + (total[k] || 0) * HARM[k], 0);
  const level = () => Math.floor(harm() / LIFE) + 1, life = () => LIFE - harm() % LIFE;

  const hit = (what, n = 1) => {
    if (n < 1) return;
    const before = level();
    total[what] = (total[what] || 0) + n;
    unsent[what] = (unsent[what] || 0) + n;
    paint(HARM[what] * n);
    if (level() > before) say(`${spec.name} ${words.down}. ${words.level} ${level()}`, true);
    else if (words.said[what] && Date.now() - spoke > 25000) say(words.said[what][Math.floor(Math.random() * words.said[what].length)]);
    if (Date.now() - sentAt > 1500) send();
  };
  const send = () => { if (!Object.keys(unsent).length) return; sentAt = Date.now(); mail("score", { score: unsent }); unsent = {} };

  const paint = damage => {
    if (!bar) return;
    bar.querySelector(".hp i").style.width = life() / LIFE * 100 + "%";
    bar.querySelector(".num").textContent = `${life()}/${LIFE} · ${words.level} ${level()}`;
    if (damage) { const d = make("em", { textContent: "−" + damage }); bar.querySelector(".hp").append(d); setTimeout(() => d.remove(), 900) }
  };
  const strip = () => {
    if (!spec) return null;
    if (!bar) { bar = make("button", { className: "fight", title: "UBIVATOR TERMINATOR JS ENGINE", onclick: board }, make("span", { textContent: "⚔ " + spec.name }), make("span", { className: "hp" }, make("i")), make("span", { className: "num" })); paint() }
    return bar;
  };
  const room = () => bar?.getRootNode()?.querySelector?.(".all") ? bar.getRootNode() : null;
  const say = (text, long) => { const r = room(); if (!r) return; spoke = Date.now(); r.querySelector(".coo")?.remove(); const e = make("div", { className: "coo", role: "status", textContent: "🐦 " + text }); r.append(e); setTimeout(() => e.remove(), long ? 7000 : 4200) };
  const cover = (r, cls, ...inside) => { r.querySelector(".war")?.remove(); const e = make("div", { className: "war " + cls }, ...inside); r.append(e); return e };
  function board() {
    const r = room(); if (!r) return;
    const close = make("button", { textContent: words.close, onclick: () => e.remove() });
    const e = cover(r, "board", make("div", {}, make("small", { textContent: "UBIVATOR TERMINATOR JS ENGINE" }), make("h1", { textContent: `Asha против ${spec.name}`.replace("против", words === RU ? "против" : "vs") }),
      make("div", { className: "hp big" }, make("i", { style: `width:${life() / LIFE * 100}%` })), make("p", { textContent: `${spec.name}: ${words.hp}, ${life()}/${LIFE} · ${words.level} ${level()}` }),
      make("dl", {}, KEYS.flatMap(k => [make("dt", { textContent: (total[k] || 0).toLocaleString() }), make("dd", { textContent: words[k] })])), total.since && make("small", { textContent: `${words.since} ${new Date(total.since * 1000).toLocaleDateString()}` }), close));
    e.onkeydown = ev => { if (ev.key === "Escape") e.remove() };
    close.focus();
  }
  const boot = r => {
    const out = make("pre"), e = cover(r, "boot", out), lines = ["UBIVATOR TERMINATOR JS ENGINE", "", ...words.boot.map((w, i) => `> ${w} ${".".repeat(Math.max(3, 40 - w.length))} ${i === 3 ? words.beak : words.ok}`), `> ${words.target}: ${location.hostname.replace(/^www\./, "")}`, "", words.go];
    e.onclick = () => e.remove();
    if (matchMedia("(prefers-reduced-motion: reduce)").matches) out.textContent = lines.join("\n"); else lines.forEach((l, i) => setTimeout(() => { out.textContent += l + "\n" }, i * 210));
    setTimeout(() => e.remove(), 3600);
  };

  // Someone else's link to that song is stopped at the door. Who looks for it on the site itself gets it.
  const RICK = new Set(["dQw4w9WgXcQ", "oHg5SJYRHA0", "xvFZjo5PgG0", "iik25wqIuFo", "GtL1huin9EE", "8ybW48rKBME"]), arrived = Date.now();
  let trap = null, watched = null;
  const foreign = () => { try { return !document.referrer || !/(^|\.)youtube\.com$/.test(new URL(document.referrer).hostname) } catch { return true } };
  const rick = () => {
    if (trap || watched === false || !spec.antirick) return;
    const id = new URL(location.href).searchParams.get("v");
    watched ??= id;
    if (!id || id !== watched || !foreign() || Date.now() - arrived > 9000) { watched = false; return }
    if (!RICK.has(id) && !/never gonna give you up|rick\s?roll/i.test(document.title)) return;
    const s = (n, a, ...k) => { const e = document.createElementNS("http://www.w3.org/2000/svg", n); for (const x in a) e.setAttribute(x, a[x]); e.append(...k); return e };
    const line = { fill: "none", stroke: "#111", "stroke-width": 5, "stroke-linecap": "round", "stroke-linejoin": "round" };
    const bird = s("svg", { viewBox: "0 0 520 360", role: "img", "aria-label": "🐦" },
      s("circle", { cx: 420, cy: 74, r: 34, fill: "#ffd24a" }), s("path", { ...line, d: "M20 332H500" }),
      s("path", { ...line, stroke: "#c9c9c9", "stroke-width": 12, d: "M84 146 178 292H398M150 330 206 250M392 330 344 292" }),
      s("path", { d: "M136 170C168 262 262 300 372 278L430 292 384 252C360 214 300 200 262 206 226 176 200 160 176 128Z", fill: "#8f98a3", stroke: "#111", "stroke-width": 5, "stroke-linejoin": "round" }),
      s("path", { d: "M214 210C246 238 300 262 352 262 330 226 270 206 214 210Z", fill: "#6d7681", stroke: "#111", "stroke-width": 4 }),
      s("path", { ...line, stroke: "#ff7f6e", "stroke-width": 7, d: "M300 284 356 236 384 240M318 288 372 218 402 220" }),
      s("g", { class: "head" }, s("path", { d: "M128 176C110 120 122 72 168 70 210 68 226 104 214 134 208 152 196 168 190 184Z", fill: "#59636f", stroke: "#111", "stroke-width": 5 }), s("path", { d: "M134 158C150 172 176 176 196 166L190 186C170 192 148 190 130 178Z", fill: "#5fae8f" }),
        s("path", { d: "M214 108 254 122 212 130Z", fill: "#f0a23c", stroke: "#111", "stroke-width": 4, "stroke-linejoin": "round" }),
        s("g", { class: "specs" }, s("path", { d: "M160 94H222L216 114C212 124 196 124 192 112H186C182 124 166 124 162 112Z", fill: "#111" }), s("path", { ...line, stroke: "#fff", "stroke-width": 3, d: "M170 100 176 108M200 100 206 108" })),
        s("path", { ...line, "stroke-width": 7, d: "M140 108C132 60 190 40 206 74" }), s("rect", { x: 126, y: 98, width: 22, height: 34, rx: 10, fill: "#ff3b3b", stroke: "#111", "stroke-width": 4 })),
      s("g", { class: "drink" }, s("path", { d: "M262 118H312L304 176H270Z", fill: "#ffb1a6", stroke: "#111", "stroke-width": 4, "stroke-linejoin": "round" }), s("path", { ...line, "stroke-width": 4, d: "M288 118 304 78 322 74" }), s("circle", { cx: 264, cy: 114, r: 12, fill: "#ffd24a", stroke: "#111", "stroke-width": 4 })),
      s("path", { ...line, stroke: "#6d7681", "stroke-width": 13, d: "M226 218C244 204 258 192 270 172" }));
    trap = document.createElement("div");
    trap.style.cssText = "all:initial;position:fixed;inset:0;z-index:2147483646;visibility:visible!important";
    const r = trap.attachShadow({ mode: "open" }), css = new CSSStyleSheet();
    css.replaceSync(`:host{all:initial}main{position:absolute;inset:0;background:#fff;color:#111;display:grid;place-content:center;justify-items:center;text-align:center;font:18px/1.4 -apple-system,system-ui;padding:24px;overflow:auto}svg{width:min(560px,86vw)}h1{font-size:clamp(28px,5vw,46px);margin:18px 0 4px;letter-spacing:-.02em}p{margin:0 0 26px;font-size:22px;color:#666}
    button{font:600 17px system-ui;border-radius:24px;padding:12px 26px;border:0;background:#111;color:#fff;margin:4px}button.no{background:none;color:#777;font-weight:400}.head{transform-origin:160px 180px;animation:nod 1.1s ease-in-out infinite alternate}@keyframes nod{to{transform:rotate(7deg)}}.specs{animation:drop .7s .2s both cubic-bezier(.3,1.5,.6,1)}@keyframes drop{from{transform:translateY(-120px);opacity:0}}@media(prefers-reduced-motion:reduce){*{animation:none!important}}`);
    r.adoptedStyleSheets = [css];
    const quiet = setInterval(() => all("video").forEach(hush), 150), away = () => { clearInterval(quiet); trap.remove() };
    const ok = make("button", { textContent: words.back, onclick: () => { history.length > 1 ? history.back() : location.replace("/") } });
    r.append(make("main", {}, bird, make("h1", { textContent: words.saved }), make("p", { textContent: words.thanks }), make("div", {}, ok, make("button", { className: "no", textContent: words.want, onclick: () => { away(); watched = false; const v = all("#movie_player video")[0]; if (v) { v.muted = false; v.play()?.catch?.(() => {}) } } }))));
    document.documentElement.append(trap);
    ok.focus({ preventScroll: true });
    all("video").forEach(hush);
    hit("rick"); send();
  };

  // A page of the bad kind has a good twin: a Short is an ordinary video.
  const turn = () => {
    if (!spec.turnFrom || !spec.turnTo || !location.pathname.startsWith(spec.turnFrom)) return false;
    const id = location.pathname.slice(spec.turnFrom.length).split("/")[0];
    if (!/^[\w-]{1,64}$/.test(id)) return false;
    hit("shorts"); send();
    location.replace(spec.turnTo + id);
    return true;
  };
  const count = () => {
    for (const what of shield ? ["shorts", "ads"] : ["shorts", "suggestions", "ads"]) {
      let n = 0;
      for (const e of all(spec[what])) {
        const mark = what === "ads" ? e : what + (e.getAttribute("href") || "").split("&")[0];
        if (what !== "ads" && mark === what || met.has(mark) || what === "suggestions" && !seen(e)) continue;
        met.add(mark); n++;
      }
      hit(what, n);
    }
  };
  // Marks in the address that only say where the person came from.
  const wipe = () => { const u = new URL(location.href), had = u.href; for (const m of spec.marks || []) u.searchParams.delete(m); if (u.href !== had) history.replaceState(history.state, "", u.href) };
  const look = () => {
    if (!spec || turn()) return;
    wipe(); rick(); count(); advert(); wake();
    // The site may carry the ad's silence over into the video.
    if (loud && !ad) { if (Date.now() > loud.until) loud = null; else if (loud.video.muted) loud.video.muted = false }
    if (!shield) for (const v of all(spec.hush)) if (!v.paused) hush(v);
    // The site's own switch, turned the way it turns it itself; not fought over more than twice.
    const auto = !shield && off < 2 && all(spec.autoplay).find(seen);
    if (auto) { off++; (auto.closest("button") || auto).click(); hit("autoplay") }
    if (Date.now() - sentAt > 1500) send();
  };
  // An ad is run through silent, unseen and sixteen times as fast. Never jumped: if the site is slow
  // to say that the ad is over, a jump would take the person's own video to its end.
  // Previews that play by themselves behind Asha's own view, where nobody sees them.
  const hush = v => { v.muted = true; v.pause() };
  const advert = ev => {
    if (!spec) return;
    if (!shield && spec.hush && ev?.target?.matches?.(spec.hush) && !ev.target.paused) { hush(ev.target); return }
    const now = all(spec.adPlaying)[0], video = now && (now.matches("video") ? now : now.querySelector("video"));
    if (now && video) {
      if (!ad) { ad = now; hit("ads"); second = Date.now() }
      if (!video.muted) { muted = video; video.muted = true }
      if (video.playbackRate !== 16) { if (!fast) fast = { video, rate: video.playbackRate }; try { video.playbackRate = 16 } catch {} }
      const passed = Math.floor((Date.now() - second) / 1000);
      if (passed > 0) { second += passed * 1000; if (!video.paused) hit("seconds", Math.min(passed, 5)) }
    } else if (ad) { ad = null; restore() }
    // Its own Skip button, as soon as it is there: during the ad and on the black card after it.
    const held = !!ad || all(spec.adHeld || spec.adPlaying).length > 0;
    if (held && Date.now() - pressed > 700) { const skip = all(spec.skip).find(e => seen(e) && e.getBoundingClientRect().width > 0); if (skip) { pressed = Date.now(); skip.click() } }
    // The site may hold a black pause after its ad; the curtain says so until it is over.
    // After ads that went by too fast it also keeps the video itself back for a while.
    const waits = hadAd && !held && all(spec.player)[0];
    curtain?.classList.toggle("on", held || !!waits && !!waits.currentSrc && waits.readyState === 0 && waits.currentTime === 0);
  };
  // After an ad the site's player can stay black for good: it says it plays, and time stands still.
  // Then the page is opened again at the same second, once for each video.
  let loud = null, pressed = 0, last = -1, stoodSince = 0, hadAd = false;
  const wake = () => {
    if (ad) { hadAd = true; stoodSince = 0; return }
    const v = hadAd && !trap && all(spec.player)[0];
    // Paused with nothing loaded is not the person's pause.
    if (!v || v.paused && v.readyState > 0 || v.ended || v.currentTime !== last || v.readyState > 2) { last = v ? v.currentTime : -1; stoodSince = Date.now(); return }
    if (!stoodSince || Date.now() - stoodSince < 30000) return;
    const u = new URL(location.href), id = u.searchParams.get("v"), key = "asha-woken";
    stoodSince = Date.now();
    try { if (!id || sessionStorage.getItem(key) === id) return; sessionStorage.setItem(key, id) } catch { return }
    u.searchParams.set("t", Math.floor(v.currentTime) + "s"); send();
    location.replace(u.href);
  };
  const restore = () => { if (fast) { fast.video.playbackRate = fast.rate; fast = null } if (muted) { muted.muted = false; loud = { video: muted, until: Date.now() + 4000 }; muted = null } };
  const click = ev => {
    const a = ev.composedPath().find(e => e.localName === "a"), href = a?.getAttribute("href") || "";
    if (ev.button || !spec?.turnFrom || !href.startsWith(spec.turnFrom) || href === spec.turnFrom || ev.metaKey || ev.ctrlKey) return;
    ev.preventDefault(); ev.stopImmediatePropagation(); location.href = href;
  };
  // What hangs in the video's place while an ad runs. It lets every click through.
  const veil = () => { if (!spec) return null; curtain ||= make("div", { className: "veil" }, make("b", { textContent: "🐦 " + words.curtain }), make("span", { textContent: words.wait })); return curtain };

  // shield: only ads and Shorts, on the site as it was made, without the war on top.
  const start = (battle, score, language, post, only = false) => {
    if (!battle) { stop(); return }
    if (spec && shield !== only) stop();
    if (spec) { total = { ...score, ...Object.fromEntries(KEYS.map(k => [k, Math.max(score?.[k] || 0, total[k] || 0)])) }; paint(); return }
    spec = battle; shield = only; total = { ...score }; words = language === "ru" ? RU : EN; mail = post || mail; off = 0;
    if (turn()) return;
    sheet = new CSSStyleSheet();
    sheet.replaceSync([spec.clean && `${spec.clean}{display:none!important}`, !shield && spec.hide && `${spec.hide}{display:none!important}`, spec.adPlaying && `:is(${spec.adPlaying}) video{opacity:0!important}`].filter(Boolean).join("\n"));
    document.adoptedStyleSheets = [...document.adoptedStyleSheets, sheet];
    clock = setInterval(look, 500);
    for (const e of ["playing", "durationchange", "ratechange"]) addEventListener(e, advert, true);
    addEventListener("click", click, true);
    addEventListener("pagehide", send);
    look();
  };
  const stop = () => {
    if (!spec) return;
    send(); clearInterval(clock); removeEventListener("pagehide", send);
    for (const e of ["playing", "durationchange", "ratechange"]) removeEventListener(e, advert, true);
    removeEventListener("click", click, true);
    restore();
    document.adoptedStyleSheets = document.adoptedStyleSheets.filter(s => s !== sheet);
    spec = bar = curtain = ad = null;
  };
  const LOOK = `.bar .fight{display:flex;align-items:center;gap:8px;color:var(--text);font-weight:600;white-space:nowrap}.hp{position:relative;width:110px;height:9px;border-radius:5px;background:var(--line);display:inline-block}
  .hp i{position:absolute;inset:0 auto 0 0;border-radius:5px;background:#ff3b3b;transition:width .4s}.hp em{position:absolute;right:0;top:5px;color:#ff3b3b;font:700 13px system-ui;animation:up .9s forwards;pointer-events:none}@keyframes up{to{transform:translateY(16px);opacity:0}}
  .fight .num{color:var(--soft);font-weight:400;font-size:12px;font-variant-numeric:tabular-nums}.coo{position:absolute;left:50%;bottom:26px;transform:translateX(-50%);z-index:5;max-width:80%;background:var(--card);color:var(--text);border:1px solid var(--line);border-radius:14px;padding:11px 18px;font:15px/1.4 -apple-system,system-ui;box-shadow:0 10px 40px #0006;pointer-events:none}
  .war{position:absolute;inset:0;z-index:6;pointer-events:auto;display:grid;place-items:center;overflow:auto}.boot{background:#000;color:#ff3b3b}.boot pre{background:none;color:inherit;font:16px/1.7 ui-monospace,Menlo,monospace;min-width:min(620px,90vw);min-height:300px;white-space:pre-wrap}
  .board{background:var(--back);color:var(--text);font:16px/1.5 -apple-system,system-ui;text-align:center}.board>div{padding:30px;width:min(560px,94vw)}.board h1{font-size:36px;margin:6px 0 20px}.board small{color:var(--soft);font-size:12px}.hp.big{width:100%;height:18px;border-radius:9px}.hp.big i{border-radius:9px}
  .board dl{display:grid;grid-template-columns:1fr 1fr;gap:9px 14px;margin:24px 0;text-align:left}.board dt{text-align:right;font-weight:700;font-size:22px;line-height:1.2;font-variant-numeric:tabular-nums}.board dd{margin:0;color:var(--soft);align-self:center}.board button{display:block;margin:20px auto 0;font:600 15px system-ui;color:var(--back);background:var(--accent);border:0;border-radius:20px;padding:10px 22px}
  .veil{display:none;background:#000;position:absolute;inset:0 0 110px;flex-direction:column;align-items:center;justify-content:center;gap:8px;color:#fff;text-align:center;padding:20px;pointer-events:none}.veil.on{display:flex}.veil b{font-size:22px}.veil span{opacity:.65;font-size:14px}@media(prefers-reduced-motion:reduce){.hp em{animation:none}}`;
  Object.defineProperty(globalThis, "__ashaBattle", { value: Object.freeze({ start, stop, strip, veil, boot, LOOK, popup: () => !!spec && all(spec.popup).some(e => seen(e) && e.getBoundingClientRect().height > 40) }) });
})();
