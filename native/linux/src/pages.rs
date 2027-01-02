// Asha's own pages: browser://settings, browser://history, browser://bookmarks and the
// reading page. They are drawn from plain data; page text is always escaped, and
// they report back only through the ashaPage handler, which checks who is asking.
use crate::theme::Theme;
use serde_json::{json, Value};

pub fn escape(text: &str) -> String {
    let mut out = String::with_capacity(text.len());
    for ch in text.chars() {
        match ch {
            '&' => out.push_str("&amp;"),
            '<' => out.push_str("&lt;"),
            '>' => out.push_str("&gt;"),
            '"' => out.push_str("&quot;"),
            '\'' => out.push_str("&#39;"),
            _ => out.push(ch),
        }
    }
    out
}

// JSON that is safe inside a <script> element.
pub fn script_json(value: &Value) -> String {
    serde_json::to_string(value).unwrap_or_else(|_| "null".into()).replace("</", "<\\/").replace('\u{2028}', "\\u2028").replace('\u{2029}', "\\u2029")
}

fn shell(theme: &Theme, title: &str, body: &str, script: &str, data: &Value) -> String {
    format!(
        r#"<!doctype html><html lang="en" data-appearance="{appearance}"><head><meta charset="utf-8">
<meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'unsafe-inline'; script-src 'unsafe-inline'; img-src data:">
<title>{title}</title><style>
:root {{ --bg:{bg}; --surface:{surface}; --text:{text}; --secondary:{secondary}; --accent:{accent}; --line:{line}; color-scheme:{scheme}; }}
* {{ box-sizing:border-box; }}
body {{ margin:0; background:var(--bg); color:var(--text); font:15px/1.45 system-ui, "Noto Sans", sans-serif; }}
main {{ max-width:760px; margin:0 auto; padding:40px 28px 80px; }}
h1 {{ font-size:28px; margin:0 0 24px; font-weight:650; }}
h2 {{ font-size:13px; text-transform:uppercase; letter-spacing:.06em; color:var(--secondary); margin:32px 0 10px; font-weight:650; }}
.card {{ background:var(--surface); border:1px solid var(--line); border-radius:14px; padding:6px 0; }}
.row {{ display:flex; align-items:center; gap:14px; padding:10px 16px; min-height:48px; }}
.row + .row {{ border-top:1px solid var(--line); }}
.row .grow {{ flex:1; min-width:0; }}
.row small {{ display:block; color:var(--secondary); font-size:13px; overflow:hidden; text-overflow:ellipsis; white-space:nowrap; }}
button, input[type=text], input[type=search] {{ font:inherit; color:inherit; }}
button {{ background:transparent; border:1px solid var(--line); border-radius:9px; padding:6px 12px; cursor:pointer; }}
button:hover {{ border-color:var(--accent); }}
button.primary {{ background:var(--accent); color:var(--bg); border-color:var(--accent); }}
input[type=text], input[type=search] {{ background:var(--bg); border:1px solid var(--line); border-radius:9px; padding:7px 10px; width:100%; outline:none; }}
input:focus {{ border-color:var(--accent); }}
a {{ color:var(--accent); text-decoration:none; }}
a:hover {{ text-decoration:underline; }}
.switch {{ appearance:none; width:42px; height:24px; border-radius:12px; background:var(--line); position:relative; cursor:pointer; flex:none; margin:0; }}
.switch::after {{ content:""; position:absolute; top:3px; left:3px; width:18px; height:18px; border-radius:50%; background:var(--bg); transition:left .15s; }}
.switch:checked {{ background:var(--accent); }}
.switch:checked::after {{ left:21px; }}
.themes {{ display:grid; grid-template-columns:repeat(auto-fill, minmax(160px, 1fr)); gap:10px; }}
.theme {{ text-align:left; padding:12px; border-radius:12px; min-height:74px; }}
.theme b {{ display:block; font-weight:600; }}
.theme span {{ font-size:13px; opacity:.75; }}
.theme.on {{ outline:2px solid var(--accent); outline-offset:2px; }}
.empty {{ color:var(--secondary); padding:16px; }}
.entry {{ display:flex; align-items:center; gap:12px; padding:8px 16px; }}
.entry + .entry {{ border-top:1px solid var(--line); }}
.entry .grow {{ flex:1; min-width:0; }}
.entry a {{ display:block; color:var(--text); overflow:hidden; text-overflow:ellipsis; white-space:nowrap; }}
.entry small {{ color:var(--secondary); font-size:12.5px; }}
.entry time {{ color:var(--secondary); font-size:12.5px; font-variant-numeric:tabular-nums; flex:none; }}
kbd {{ font:12px ui-monospace, monospace; border:1px solid var(--line); border-radius:5px; padding:1px 5px; }}
</style></head><body><main>{body}</main>
<script>"use strict"; const DATA = {data}; const post = m => window.webkit.messageHandlers.ashaPage.postMessage(m); {script}</script></body></html>"#,
        appearance = if theme.light { "light" } else { "dark" },
        scheme = if theme.light { "light" } else { "dark" },
        title = escape(title),
        bg = theme.background.css(1.0),
        surface = theme.surface.css(1.0),
        text = theme.text.css(1.0),
        secondary = theme.secondary.css(1.0),
        accent = theme.accent.css(1.0),
        line = theme.accent.css(0.24),
        data = script_json(data),
    )
}

pub fn settings(theme: &Theme, data: Value) -> String {
    let body = r#"<h1>Settings</h1>
<h2>Theme</h2><div class="themes" id="themes"></div>
<h2>You</h2><div class="card"><div class="row"><div class="grow">Your name<small>The pigeon greets you by it on a new tab</small></div><input type="text" id="name" maxlength="24" style="max-width:220px"></div>
<div class="row"><div class="grow">The pigeon<small>On the start page, made of the time or of what you type</small></div><input class="switch" type="checkbox" data-key="pigeon"></div></div>
<h2>Privacy</h2><div class="card">
<div class="row"><div class="grow">Block ads and trackers<small>EasyList and EasyPrivacy, built in</small></div><input class="switch" type="checkbox" data-key="blocking"></div>
<div class="row"><div class="grow">Remove tracking from links<small>utm_, fbclid, gclid and the like are cut from addresses you open</small></div><input class="switch" type="checkbox" data-key="cleanLinks"></div>
<div class="row"><div class="grow">HTTPS only<small>Open every site over a secure connection</small></div><input class="switch" type="checkbox" data-key="httpsOnly"></div>
<div class="row"><div class="grow">Sites allowed to show ads<small id="allowedNone">None yet. The shield in the address bar adds the site you're on.</small></div></div>
<div id="allowed"></div></div>
<h2>Your folder</h2><div class="card">
<div class="row"><div class="grow">~/Asha<small>chrome.css, Scripts, Downloads and settings.json</small></div><button data-command="openFolder">Open</button></div>
<div class="row"><div class="grow">History<small id="historyCount"></small></div><button data-command="clearHistory">Clear History</button></div>
<div class="row"><div class="grow">Website data<small>Cookies, site storage and cache</small></div><button data-command="clearData">Clear Website Data</button></div></div>
<h2>Keys</h2><div class="card" id="keys"></div>
<h2>About</h2><div class="card"><div class="row"><div class="grow">Asha for Linux <span id="version"></span><small id="engine"></small></div></div></div>"#;
    let script = r#"
const themes = document.getElementById("themes");
for (const t of DATA.themes) {
  const b = document.createElement("button");
  b.className = "theme" + (t.name === DATA.theme ? " on" : "");
  b.style.background = t.background; b.style.color = t.text; b.style.borderColor = t.accent;
  const name = document.createElement("b"); name.textContent = t.title;
  const caption = document.createElement("span"); caption.textContent = t.caption;
  b.append(name, caption);
  b.onclick = () => post({ command: "theme", value: t.name });
  themes.append(b);
}
for (const s of document.querySelectorAll("[data-key]")) {
  s.checked = !!DATA.switches[s.dataset.key];
  s.onchange = () => post({ command: "switch", key: s.dataset.key, value: s.checked });
}
for (const b of document.querySelectorAll("[data-command]")) b.onclick = () => post({ command: b.dataset.command });
const name = document.getElementById("name");
name.value = DATA.name;
name.onchange = () => post({ command: "name", value: name.value });
const allowed = document.getElementById("allowed");
document.getElementById("allowedNone").hidden = DATA.allowed.length > 0;
for (const site of DATA.allowed) {
  const row = document.createElement("div"); row.className = "row";
  const label = document.createElement("div"); label.className = "grow"; label.textContent = site;
  const remove = document.createElement("button"); remove.textContent = "Remove";
  remove.onclick = () => post({ command: "disallow", value: site });
  row.append(label, remove); allowed.append(row);
}
document.getElementById("historyCount").textContent = DATA.history + " pages";
document.getElementById("version").textContent = DATA.version;
document.getElementById("engine").textContent = DATA.engine;
const keys = document.getElementById("keys");
for (const [k, what] of DATA.keys) {
  const row = document.createElement("div"); row.className = "row";
  const label = document.createElement("div"); label.className = "grow"; label.textContent = what;
  const key = document.createElement("kbd"); key.textContent = k;
  row.append(label, key); keys.append(row);
}
"#;
    shell(theme, "Settings", body, script, &data)
}

pub fn history(theme: &Theme, visits: Value) -> String {
    let body = r#"<h1>History</h1><div class="row" style="padding:0 0 16px"><input type="search" id="filter" placeholder="Search history" autofocus><button data-command="clearHistory">Clear</button></div><div id="list"></div>"#;
    let script = r#"
const list = document.getElementById("list"), filter = document.getElementById("filter");
document.querySelector("[data-command]").onclick = () => post({ command: "clearHistory" });
const dayName = d => { const today = new Date(); today.setHours(0,0,0,0); const diff = Math.round((today - new Date(d).setHours(0,0,0,0)) / 864e5);
  return diff === 0 ? "Today" : diff === 1 ? "Yesterday" : new Date(d).toLocaleDateString("en", { weekday: "long", day: "numeric", month: "long" }); };
function draw() {
  const q = filter.value.trim().toLowerCase();
  const shown = DATA.filter(v => !q || v.title.toLowerCase().includes(q) || v.url.toLowerCase().includes(q)).slice(0, 1500);
  list.replaceChildren();
  if (!shown.length) { const p = document.createElement("div"); p.className = "empty"; p.textContent = q ? "Nothing found." : "No history yet."; list.append(p); return; }
  let day = "", card = null;
  for (const v of shown) {
    const when = new Date(v.time * 1000), name = dayName(when);
    if (name !== day) { day = name; const h = document.createElement("h2"); h.textContent = name; card = document.createElement("div"); card.className = "card"; list.append(h, card); }
    const row = document.createElement("div"); row.className = "entry";
    const time = document.createElement("time"); time.textContent = when.toLocaleTimeString("en-GB", { hour: "2-digit", minute: "2-digit" });
    const grow = document.createElement("div"); grow.className = "grow";
    const a = document.createElement("a"); a.href = v.url; a.textContent = v.title || v.url; a.onclick = e => { e.preventDefault(); post({ command: "open", value: v.url }); };
    const small = document.createElement("small"); small.textContent = v.url;
    grow.append(a, small); row.append(time, grow); card.append(row);
  }
}
filter.oninput = draw; draw();
"#;
    shell(theme, "History", body, script, &visits)
}

pub fn bookmarks(theme: &Theme, items: Value) -> String {
    let body = r#"<h1>Bookmarks</h1><div class="card" id="list"></div><p style="color:var(--secondary)">The star in the address bar adds the page you're on.</p>"#;
    let script = r#"
const list = document.getElementById("list");
if (!DATA.length) { const p = document.createElement("div"); p.className = "empty"; p.textContent = "No bookmarks yet."; list.append(p); }
for (const b of DATA) {
  const row = document.createElement("div"); row.className = "entry";
  const grow = document.createElement("div"); grow.className = "grow";
  const a = document.createElement("a"); a.href = b.url; a.textContent = b.title; a.onclick = e => { e.preventDefault(); post({ command: "open", value: b.url }); };
  const small = document.createElement("small"); small.textContent = b.url;
  const remove = document.createElement("button"); remove.textContent = "Remove"; remove.onclick = () => post({ command: "removeBookmark", value: b.id });
  grow.append(a, small); row.append(grow, remove); list.append(row);
}
"#;
    shell(theme, "Bookmarks", body, script, &items)
}

fn safe_link(url: &str) -> Option<String> {
    (url.starts_with("https://") || url.starts_with("http://")).then(|| escape(url))
}

fn runs(value: &Value) -> String {
    let mut out = String::new();
    for run in value.as_array().into_iter().flatten() {
        let text = escape(run.get("t").and_then(Value::as_str).unwrap_or("")).replace('\n', "<br>");
        let mut piece = text;
        if run.get("c").is_some() { piece = format!("<code>{piece}</code>"); }
        if run.get("b").is_some() { piece = format!("<strong>{piece}</strong>"); }
        if run.get("i").is_some() { piece = format!("<em>{piece}</em>"); }
        if let Some(link) = run.get("h").and_then(Value::as_str).and_then(safe_link) {
            piece = format!(r#"<a href="{link}">{piece}</a>"#);
        }
        out.push_str(&piece);
    }
    out
}

// The reading page, from the blocks reader/article.js returns. It has no scripts;
// the only things that can load are the article's own pictures.
pub fn reader(theme: &Theme, article: &Value) -> String {
    let mut body = String::new();
    for block in article.get("blocks").and_then(Value::as_array).into_iter().flatten() {
        let kind = block.get("k").and_then(Value::as_str).unwrap_or("p");
        match kind {
            "h" => {
                let level = block.get("l").and_then(Value::as_u64).unwrap_or(2).clamp(2, 6);
                body.push_str(&format!("<h{level}>{}</h{level}>", runs(&block["runs"])))
            }
            "q" => body.push_str(&format!("<blockquote>{}</blockquote>", runs(&block["runs"]))),
            "li" => {
                let depth = block.get("d").and_then(Value::as_u64).unwrap_or(0).min(6);
                let mark = escape(block.get("n").and_then(Value::as_str).unwrap_or("•"));
                body.push_str(&format!(r#"<p class="li" style="margin-left:{}em"><span class="n">{mark}</span> {}</p>"#, 1 + depth * 2, runs(&block["runs"])))
            }
            "pre" => body.push_str(&format!("<pre>{}</pre>", escape(block.get("t").and_then(Value::as_str).unwrap_or("")))),
            "img" => {
                if let Some(src) = block.get("src").and_then(Value::as_str).and_then(safe_link) {
                    let caption = block.get("cap").and_then(Value::as_str).unwrap_or("");
                    body.push_str(&format!(r#"<figure><img src="{src}" alt=""><figcaption>{}</figcaption></figure>"#, escape(caption)));
                }
            }
            "table" => {
                body.push_str("<table>");
                for row in block.get("rows").and_then(Value::as_array).into_iter().flatten() {
                    body.push_str("<tr>");
                    for cell in row.as_array().into_iter().flatten() {
                        body.push_str(&format!("<td>{}</td>", escape(cell.as_str().unwrap_or(""))));
                    }
                    body.push_str("</tr>");
                }
                body.push_str("</table>");
            }
            _ => body.push_str(&format!("<p>{}</p>", runs(&block["runs"]))),
        }
    }
    let title = article.get("title").and_then(Value::as_str).unwrap_or("");
    let byline = [article.get("byline"), article.get("site")].iter().filter_map(|v| v.and_then(Value::as_str)).filter(|s| !s.is_empty()).collect::<Vec<_>>().join(" · ");
    let words = article.get("words").and_then(Value::as_u64).unwrap_or(0);
    let minutes = (words as f64 / 220.0).ceil().max(1.0);
    format!(
        r#"<!doctype html><html lang="en"><head><meta charset="utf-8">
<meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'unsafe-inline'; img-src https: http: data:">
<title>{title}</title><style>
:root {{ color-scheme:{scheme}; }}
body {{ margin:0; background:{bg}; color:{text}; font:20px/1.62 "Noto Serif", Georgia, serif; }}
article {{ max-width:680px; margin:0 auto; padding:56px 28px 120px; }}
h1 {{ font:700 36px/1.2 system-ui, "Noto Sans", sans-serif; margin:0 0 12px; }}
h2, h3, h4, h5, h6 {{ font-family:system-ui, "Noto Sans", sans-serif; line-height:1.25; margin:1.6em 0 .5em; }}
.meta {{ color:{secondary}; font:15px system-ui, sans-serif; margin-bottom:36px; }}
a {{ color:{accent}; }}
img {{ max-width:100%; height:auto; border-radius:8px; }}
figure {{ margin:28px 0; }} figcaption {{ color:{secondary}; font-size:15px; }}
blockquote {{ border-left:3px solid {accent}; margin:1em 0; padding-left:18px; color:{secondary}; }}
pre, code {{ font:15px/1.5 ui-monospace, "Noto Sans Mono", monospace; }}
pre {{ background:{surface}; padding:14px; border-radius:10px; overflow:auto; }}
table {{ border-collapse:collapse; font-size:16px; }} td {{ border:1px solid {line}; padding:4px 8px; }}
p.li {{ margin-top:.3em; margin-bottom:.3em; }} .n {{ color:{secondary}; display:inline-block; min-width:1.2em; }}
</style></head><body><article><h1>{title}</h1><div class="meta">{meta}</div>{body}</article></body></html>"#,
        scheme = if theme.light { "light" } else { "dark" },
        bg = theme.background.css(1.0),
        surface = theme.surface.css(1.0),
        text = theme.text.css(1.0),
        secondary = theme.secondary.css(1.0),
        accent = theme.accent.css(1.0),
        line = theme.accent.css(0.24),
        title = escape(title),
        meta = escape(&format!("{}{}{} min read", byline, if byline.is_empty() { "" } else { " · " }, minutes)),
    )
}

pub fn error(theme: &Theme, address: &str, message: &str) -> String {
    let data = json!({ "address": address, "message": message });
    let body = r#"<h1>This page didn't open</h1><p id="message" style="color:var(--secondary)"></p><p id="address"></p><button class="primary" data-command="reload">Try Again</button>"#;
    let script = r#"document.getElementById("message").textContent = DATA.message; document.getElementById("address").textContent = DATA.address; document.querySelector("button").onclick = () => post({ command: "retry", value: DATA.address });"#;
    shell(theme, "Error", body, script, &data)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn page_text_cannot_become_markup() {
        let theme = crate::theme::named(None);
        let article = json!({ "title": "<script>x</script>", "blocks": [
            { "k": "p", "runs": [{ "t": "<img src=x onerror=alert(1)>" }, { "t": "link", "h": "javascript:alert(1)" }] },
            { "k": "img", "src": "javascript:alert(1)" }
        ]});
        let html = reader(&theme, &article);
        assert!(!html.contains("<script>x"));
        assert!(!html.contains("<img src=x"));
        assert!(!html.contains("javascript:"));
        assert_eq!(script_json(&json!("</script>")), "\"<\\/script>\"");
    }
}
