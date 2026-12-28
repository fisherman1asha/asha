// Asha documents: an HTML page in the User Folder's Documents, edited in its
// own tab. The editor's controls live in a shadow root marked data-asha-ui and
// never reach the saved file, which stays a plain HTML page.
(() => {
  if (window.__ashaEditor) return;
  if (location.protocol !== "file:" || !window.webkit?.messageHandlers?.ashaDocument) return;
  const here = decodeURIComponent(location.pathname);
  if (!(window.__ashaDocumentFolders || []).some(folder => here.startsWith(folder))) return;
  if ((here.split("/").pop() || "").startsWith(".")) return;
  const body = document.body;
  if (!body) return;

  const words = window.__ashaDocumentText || {};
  const t = text => words[text] || text;
  const post = message => webkit.messageHandlers.ashaDocument.postMessage(message);
  const native = message => {
    const handler = window.webkit.messageHandlers.ashaDocumentAsk;
    return handler ? handler.postMessage(Object.assign({ path: here }, message)).catch(() => null) : Promise.resolve(null);
  };

  // The document's own look travels with it; a page that has one keeps it.
  if (!document.getElementById("asha-document-style")) {
    const style = document.createElement("style");
    style.id = "asha-document-style";
    style.textContent = window.__ashaDocumentStyle || "";
    document.head.appendChild(style);
  }
  if (!document.querySelector("meta[charset]")) {
    const meta = document.createElement("meta");
    meta.setAttribute("charset", "utf-8");
    document.head.prepend(meta);
  }
  body.contentEditable = "true";
  document.execCommand("defaultParagraphSeparator", false, "p");

  const editing = document.createElement("style");
  editing.dataset.ashaUi = "";
  editing.textContent = `
    [data-asha-placeholder]::before{content:attr(data-asha-placeholder);float:left;height:0;opacity:.35;pointer-events:none}
    body:focus{outline:none}
    ul[data-checklist]>li::before{pointer-events:auto}`;
  document.head.appendChild(editing);

  // MARK: Saving

  const unsafe = root => {
    root.querySelectorAll("script").forEach(node => node.remove());
    root.querySelectorAll("*").forEach(node => {
      for (const attribute of [...node.attributes]) {
        const value = attribute.value.trim().toLowerCase();
        if (attribute.name.startsWith("on") || ((attribute.name === "href" || attribute.name === "src") && value.startsWith("javascript:"))) node.removeAttribute(attribute.name);
      }
    });
    return root;
  };
  const sanitize = html => {
    const template = document.createElement("template");
    template.innerHTML = html;
    const holder = document.createElement("div");
    holder.appendChild(unsafe(template.content));
    return holder.innerHTML;
  };
  const cleaned = node => {
    const copy = node.cloneNode(true);
    copy.querySelectorAll("[data-asha-ui]").forEach(child => child.remove());
    copy.querySelectorAll("[data-asha-placeholder]").forEach(child => child.removeAttribute("data-asha-placeholder"));
    if (copy.removeAttribute) copy.removeAttribute("data-asha-placeholder");
    return copy;
  };
  const pageHTML = () => {
    const copy = cleaned(document.documentElement);
    copy.querySelector("body")?.removeAttribute("contenteditable");
    return "<!doctype html>\n" + copy.outerHTML;
  };
  let timer = null;
  let dirty = false;
  const save = () => {
    clearTimeout(timer);
    timer = null;
    dirty = false;
    const heading = body.querySelector("h1");
    if (heading && heading.textContent.trim()) document.title = heading.textContent.trim();
    post({ path: here, html: pageHTML() });
  };
  const later = () => { dirty = true; clearTimeout(timer); timer = setTimeout(save, 600); };
  body.addEventListener("input", later);
  addEventListener("beforeunload", () => { if (dirty) save(); });
  document.addEventListener("visibilitychange", () => { if (dirty) save(); });

  // MARK: Helpers

  const blockTags = new Set(["P", "H1", "H2", "H3", "H4", "H5", "H6", "LI", "BLOCKQUOTE", "PRE", "ASIDE", "FIGCAPTION", "TD", "TH", "DT", "DD", "SUMMARY", "DIV"]);
  const selection = () => getSelection();
  const escape = text => String(text).replace(/[&<>"]/g, c => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;" }[c]));
  const inBody = node => node && (node === body || body.contains(node));
  const blockOf = node => {
    let current = node && node.nodeType === 3 ? node.parentNode : node;
    while (current && current !== body) {
      if (current.nodeType === 1 && blockTags.has(current.tagName)) return current;
      current = current.parentNode;
    }
    return null;
  };
  const topOf = node => {
    let current = node;
    while (current && current.parentNode && current.parentNode !== body) current = current.parentNode;
    return current && current !== body && current.parentNode === body ? current : null;
  };
  const caretBlock = () => {
    const current = selection();
    return current.rangeCount && inBody(current.anchorNode) ? blockOf(current.anchorNode) : null;
  };
  const caretRect = () => {
    const current = selection();
    if (!current.rangeCount) return null;
    const range = current.getRangeAt(0).cloneRange();
    const rects = range.getClientRects();
    if (rects.length) return rects[rects.length - 1];
    const block = caretBlock();
    return block ? block.getBoundingClientRect() : null;
  };
  const exec = (command, value = null) => { document.execCommand(command, false, value); later(); };
  const insertHTML = html => exec("insertHTML", html);
  const placeCaret = (node, atEnd = false) => {
    const range = document.createRange();
    range.selectNodeContents(node);
    range.collapse(!atEnd);
    selection().removeAllRanges();
    selection().addRange(range);
  };
  const remember = () => (selection().rangeCount ? selection().getRangeAt(0).cloneRange() : null);
  const restore = range => {
    body.focus();
    if (!range) return;
    selection().removeAllRanges();
    selection().addRange(range);
  };
  // An empty block is replaced by what's inserted instead of splitting around it.
  const replaceEmptyBlock = () => {
    const block = caretBlock();
    if (block && block.tagName === "P" && !block.textContent.trim() && !block.querySelector("img,video,audio,iframe")) {
      const range = document.createRange();
      range.selectNode(block);
      selection().removeAllRanges();
      selection().addRange(range);
    }
  };
  const insertBlock = html => { replaceEmptyBlock(); insertHTML(html); };
  // Inserts a block and puts the caret in its first place to type, such as a
  // table's first cell. The marker attribute exists only for that moment.
  const insertAndEnter = (html, inside) => {
    const holder = document.createElement("template");
    holder.innerHTML = html;
    holder.content.firstElementChild?.setAttribute("data-asha-new", "");
    insertBlock([...holder.content.childNodes].map(node => node.outerHTML ?? escape(node.textContent)).join(""));
    const added = body.querySelector("[data-asha-new]");
    if (!added) return;
    added.removeAttribute("data-asha-new");
    const target = added.querySelector(inside) || added;
    placeCaret(target, true);
  };

  // MARK: Blocks

  const leaveList = () => {
    const block = caretBlock();
    if (block && block.tagName === "LI") exec(block.parentNode.tagName === "OL" ? "insertOrderedList" : "insertUnorderedList");
  };
  const setBlock = tag => {
    leaveList();
    exec("formatBlock", tag);
  };
  // Lists are written as markup instead of WebKit's list commands, which
  // glue a new list onto the one above and can leave it inside a paragraph.
  const makeList = kind => {
    const block = caretBlock();
    const tag = kind === "ol" ? "ol" : "ul";
    const attributes = kind === "check" ? ' data-checklist=""' : "";
    const select = node => {
      const range = document.createRange();
      range.selectNode(node);
      selection().removeAllRanges();
      selection().addRange(range);
    };
    const enter = () => {
      const added = body.querySelector("[data-asha-new]");
      if (!added) return;
      added.removeAttribute("data-asha-new");
      placeCaret(added.querySelector("li") || added, true);
    };
    if (block && block.tagName === "LI") {
      const list = block.parentNode;
      if (list.tagName.toLowerCase() === tag) {
        if (kind === "check") list.dataset.checklist = "";
        else delete list.dataset.checklist;
        later();
        return;
      }
      select(list);
      insertHTML(`<${tag}${attributes} data-asha-new>${list.innerHTML}</${tag}>`);
      enter();
      return;
    }
    if (!block || /^(TD|TH|FIGCAPTION|SUMMARY|DT|DD)$/.test(block.tagName)) return;
    const content = block.innerHTML.trim() || "<br>";
    select(block);
    insertHTML(`<${tag}${attributes} data-asha-new><li>${content}</li></${tag}>`);
    enter();
  };
  const toggleChecked = item => {
    if (item.hasAttribute("data-checked")) item.removeAttribute("data-checked");
    else item.setAttribute("data-checked", "");
    later();
  };
  const table = (columns, rows) => {
    const cells = tag => "<tr>" + `<${tag}><br></${tag}>`.repeat(columns) + "</tr>";
    return `<table><thead>${cells("th")}</thead><tbody>${cells("td").repeat(rows - 1)}</tbody></table><p><br></p>`;
  };
  const slug = text => text.toLowerCase().trim().replace(/[^\p{L}\p{N}]+/gu, "-").replace(/^-|-$/g, "") || "section";
  const contents = () => {
    const headings = [...body.querySelectorAll("h2,h3")].filter(node => node.textContent.trim());
    if (!headings.length) { insertBlock(`<p>${escape(t("Add headings, then insert contents again."))}</p>`); return; }
    const used = new Set();
    const items = headings.map(node => {
      if (!node.id) {
        let id = slug(node.textContent);
        while (used.has(id) || document.getElementById(id)) id += "-1";
        node.id = id;
      }
      used.add(node.id);
      const depth = node.tagName === "H3" ? ' style="margin-left:1.2em"' : "";
      return `<li${depth}><a href="#${escape(node.id)}">${escape(node.textContent.trim())}</a></li>`;
    });
    insertBlock(`<nav class="contents"><strong>${escape(t("Contents"))}</strong><ol>${items.join("")}</ol></nav><p><br></p>`);
  };
  const youtube = url => {
    const match = url.match(/(?:youtube\.com\/(?:watch\?v=|embed\/|shorts\/)|youtu\.be\/)([\w-]{6,})/);
    return match ? `https://www.youtube.com/embed/${match[1]}` : null;
  };
  const media = async kind => {
    const saved = remember();
    const label = { video: t("Video address"), audio: t("Audio address"), iframe: t("Page address") }[kind];
    const url = (await ask(label, ""))?.trim();
    restore(saved);
    if (!url || url.toLowerCase().startsWith("javascript:")) return;
    const embed = youtube(url);
    if (embed || kind === "iframe") insertBlock(`<iframe src="${escape(embed || url)}" loading="lazy" allowfullscreen></iframe><p><br></p>`);
    else insertBlock(`<${kind} controls src="${escape(url)}"></${kind}><p><br></p>`);
  };
  const figure = src => `<figure><img src="${escape(src)}" alt=""><figcaption><br></figcaption></figure><p><br></p>`;
  const image = async () => {
    const saved = remember();
    const answer = await ask(t("Image address, or leave empty to choose a file"), "");
    if (answer === null) { restore(saved); return; }
    const src = answer.trim() ? answer.trim() : await native({ action: "pickImage" });
    restore(saved);
    if (src && !src.toLowerCase().startsWith("javascript:")) insertBlock(figure(src));
  };
  const link = async () => {
    const saved = remember();
    const anchor = saved && (saved.startContainer.nodeType === 3 ? saved.startContainer.parentNode : saved.startContainer).closest?.("a");
    const url = await ask(t("Link address"), anchor?.getAttribute("href") || "");
    restore(saved);
    if (url === null) return;
    const value = url.trim();
    if (!value) { if (anchor) { selection().selectAllChildren(anchor); exec("unlink"); } return; }
    if (value.toLowerCase().startsWith("javascript:")) return;
    if (selection().isCollapsed) insertHTML(`<a href="${escape(value)}">${escape(value)}</a>`);
    else exec("createLink", value);
  };
  const voidTags = new Set(["br", "hr", "img", "wbr", "input", "source", "track"]);
  const anyTag = async () => {
    const saved = remember();
    const answer = await ask(t("Tag, such as mark, kbd, abbr title=\"…\" or section class=\"note\""), "");
    restore(saved);
    const match = (answer || "").trim().match(/^([a-zA-Z][\w-]*)([\s\S]*)$/);
    if (!match) return;
    const tag = match[1].toLowerCase();
    if (tag === "script" || tag === "style") return;
    let element;
    try { element = document.createElement(tag); } catch { return; }
    for (const part of match[2].matchAll(/([^\s=]+)(?:\s*=\s*(?:"([^"]*)"|'([^']*)'|(\S+)))?/g)) {
      const name = part[1].toLowerCase();
      const value = part[2] ?? part[3] ?? part[4] ?? "";
      if (name.startsWith("on") || value.trim().toLowerCase().startsWith("javascript:")) continue;
      try { element.setAttribute(name, value); } catch {}
    }
    const range = selection().rangeCount ? selection().getRangeAt(0) : null;
    if (!voidTags.has(tag)) {
      if (range && !range.collapsed) element.appendChild(range.cloneContents());
      else element.textContent = tag;
    }
    insertHTML(element.outerHTML);
  };
  const todayText = () => new Date().toLocaleDateString(document.documentElement.lang || undefined, { day: "numeric", month: "long", year: "numeric" });
  const askAsha = () => {
    const current = selection();
    const text = (current.isCollapsed ? caretBlock()?.textContent : current.toString()) || "";
    native({ action: "ask", text: text.trim().slice(0, 4000), title: document.title });
  };
  const moveBlock = direction => {
    const block = topOf(selection().anchorNode);
    if (!block) return;
    const other = direction < 0 ? block.previousElementSibling : block.nextElementSibling;
    if (!other) return;
    const saved = remember();
    if (direction < 0) body.insertBefore(block, other);
    else body.insertBefore(other, block);
    restore(saved);
    block.scrollIntoView({ block: "nearest" });
    later();
  };
  const leaveBlockBelow = block => {
    const paragraph = document.createElement("p");
    paragraph.appendChild(document.createElement("br"));
    (topOf(block) || block).after(paragraph);
    placeCaret(paragraph);
    later();
  };

  const commands = [
    { label: "Text", keys: "p paragraph text текст абзац", run: () => setBlock("p") },
    { label: "Heading 1", keys: "h1 heading title заголовок", run: () => setBlock("h1") },
    { label: "Heading 2", keys: "h2 heading subtitle заголовок", run: () => setBlock("h2") },
    { label: "Heading 3", keys: "h3 heading заголовок", run: () => setBlock("h3") },
    { label: "Heading 4", keys: "h4 heading заголовок", run: () => setBlock("h4") },
    { label: "Heading 5", keys: "h5 heading заголовок", run: () => setBlock("h5") },
    { label: "Heading 6", keys: "h6 heading заголовок", run: () => setBlock("h6") },
    { label: "Bulleted List", keys: "ul bullet list список маркированный", run: () => makeList("ul") },
    { label: "Numbered List", keys: "ol numbered list список нумерованный", run: () => makeList("ol") },
    { label: "Checklist", keys: "todo checklist task checkbox задачи чеклист галочки", run: () => makeList("check") },
    { label: "Quote", keys: "blockquote quote цитата", run: () => setBlock("blockquote") },
    { label: "Callout", keys: "aside callout note заметка выноска", run: () => setBlock("aside") },
    { label: "Code", keys: "pre code код программа", run: () => setBlock("pre") },
    { label: "Divider", keys: "hr divider line separator линия разделитель", run: () => insertBlock("<hr><p><br></p>") },
    { label: "Table", keys: "table grid таблица", run: () => insertAndEnter(table(3, 3), "th,td") },
    { label: "Toggle", keys: "details summary toggle collapse раскрывающийся спойлер", run: () => insertAndEnter(`<details open><summary>${escape(t("Toggle"))}</summary><p><br></p></details><p><br></p>`, "summary") },
    { label: "Two Columns", keys: "columns grid layout колонки столбцы", run: () => insertAndEnter(`<div class="columns"><div><p><br></p></div><div><p><br></p></div></div><p><br></p>`, "p") },
    { label: "Image", keys: "img image picture photo картинка изображение фото", run: image },
    { label: "Video", keys: "video youtube movie видео ютуб", run: () => media("video") },
    { label: "Audio", keys: "audio sound music аудио звук музыка", run: () => media("audio") },
    { label: "Embed Page", keys: "iframe embed page встроить страница", run: () => media("iframe") },
    { label: "Link", keys: "a link url href ссылка", run: link },
    { label: "Contents", keys: "toc contents outline nav оглавление содержание", run: contents },
    { label: "Definitions", keys: "dl dt dd definition glossary определения термины", run: () => insertAndEnter(`<dl><dt>${escape(t("Term"))}</dt><dd>${escape(t("Definition"))}</dd></dl><p><br></p>`, "dt") },
    { label: "Today's Date", keys: "date today time дата сегодня", run: () => exec("insertText", todayText()) },
    { label: "Any Tag…", keys: "tag element html custom тег элемент", run: anyTag },
    { label: "Edit HTML of Block", keys: "html source block код блок", run: () => editHTML(false) },
    { label: "Edit HTML of Page", keys: "html source page код страница", run: () => editHTML(true) },
    { label: "Ask Asha", keys: "ai ask chat asha спросить чат аша нейросеть ии", run: askAsha }
  ];

  // MARK: Interface

  const host = document.createElement("asha-editor");
  host.dataset.ashaUi = "";
  host.contentEditable = "false";
  document.documentElement.appendChild(host);
  const ui = host.attachShadow({ mode: "open" });
  ui.innerHTML = `
    <style>
      :host{all:initial}
      .panel{position:fixed;z-index:2147483647;font:13px/1.35 -apple-system,system-ui,sans-serif;color:#111;background:#fff;border-radius:12px;
        box-shadow:0 0 0 .5px rgba(0,0,0,.18),0 12px 32px rgba(0,0,0,.18);display:none}
      @media (prefers-color-scheme:dark){.panel{color:#eee;background:#232323;box-shadow:0 0 0 .5px rgba(255,255,255,.16),0 12px 32px rgba(0,0,0,.5)}}
      .menu{width:240px;max-height:300px;overflow:auto;padding:5px}
      .item{display:flex;justify-content:space-between;gap:12px;padding:6px 9px;border-radius:7px;cursor:default;white-space:nowrap}
      .item .hint{opacity:.45}
      .item.on{background:rgba(127,127,127,.2)}
      .empty{padding:6px 9px;opacity:.5}
      .bubble{padding:4px;gap:2px}
      .bubble button{font:600 13px/1 -apple-system,system-ui,sans-serif;color:inherit;background:none;border:0;border-radius:7px;min-width:28px;height:28px;padding:0 7px;cursor:default}
      .bubble button:hover{background:rgba(127,127,127,.2)}
      .ask{padding:10px;width:340px}
      .ask label{display:block;opacity:.6;margin:0 0 6px}
      .ask input{box-sizing:border-box;width:100%;font:14px -apple-system,system-ui,sans-serif;color:inherit;background:rgba(127,127,127,.12);border:0;border-radius:8px;padding:8px 10px;outline:none}
      .source{inset:8vh 8vw;padding:14px;flex-direction:column;gap:10px}
      .source textarea{flex:1;resize:none;font:13px/1.5 ui-monospace,SFMono-Regular,Menlo,monospace;color:inherit;background:rgba(127,127,127,.1);border:0;border-radius:10px;padding:12px;outline:none}
      .source .row{display:flex;justify-content:space-between;align-items:center;opacity:.65}
    </style>
    <div class="panel menu" role="listbox"></div>
    <div class="panel bubble" role="toolbar"></div>
    <div class="panel ask"><label></label><input type="text" spellcheck="false"></div>
    <div class="panel source"><div class="row"><span class="title"></span><span class="keys"></span></div><textarea spellcheck="false"></textarea></div>`;
  const menu = ui.querySelector(".menu");
  const bubble = ui.querySelector(".bubble");
  const askPanel = ui.querySelector(".ask");
  const askInput = askPanel.querySelector("input");
  const source = ui.querySelector(".source");
  const sourceText = source.querySelector("textarea");
  ui.querySelector(".source .keys").textContent = t("Command-Return applies, Escape cancels");

  const place = (panel, rect, below = true) => {
    panel.style.display = panel === bubble ? "flex" : "block";
    const width = panel.offsetWidth;
    const height = panel.offsetHeight;
    let left = Math.min(Math.max(8, rect.left), innerWidth - width - 8);
    let top = below ? rect.bottom + 6 : rect.top - height - 8;
    if (below && top + height > innerHeight - 8) top = rect.top - height - 6;
    if (!below && top < 8) top = rect.bottom + 8;
    panel.style.left = left + "px";
    panel.style.top = Math.max(8, top) + "px";
  };

  // A small question in place of prompt(), which pages here don't get.
  let answer = null;
  const ask = (label, value) => new Promise(resolve => {
    askPanel.querySelector("label").textContent = label;
    askInput.value = value;
    const rect = caretRect() || { left: innerWidth / 2 - 170, top: 80, bottom: 80 };
    place(askPanel, rect);
    answer = text => { askPanel.style.display = "none"; answer = null; resolve(text); };
    askInput.focus();
    askInput.select();
  });
  askInput.addEventListener("keydown", event => {
    event.stopPropagation();
    if (event.key === "Enter") { event.preventDefault(); answer?.(askInput.value); }
    if (event.key === "Escape") { event.preventDefault(); answer?.(null); }
  });
  askInput.addEventListener("blur", () => setTimeout(() => answer?.(null), 0));

  // MARK: Slash menu

  let slash = null;
  let matches = [];
  let chosen = 0;
  const labelOf = command => t(command.label);
  const showMenu = () => {
    const query = slash.query.toLowerCase();
    matches = commands.filter(command => !query || (labelOf(command) + " " + command.label + " " + command.keys).toLowerCase().includes(query));
    chosen = Math.min(chosen, Math.max(0, matches.length - 1));
    menu.replaceChildren();
    if (!matches.length) {
      const empty = document.createElement("div");
      empty.className = "empty";
      empty.textContent = t("Nothing matches");
      menu.appendChild(empty);
    }
    matches.forEach((command, index) => {
      const item = document.createElement("div");
      item.className = "item" + (index === chosen ? " on" : "");
      const name = document.createElement("span");
      name.textContent = labelOf(command);
      const hint = document.createElement("span");
      hint.className = "hint";
      hint.textContent = command.keys.split(" ")[0];
      item.append(name, hint);
      item.addEventListener("mousedown", event => { event.preventDefault(); chosen = index; runChosen(); });
      menu.appendChild(item);
    });
    const rect = caretRect();
    if (rect) place(menu, rect);
    menu.querySelector(".on")?.scrollIntoView({ block: "nearest" });
  };
  const closeMenu = () => { slash = null; menu.style.display = "none"; };
  const runChosen = () => {
    const command = matches[chosen];
    const state = slash;
    closeMenu();
    if (!command || !state) return;
    // The typed "/query" goes away as one undoable step, then the command runs.
    const range = document.createRange();
    range.setStart(state.node, state.offset);
    range.setEnd(state.node, Math.min(state.node.length, state.offset + 1 + state.query.length));
    selection().removeAllRanges();
    selection().addRange(range);
    document.execCommand("delete");
    command.run();
    later();
  };
  const updateSlash = () => {
    if (!slash) return;
    const current = selection();
    if (!current.isCollapsed || current.anchorNode !== slash.node || current.anchorOffset <= slash.offset) { closeMenu(); return; }
    const query = slash.node.data.slice(slash.offset + 1, current.anchorOffset);
    if (query.length > 32 || /\s{2}|^\s/.test(query)) { closeMenu(); return; }
    slash.query = query;
    showMenu();
  };

  // MARK: Selection bubble

  const bubbleButtons = [
    ["B", "Bold", () => exec("bold")],
    ["I", "Italic", () => exec("italic")],
    ["U", "Underline", () => exec("underline")],
    ["S", "Strikethrough", () => exec("strikeThrough")],
    ["</>", "Code", () => wrapInline("code")],
    ["↗", "Link", link],
    ["▍", "Highlight", () => wrapInline("mark")],
    ["Asha", "Ask Asha", askAsha]
  ];
  for (const [text, title, run] of bubbleButtons) {
    const button = document.createElement("button");
    button.textContent = text;
    button.title = t(title);
    button.addEventListener("mousedown", event => { event.preventDefault(); run(); });
    bubble.appendChild(button);
  }
  const updateBubble = () => {
    const current = selection();
    if (current.isCollapsed || !current.rangeCount || !inBody(current.anchorNode) || slash || source.style.display === "flex") { bubble.style.display = "none"; return; }
    const rect = current.getRangeAt(0).getBoundingClientRect();
    if (!rect.width && !rect.height) { bubble.style.display = "none"; return; }
    place(bubble, rect, false);
  };
  // Code and highlight wrap the selection, or come off when it's already inside.
  const wrapInline = tag => {
    const current = selection();
    if (!current.rangeCount) return;
    const anchor = current.anchorNode;
    const inside = (anchor && (anchor.nodeType === 3 ? anchor.parentNode : anchor))?.closest?.(tag);
    if (inside && inBody(inside)) {
      const range = document.createRange();
      range.selectNode(inside);
      current.removeAllRanges();
      current.addRange(range);
      insertHTML(escape(inside.textContent));
      return;
    }
    if (current.isCollapsed) return;
    const holder = document.createElement("div");
    holder.appendChild(current.getRangeAt(0).cloneContents());
    insertHTML(`<${tag}>${holder.innerHTML}</${tag}>`);
  };

  // MARK: HTML source

  let sourceTarget = null;
  let sourceRange = null;
  const editHTML = whole => {
    const block = whole ? null : topOf(selection().anchorNode) || caretBlock();
    sourceTarget = whole ? body : block;
    if (!sourceTarget) return;
    sourceRange = remember();
    ui.querySelector(".source .title").textContent = t(whole ? "HTML of the page" : "HTML of the block");
    sourceText.value = whole ? cleaned(body).innerHTML : cleaned(sourceTarget).outerHTML;
    source.style.display = "flex";
    bubble.style.display = "none";
    sourceText.focus();
  };
  const closeSource = apply => {
    source.style.display = "none";
    const target = sourceTarget;
    sourceTarget = null;
    if (!apply || !target) { restore(sourceRange); return; }
    body.focus();
    const range = document.createRange();
    if (target === body) range.selectNodeContents(body);
    else range.selectNode(target);
    selection().removeAllRanges();
    selection().addRange(range);
    insertHTML(sanitize(sourceText.value) || "<p><br></p>");
  };
  sourceText.addEventListener("keydown", event => {
    event.stopPropagation();
    if (event.key === "Enter" && event.metaKey) { event.preventDefault(); closeSource(true); }
    if (event.key === "Escape") { event.preventDefault(); closeSource(false); }
    if (event.key === "Tab") { event.preventDefault(); document.execCommand("insertText", false, "  "); }
  });

  // MARK: Typing

  const markdown = [
    [/^(#{1,6})$/, match => setBlock("h" + match[1].length)],
    [/^[-*•]$/, () => makeList("ul")],
    [/^1[.)]$/, () => makeList("ol")],
    [/^\[ ?\]$/, () => makeList("check")],
    [/^\[[xх]\]$/i, () => { makeList("check"); const item = caretBlock(); if (item?.tagName === "LI") toggleChecked(item); }],
    [/^>$/, () => setBlock("blockquote")],
    [/^```$/, () => setBlock("pre")],
    [/^(---|___|\*\*\*)$/, () => insertBlock("<hr><p><br></p>")]
  ];
  const textBeforeCaret = block => {
    const range = document.createRange();
    range.selectNodeContents(block);
    range.setEnd(selection().anchorNode, selection().anchorOffset);
    return range;
  };
  const tryMarkdown = () => {
    const block = caretBlock();
    if (!block || !selection().isCollapsed || !["P", "DIV"].includes(block.tagName)) return false;
    const range = textBeforeCaret(block);
    const typed = range.toString();
    for (const [pattern, run] of markdown) {
      const match = typed.match(pattern);
      if (!match) continue;
      selection().removeAllRanges();
      selection().addRange(range);
      document.execCommand("delete");
      run(match);
      later();
      return true;
    }
    return false;
  };
  const tableStep = (cell, back) => {
    const tableNode = cell.closest("table");
    const cells = [...tableNode.querySelectorAll("th,td")];
    let next = cells[cells.indexOf(cell) + (back ? -1 : 1)];
    if (!next && !back) {
      const row = cell.closest("tr").cloneNode(true);
      row.querySelectorAll("th,td").forEach(item => { item.replaceChildren(document.createElement("br")); });
      const rowCells = [...row.children].map(item => {
        if (item.tagName !== "TH") return item;
        const data = document.createElement("td");
        data.appendChild(document.createElement("br"));
        return data;
      });
      row.replaceChildren(...rowCells);
      (tableNode.tBodies[0] || tableNode).appendChild(row);
      next = row.firstElementChild;
      later();
    }
    if (next) placeCaret(next, true);
  };

  // Control-L selects the line the caret is on, as it wraps on screen; each
  // further press adds the next line.
  let lineSelection = null;
  const selectLine = () => {
    const current = selection();
    if (!current.rangeCount) return;
    const same = lineSelection && !current.isCollapsed &&
      current.anchorNode === lineSelection.anchorNode && current.anchorOffset === lineSelection.anchorOffset &&
      current.focusNode === lineSelection.focusNode && current.focusOffset === lineSelection.focusOffset;
    if (same) {
      current.modify("extend", "forward", "line");
      current.modify("extend", "forward", "lineboundary");
    } else {
      current.collapse(current.focusNode, current.focusOffset);
      current.modify("move", "backward", "lineboundary");
      current.modify("extend", "forward", "lineboundary");
    }
    lineSelection = { anchorNode: current.anchorNode, anchorOffset: current.anchorOffset, focusNode: current.focusNode, focusOffset: current.focusOffset };
  };

  const keys = (event) => {
    if (askPanel.style.display === "block" || source.style.display === "flex") return;
    if (slash) {
      if (event.key === "ArrowDown" || event.key === "ArrowUp") {
        event.preventDefault();
        const count = Math.max(1, matches.length);
        chosen = (chosen + (event.key === "ArrowDown" ? 1 : -1) + count) % count;
        showMenu();
        return;
      }
      if ((event.key === "Enter" || event.key === "Tab") && matches.length) { event.preventDefault(); runChosen(); return; }
      if (event.key === "Escape") { event.preventDefault(); closeMenu(); return; }
    }
    const block = caretBlock();
    const command = event.metaKey;
    const code = event.code;
    if (command && !event.ctrlKey) {
      const run = event.altKey
        ? { Digit0: () => setBlock("p"), Digit1: () => setBlock("h1"), Digit2: () => setBlock("h2"), Digit3: () => setBlock("h3"), Digit4: () => setBlock("h4"), Digit5: () => setBlock("h5"), Digit6: () => setBlock("h6") }[code]
        : event.shiftKey
          ? { Digit7: () => makeList("ol"), Digit8: () => makeList("ul"), Digit9: () => makeList("check"), KeyX: () => exec("strikeThrough"), KeyH: () => wrapInline("mark") }[code]
          : { KeyB: () => exec("bold"), KeyI: () => exec("italic"), KeyU: () => exec("underline"), KeyE: () => wrapInline("code"), KeyK: link }[code];
      if (run) { event.preventDefault(); event.stopPropagation(); run(); return; }
      if (event.key === "Enter" && block) {
        if (block.tagName === "LI" && block.parentNode.hasAttribute("data-checklist")) { event.preventDefault(); toggleChecked(block); return; }
        if (block.closest("pre")) { event.preventDefault(); leaveBlockBelow(block.closest("pre")); return; }
      }
    }
    if (event.ctrlKey && !command && !event.altKey && !event.shiftKey && code === "KeyL") { event.preventDefault(); event.stopPropagation(); selectLine(); return; }
    if (command && event.ctrlKey && code === "KeyH") { event.preventDefault(); event.stopPropagation(); editHTML(event.shiftKey); return; }
    if (event.altKey && event.shiftKey && !command && (event.key === "ArrowUp" || event.key === "ArrowDown")) {
      event.preventDefault();
      moveBlock(event.key === "ArrowUp" ? -1 : 1);
      return;
    }
    if (command || event.ctrlKey || event.altKey) return;
    if (event.key === " " && tryMarkdown()) { event.preventDefault(); return; }
    if (event.key === "Enter" && !event.shiftKey && block?.closest("pre")) { event.preventDefault(); exec("insertText", "\n"); return; }
    if (event.key === "Tab" && block) {
      if (block.tagName === "TD" || block.tagName === "TH") { event.preventDefault(); tableStep(block, event.shiftKey); return; }
      if (block.tagName === "LI") { event.preventDefault(); exec(event.shiftKey ? "outdent" : "indent"); return; }
      if (block.closest("pre")) { event.preventDefault(); exec("insertText", "  "); return; }
    }
    if (event.key === "Escape") { bubble.style.display = "none"; }
  };
  body.addEventListener("keydown", keys, true);

  body.addEventListener("input", event => {
    if (event.inputType === "insertText" && event.data === "/" && !slash) {
      const current = selection();
      if (current.isCollapsed && current.anchorNode?.nodeType === 3 && !caretBlock()?.closest("pre,code")) {
        slash = { node: current.anchorNode, offset: current.anchorOffset - 1, query: "" };
        chosen = 0;
        showMenu();
        return;
      }
    }
    updateSlash();
  });

  // A checkbox is the box at the start of the line.
  body.addEventListener("mousedown", event => {
    const item = event.target.closest?.("ul[data-checklist] > li");
    if (!item || !inBody(item)) return;
    const box = item.getBoundingClientRect();
    if (event.clientX - box.left > 22 || event.clientY - box.top > 26) return;
    event.preventDefault();
    toggleChecked(item);
  });

  // Pictures pasted or dropped are saved beside the document.
  const takeImages = files => {
    const images = [...files].filter(file => file.type.startsWith("image/"));
    if (!images.length) return false;
    for (const file of images) {
      const reader = new FileReader();
      reader.onload = async () => {
        const data = String(reader.result).split(",")[1] || "";
        const src = await native({ action: "saveImage", name: file.name || "image.png", data });
        insertBlock(figure(src || reader.result));
      };
      reader.readAsDataURL(file);
    }
    return true;
  };
  body.addEventListener("paste", event => {
    if (event.clipboardData?.files?.length && takeImages(event.clipboardData.files)) event.preventDefault();
  });
  body.addEventListener("drop", event => {
    if (event.dataTransfer?.files?.length && takeImages(event.dataTransfer.files)) event.preventDefault();
  });

  // MARK: Placeholder

  let marked = null;
  const updatePlaceholder = () => {
    const block = caretBlock();
    if (marked && marked !== block) { marked.removeAttribute("data-asha-placeholder"); marked = null; }
    if (!block || block.textContent !== "" || block.querySelector("img,video,audio,iframe,hr,table")) {
      block?.removeAttribute("data-asha-placeholder");
      return;
    }
    const tag = block.tagName;
    const text = /^H[1-6]$/.test(tag) ? t(tag === "H1" ? "Title" : "Heading") : tag === "LI" ? t("List") : t("Type / for commands");
    block.setAttribute("data-asha-placeholder", text);
    marked = block;
  };
  document.addEventListener("selectionchange", () => { updatePlaceholder(); updateBubble(); if (slash) updateSlash(); });
  addEventListener("scroll", () => { bubble.style.display = "none"; if (slash) showMenu(); }, { passive: true });
  document.addEventListener("mousedown", event => {
    if (event.composedPath().includes(host)) return;
    if (slash) closeMenu();
  });

  // MARK: For the chat

  const textNodes = () => {
    const walker = document.createTreeWalker(body, NodeFilter.SHOW_TEXT);
    const nodes = [];
    while (walker.nextNode()) nodes.push(walker.currentNode);
    return nodes;
  };
  window.__ashaEditor = {
    read: () => ({ title: document.title, path: here, html: cleaned(body).innerHTML.slice(0, 200000), selection: selection().toString().slice(0, 4000) }),
    replaceAll: html => {
      body.focus();
      const range = document.createRange();
      range.selectNodeContents(body);
      selection().removeAllRanges();
      selection().addRange(range);
      document.execCommand("insertHTML", false, sanitize(html) || "<p><br></p>");
      save();
      return true;
    },
    append: html => {
      body.focus();
      const range = document.createRange();
      range.selectNodeContents(body);
      range.collapse(false);
      selection().removeAllRanges();
      selection().addRange(range);
      document.execCommand("insertHTML", false, sanitize(html));
      save();
      return true;
    },
    replaceText: (find, replacement) => {
      if (!find) return 0;
      let count = 0;
      for (const node of textNodes()) {
        let index = node.data.indexOf(find);
        if (index < 0) continue;
        body.focus();
        const range = document.createRange();
        range.setStart(node, index);
        range.setEnd(node, index + find.length);
        selection().removeAllRanges();
        selection().addRange(range);
        document.execCommand("insertText", false, replacement);
        count += 1;
      }
      if (count) save();
      return count;
    },
    save
  };

  // MARK: Start

  if (!body.textContent.trim() && !body.querySelector("img,video,iframe,table,hr")) {
    body.innerHTML = `<h1><br></h1><p><br></p>`;
  }
  const heading = body.querySelector("h1");
  if (heading && (!heading.textContent.trim() || heading.textContent.trim() === t("Untitled"))) {
    const range = document.createRange();
    range.selectNodeContents(heading);
    selection().removeAllRanges();
    selection().addRange(range);
  }
  body.focus();
  updatePlaceholder();
})();
