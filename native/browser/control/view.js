// Asha's own view of a site. The page stays behind, alive: it keeps the login, the video and
// what its buttons do. In front Asha draws what the page is about, in a few screens of its own:
// an article, a list, a video. What is where comes from a translator, a small table of selectors
// written once for a site, or from a guess when there is none. A translator is data, never code,
// and every word shown is read from the page, so nothing here can be made up.
(() => {
  if (globalThis.__ashaView) return;
  const clean = t => String(t || "").replace(/\s+/g, " ").trim();
  const SKIP = new Set(["SCRIPT", "STYLE", "NOSCRIPT", "TEMPLATE", "SVG", "svg", "IFRAME", "OBJECT", "CANVAS", "VIDEO", "AUDIO", "SELECT", "TEXTAREA"]);
  const INLINE = new Set(["A", "ABBR", "B", "BDI", "CITE", "CODE", "EM", "I", "KBD", "MARK", "Q", "S", "SMALL", "SPAN", "STRONG", "SUB", "SUP", "TIME", "U", "FONT", "WBR"]);
  const there = e => e.isConnected && (!e.checkVisibility || e.checkVisibility());
  const kids = n => n.shadowRoot ? n.shadowRoot.childNodes : n.localName === "slot" && n.assignedNodes().length ? n.assignedNodes() : n.childNodes;
  // The page is hidden while Asha's view is up, and innerText is empty then, so words are gathered here.
  const words = (root, limit = 20000) => {
    let out = "";
    const walk = n => {
      if (out.length > limit) return;
      if (n.nodeType === 3) { out += n.data; return }
      if (n.nodeType !== 1 && n.nodeType !== 11) return;
      if (n.nodeType === 1) { if (SKIP.has(n.nodeName) || n.hidden || !there(n)) return; if (n.nodeName === "BR") { out += "\n"; return } }
      const block = n.nodeType === 1 && !INLINE.has(n.nodeName);
      if (block) out += " ";
      for (const k of kids(n)) walk(k);
      if (block) out += " ";
    };
    walk(root);
    return clean(out);
  };
  // Also inside open shadow roots, where some sites keep everything.
  const all = (css, root = document) => {
    const out = []; let tries = 0;
    const look = r => { try { out.push(...r.querySelectorAll(css)) } catch { return } for (const e of r.querySelectorAll("*")) if (e.shadowRoot && tries++ < 3000) look(e.shadowRoot) };
    if (root.shadowRoot) look(root.shadowRoot);
    look(root);
    return out.filter(e => !front?.contains(e) && e !== front);
  };
  const one = (css, root) => all(css, root).find(there);
  const web = v => { try { const u = new URL(v, document.baseURI); return /^https?:$/.test(u.protocol) ? u.href : null } catch { return null } };
  const picture = img => {
    if (!img) return null;
    if (img.localName !== "img") { const m = /url\(["']?([^"')]+)/.exec(getComputedStyle(img).backgroundImage); if (m) return web(m[1]); img = img.querySelector?.("img"); if (!img) return null }
    const many = (img.currentSrc || img.src && !/^data:/.test(img.src) && img.src) || img.dataset.src || img.dataset.lazySrc || (img.srcset || img.dataset.srcset || "").split(",").pop().trim().split(" ")[0];
    return many ? web(many) : null;
  };
  // "h1", "a.title@href": a place, and what to take from it.
  const take = (root, rule, kind) => {
    if (!rule) return null;
    for (const way of [rule].flat().slice(0, 6)) {
      const [, css, attr] = /^(.*?)(?:@([\w-]+))?$/s.exec(way), e = css === "" || css === ":scope" ? root : one(css, root);
      if (!e) continue;
      const got = kind === "image" ? (attr ? web(e.getAttribute(attr)) : picture(e)) : kind === "link" ? web(e.getAttribute(attr || "href") || e.closest?.("a[href]")?.href || e.querySelector?.("a[href]")?.href) : kind === "element" ? e : clean(attr ? e.getAttribute(attr) : words(e, 4000));
      if (got) return got;
    }
    return null;
  };

  // The separate pieces of what is written there: a channel, a count, a date.
  const pieces = root => {
    const out = [];
    const go = n => { if (n.nodeType === 3) { const t = clean(n.data).replace(/^[•·|\s]+|[•·|\s]+$/g, ""); if (t && !out.includes(t)) out.push(t); return } if (n.nodeType !== 1 || SKIP.has(n.nodeName) || n.nodeName === "BUTTON" || !there(n)) return; for (const k of kids(n)) go(k) };
    go(root);
    return out.join(" · ").slice(0, 200);
  };
  // "https://i.example/{v}.jpg": a picture by what its link says, for pictures that load only when seen.
  const pictured = (pattern, link) => { try { const q = new URL(link).searchParams; let whole = true; const u = pattern.replace(/\{(\w+)\}/g, (_, k) => { const v = q.get(k); if (!v) whole = false; return encodeURIComponent(v || "") }); return whole ? web(u) : null } catch { return null } };

  // ---- an article's pieces, in order
  const blocks = root => {
    const out = [], seen = new Set();
    const rich = e => { const parts = [], lines = /^(pre|break)/.test(getComputedStyle(e).whiteSpace); const go = (n, a) => { if (n.nodeType === 3) { if (n.data.trim() || parts.length) parts.push({ t: n.data.replace(lines ? /[^\S\n]+/g : /\s+/g, " "), ...a }); return } if (n.nodeType !== 1 || SKIP.has(n.nodeName) || !there(n)) return; const b = { ...a }; if (/^(B|STRONG)$/.test(n.nodeName)) b.b = 1; if (/^(I|EM)$/.test(n.nodeName)) b.i = 1; if (n.nodeName === "CODE") b.c = 1; if (n.nodeName === "A" && n.href) b.h = web(n.href); for (const k of kids(n)) go(k, b) }; go(e, {}); return parts };
    const go = e => {
      if (out.length > 1500 || e.nodeType !== 1 || SKIP.has(e.nodeName) || !there(e) || seen.has(e)) return;
      seen.add(e);
      if (/^(NAV|FOOTER|ASIDE|FORM|BUTTON|DIALOG)$/.test(e.nodeName) || /\b(share|social|promo|advert|newsletter|subscribe|related|cookie)\b/i.test(e.className + " " + e.id)) return;
      const n = e.nodeName;
      if (/^H[1-6]$/.test(n)) { const t = words(e); if (t) out.push({ k: "h", l: +n[1], t }); return }
      if (n === "P" || n === "BLOCKQUOTE" || n === "FIGCAPTION") { if (n === "P") for (const img of e.querySelectorAll("img")) add(img); const r = rich(e); if (clean(r.map(x => x.t).join(""))) out.push({ k: n === "P" ? "p" : n === "BLOCKQUOTE" ? "q" : "s", r }); return }
      if (n === "PRE") { out.push({ k: "pre", t: e.textContent.replace(/\n+$/, "") }); return }
      if (n === "UL" || n === "OL") { const items = [...e.children].filter(x => x.nodeName === "LI" && there(x)).map(rich).filter(r => clean(r.map(x => x.t).join(""))); if (items.length) out.push({ k: n === "OL" ? "ol" : "ul", items }); return }
      if (n === "TABLE") { const rows = [...e.rows].slice(0, 200).map(r => [...r.cells].map(c => words(c, 600))); if (rows.length) out.push({ k: "table", rows }); return }
      if (n === "IMG" || n === "PICTURE") { add(n === "IMG" ? e : e.querySelector("img")); return }
      const own = [...e.childNodes].filter(x => x.nodeType === 3).map(x => x.data).join("");
      if (clean(own).length > 30 && ![...e.children].some(c => !INLINE.has(c.nodeName) && c.nodeName !== "BR")) { out.push({ k: "p", r: rich(e) }); return }
      for (const k of kids(e)) go(k);
    };
    const add = img => { const src = picture(img); if (src && (img.naturalWidth || img.width || 200) >= 120 && !out.some(x => x.src === src)) out.push({ k: "img", src, t: clean(img.alt) }) };
    go(root);
    return out;
  };
  const articleRoot = () => {
    const score = new Map();
    for (const p of all("p, pre, blockquote")) {
      const t = words(p, 3000), linked = [...p.querySelectorAll("a")].reduce((n, a) => n + words(a, 500).length, 0);
      if (t.length < 40 || linked > t.length * 0.5 || !there(p) || p.closest("footer, nav, aside, form, [role=dialog]")) continue;
      let e = p.parentElement, share = 1;
      for (let i = 0; e && i < 3; i++, e = e.parentElement, share /= 2.2) score.set(e, (score.get(e) || 0) + t.length * share);
    }
    const best = [...score].sort((a, b) => b[1] - a[1])[0];
    return best && best[1] > 700 ? best[0] : null;
  };

  // ---- like things in rows: the page's list
  const signature = e => e.localName + "." + [...e.classList].filter(c => c.length < 60 && !/\d{3,}|active|selected|first|last|odd|even/i.test(c)).sort().slice(0, 3).join(".");
  const playButton = e => all("button, a, [role=button]", e).find(b => there(b) && /^(play|pause|listen|воспроизв|слушать|пауза|lire|lecture|écouter|відтвор|слухати)/i.test(clean(b.getAttribute("aria-label") || b.title || words(b, 30)))) || null;
  const item = e => {
    const links = [...e.matches("a[href]") ? [e] : [], ...all("a[href]", e)].filter(a => web(a.getAttribute("href")) && there(a));
    if (!links.length) return null;
    const head = all("h1,h2,h3,h4,h5,[role=heading]", e).find(h => there(h) && words(h, 400).length > 2);
    const main = head && (head.closest("a[href]") || head.querySelector("a[href]")) || links.map(a => [a, words(a, 400).length]).sort((a, b) => Math.min(b[1], 160) - Math.min(a[1], 160))[0][0];
    const title = (head && words(head, 400)) || words(main, 300) || clean(main.getAttribute("aria-label") || main.title);
    if (!title || title.length < 3) return null;
    const pics = all("img", e).filter(there).sort((a, b) => b.width * b.height - a.width * a.height);
    // The rest of its words, each piece once, without what buttons say.
    const said = [];
    const leaf = n => { if (n.nodeType === 3) { const t = clean(n.data); if (t.length > 1 && !title.includes(t) && !said.includes(t) && said.length < 6) said.push(t); return } if (n.nodeType !== 1 && n.nodeType !== 11 || SKIP.has(n.nodeName) || n.nodeName === "BUTTON" || n.getAttribute?.("role") === "button" || n.getAttribute?.("aria-hidden") === "true" && n.nodeName !== "A" || n.nodeType === 1 && !there(n)) return; for (const k of kids(n)) leaf(k) };
    leaf(e);
    const note = said.join(" · ");
    return { title: title.slice(0, 240), link: web(main.getAttribute("href")), image: pics[0] && (pics[0].width >= 60 || !pics[0].width) ? picture(pics[0]) : null, note: note.length > 220 ? note.slice(0, 217) + "…" : note, play: playButton(e), e: main };
  };
  const listGuess = away => {
    const groups = new Map();
    for (const e of all("article, li, tr, [role=article], [role=listitem], div, section, a")) {
      if (!e.parentElement || !there(e) || away?.contains(e) || e.closest("nav, footer, header, [role=navigation], [role=dialog]")) continue;
      const s = signature(e);
      if (s.endsWith(".") && !/^(article|li|tr)\./.test(s) && !e.hasAttribute("role")) continue;
      (groups.get(s) || groups.set(s, []).get(s)).push(e);
    }
    let best = null;
    for (const [s, list] of groups) {
      if (list.length < 4 || list.length > 600) continue;
      const some = list.slice(0, 12), good = some.map(e => { const r = e.getBoundingClientRect(), t = words(e, 600).length, a = e.matches("a[href]") || e.querySelector("a[href]") || e.shadowRoot; return a && t > 18 && t < 900 ? Math.min(t, 260) + (r.width * r.height > 9000 ? 90 : 0) + (e.querySelector("img") ? 70 : 0) + (e.querySelector("h2,h3,h4,[role=heading]") ? 80 : 0) : 0 });
      const hits = good.filter(Boolean).length;
      if (hits < Math.max(3, some.length * 0.6)) continue;
      const inside = list.some(e => list.some(o => o !== e && o.contains(e)));
      const score = good.reduce((a, b) => a + b, 0) / some.length * Math.sqrt(Math.min(list.length, 60)) * (inside ? 0.4 : 1);
      if (!best || score > best.score * 1.02) best = { s, list, score };
    }
    return best;
  };

  const buttons = (near, limit) => {
    const out = [];
    for (const b of all("button, [role=button]", near)) {
      const label = clean(b.getAttribute("aria-label") || words(b, 80) || b.title);
      if (!label || label.length > 42 || !there(b) || b.disabled || b.getAttribute("aria-haspopup") === "true" && !label || out.some(x => x.label === label)) continue;
      out.push({ label, on: b.getAttribute("aria-pressed") === "true", e: b });
      if (out.length >= limit) break;
    }
    return out;
  };
  const frame = (spec = {}) => {
    // A site's own few places, and its search by address, when the translator knows them.
    const known = spec.links?.map(l => ({ label: l.label, link: web(l.to), e: one(`a[href="${CSS.escape(l.to)}"]`) }));
    const box = take(document, spec.search, "element") || one("input[type=search], [role=searchbox], input[name=q], input[name=query], input[name=search], input[name=search_query]");
    const seen = new Set(), menu = [];
    for (const a of all(spec.menu || "header nav a[href], nav a[href], [role=navigation] a[href]")) {
      const label = words(a, 60) || clean(a.getAttribute("aria-label")), link = web(a.getAttribute("href"));
      if (!label || label.length > 28 || !link || seen.has(label) || !there(a)) continue;
      seen.add(label); menu.push({ label, link, e: a });
      if (menu.length >= 10) break;
    }
    return { site: spec.name || clean(document.querySelector('meta[property="og:site_name"]')?.content) || location.hostname.replace(/^www\./, ""), menu: known || menu, search: spec.searchURL ? { holder: "", to: spec.searchURL } : box && there(box) ? { holder: clean(box.placeholder || box.getAttribute("aria-label")), e: box } : null };
  };
  const bigVideo = () => all("video").filter(there).map(v => [v, v.getBoundingClientRect()]).filter(([v, r]) => v === held || r.width > Math.min(380, innerWidth * 0.3) && r.height > 180).sort((a, b) => b[1].width * b[1].height - a[1].width * a[1].height)[0]?.[0];
  const heading = () => { const h = all("h1").filter(there).map(e => words(e, 300)).find(t => t.length > 2); return h || clean(document.querySelector('meta[property="og:title"]')?.content) || clean(document.title) };

  // ---- a talk: a page with a field at the bottom that waits for the next line, as chats with a model have
  const askField = () => all("textarea, [contenteditable=true], [contenteditable=plaintext-only], [role=textbox]").find(e => {
    if (!there(e) || e.closest("article, [role=dialog], [role=search]") || /search|поиск|пошук|recherch/i.test((e.getAttribute("placeholder") || "") + (e.getAttribute("aria-label") || ""))) return false;
    const r = e.getBoundingClientRect();
    if (r.width < 220 || r.height > innerHeight * 0.45 || r.top > innerHeight || r.bottom < innerHeight * 0.3) return false;
    // It stays in place while the talk moves: pinned, or the page itself doesn't scroll at all.
    if (document.documentElement.scrollHeight <= innerHeight + 60) return true;
    for (let p = e; p && p !== document.body; p = p.parentElement) if (/fixed|sticky/.test(getComputedStyle(p).position)) return true;
    return false;
  });
  // Who said what, on the few sites that mark it.
  const TURNS = [["[data-message-author-role]", e => e.dataset.messageAuthorRole === "user"], ["[data-testid=user-message], .font-claude-response, .font-claude-message", e => e.matches("[data-testid=user-message]")], ["user-query, model-response", e => e.localName === "user-query"]];
  const talkGuess = base => {
    const e = askField();
    if (!e) return null;
    for (const [css, mine] of TURNS) {
      const turns = all(css).filter(t => there(t) && !t.parentElement?.closest(css));
      if (!turns.length) continue;
      const said = turns.slice(-60).flatMap(t => mine(t) ? [{ k: "you", t: clean(words(t, 6000)) }] : blocks(t)).filter(b => b.k !== "you" || b.t);
      return { kind: "article", ...base, title: "", author: "", date: "", blocks: said, items: [], actions: [], ask: true };
    }
    return null;
  };

  // ---- reading the page
  const guess = () => {
    const base = frame(), talk = talkGuess(base);
    if (talk) return talk;
    // A recipe, a thing for sale, an event, a job: the site has already written down what matters.
    let told = null; try { told = globalThis.__ashaCard?.read(say, tongue, there) } catch {}
    if (told) return { kind: "article", ...base, date: "", items: [], ...told };
    const video = bigVideo();
    if (video) {
      const list = listGuess(), near = all("h1").find(there)?.parentElement?.parentElement;
      return { kind: "video", ...base, title: heading(), video, items: list ? list.list.map(item).filter(Boolean).slice(0, 200) : [], actions: near ? buttons(near, 6) : [], blocks: [] };
    }
    const root = articleRoot(), list = listGuess(root), length = root ? words(root, 60000).length : 0;
    if (root && (length > 2200 || !list || length > list.score * 3)) {
      const body = blocks(root), title = heading();
      if (body[0]?.k === "h" && body[0].t === title) body.shift();
      const by = one('[rel=author], [itemprop=author], .author, .byline'), time = one("time");
      let wrote = null; try { if (!by || !time) wrote = globalThis.__ashaCard?.byline(tongue) } catch {}
      return { kind: "article", ...base, title, author: by ? words(by, 120) : wrote?.author || "", date: time ? words(time, 60) : wrote?.date || "", blocks: body, items: [], actions: [] };
    }
    if (!list) return null;
    return { kind: "list", ...base, title: all("h1").filter(there).map(e => words(e, 200)).find(Boolean) || "", items: list.list.map(item).filter(Boolean).slice(0, 400), blocks: [], actions: [] };
  };
  const fits = (glob, path) => { const re = String(glob).slice(0, 300).split("*").map(x => x.replace(/[.+?^${}()|[\]\\]/g, "\\$&")).join(".*"); return new RegExp("^" + re + "$").test(path) };
  const pageOf = spec => spec?.pages?.find(p => fits(p.match || "*", location.pathname + location.search) || fits(p.match || "*", location.pathname));
  const read = spec => {
    const page = pageOf(spec);
    if (!page) return guess();
    const base = frame({ ...spec, ...page }), v = page.video ? take(document, page.video, "element") : page.kind === "video" ? bigVideo() : null;
    const root = page.body ? take(document, page.body, "element") : null, l = page.list;
    let items = l?.item ? all(l.item).filter(there).slice(0, 400).map(e => ({ title: take(e, l.title) || "", link: take(e, l.link || "a[href]", "link"), image: take(e, l.image, "image"), note: [l.note].flat().filter(Boolean).map(r => { const at = !/@[\w-]+$/.test(r) && take(e, r, "element"); return at ? pieces(at) : take(e, r) }).filter(Boolean).join(" · "), play: l.play ? take(e, l.play, "element") : playButton(e), e: take(e, l.link || "a[href]", "element") || e })).filter(x => x.title || l.whole && x.image).map(x => l.whole ? { ...x, whole: true } : x).map(x => l.picture && x.link ? { ...x, image: pictured(l.picture, x.link) || x.image } : x) : [];
    // The same link twice is one thing.
    const had = new Set(); items = items.filter(x => !x.link || !had.has(x.link) && had.add(x.link));
    const comments = page.comments?.item ? all(page.comments.item).filter(there).slice(0, 300).map(e => ({ who: take(e, page.comments.who) || "", text: take(e, page.comments.text) || "" })).filter(x => x.text) : [];
    const actions = [page.actions].flat().filter(Boolean).slice(0, 12).map(way => { const [css, sign] = way.split(" as "), e = one(css); return e && { label: (sign ? sign + " " + words(e, 40) : clean(e.getAttribute("aria-label") || words(e, 80) || e.title)).trim().slice(0, 60), on: e.getAttribute("aria-pressed") === "true", e } }).filter(x => x?.label);
    if (page.tabs) for (const e of all(page.tabs).filter(there).slice(0, 12)) { const label = words(e, 40); if (label) actions.push({ label, on: e.getAttribute("aria-selected") === "true", e }) }
    const more = page.tucked ? items.length : 0, home = !!page.tucked && page.kind === "list";
    if (page.tucked && opened !== location.href) items = [];
    return { kind: page.kind, ...base, home, more, title: home ? say("What did you come for?") : take(document, page.title) || heading(), author: take(document, page.author) || "", by: take(document, page.author, "link"), date: page.date ? pieces(take(document, page.date, "element") || document.createElement("i")) || take(document, page.date) || "" : "", video: v, items, comments, actions, blocks: root ? blocks(root) : [] };
  };
  // Shown only when there is something to show.
  const enough = d => !!d && (d.kind === "video" ? d.video && d.title : d.kind === "article" ? !!d.card || d.ask && d.blocks.length || d.blocks.filter(b => b.k === "p").length >= 2 : d.kind === "list" ? d.home || d.items.length >= (d.sure ? 1 : 3) : false);

  // ---- drawing
  let front = null, shade = null, spec = null, drawn = "", timer = 0, watcher = null, held = null, heldWas = null, words_ = {}, misses = 0, tick = 0, opened = "", told = false, size = "", tongue = "en";
  // What is already in the bowl.
  const added = new Set();
  const say = t => words_[t] || t;
  const make = (tag, props = {}, ...inside) => { const e = Object.assign(document.createElement(tag), props); e.append(...inside.flat().filter(x => x != null && x !== false && x !== "")); return e };
  const LOOK = `:host{all:initial}*{box-sizing:border-box}
  .all{position:absolute;inset:0;overflow:auto;background:var(--back);color:var(--text);font:16px/1.6 -apple-system,system-ui,sans-serif;overscroll-behavior:contain}
  .all.v{background:none}.bar{position:sticky;top:0;z-index:3;display:flex;gap:6px 14px;align-items:center;flex-wrap:wrap;padding:10px max(20px,calc(50% - 560px));background:var(--back);border-bottom:1px solid var(--line);font-size:14px}
  .bar b{font-size:15px}.bar a,.bar button{color:var(--soft);text-decoration:none;background:none;border:0;font:inherit;padding:4px 0;cursor:default}.bar a:hover,.bar button:hover{color:var(--text)}
  .bar form{margin-left:auto}.bar input{font:inherit;color:inherit;background:var(--card);border:1px solid var(--line);border-radius:10px;padding:5px 11px;width:210px}
  main{max-width:1120px;margin:0 auto;padding:26px 20px 90px;background:var(--back)}main.read{max-width:720px}
  h1{font-size:30px;line-height:1.22;margin:0 0 8px;letter-spacing:-.01em}h2{font-size:23px;margin:1.5em 0 .4em}h3,h4,h5,h6{font-size:18px;margin:1.4em 0 .4em}
  p{margin:0 0 1em}.read{font-size:18px;line-height:1.65}.soft{color:var(--soft);font-size:14px}a{color:var(--accent)}
  img{max-width:100%;border-radius:12px;display:block}figure{margin:1.4em 0}blockquote{margin:1.2em 0;padding:2px 0 2px 16px;border-left:3px solid var(--accent)}
  pre,code{font:14px/1.5 ui-monospace,Menlo,monospace;background:var(--card);border-radius:6px}code{padding:1px 5px}pre{padding:14px;overflow:auto;border-radius:12px}
  table{border-collapse:collapse;font-size:15px;display:block;overflow:auto;margin:1em 0}td{border:1px solid var(--line);padding:6px 10px;vertical-align:top}
  .grid{display:grid;grid-template-columns:repeat(auto-fill,minmax(250px,1fr));gap:22px 18px}.rows{display:flex;flex-direction:column;max-width:760px;margin:0 auto}
  .it{display:block;color:inherit;text-decoration:none;border-radius:14px}.it b{display:-webkit-box;-webkit-line-clamp:3;-webkit-box-orient:vertical;overflow:hidden;font-weight:600;line-height:1.35}
  .it img{width:100%;aspect-ratio:16/9;object-fit:cover;background:var(--card);margin-bottom:8px}.it .soft{display:-webkit-box;-webkit-line-clamp:2;-webkit-box-orient:vertical;overflow:hidden;margin-top:3px}
  .it{position:relative}.go{position:absolute;right:8px;top:8px;width:38px;height:38px;border-radius:50%;border:0;background:var(--accent);color:var(--back);font-size:15px;padding:0 0 0 3px}.rows .it:has(.go){padding-right:60px}.rows .go{top:50%;margin-top:-19px}
  .rows .it{padding:14px 4px;border-bottom:1px solid var(--line);border-radius:0}.it:hover b{color:var(--accent)}:focus-visible{outline:2px solid var(--accent);outline-offset:3px}
  .hole{max-width:1120px;margin:0 auto;aspect-ratio:16/9;max-height:74vh;pointer-events:none}.v .side{background:var(--back)}
  .acts{display:flex;gap:8px;flex-wrap:wrap;margin:12px 0 26px}.acts button{font:14px -apple-system,system-ui;color:var(--text);background:var(--card);border:1px solid var(--line);border-radius:20px;padding:7px 14px}.acts button.on{border-color:var(--accent);color:var(--accent)}
  p{white-space:pre-line}.home{max-width:760px;text-align:center;padding-top:12vh}.home h1{font-size:38px;margin-bottom:24px}.home .big input{width:100%;font-size:19px;padding:13px 20px;border-radius:26px;border:1px solid var(--line);background:var(--card);color:inherit}.home .acts{justify-content:center;margin:20px 0}
  .acts a{font:14px -apple-system,system-ui;color:var(--text);text-decoration:none;background:var(--card);border:1px solid var(--line);border-radius:20px;padding:7px 14px}details{margin:0 0 22px}summary{color:var(--soft);font-size:14px;margin-bottom:8px;cursor:default}.wait{text-align:center;padding-top:30vh;color:var(--soft)}.hole{position:relative}
  .write textarea{width:100%;resize:none;font:16px/1.5 -apple-system,system-ui;color:var(--text);background:var(--card);border:1px solid var(--line);border-radius:14px;padding:12px 14px}.write textarea:focus{outline:2px solid var(--accent);outline-offset:-1px}.write .acts{align-items:center;margin:8px 0 20px}.acts button:disabled{opacity:.45}
  .talkto{padding-bottom:30px;min-height:calc(100% - 130px)}.you{margin:26px 0 22px auto;max-width:82%;width:fit-content;background:var(--card);border:1px solid var(--line);border-radius:18px;padding:10px 16px}
  .askbar{position:sticky;bottom:0;z-index:3;background:var(--back);padding:8px 20px 18px}.askbar>*{max-width:720px;margin:0 auto}.askin{display:flex;align-items:flex-end;gap:8px;background:var(--card);border:1px solid var(--line);border-radius:22px;padding:7px 7px 7px 16px}.askin:focus-within{border-color:var(--accent)}
  .askin textarea{flex:1;min-width:0;resize:none;border:0;outline:0;background:none;color:var(--text);font:16px/1.5 -apple-system,system-ui;padding:4px 0;max-height:40vh}.askin button{flex:none;width:32px;height:32px;border:0;border-radius:50%;background:var(--accent);color:var(--back);font:600 17px -apple-system,system-ui}.askin button:disabled{opacity:.35}.askbar .soft{min-height:0;padding:0 16px}
  .com{padding:10px 0;border-top:1px solid var(--line)}.talk{margin-top:26px}
  .it.whole{padding:20px 4px}.it.whole b{display:block;-webkit-line-clamp:none;font-weight:400;font-size:17px;line-height:1.55}.it.whole:hover b{color:inherit}.it.whole img{width:auto;max-width:100%;max-height:560px;aspect-ratio:auto;object-fit:contain;margin:12px 0 0}
  .facts{display:flex;flex-wrap:wrap;gap:14px 30px;margin:20px 0 26px;padding:16px 20px;background:var(--card);border-radius:14px;font-size:17px;line-height:1.35}.facts dt{color:var(--soft);font-size:13px}.facts dd{margin:2px 0 0;font-weight:600}
  .need{list-style:none;margin:0 0 1em;padding:0}.need button{display:flex;gap:12px;width:100%;text-align:left;font:inherit;line-height:1.4;color:inherit;background:none;border:0;border-bottom:1px solid var(--line);padding:9px 2px}.need button::before{content:"";flex:none;width:18px;height:18px;margin-top:.18em;border:1.5px solid var(--soft);border-radius:6px}
  .need [aria-checked=true]{color:var(--soft);text-decoration:line-through}.need [aria-checked=true]::before{background:var(--accent);border-color:var(--accent)}ol li{margin-bottom:.6em}`;
  const press = e => { if (!e?.isConnected) return false; e.click(); return true };
  const anchor = (x, cls, ...inside) => make("a", { href: x.link || "#", className: cls, onclick: ev => { if (ev.metaKey || ev.ctrlKey || ev.shiftKey || ev.button) return; ev.preventDefault(); if (!press(x.e) && x.link) location.href = x.link } }, ...inside);
  const rich = parts => parts.map(p => { let n = document.createTextNode(p.t); if (p.c) n = make("code", {}, n); if (p.b) n = make("b", {}, n); if (p.i) n = make("i", {}, n); if (p.h) n = make("a", { href: p.h }, n); return n });
  const spoon = t => make("li", {}, make("button", { type: "button", role: "checkbox", ariaChecked: String(added.has(t)), textContent: t, onclick: ev => { added.has(t) ? added.delete(t) : added.add(t); ev.currentTarget.ariaChecked = String(added.has(t)) } }));
  const piece = b => b.k === "you" ? make("p", { className: "you", textContent: b.t }) : b.k === "facts" ? make("dl", { className: "facts" }, b.facts.map(([label, text]) => make("div", {}, make("dt", { textContent: label }), make("dd", { textContent: text })))) : b.k === "need" ? make("ul", { className: "need" }, b.items.map(spoon)) : b.k === "h" ? make("h" + Math.max(2, Math.min(4, b.l)), { textContent: b.t }) : b.k === "p" ? make("p", {}, rich(b.r)) : b.k === "s" ? make("p", { className: "soft" }, rich(b.r)) : b.k === "q" ? make("blockquote", {}, rich(b.r)) : b.k === "pre" ? make("pre", { textContent: b.t }) : b.k === "img" ? make("figure", {}, make("img", { src: b.src, alt: b.t, loading: "lazy" })) : b.k === "table" ? make("table", {}, b.rows.map(r => make("tr", {}, r.map(c => make("td", { textContent: c }))))) : make(b.k, {}, b.items.map(r => make("li", {}, rich(r))));
  const card = x => { const pic = x.image && make("img", { src: x.image, alt: "", loading: "lazy", referrerPolicy: "strict-origin-when-cross-origin" }); if (pic) pic.onerror = () => pic.remove(); return anchor(x, x.whole ? "it whole" : "it", x.whole ? null : pic, x.title && make("b", { textContent: x.title }), x.whole ? pic : null, x.note && make("div", { className: "soft", textContent: x.note }), x.play && make("button", { className: "go", textContent: "▶", ariaLabel: say("Play") + ": " + x.title, onclick: ev => { ev.preventDefault(); ev.stopPropagation(); press(x.play) } })) };
  const listing = items => make("div", { className: items[0]?.whole ? "rows" : items.filter(x => x.image).length > items.length / 2 ? "grid" : "rows" }, items.map(card));
  const plain = d => JSON.stringify(d, (k, v) => k === "e" || k === "video" ? undefined : k === "play" ? !!v : v);

  const hold = video => {
    if (held === video) return;
    letGo();
    if (!video) return;
    held = video;
    // A bare video gets the browser's controls; a whole player has its own.
    heldWas = { controls: video.controls, chain: [] }; size = "";
    video.setAttribute("data-asha-held", "");
    if (video.localName === "video") video.controls = true;
    // Whatever holds it must not clip it, move it or make it transparent.
    for (let e = video; e && e !== document.documentElement; e = e.parentElement || e.getRootNode().host) {
      heldWas.chain.push([e, e.getAttribute("style")]);
      if (e !== video) for (const [k, v] of [["transform", "none"], ["filter", "none"], ["perspective", "none"], ["contain", "none"], ["overflow", "visible"], ["clip-path", "none"], ["opacity", "1"], ["will-change", "auto"], ["backdrop-filter", "none"], ["container-type", "normal"], ["mask", "none"], ["z-index", "auto"]]) e.style.setProperty(k, v, "important");
    }
  };
  const letGo = () => { if (!held) return; held.removeAttribute("data-asha-held"); if (held.localName === "video") held.controls = heldWas.controls; for (const [e, style] of heldWas.chain) style == null ? e.removeAttribute("style") : e.setAttribute("style", style); held = null; heldWas = null; dispatchEvent(new Event("resize")) };
  const place = () => {
    const hole = front?.shadowRoot.querySelector(".hole");
    if (!held || !hole) return;
    const full = document.fullscreenElement;
    front.style.setProperty("display", full ? "none" : "block");
    const r = full ? { left: 0, top: 0, width: innerWidth, height: innerHeight } : hole.getBoundingClientRect();
    for (const [k, v] of [["position", "fixed"], ["left", r.left + "px"], ["top", r.top + "px"], ["width", r.width + "px"], ["height", r.height + "px"], ["margin", "0"], ["max-width", "none"], ["max-height", "none"], ["min-width", "0"], ["min-height", "0"], ["object-fit", "contain"], ["transform", "none"], ["opacity", "1"], ["background", "#000"], ["z-index", "2147483000"], ["visibility", "visible"], ["pointer-events", "auto"]]) if (held.style.getPropertyValue(k) !== v) held.style.setProperty(k, v, "important");
    // A player lays itself out for its size, so it is told.
    if (held.localName !== "video" && size !== r.width + "x" + r.height) { size = r.width + "x" + r.height; dispatchEvent(new Event("resize")) }
  };

  // ---- writing a comment: words written here go into the site's own field, and its own button sends them
  let composer = null;
  const nap = ms => new Promise(r => setTimeout(r, ms));
  const until = async (test, ms) => { for (const end = Date.now() + ms; Date.now() < end; await nap(120)) { const got = test(); if (got) return got } return null };
  const send = async (words, talk) => {
    let box = one(talk.box);
    if (!box) return "Comments haven't loaded yet. Try again in a moment.";
    // Nothing hidden can be written into, so the site's field is awake for this moment, unseen.
    const holder = box.closest(talk.holder) || box.parentElement;
    holder.setAttribute("data-asha-awake", "");
    try {
      press(box);
      const field = await until(() => all(talk.field, holder).find(there), 4000);
      if (!field) return "YouTube gave no field to write in. Are you signed in there?";
      field.focus();
      getSelection().selectAllChildren(field);
      if (!document.execCommand("insertText", false, words) || clean(field.textContent) !== clean(words)) field.textContent = words;
      field.dispatchEvent(new InputEvent("input", { bubbles: true, composed: true, inputType: "insertText", data: words }));
      const go = await until(() => all(talk.send, holder).find(b => there(b) && !b.disabled && b.getAttribute("aria-disabled") !== "true"), 3000);
      if (!go || clean(field.textContent) !== clean(words)) return "YouTube didn't take the words. They are still here.";
      go.click();
      // It empties or closes its field once the comment is in.
      return await until(() => !field.isConnected || !there(field) || !clean(field.textContent), 12000) ? null : "YouTube hasn't confirmed it. Look before you send again, so it isn't there twice.";
    } finally { holder.removeAttribute("data-asha-awake"); front?.focus?.() }
  };
  // The next line of a talk goes the same way: into the site's own field, sent by its own button.
  const ask = async text => {
    const field = askField();
    if (!field) return "The site's field is gone. Press Original.";
    let holder = field.closest("form") || field.parentElement;
    const SEND = /send|submit|отправ|надісл|envoy/i, sender = () => all("button, [role=button]", holder).find(b => there(b) && !b.disabled && b.getAttribute("aria-disabled") !== "true" && (SEND.test((b.getAttribute("aria-label") || "") + " " + (b.dataset.testid || "") + " " + b.id) || b.type === "submit" && b.form && !words(b, 30)));
    for (let i = 0; i < 5 && holder.parentElement && !holder.querySelector("button, [role=button]"); i++) holder = holder.parentElement;
    holder.setAttribute("data-asha-awake", "");
    try {
      const plainField = "value" in field, now = () => clean(plainField ? field.value : field.textContent);
      if (now()) return "Something is already written there. Press Original to see it.";
      field.focus();
      if (plainField) { Object.getOwnPropertyDescriptor(HTMLTextAreaElement.prototype, "value").set.call(field, text); field.dispatchEvent(new InputEvent("input", { bubbles: true, composed: true })) }
      else { getSelection().selectAllChildren(field); document.execCommand("insertText", false, text) }
      if (!await until(() => now().length >= clean(text).length * 0.9, 1500)) return "The site didn't take the words. They are still here.";
      const go = await until(sender, 2500);
      if (go) go.click();
      else field.dispatchEvent(new KeyboardEvent("keydown", { key: "Enter", code: "Enter", keyCode: 13, which: 13, bubbles: true, cancelable: true, composed: true }));
      return await until(() => !field.isConnected || !now(), 6000) ? null : "The site hasn't sent it. Press Original to look.";
    } finally { holder.removeAttribute("data-asha-awake") }
  };
  let asker = null;
  const askBar = () => {
    if (asker) return asker;
    const area = make("textarea", { placeholder: say("Write here"), rows: 1, maxLength: 60000 }), note = make("div", { className: "soft", role: "status" }), go = make("button", { textContent: "↑", disabled: true });
    area.setAttribute("aria-label", say("Write here")); go.setAttribute("aria-label", say("Send"));
    area.oninput = () => { go.disabled = !area.value.trim(); area.style.height = "auto"; area.style.height = Math.min(area.scrollHeight + 2, innerHeight * 0.4) + "px" };
    const start = async () => {
      if (go.disabled) return;
      const text = area.value.trim();
      go.disabled = area.readOnly = true; note.textContent = "";
      let trouble; try { trouble = await ask(text) } catch { trouble = "The site didn't take the words. They are still here." }
      area.readOnly = false;
      if (trouble) { note.textContent = say(trouble); go.disabled = false } else { area.value = ""; area.oninput(); low = true }
      area.focus({ preventScroll: true }); later(200);
    };
    go.onclick = start;
    area.onkeydown = ev => { if (ev.key === "Enter" && !ev.shiftKey && !ev.isComposing) { ev.preventDefault(); start() } };
    return asker = make("div", { className: "askbar" }, make("div", { className: "askin", onclick: ev => { if (ev.target !== go) area.focus({ preventScroll: true }) } }, area, go), note);
  };
  // Whether the reader is at the end, where new words should stay in sight.
  let low = true;
  const writer = talk => {
    if (composer?.dataset.at === location.href.split("&")[0]) return composer;
    const area = make("textarea", { placeholder: say("Write a comment"), rows: 2, maxLength: 10000 }), note = make("span", { className: "soft", role: "status" }), go = make("button", { textContent: say("Send"), disabled: true });
    area.setAttribute("aria-label", say("Write a comment"));
    area.oninput = () => { go.disabled = !area.value.trim(); area.style.height = "auto"; area.style.height = Math.min(area.scrollHeight + 2, 320) + "px" };
    const start = async () => {
      if (go.disabled) return;
      const words = area.value.trim();
      go.disabled = area.disabled = true; note.textContent = say("Sending…");
      let trouble; try { trouble = await send(words, talk) } catch { trouble = "YouTube didn't take the words. They are still here." }
      area.disabled = false; note.textContent = say(trouble || "Sent.");
      if (!trouble) { area.value = ""; area.oninput() } else go.disabled = false;
      area.blur(); later(300);
    };
    go.onclick = start;
    area.onkeydown = ev => { if (ev.key === "Enter" && (ev.metaKey || ev.ctrlKey)) { ev.preventDefault(); start() } };
    composer = make("div", { className: "write" }, area, make("div", { className: "acts" }, go, note));
    composer.dataset.at = location.href.split("&")[0];
    return composer;
  };
  // A site's own keys (K stops the video, M its sound) don't hear what is written in Asha's fields.
  const quietKeys = ev => { const e = ev.composedPath()[0]; if (front && /^(INPUT|TEXTAREA)$/.test(e?.nodeName) && e.getRootNode() === front.shadowRoot) { if (ev.type === "keydown" && e.nodeName === "TEXTAREA") e.onkeydown?.(ev); ev.stopImmediatePropagation() } };

  const draw = d => {
    const text = plain(d);
    // Nothing moves under the hands of someone writing.
    if (composer?.contains(front.shadowRoot.activeElement) && live && live.kind === d.kind && live.title === d.title) { if (d.video) { hold(d.video); place() } later(1500); return }
    if (text === drawn) { if (d.video) { hold(d.video); place() } return }
    const root = front.shadowRoot, old = root.querySelector(".all"), before = drawn ? JSON.parse(drawn) : null;
    live = d;
    drawn = text;
    // A talk grows while the next line is being written: only what is said changes, never the field.
    if (d.ask && before?.ask && asker?.isConnected && old) {
      const main = old.querySelector("main"), from = before.blocks.findIndex((b, i) => JSON.stringify(b) !== JSON.stringify(d.blocks[i], (k, v) => k === "e" ? undefined : v)), keep = from < 0 ? Math.min(before.blocks.length, d.blocks.length) : from;
      while (main.children.length > keep) main.lastChild.remove();
      main.append(...d.blocks.slice(keep).map(piece));
      if (low) old.scrollTop = old.scrollHeight;
      return;
    }
    // More of the same list: only the new ones are added, so nothing jumps.
    const box = root.querySelector(".grid, .rows");
    if (before && box && before.kind === d.kind && before.title === d.title && before.items.length && d.items.length > before.items.length && before.items.every((x, i) => x.link === d.items[i].link && x.title === d.items[i].title)) { box.append(...d.items.slice(before.items.length).map(card)); return }
    const top = old && before?.title === d.title && before.kind === d.kind ? old.scrollTop : 0, asked = root.querySelector("input"), typing = asked && root.activeElement === asked ? asked.value : null;
    const search = d.search && make("input", { type: "search", placeholder: d.search.holder || say("Search"), ariaLabel: say("Search"), value: typing ?? "" });
    const form = search && make("form", { className: d.home ? "big" : "", onsubmit: ev => { ev.preventDefault(); find(search.value) } }, search);
    const fight = globalThis.__ashaBattle?.strip();
    const tucked = d.more && !d.items.length ? make("div", { className: "acts" }, make("button", { textContent: `${say("Show what it suggests")} (${d.more})`, onclick: () => { opened = location.href; update() } })) : null;
    const bar = make("div", { className: "bar" }, globalThis.__ashaBattle?.strip() ? null : make("b", { textContent: d.site }), !d.home && d.menu.slice(0, 8).map(m => anchor(m, "", m.label)), fight, d.home ? null : form, make("button", { textContent: say("Original"), onclick: () => { hide(); tell("original") } }));
    const acts = d.actions.length ? make("div", { className: "acts" }, d.actions.map(a => make("button", { textContent: a.label, className: a.on ? "on" : "", onclick: () => { press(a.e); later(250) } }))) : null;
    const by = [d.author && (d.by ? make("a", { href: d.by, textContent: d.author }) : d.author), d.author && d.date && " · ", d.date].filter(Boolean), head = [d.title && make("h1", { textContent: d.title }), by.length ? make("p", { className: "soft" }, by) : null];
    const talk = d.comments?.map(c => make("div", { className: "com" }, make("b", { textContent: c.who }), make("div", { textContent: c.text }))) || [];
    const own = d.kind === "video" && pageOf(spec)?.comments;
    if (own?.box && own.field && own.send && (talk.length || one(own.box))) talk.unshift(writer(own));
    const all = make("div", { className: "all" + (d.kind === "video" ? " v" : "") }, bar);
    // What is said under a video is there when asked for.
    const about = d.kind === "video" && d.blocks.length ? make("details", { open: told, ontoggle: ev => { told = ev.target.open; if (told) press(one(pageOf(spec)?.expand || "nothing")) } }, make("summary", { textContent: say("Description") }), d.blocks.map(piece)) : null;
    const comments = d.kind === "video" && pageOf(spec)?.comments && !d.comments?.length ? make("div", { className: "acts" }, make("button", { textContent: say("Comments"), onclick: ev => { ev.target.disabled = true; let n = 0; const go = () => { if (n++ > 12 || live?.comments?.length) { scrollTo(0, 0); return } scrollBy(0, innerHeight * 0.7); later(400); setTimeout(go, 500) }; go() } })) : null;
    if (d.kind === "wait") all.append(make("main", { className: "wait" }, "…"));
    else if (d.home) all.append(make("main", { className: "home" }, make("h1", { textContent: d.title }), form, make("div", { className: "acts" }, d.menu.map(m => anchor(m, "", m.label))), tucked), d.items.length ? make("main", {}, listing(d.items)) : "");
    else if (d.kind === "video") all.append(make("div", { className: "hole" }, globalThis.__ashaBattle?.veil() || ""), make("div", { className: "side" }, make("main", {}, head, acts, about, comments, talk, tucked, d.items.length ? listing(d.items) : null)));
    else if (d.ask) { asker = null; low = true; all.append(make("main", { className: "read talkto" }, d.blocks.map(piece)), askBar()) }
    else if (d.kind === "article") all.append(make("main", { className: "read" }, head, acts, d.blocks.map(piece), talk));
    else all.append(make("main", {}, head, acts, listing(d.items), talk.length ? make("div", { className: "rows talk" }, talk) : null));
    // Near the end the page behind is scrolled too, so it brings more.
    // Its pictures load only where the page itself stands, so for posts it walks along.
    const along = d.items[0]?.whole;
    all.onscroll = () => { place(); if (d.ask) { low = all.scrollTop + all.clientHeight > all.scrollHeight - 120; return } if (along) scrollTo(0, all.scrollTop / Math.max(1, all.scrollHeight - all.clientHeight) * (document.documentElement.scrollHeight - innerHeight)); if (all.scrollTop + all.clientHeight > all.scrollHeight - 900 && Date.now() - tick > 700) { tick = Date.now(); if (!along) scrollTo(0, document.documentElement.scrollHeight); later(700) } };
    old ? old.replaceWith(all) : root.append(all);
    all.scrollTop = d.ask ? all.scrollHeight : top;
    if (typing != null) { search.focus(); search.setSelectionRange(typing.length, typing.length) } else if (!old) { all.tabIndex = -1; all.focus({ preventScroll: true }) }
    hold(d.kind === "video" ? d.video : null);
    place();
  };
  let live = null;
  const find = text => {
    if (live?.search?.to) { if (text.trim()) location.href = live.search.to.replace("{}", encodeURIComponent(text.trim())); return }
    const e = live?.search?.e;
    if (!e?.isConnected || !text.trim()) return;
    Object.getOwnPropertyDescriptor(e instanceof HTMLTextAreaElement ? HTMLTextAreaElement.prototype : HTMLInputElement.prototype, "value").set.call(e, text);
    e.dispatchEvent(new InputEvent("input", { bubbles: true, composed: true }));
    e.dispatchEvent(new Event("change", { bubbles: true }));
    const key = { key: "Enter", code: "Enter", keyCode: 13, which: 13, bubbles: true, cancelable: true, composed: true };
    if (e.dispatchEvent(new KeyboardEvent("keydown", key)) && e.form) e.form.requestSubmit();
    e.dispatchEvent(new KeyboardEvent("keyup", key));
  };
  const tell = what => { try { webkit.messageHandlers.ashaControl.postMessage({ kind: "view", what }) } catch { globalThis.__ashaControl?.mail?.("view", { what }) } };
  const later = ms => { clearTimeout(timer); timer = setTimeout(update, ms) };
  const update = () => {
    timer = 0;
    if (!watcher) return;
    let d = null;
    // Something of the site's own that needs an answer: Asha steps aside until it is gone.
    if (globalThis.__ashaBattle?.popup()) { if (front) remove(); later(600); return }
    const mine = pageOf(spec), patience = spec?.battle ? 16 : 8;
    try { d = read(spec); if (d && mine) d.sure = true; if (spec && !spec.battle && !enough(d)) d = guess() } catch {}
    const got = enough(d);
    // A site Asha knows is not shown half-made.
    if (!got && spec?.battle && mine && (!front || drawn.startsWith('{"kind":"wait"')) && misses + 1 < patience && document.documentElement) { misses++; d = { kind: "wait", ...frame(spec), title: "", items: [], blocks: [], actions: [] }; later(500) }
    else if (!got) d = null; else misses = 0;
    if (d) {
      if (!front) {
        front = document.createElement("div");
        front.style.cssText = "all:initial;position:fixed;inset:0;z-index:2147483001;visibility:visible!important;pointer-events:none";
        const root = front.attachShadow({ mode: "open" }), look = new CSSStyleSheet();
        look.replaceSync(LOOK + (globalThis.__ashaBattle?.LOOK || "") + ".all>*{pointer-events:auto}.all .hole{pointer-events:none}.all{pointer-events:auto}.all.v{pointer-events:none}");
        root.adoptedStyleSheets = [look];
        for (const [k, v] of Object.entries(colors)) front.style.setProperty("--" + k, v);
        document.documentElement.append(front);
        shade = new CSSStyleSheet();
        shade.replaceSync(`html{background:${colors.back || "#fff"}!important}` + "body,body *:not([data-asha-held],[data-asha-held] *,[data-asha-awake],[data-asha-awake] *){visibility:hidden!important}html{overflow:hidden!important}[data-asha-held]{visibility:visible!important}[data-asha-awake]{visibility:visible!important;opacity:0!important;pointer-events:none!important}[data-asha-held] :has(>video){width:100%!important;height:100%!important}[data-asha-held] video{width:100%!important;height:100%!important;left:0!important;top:0!important;object-fit:contain!important}");
        document.adoptedStyleSheets = [...document.adoptedStyleSheets, shade];
        tell("shown");
        if (booting) { booting = false; globalThis.__ashaBattle?.boot(root) }
      }
      draw(d);
      return;
    }
    // Not yet, or not something Asha understands: then the site is shown as it is.
    if (front && ++misses > (spec?.battle ? patience - 1 : 2)) { remove(); tell("lost") }
    else if (!front && document.readyState === "complete" && ++misses === patience) tell("lost");
    if (misses < patience) later(500);
  };
  const remove = () => { letGo(); front?.remove(); front = null; drawn = ""; live = null; if (shade) document.adoptedStyleSheets = document.adoptedStyleSheets.filter(s => s !== shade); shade = null };
  let colors = {}, booting = false;
  const post = (what, more) => { try { webkit.messageHandlers.ashaControl.postMessage({ kind: "view", what, ...more }) } catch {} };
  const show = (translator, look, language, war = {}) => {
    booting = !!war.boot; tongue = war.language || tongue;
    globalThis.__ashaBattle?.start(translator?.battle ? { ...translator.battle, name: translator.name } : null, war.score, war.language, post);
    spec = translator; colors = look || colors; words_ = language || words_; misses = 0;
    if (front) for (const [k, v] of Object.entries(colors)) front.style.setProperty("--" + k, v);
    if (!watcher) {
      // Changes gather for a moment; a busy page is read at most about twice a second.
      let last = 0;
      watcher = new MutationObserver(() => { if (!timer) { const wait = Math.max(120, 500 - (Date.now() - last)); timer = setTimeout(() => { last = Date.now(); update() }, wait) } });
      watcher.observe(document.documentElement, { childList: true, subtree: true, characterData: true, attributes: true, attributeFilter: ["aria-pressed", "src", "href"] });
      addEventListener("resize", place); document.addEventListener("fullscreenchange", place);
      for (const e of ["keydown", "keypress", "keyup"]) addEventListener(e, quietKeys, true);
    }
    update();
    return !!front;
  };
  const hide = () => { globalThis.__ashaBattle?.stop(); watcher?.disconnect(); watcher = null; clearTimeout(timer); timer = 0; removeEventListener("resize", place); document.removeEventListener("fullscreenchange", place); for (const e of ["keydown", "keypress", "keyup"]) removeEventListener(e, quietKeys, true); remove(); return true };

  // ---- for whoever writes the translator
  const outline = () => {
    const lines = []; let size = 0;
    const go = (e, depth) => {
      if (size > 15000 || depth > 22 || e.nodeType !== 1 || SKIP.has(e.nodeName) && e.nodeName !== "VIDEO" || !there(e) || e === front) return;
      const own = clean([...e.childNodes].filter(n => n.nodeType === 3).map(n => n.data).join(" ")).slice(0, 48), kin = [...kids(e)].filter(n => n.nodeType === 1);
      const mark = e.localName + (e.id && !/\d{4,}/.test(e.id) ? "#" + e.id : "") + [...e.classList].slice(0, 3).map(c => "." + c).join("") + ["role", "aria-label", "itemprop", "data-testid", "name", "type"].filter(a => e.hasAttribute(a)).map(a => `[${a}="${e.getAttribute(a).slice(0, 40)}"]`).join("");
      const dull = !own && kin.length === 1 && !e.id && !e.hasAttribute("role") && !e.hasAttribute("aria-label") && /^(div|span)$/.test(e.localName);
      if (!dull) { const line = " ".repeat(Math.min(depth, 14)) + mark + (own ? " “" + own + "”" : ""); lines.push(line); size += line.length }
      const counts = new Map();
      for (const k of kin) { const s = signature(k), n = (counts.get(s) || 0) + 1; counts.set(s, n); if (n <= 2) go(k, depth + (dull ? 0 : 1)) }
      for (const [s, n] of counts) if (n > 2) { const line = " ".repeat(Math.min(depth + 1, 14)) + `… ${n - 2} more ${s}`; lines.push(line); size += line.length }
    };
    if (document.body) go(document.body, 0);
    return lines.join("\n");
  };
  // What a translator reads here, for looking at before it is kept.
  const attempt = translator => {
    let d = null;
    try { d = translator ? read(translator) : guess() } catch (e) { return { error: String(e) } }
    if (!d) return { ok: false };
    const used = translator?.pages?.some(p => fits(p.match || "*", location.pathname + location.search) || fits(p.match || "*", location.pathname));
    return { ok: enough(d), page: translator ? !!used : null, kind: d.kind, card: d.card || null, title: d.title, author: d.author || "", video: !!d.video, items: d.items.length, withLinks: d.items.filter(x => x.link).length, withImages: d.items.filter(x => x.image).length, first: d.items.slice(0, 3).map(x => ({ title: x.title, link: x.link, image: x.image, note: x.note })), paragraphs: d.blocks.filter(b => b.k === "p").length, comments: d.comments?.length || 0, actions: d.actions.map(a => a.label), menu: d.menu.length, search: !!d.search };
  };
  Object.defineProperty(globalThis, "__ashaView", { value: Object.freeze({ show, hide, outline, attempt, shown: () => !!front }) });
})();
