// Asha's own player: files in the Music folder, playlists, and no internet. The
// panel with lyrics and sound effects finds this page's audio as on any site.
(() => {
  const WORDS = {
    ru: { "Music": "Музыка", "All Music": "Вся музыка", "Just Added": "Недавние", "Playlists": "Плейлисты", "New Playlist": "Новый плейлист", "Add Music": "Добавить музыку", "Play": "Слушать", "Shuffle": "Вперемешку", "Repeat": "Повтор", "Search": "Поиск", "Nothing here yet": "Пока пусто", "Drop audio files here, or put them in the Music folder. They play without the internet.": "Кинь сюда аудиофайлы или положи их в папку Music. Играют без интернета.", "Choose audio files. They stay on the phone and play without the internet.": "Выбери аудиофайлы. Они останутся на телефоне и играют без интернета.", "Open a song's menu to add it to this playlist.": "Добавь сюда песню через её меню.", "Nothing found": "Ничего не нашлось", "Drop to add": "Отпусти, и добавлю", "Add to playlist": "Добавить в плейлист", "Remove from playlist": "Убрать из плейлиста", "Play Next": "Играть следующей", "Rename": "Переименовать", "Show in Finder": "Показать в Finder", "Delete Song": "Удалить песню", "Delete Playlist": "Удалить плейлист", "Name": "Название", "Artist": "Исполнитель", "Save": "Сохранить", "Cancel": "Отмена", "Delete": "Удалить", "Delete this song from the device?": "Удалить песню с устройства?", "It goes to the Trash.": "Она уйдёт в Корзину.", "The songs stay.": "Сами песни останутся.", "Unknown Artist": "Неизвестный исполнитель", "Adding": "Добавляю", "Couldn't add": "Не добавилось", "This file won't play": "Этот файл не играет", "Next": "Следующая", "Back": "Предыдущая", "Pause": "Пауза", "More": "Ещё", "Get from Mac": "Забрать с Мака", "songs": ["песня", "песни", "песен"] },
    uk: { "Music": "Музика", "All Music": "Уся музика", "Just Added": "Нещодавні", "Playlists": "Плейлисти", "New Playlist": "Новий плейлист", "Add Music": "Додати музику", "Play": "Слухати", "Shuffle": "Упереміш", "Repeat": "Повтор", "Search": "Пошук", "Nothing here yet": "Поки порожньо", "Drop audio files here, or put them in the Music folder. They play without the internet.": "Кинь сюди аудіофайли або поклади їх у теку Music. Грають без інтернету.", "Choose audio files. They stay on the phone and play without the internet.": "Обери аудіофайли. Вони залишаться на телефоні й грають без інтернету.", "Open a song's menu to add it to this playlist.": "Додай сюди пісню через її меню.", "Nothing found": "Нічого не знайшлося", "Drop to add": "Відпусти, і додам", "Add to playlist": "Додати до плейлиста", "Remove from playlist": "Прибрати з плейлиста", "Play Next": "Грати наступною", "Rename": "Перейменувати", "Show in Finder": "Показати у Finder", "Delete Song": "Видалити пісню", "Delete Playlist": "Видалити плейлист", "Name": "Назва", "Artist": "Виконавець", "Save": "Зберегти", "Cancel": "Скасувати", "Delete": "Видалити", "Delete this song from the device?": "Видалити пісню з пристрою?", "It goes to the Trash.": "Вона піде до Смітника.", "The songs stay.": "Самі пісні залишаться.", "Unknown Artist": "Невідомий виконавець", "Adding": "Додаю", "Couldn't add": "Не додалося", "This file won't play": "Цей файл не грає", "Next": "Наступна", "Back": "Попередня", "Pause": "Пауза", "More": "Ще", "Get from Mac": "Забрати з Мака", "songs": ["пісня", "пісні", "пісень"] },
    fr: { "Music": "Musique", "All Music": "Toute la musique", "Just Added": "Ajouts récents", "Playlists": "Playlists", "New Playlist": "Nouvelle playlist", "Add Music": "Ajouter de la musique", "Play": "Écouter", "Shuffle": "Aléatoire", "Repeat": "Répéter", "Search": "Rechercher", "Nothing here yet": "Rien pour l'instant", "Drop audio files here, or put them in the Music folder. They play without the internet.": "Déposez des fichiers audio ici ou dans le dossier Music. Ils se lisent sans internet.", "Choose audio files. They stay on the phone and play without the internet.": "Choisissez des fichiers audio. Ils restent sur le téléphone et se lisent sans internet.", "Open a song's menu to add it to this playlist.": "Ajoutez un titre depuis son menu.", "Nothing found": "Aucun résultat", "Drop to add": "Relâchez pour ajouter", "Add to playlist": "Ajouter à une playlist", "Remove from playlist": "Retirer de la playlist", "Play Next": "Lire ensuite", "Rename": "Renommer", "Show in Finder": "Afficher dans le Finder", "Delete Song": "Supprimer le titre", "Delete Playlist": "Supprimer la playlist", "Name": "Nom", "Artist": "Artiste", "Save": "Enregistrer", "Cancel": "Annuler", "Delete": "Supprimer", "Delete this song from the device?": "Supprimer ce titre de l'appareil ?", "It goes to the Trash.": "Il ira dans la Corbeille.", "The songs stay.": "Les titres restent.", "Unknown Artist": "Artiste inconnu", "Adding": "Ajout", "Couldn't add": "Ajout impossible", "This file won't play": "Ce fichier est illisible", "Next": "Suivant", "Back": "Précédent", "Pause": "Pause", "More": "Plus", "Get from Mac": "Récupérer du Mac", "songs": ["titre", "titres", "titres"] }
  };
  const words = WORDS[SETUP.language] || {};
  const say = text => words[text] || text;
  const many = n => { const f = words.songs || ["song", "songs", "songs"]; const slav = SETUP.language === "ru" || SETUP.language === "uk"; const i = !slav ? (n === 1 ? 0 : 1) : n % 10 === 1 && n % 100 !== 11 ? 0 : n % 10 > 1 && n % 10 < 5 && (n % 100 < 10 || n % 100 > 20) ? 1 : 2; return n + " " + f[i]; };
  const ask = (action, more) => webkit.messageHandlers.ashaLibrary.postMessage({ action, ...more });
  const $ = selector => document.querySelector(selector);
  const make = (tag, props, ...kids) => { const e = Object.assign(document.createElement(tag), props); e.append(...kids.filter(k => k != null)); return e; };
  const clock = s => { s = Math.max(0, Math.floor(s || 0)); const m = Math.floor(s / 60) % 60, h = Math.floor(s / 3600); return (h ? h + ":" + String(m).padStart(2, "0") : m) + ":" + String(s % 60).padStart(2, "0"); };
  const address = file => file.split("/").map(encodeURIComponent).join("/");
  const audio = $("audio"), main = $("main"), nav = $("nav"), foot = $("footer"), dialog = $("dialog");

  let tracks = [], playlists = [], view = "all", query = "", queue = [], at = -1, order = null, shuffle = false, repeat = false, busy = "", broken = new Set(), dragged = null;
  try { const s = JSON.parse(localStorage.asha || "{}"); shuffle = !!s.shuffle; repeat = !!s.repeat; view = s.view || "all"; } catch {}
  const keep = () => { try { localStorage.asha = JSON.stringify({ shuffle, repeat, view, file: now()?.file, time: audio.currentTime || 0, queue }); } catch {} };
  const byFile = file => tracks.find(t => t.file === file);
  const now = () => byFile(queue[at]);
  const list = () => playlists.find(p => p.id === view);

  // ---- what is shown
  const shown = () => {
    let l = view === "all" ? [...tracks].sort((a, b) => a.title.localeCompare(b.title)) : view === "new" ? [...tracks].sort((a, b) => b.added - a.added).slice(0, 60) : (list()?.files || []).map(byFile).filter(Boolean);
    const q = query.toLowerCase().split(/\s+/).filter(Boolean);
    return q.length ? l.filter(t => q.every(w => (t.title + " " + t.artist + " " + t.album).toLowerCase().includes(w))) : l;
  };
  const art = (box, t) => {
    let h = 0; for (const c of (t.album || t.artist || t.title)) h = (h * 31 + c.codePointAt(0)) % 360;
    box.style.background = t.cover ? `var(--soft) center/cover url("${address(t.cover)}")` : `linear-gradient(135deg,hsl(${h} 45% 48%),hsl(${(h + 50) % 360} 50% 34%))`;
    box.textContent = t.cover ? "" : "♪";
  };
  function sides() {
    const item = (id, text, mark) => make("button", { className: id === view ? "on" : "", onclick: () => { view = id; query = ""; draw(); keep(); }, title: text }, mark ? make("span", { textContent: mark }) : null, text);
    nav.replaceChildren(item("all", say("All Music")), item("new", say("Just Added")), make("h2", { textContent: say("Playlists") }), ...playlists.map(p => item(p.id, p.name)), make("button", { className: "new", textContent: "+ " + say("New Playlist"), onclick: () => newList() }));
  }
  function row(t, i, l) {
    const box = make("div", { className: "art" }); art(box, t);
    const e = make("div", { className: "row" + (now() === t ? " now" : ""), tabIndex: 0, onclick: ev => { if (!ev.target.closest(".more")) start(l.map(x => x.file), i); }, oncontextmenu: ev => { ev.preventDefault(); songMenu(t, ev.clientX, ev.clientY); }, onkeydown: ev => { if (ev.key === "Enter") start(l.map(x => x.file), i); } },
      box, make("div", {}, make("b", { textContent: t.title }), make("span", { textContent: broken.has(t.file) ? say("This file won't play") : [t.artist || say("Unknown Artist"), t.album].filter(Boolean).join(" · ") })), make("time", { textContent: t.length ? clock(t.length) : "" }),
      make("button", { className: "more", textContent: "⋯", ariaLabel: say("More"), onclick: ev => { const r = ev.currentTarget.getBoundingClientRect(); songMenu(t, r.right, r.bottom); } }));
    if (list() && !query) { // a playlist's songs move by dragging
      e.draggable = true;
      e.ondragstart = ev => { dragged = i; ev.dataTransfer.effectAllowed = "move"; ev.dataTransfer.setData("text/plain", t.title); };
      e.ondragover = ev => { if (dragged == null) return; ev.preventDefault(); ev.stopPropagation(); e.classList.add("over"); };
      e.ondragleave = () => e.classList.remove("over");
      e.ondragend = () => { dragged = null; };
      e.ondrop = ev => { if (dragged == null) return; ev.preventDefault(); ev.stopPropagation(); const files = l.map(x => x.file), [f] = files.splice(dragged, 1); files.splice(dragged < i ? i - 1 : i, 0, f); list().files = files; dragged = null; saveLists(); draw(); };
    }
    return e;
  }
  function rows() {
    const l = shown(), box = make("div", { className: "rows" });
    if (l.length) box.append(...l.map((t, i) => row(t, i, l)));
    else { const none = !tracks.length; box.append(make("div", { className: "empty" }, make("h3", { textContent: say(query ? "Nothing found" : "Nothing here yet") }), query ? null : make("p", { textContent: say(none ? (SETUP.mac ? "Drop audio files here, or put them in the Music folder. They play without the internet." : "Choose audio files. They stay on the phone and play without the internet.") : "Open a song's menu to add it to this playlist.") }), none ? make("button", { className: "pill full", textContent: say("Add Music"), onclick: choose }) : null)); }
    $(".rows")?.replaceWith(box); return box;
  }
  function draw() {
    if (view !== "all" && view !== "new" && !list()) view = "all";
    sides(); const l = shown(), p = list(), y = main.scrollTop; const total = l.reduce((s, t) => s + (t.length || 0), 0);
    const find = make("input", { className: "search", type: "search", placeholder: say("Search"), value: query, oninput: e => { query = e.target.value; rows(); } });
    main.replaceChildren(make("header", {}, make("h1", {}, p ? p.name : say(view === "new" ? "Just Added" : "All Music"), make("small", { textContent: many(l.length) + (total > 60 ? " · " + clock(total) : "") })),
      l.length ? make("button", { className: "pill full", textContent: say("Play"), onclick: () => { shuffle = false; start(l.map(t => t.file), 0); } }) : null,
      l.length > 1 ? make("button", { className: "pill", textContent: say("Shuffle"), onclick: () => { shuffle = true; start(l.map(t => t.file), Math.floor(Math.random() * l.length)); } }) : null,
      make("button", { className: "pill", textContent: say("Add Music"), onclick: choose }), SETUP.mac ? null : make("button", { className: "pill", textContent: say("Get from Mac"), onclick: fetchMac }),
      p ? make("button", { className: "pill", textContent: "⋯", ariaLabel: say("More"), onclick: e => { const r = e.currentTarget.getBoundingClientRect(); listMenu(p, r.right, r.bottom); } }) : null,
      tracks.length > 7 ? find : null, make("div", { className: "busy", textContent: busy })), make("div", { className: "rows" }));
    rows(); main.scrollTop = y; bar();
  }
  const tell = text => { busy = text; const e = $(".busy"); if (e) e.textContent = text; };

  // ---- playing
  const ICON = { play: '<svg viewBox="0 0 24 24"><path d="M6 4l14 8-14 8z"/></svg>', pause: '<svg viewBox="0 0 24 24"><path d="M6 4h4.500v16H6zM13.500 4H18v16h-4.500z"/></svg>' };
  function bar() {
    const t = now(); foot.hidden = !t; if (!t) return; art($("footer .art"), t); $("footer b").textContent = t.title; $("footer .song span").textContent = t.artist || say("Unknown Artist");
    const b = $("[data-key=play]"); b.innerHTML = audio.paused ? ICON.play : ICON.pause; b.ariaLabel = say(audio.paused ? "Play" : "Pause"); $("[data-key=back]").ariaLabel = say("Back"); $("[data-key=next]").ariaLabel = say("Next");
    for (const [k, v] of [["shuffle", shuffle], ["repeat", repeat]]) { const e = $(`[data-key=${k}]`); e.classList.toggle("off", !v); e.ariaLabel = say(k === "shuffle" ? "Shuffle" : "Repeat"); e.ariaPressed = v; } beat();
  }
  const range = $(".time input"), [past, whole] = document.querySelectorAll(".time i"); let holding = false;
  const length = () => isFinite(audio.duration) && audio.duration || now()?.length || 0;
  const beat = () => { const d = length(); if (!holding) range.value = d ? audio.currentTime / d * 1000 : 0; past.textContent = clock(holding ? range.value / 1000 * d : audio.currentTime); whole.textContent = clock(d); };
  range.oninput = () => { holding = true; beat(); }; range.onchange = () => { audio.currentTime = range.value / 1000 * length(); holding = false; };
  const mix = () => { order = queue.map((_, i) => i).filter(i => i !== at); for (let i = order.length - 1; i > 0; i--) { const j = Math.floor(Math.random() * (i + 1)); [order[i], order[j]] = [order[j], order[i]]; } order.unshift(at); };
  function start(files, i) { queue = files; at = i; if (shuffle) mix(); else order = null; load(true); }
  function load(play, time = 0) {
    const t = now(); if (!t) return bar(); audio.src = address(t.file); if (time) audio.addEventListener("loadedmetadata", () => { audio.currentTime = time; }, { once: true });
    document.title = t.title + (t.artist ? " — " + t.artist : "");
    if (navigator.mediaSession) navigator.mediaSession.metadata = new MediaMetadata({ title: t.title, artist: t.artist, album: t.album, artwork: t.cover ? [{ src: new URL(address(t.cover), location.href).href, sizes: "600x600", type: "image/jpeg" }] : [] });
    if (play) audio.play().catch(() => {}); document.querySelectorAll(".row.now").forEach(e => e.classList.remove("now")); rows(); bar(); keep();
  }
  function step(d, byItself) {
    if (!queue.length) return; if (d < 0 && audio.currentTime > 3) { audio.currentTime = 0; return; } const spots = order || queue.map((_, i) => i); const p = spots.indexOf(at) + d;
    if (p >= spots.length && byItself && !repeat) { audio.currentTime = 0; bar(); return; }
    at = spots[(p + spots.length) % spots.length]; load(true);
  }
  let failures = 0;
  audio.onended = () => step(1, true); audio.onplaying = () => { failures = 0; const t = now(); if (t) broken.delete(t.file); bar(); }; audio.onpause = () => { bar(); keep(); }; audio.onplay = bar; audio.ontimeupdate = beat; audio.ondurationchange = beat;
  audio.onerror = () => { const t = now(); if (!t || !audio.src) return; broken.add(t.file); rows(); if (++failures < Math.min(queue.length, 5)) step(1, true); };
  const keys = { play: () => audio.paused ? audio.play().catch(() => {}) : audio.pause(), next: () => step(1), back: () => step(-1), shuffle: () => { shuffle = !shuffle; if (shuffle) mix(); else order = null; bar(); keep(); }, repeat: () => { repeat = !repeat; bar(); keep(); } };
  foot.addEventListener("click", e => { const k = e.target.closest("[data-key]"); if (k) keys[k.dataset.key](); });
  if (navigator.mediaSession) for (const [a, f] of [["play", () => audio.play()], ["pause", () => audio.pause()], ["nexttrack", () => step(1)], ["previoustrack", () => step(-1)], ["seekto", d => { audio.currentTime = d.seekTime; }]]) try { navigator.mediaSession.setActionHandler(a, f); } catch {}
  addEventListener("keydown", e => { if (e.target.matches("input") || dialog.open || e.metaKey || e.ctrlKey || e.altKey) return; if (e.key === " " && now()) { e.preventDefault(); keys.play(); } if (e.key === "ArrowRight" && now()) audio.currentTime += 5; if (e.key === "ArrowLeft" && now()) audio.currentTime -= 5; if (e.key === "/") { e.preventDefault(); $(".search")?.focus(); } });
  addEventListener("pagehide", keep); setInterval(() => { if (!audio.paused) keep(); }, 5000);

  // ---- menus and questions
  let menu = null; const shut = () => { menu?.remove(); menu = null; };
  function open(x, y, ...items) { shut(); menu = make("menu", {}, ...items.map(i => i === "-" ? make("hr") : typeof i === "string" ? make("p", { textContent: i }) : i && make("button", { textContent: i[0], onclick: () => { shut(); i[1](); } }))); document.body.append(menu); const r = menu.getBoundingClientRect(); menu.style.left = Math.max(8, Math.min(x, innerWidth - 8) - (x > innerWidth / 2 ? r.width : 0)) + "px"; menu.style.top = Math.max(8, Math.min(y, innerHeight - r.height - 8)) + "px"; }
  addEventListener("pointerdown", e => { if (menu && !menu.contains(e.target)) shut(); }, true); addEventListener("keydown", e => { if (e.key === "Escape") shut(); });
  function question(title, fields, yes, text) { return new Promise(done => { const inputs = fields.map(f => make("input", { placeholder: say(f[0]), value: f[1] || "", ariaLabel: say(f[0]) })); const end = v => { dialog.close(); done(v); }; const form = make("form", { method: "dialog", onsubmit: e => { e.preventDefault(); end(inputs.map(i => i.value.trim())); } }, make("h3", { textContent: title }), text ? make("p", { textContent: text }) : null, ...inputs, make("div", {}, make("button", { type: "button", className: "pill", textContent: say("Cancel"), onclick: () => end(null) }), make("button", { className: "pill full", textContent: yes }))); dialog.replaceChildren(form); dialog.oncancel = () => done(null); dialog.showModal(); inputs[0]?.select(); }); }
  async function newList(file) { const r = await question(say("New Playlist"), [["Name", ""]], say("Save")); if (!r || !r[0]) return; const p = { id: "p" + Date.now().toString(36), name: r[0].slice(0, 80), files: file ? [file] : [] }; playlists.push(p); saveLists(); if (!file) view = p.id; draw(); }
  const saveLists = () => ask("playlists", { value: playlists });
  function songMenu(t, x, y) {
    const p = list(); open(x, y, [say("Play Next"), () => { if (!now()) return start([t.file], 0); queue.splice(at + 1, 0, t.file); if (order) { order = order.map(i => i > at ? i + 1 : i); order.splice(order.indexOf(at) + 1, 0, at + 1); } }], "-", say("Add to playlist"),
      ...playlists.filter(q => q !== p).map(q => [q.name, () => { if (!q.files.includes(t.file)) q.files.push(t.file); saveLists(); }]), ["+ " + say("New Playlist"), () => newList(t.file)], "-", p ? [say("Remove from playlist"), () => { p.files = p.files.filter(f => f !== t.file); saveLists(); draw(); }] : null,
      [say("Rename"), async () => { const r = await question(say("Rename"), [["Name", t.title], ["Artist", t.artist]], say("Save")); if (r) { t.title = r[0] || t.title; t.artist = r[1]; await ask("rename", { file: t.file, title: t.title, artist: t.artist }); draw(); } }],
      SETUP.mac ? [say("Show in Finder"), () => ask("reveal", { file: t.file })] : null, [say("Delete Song"), async () => { if (!await question(say("Delete this song from the device?"), [], say("Delete"), t.title + (SETUP.mac ? ". " + say("It goes to the Trash.") : ""))) return; if (now() === t) { audio.pause(); audio.removeAttribute("src"); at = -1; queue = []; } await ask("remove", { file: t.file }); await refresh(); }]);
  }
  function listMenu(p, x, y) { open(x, y, [say("Rename"), async () => { const r = await question(say("Rename"), [["Name", p.name]], say("Save")); if (r && r[0]) { p.name = r[0].slice(0, 80); saveLists(); draw(); } }], [say("Delete Playlist"), async () => { if (!await question(say("Delete Playlist"), [], say("Delete"), p.name + ". " + say("The songs stay."))) return; playlists = playlists.filter(q => q !== p); view = "all"; saveLists(); draw(); }]); }

  // ---- adding: files travel to Asha in pieces, so a long one doesn't fill the memory
  const input = $("input[type=file]"); const choose = () => { input.value = ""; input.click(); }; input.onchange = () => add([...input.files]);
  const base64 = blob => new Promise((yes, no) => { const r = new FileReader(); r.onload = () => yes(r.result.slice(r.result.indexOf(",") + 1)); r.onerror = no; r.readAsDataURL(blob); });
  async function add(files) {
    const target = list(); let failed = [];
    for (const [n, f] of files.entries()) { if (!/\.(mp3|m4a|m4b|aac|wav|aiff?|flac|caf)$/i.test(f.name)) { failed.push(f.name); continue; } tell(`${say("Adding")}: ${f.name} (${n + 1}/${files.length})`); const size = 3 << 20, id = Math.random().toString(36).slice(2); let done = null; try { for (let o = 0; o === 0 || o < f.size; o += size) done = await ask("piece", { id, name: f.name, data: await base64(f.slice(o, o + size)), first: o === 0, last: o + size >= f.size }); } catch { done = null; } if (!done) failed.push(f.name); else if (target && typeof done === "string") target.files.push(done); }
    if (target) saveLists(); busy = failed.length ? `${say("Couldn't add")}: ${failed.join(", ")}` : ""; await refresh();
  }
  const outside = e => [...e.dataTransfer?.types || []].includes("Files") && dragged == null; let depth = 0; $(".drop").textContent = say("Drop to add");
  addEventListener("dragenter", e => { if (outside(e)) { depth++; document.body.classList.add("dropping"); } }); addEventListener("dragleave", e => { if (outside(e) && --depth <= 0) { depth = 0; document.body.classList.remove("dropping"); } }); addEventListener("dragover", e => { if (outside(e)) e.preventDefault(); });
  addEventListener("drop", e => { if (!outside(e)) return; e.preventDefault(); depth = 0; document.body.classList.remove("dropping"); add([...e.dataTransfer.files]); });
  async function fetchMac() { let on = true; tell("…"); const look = async () => { while (on) { await new Promise(r => setTimeout(r, 700)); if (on) tell(await ask("macNews").catch(() => "") || "…"); } }; look(); let r = ""; try { r = await ask("mac"); } catch (e) { r = String(e?.message || e); } on = false; busy = r || ""; await refresh(); }

  async function refresh() { const r = await ask("load").catch(() => null); if (!r) return; const was = JSON.stringify([tracks, playlists]); tracks = r.tracks; playlists = r.playlists; if (busy || was !== JSON.stringify([tracks, playlists]) || !main.children.length) draw(); }
  window.ashaLibraryChanged = refresh; document.addEventListener("visibilitychange", () => { if (!document.hidden) refresh(); });
  document.title = say("Music");
  refresh().then(() => { try { const s = JSON.parse(localStorage.asha || "{}"); if (s.file && byFile(s.file)) { queue = (s.queue || []).filter(byFile); at = queue.indexOf(s.file); if (at < 0) { queue = [s.file]; at = 0; } load(false, s.time || 0); document.title = say("Music"); } } catch {} });
})();
