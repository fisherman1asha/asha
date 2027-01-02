// What a site says about its page to search engines: a small tidy card (schema.org) that nobody but
// Google used to read. A recipe there is a recipe, not a story with a recipe somewhere inside.
// Sites also lie in it, so the page itself is the judge: what the page does not say too is not shown,
// and what is kept behind a paywall stays there.
(() => {
  if (globalThis.__ashaCard) return;
  const clean = t => String(t ?? "").replace(/\s+/g, " ").trim();
  const NAMED = { amp: "&", lt: "<", gt: ">", quot: "\"", apos: "'", nbsp: " ", ndash: "–", mdash: "—", hellip: "…", deg: "°", frac12: "½", frac14: "¼", frac34: "¾", rsquo: "’", lsquo: "‘", ldquo: "“", rdquo: "”", eacute: "é", egrave: "è", agrave: "à", ccedil: "ç", times: "×" };
  const letters = t => t.replace(/&(?:#(\d{1,7})|#x([\da-f]{1,6})|(\w{2,8}));/gi, (all, d, x, n) => { if (n) return NAMED[n] ?? NAMED[n.toLowerCase()] ?? all; try { return String.fromCodePoint(d ? +d : parseInt(x, 16)) } catch { return "" } });
  // Lines of a text that may carry tags. Twice, because some sites write "&amp;nbsp;" and "&lt;p&gt;".
  const lines = v => { let t = String(v ?? ""); for (let i = 0; i < 2; i++) t = letters(t.replace(/<(?:br|\/p|\/div|\/li|\/h\d|\/ul|\/ol)\b[^>]*>/gi, "\n").replace(/<li\b[^>]*>/gi, "\n• ").replace(/<\/?[a-z][^>]*>/gi, "")); return t.split(/\n+/).map(clean).filter(x => x && x !== "•") };
  const plain = v => v == null ? "" : Array.isArray(v) ? plain(v[0]) : typeof v === "object" ? plain(v.name ?? v["@value"] ?? v.text) : lines(v).join(" ");
  const list = v => v == null ? [] : [v].flat(3);

  // ---- finding the cards
  const parse = t => {
    t = t.replace(/^\s*(?:\/\/|\/\*)?\s*(?:<!--|<!\[CDATA\[)(?:\s*\*\/)?/, "").replace(/(?:\/\/|\/\*)?\s*(?:-->|\]\]>)(?:\s*\*\/)?\s*$/, "");
    try { return JSON.parse(t) } catch {}
    try { return JSON.parse(t.replace(/[\u0000-\u001f]+/g, " ").replace(/,\s*([}\]])/g, "$1")) } catch { return null }
  };
  const kept = new WeakMap();
  const parsed = s => { const t = s.textContent, had = kept.get(s); if (had?.t === t) return had.data; const data = t.length < 2e6 ? parse(t) : null; kept.set(s, { t, data }); return data };
  const kinds = n => list(n?.["@type"]).map(t => String(t).split(/[/#:]/).pop());
  // The older way: the same card written into the page's own tags.
  const tagged = (e, depth = 0) => {
    const out = { "@type": e.getAttribute("itemtype") || "" };
    if (depth > 4) return out;
    for (const p of [...e.querySelectorAll("[itemprop]")].slice(0, 500)) {
      if (p.parentElement.closest("[itemscope]") !== e) continue;
      const v = p.hasAttribute("itemscope") ? tagged(p, depth + 1) : p.getAttribute("content") ?? p.getAttribute("datetime") ?? (/^(a|link)$/.test(p.localName) && p.getAttribute("href") && !clean(p.textContent) ? p.href : p.localName === "img" ? p.currentSrc || p.src : p.textContent);
      for (const name of p.getAttribute("itemprop").split(/\s+/)) out[name] = name in out ? [out[name], v].flat() : v;
    }
    return out;
  };
  const nodes = () => {
    const out = [], ids = new Map();
    const go = (n, depth) => {
      if (!n || typeof n !== "object" || depth > 6 || out.length > 600) return;
      if (Array.isArray(n)) { for (const x of n) go(x, depth + 1); return }
      if (n["@type"]) out.push(n);
      if (n["@id"] && Object.keys(n).length > 1 && !ids.has(n["@id"])) ids.set(n["@id"], n);
      for (const k of ["@graph", "mainEntity", "mainEntityOfPage", "hasVariant"]) if (typeof n[k] === "object") go(n[k], depth + 1);
    };
    for (const s of document.querySelectorAll('script[type^="application/ld+json" i]')) go(parsed(s), 0);
    for (const e of document.querySelectorAll('[itemscope][itemtype*="schema.org/"]')) if (/\/(Recipe|Product|JobPosting|\w*Event)$/.test(e.getAttribute("itemtype"))) go(tagged(e), 0);
    return { out, full: v => v && typeof v === "object" && !Array.isArray(v) && v["@id"] && ids.get(v["@id"]) || v };
  };

  // ---- the page as the judge
  const bare = t => String(t ?? "").normalize("NFKC").toLowerCase().replace(/[^\p{L}\p{N}]+/gu, "");
  const tokens = t => String(t ?? "").normalize("NFKC").toLowerCase().match(/[\p{L}\p{N}]+/gu) || [];
  const number = t => { t = String(t).replace(/[\s\u00a0\u202f'’]+/g, " ").trim(); const m = /^(.*?)(?:[.,\s](\d{1,2}))?$/.exec(t); const whole = m[1].replace(/\D/g, ""); return whole || m[2] ? +((whole || "0") + "." + (m[2] || "0")) : NaN };
  const NUMBER = "\\d(?:[\\d.,'’\\u00a0\\u202f ]*\\d)?", MONEY = "\\p{Sc}|EUR|USD|GBP|UAH|PLN|CHF|CAD|AUD|грн|руб|zł|Kč|kr";
  const SKIP = /^(SCRIPT|STYLE|NOSCRIPT|TEMPLATE|TEXTAREA)$/;
  const judge = () => {
    let all = "", seen = "";
    // Struck out is not said: that is the old price.
    const go = (n, there) => {
      if (n.nodeType === 3) { if (n.data.trim()) { all += n.data + " "; if (there) seen += n.data + " " } return }
      if (n.nodeType !== 1 && n.nodeType !== 11 || n.nodeType === 1 && SKIP.test(n.nodeName) || all.length > 600000) return;
      const now = there && (n.nodeType !== 1 || !/^(DEL|S|STRIKE)$/.test(n.nodeName) && (!n.checkVisibility || n.checkVisibility()));
      if (n.shadowRoot) go(n.shadowRoot, now);
      for (const k of n.childNodes) go(k, now);
    };
    if (document.body) go(document.body, true);
    const joined = bare(all), known = new Set(tokens(all)), numbers = new Set((all.match(/\d+(?:[.,]\d+)?/g) || []).map(number)), prices = new Set();
    const priced = new RegExp(`(?:(?:${MONEY})\\s?(${NUMBER}))|(?:(${NUMBER})\\s?(?:${MONEY}))`, "giu");
    for (const m of seen.matchAll(priced)) prices.add(number(m[1] || m[2]));
    const says = t => { const b = bare(t); if (!b) return false; if (joined.includes(b)) return true; const w = tokens(t).filter(x => x.length > 2); return w.length > 0 && w.filter(x => known.has(x)).length >= w.length * 0.75 };
    return { says, share: items => items.length ? items.filter(says).length / items.length : 0, number: n => numbers.has(+n), price: n => prices.has(+n) };
  };
  // Is the card about this very page? A site that swaps pages in place may leave the last one's behind.
  const about = name => {
    const b = bare(name); if (b.length < 2) return 0;
    let best = 0;
    for (const t of [...[...document.querySelectorAll("h1")].map(e => e.textContent), document.title]) {
      const h = bare(t); if (!h) continue;
      if (h === b) return 3;
      if (h.includes(b) || h.length > 5 && b.includes(h)) best = Math.max(best, 2);
      else { const a = new Set(tokens(t)), w = tokens(name); if (w.length > 1 && w.filter(x => a.has(x)).length >= w.length * 0.6) best = Math.max(best, 1) }
    }
    return best;
  };

  // ---- writing it down
  const web = v => { try { const u = new URL(v, document.baseURI); return /^https?:$/.test(u.protocol) ? u.href : null } catch { return null } };
  const picture = v => { const x = list(v)[0]; return x ? web(typeof x === "object" ? plain(x.contentUrl ?? x.url) : x) : null };
  const minutes = v => { const m = /^P(?:(\d+)D)?(?:T(?:(\d+(?:\.\d+)?)H)?(?:(\d+)M)?(?:[\d.]+S)?)?$/i.exec(clean(plain(v))); return m ? Math.round((+m[1] || 0) * 1440 + (+m[2] || 0) * 60 + (+m[3] || 0)) : 0 };
  const lasts = (n, tongue) => { const unit = (v, u) => new Intl.NumberFormat(tongue, { style: "unit", unit: u, unitDisplay: "short" }).format(v); return [n >= 60 && unit(Math.floor(n / 60), "hour"), n % 60 && unit(n % 60, "minute")].filter(Boolean).join(" ") };
  // The hour as it is on the spot, not turned into the reader's own zone.
  const when = (v, tongue) => {
    const m = /^(\d{4})-(\d\d)-(\d\d)(?:[T ](\d\d):(\d\d))?/.exec(plain(v)); if (!m) return null;
    const clock = m[4] && !(m[4] === "00" && m[5] === "00");
    return { day: +m[3], text: new Intl.DateTimeFormat(tongue, { dateStyle: "long", ...clock && { timeStyle: "short" }, timeZone: "UTC" }).format(Date.UTC(m[1], m[2] - 1, m[3], m[4] || 0, m[5] || 0)) };
  };
  const cost = (n, currency, tongue) => { try { return new Intl.NumberFormat(tongue, { style: "currency", currency, minimumFractionDigits: n % 1 ? 2 : 0 }).format(n) } catch { return n + " " + clean(currency) } };
  const digits = v => { const t = clean(plain(v)); return /^\d+(\.\d+)?$/.test(t) ? +t : number(t.replace(/[^\d.,\s]/g, "")) };
  const H = t => ({ k: "h", l: 2, t }), P = t => ({ k: "p", r: [{ t }] });
  const rating = (n, page) => { const r = n.aggregateRating, v = digits(r?.ratingValue), of = digits(r?.bestRating) || 5, by = parseInt(plain(r?.ratingCount ?? r?.reviewCount)) || 0; return v > 0 && (page.number(v) || page.number(Math.round(v * 10) / 10)) ? `${Math.round(v * 10) / 10} / ${of}${by && page.number(by) ? " · " + by : ""}` : "" };
  const said = (v, page) => { const t = lines(v).filter(x => x.length > 1); return t.length && page.share(t) >= 0.6 ? t.slice(0, 200).map(P) : [] };

  const steps = v => {
    const out = [];
    const go = (x, depth) => {
      if (x == null || depth > 5) return;
      if (Array.isArray(x)) { for (const y of x) go(y, depth + 1); return }
      if (typeof x !== "object") { out.push(...lines(x).map(t => ({ t: t.replace(/^(?:•\s*|\d{1,2}[.)]\s+)/, "") }))); return }
      const inside = x.itemListElement ?? x.steps;
      if (kinds(x).includes("HowToSection") && plain(x.name)) out.push({ h: plain(x.name) });
      if (inside && !x.text) { go(inside, depth + 1); return }
      const t = plain(x.text ?? x.description ?? x.name); if (t) out.push({ t });
    };
    go(v, 0);
    return out;
  };
  const WRITE = {
    Recipe(n, page, say, tongue, full) {
      const need = list(n.recipeIngredient ?? n.ingredients).map(plain).filter(Boolean).slice(0, 150);
      if (need.length < 2 || page.share(need) < 0.6) return null;
      const does = steps(n.recipeInstructions), blocks = [], told = does.filter(x => x.t).length && page.share(does.filter(x => x.t).map(x => x.t)) >= 0.5;
      const time = (label, v) => { const m = minutes(v), h = Math.floor(m / 60), r = m % 60; return m && (page.number(m) || (!h || page.number(h)) && (!r || page.number(r))) ? [say(label), lasts(m, tongue)] : null };
      const serves = list(n.recipeYield ?? n.yield).map(plain).sort((a, b) => b.length - a.length)[0], food = plain(n.nutrition?.calories);
      const facts = [time("Preparation", n.prepTime), time("Cooking", n.cookTime), time("Total time", n.totalTime), serves && page.number(parseInt(serves.match(/\d+/)?.[0])) && [say("Servings"), serves], food && page.number(digits(food.match(/[\d.,]+/)?.[0])) && [say("Calories"), food], [say("Rating"), rating(n, page)]];
      blocks.push(H(say("Ingredients")), { k: "need", items: need });
      if (told) {
        blocks.push(H(say("Steps")));
        let row = null;
        for (const s of does.slice(0, 200)) { if (s.h) { blocks.push({ k: "h", l: 3, t: s.h }); row = null; continue } if (!row) blocks.push(row = { k: "ol", items: [] }); row.items.push([{ t: s.t }]) }
      }
      return { facts, blocks, author: list(n.author).map(full).map(plain).filter(Boolean).join(", ") };
    },
    Product(n, page, say, tongue, full) {
      const offers = list(n.offers).map(full).flatMap(o => o?.offers ? [o, ...list(o.offers).map(full)] : [o]).filter(Boolean), facts = [];
      const rate = o => { const s = list(o.priceSpecification)[0]; return { n: digits(o.price ?? o.lowPrice ?? s?.price), c: plain(o.priceCurrency ?? s?.priceCurrency).toUpperCase(), o } };
      const all = offers.map(rate).filter(x => x.n > 0), good = all.find(x => page.price(x.n));
      if (!all.length && !plain(n.description)) return null;
      // The card and the page name different prices: then neither is repeated here.
      if (all.length) facts.push([say("Price"), good ? cost(good.n, good.c, tongue) : say("Look on the site")]);
      const stock = plain((good?.o || offers[0])?.availability).split("/").pop();
      if (good && stock) facts.push([say("Availability"), /^(InStock|LimitedAvailability|OnlineOnly|InStoreOnly)$/.test(stock) ? say("In stock") : /^(OutOfStock|SoldOut|Discontinued)$/.test(stock) ? say("Sold out") : /^(PreOrder|PreSale|BackOrder)$/.test(stock) ? say("Pre-order") : ""]);
      const brand = plain(full(n.brand)); if (page.says(brand)) facts.push([say("Brand"), brand]);
      facts.push([say("Rating"), rating(n, page)]);
      return { facts, blocks: said(n.description, page), buy: true };
    },
    Event(n, page, say, tongue, full) {
      const from = when(n.startDate, tongue), to = when(n.endDate, tongue); if (!from || !page.number(from.day)) return null;
      const spots = list(n.location).map(full), place = spots.find(x => typeof x === "string" || x?.address || !kinds(x).includes("VirtualLocation")), a = full(place?.address);
      const where = [plain(place?.name ?? (typeof place === "string" ? place : "")), typeof a === "object" && a ? [a.streetAddress, a.postalCode, a.addressLocality].map(plain).filter(Boolean).join(", ") : plain(a)].filter((x, i, l) => x && page.says(x) && l.indexOf(x) === i).join(" · ");
      const o = list(n.offers).map(full)[0], price = digits(o?.price ?? o?.lowPrice), status = plain(n.eventStatus).split("/").pop();
      return { facts: [[say("When"), from.text + (to && to.text !== from.text && page.number(to.day) ? " – " + to.text : "")], [say("Where"), where || (spots.some(x => kinds(x).includes("VirtualLocation")) ? say("Online") : "")], [say("Status"), status === "EventCancelled" ? say("Cancelled") : status === "EventPostponed" ? say("Postponed") : ""], [say("Price"), price > 0 && page.price(price) ? cost(price, plain(o.priceCurrency), tongue) : ""]], blocks: said(n.description, page) };
    },
    JobPosting(n, page, say, tongue, full) {
      const a = full(list(n.jobLocation).map(full)[0]?.address), firm = plain(full(n.hiringOrganization)), pay = full(n.baseSalary), v = full(pay?.value) ?? {}, ends = typeof v === "object" ? [v.minValue ?? v.value, v.maxValue].map(digits).filter(x => x > 0) : [digits(v)].filter(x => x > 0);
      const place = typeof a === "object" && a ? [a.addressLocality, a.addressRegion].map(plain).filter(Boolean).join(", ") : plain(a), money = plain(pay?.currency ?? v?.currency), blocks = said(n.description, page);
      if (!blocks.length) return null;
      const per = { HOUR: "per hour", DAY: "per day", WEEK: "per week", MONTH: "per month", YEAR: "per year" }[plain(v?.unitText).toUpperCase()];
      return { facts: [[say("Employer"), page.says(firm) ? firm : ""], [say("Where"), [page.says(place) && place, plain(n.jobLocationType) === "TELECOMMUTE" && say("Remote")].filter(Boolean).join(" · ")], [say("Pay"), ends.length && ends.every(x => page.price(x)) ? [...new Set(ends)].map(x => cost(x, money, tongue)).join(" – ") + (per ? " " + say(per) : "") : ""]], blocks };
    }
  };
  const kindOf = n => { const k = kinds(n); return k.includes("Recipe") ? "Recipe" : k.some(x => /^(Product|ProductGroup|IndividualProduct)$/.test(x)) ? "Product" : k.includes("JobPosting") ? "JobPosting" : k.some(x => /Event$/.test(x)) ? "Event" : null };

  // The page's own button, only when there is nothing to choose first: a size, a color.
  const BUY = /^(add to (cart|bag|basket|trolley)|buy( it)? now|(добавить )?в корзину|купить|(додати )?(до|в|у) кошика?|купити|ajouter au panier|acheter|in den (einkaufs)?(warenkorb|wagen)|añadir (al carrito|a la cesta)|aggiungi al carrello|dodaj do koszyka)/i;
  const buy = there => {
    for (const b of document.querySelectorAll("button, [role=button], input[type=submit]")) {
      const label = clean(b.value || b.getAttribute("aria-label") || b.textContent);
      if (!BUY.test(label) || !there(b) || b.disabled) continue;
      let near = b.closest("form"); if (!near) { near = b; for (let i = 0; i < 4 && near.parentElement; i++) near = near.parentElement }
      return [...near.querySelectorAll("select, input[type=radio], [role=radio], [role=listbox], [role=combobox]")].some(there) ? null : { label: label.slice(0, 40), on: false, e: b };
    }
    return null;
  };
  const read = (say, tongue, there) => {
    const { out, full } = nodes(), found = [];
    for (const n of out) { const kind = kindOf(n), name = plain(n.name ?? n.title), near = kind && !/false$/i.test(String(n.isAccessibleForFree ?? "")) ? about(name) : 0; if (near) found.push({ n, kind, name, near: near * 1000 + Math.min(Object.keys(n).length, 99) }) }
    if (!found.length) return null;
    found.sort((a, b) => b.near - a.near);
    const page = judge();
    for (const f of found.slice(0, 6)) {
      let got = null; try { got = WRITE[f.kind](f.n, page, say, tongue, full) } catch {}
      if (!got) continue;
      const facts = got.facts.filter(x => x && x[1]), image = picture(f.n.image), action = got.buy && buy(there);
      return { card: f.kind, title: f.name, author: got.author && page.says(got.author) ? got.author : "", actions: action ? [action] : [], blocks: [image && { k: "img", src: image, t: "" }, facts.length && { k: "facts", facts }, ...got.blocks].filter(Boolean) };
    }
    return null;
  };
  // An article keeps its own words; from the card come only who wrote it and when.
  const byline = tongue => {
    const { out, full } = nodes();
    for (const n of out) if (kinds(n).some(k => /(Article|BlogPosting|Report)$/.test(k)) && about(plain(n.headline ?? n.name))) return { author: list(n.author).map(full).map(plain).filter(x => x && !/^https?:/.test(x)).slice(0, 4).join(", "), date: when(n.datePublished, tongue)?.text || "" };
    return null;
  };
  Object.defineProperty(globalThis, "__ashaCard", { value: Object.freeze({ read, byline }) });
})();
