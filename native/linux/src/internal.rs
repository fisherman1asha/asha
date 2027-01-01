// browser://home, browser://settings, browser://history and browser://bookmarks.
use crate::{address, assets, browser, pages, settings, theme};
use serde_json::{json, Value};

fn page(uri: &str) -> String {
    uri.trim_start_matches("browser://").split(['?', '#', '/']).next().unwrap_or("").to_lowercase()
}

pub fn serve(b: &browser::Browser, uri: &str) -> Option<String> {
    let s = b.state.try_borrow().ok()?;
    let t = browser::theme_of(&s);
    match page(uri).as_str() {
        "home" | "" => Some(home(&s, &t)),
        "settings" => {
            let data = json!({
                "theme": t.name,
                "themes": theme::all().iter().map(|t| json!({
                    "name": t.name, "title": t.title, "caption": t.caption,
                    "background": t.background.hex_string(), "text": t.text.hex_string(), "accent": t.accent.hex_string()
                })).collect::<Vec<_>>(),
                "switches": {
                    "blocking": s.settings.bool(settings::BLOCKING, true),
                    "cleanLinks": s.settings.bool(settings::CLEAN_LINKS, true),
                    "httpsOnly": s.settings.bool(settings::HTTPS_ONLY, false),
                    "pigeon": s.settings.flag(settings::PIGEON_FLAG, true),
                },
                "name": s.settings.string(settings::NAME).unwrap_or_default(),
                "allowed": s.settings.strings(settings::ALLOWED),
                "history": s.history.visits.len(),
                "version": env!("CARGO_PKG_VERSION"),
                "engine": format!("WebKitGTK {}.{}.{}", webkit::functions::major_version(), webkit::functions::minor_version(), webkit::functions::micro_version()),
                "keys": browser::SHORTCUTS.iter().map(|(_, title, keys)| json!([keys, title])).chain([json!(["F", "Label every link and button on the page"]), json!(["Shift+F", "Label the hidden ones too"])]).collect::<Vec<_>>(),
            });
            Some(pages::settings(&t, data))
        }
        "history" => {
            let visits: Vec<Value> = s.history.visits.iter().rev().take(5000).map(|v| json!({ "url": v.url, "title": v.title, "time": v.time })).collect();
            Some(pages::history(&t, json!(visits)))
        }
        "bookmarks" => {
            let items: Vec<Value> = s.bookmarks.items.iter().map(|m| json!({ "id": m.id, "title": m.title, "url": m.url })).collect();
            Some(pages::bookmarks(&t, json!(items)))
        }
        _ => None,
    }
}

// The pigeon's page, with what it needs to know put in before its own script runs,
// as the Mac version does with a user script. Shortcuts are written the Linux way.
fn home(s: &browser::State, t: &theme::Theme) -> String {
    if !s.settings.flag(settings::PIGEON_FLAG, true) {
        return format!(
            r#"<!doctype html><html><head><meta charset="utf-8"><title>New Tab</title><style>html,body{{height:100%;margin:0;background:{};display:grid;place-items:center;color:{};font:600 64px system-ui,sans-serif;letter-spacing:-.04em}}</style></head><body>asha</body></html>"#,
            t.background.hex_string(),
            t.secondary.css(0.35)
        );
    }
    let language = s.settings.string(settings::LANGUAGE).filter(|l| l == "ru").unwrap_or_else(|| "en".into());
    let setup = json!({
        "mode": "home",
        "language": language,
        "name": s.settings.string(settings::NAME).unwrap_or_default(),
        "sources": [],
        "engines": [],
        "report": { "kind": "hidden" },
        "bedtime": s.settings.flag("asha.bedtime", false),
        "colors": { "bg": t.background.hex_string(), "ink": t.text.css(1.0), "dim": t.secondary.css(1.0) },
    });
    letters(&setup).replacen("<title>Первый запуск Asha</title>", "<title>New Tab</title>", 1)
}

pub fn letters(setup: &Value) -> String {
    let page = assets::LETTERS_HTML.replace("⇧⌘R", "Ctrl+Shift+R").replace("⌘L", "Ctrl+L").replace("⌘K", "Ctrl+K");
    let script = format!("<script>self.ASHA = {};</script>", pages::script_json(setup));
    match page.find("<head>") {
        Some(at) => format!("{}{}{}", &page[..at + 6], script, &page[at + 6..]),
        None => format!("{script}{page}"),
    }
}

// What Asha's own pages ask for. Only a tab that is showing one of them is heard.
pub fn page_message(b: &browser::Browser, tab: &str, body: Value) {
    let Some(address) = browser::tab_address(b, tab) else { return };
    if !address.starts_with("browser://") {
        return;
    }
    let command = body.get("command").and_then(Value::as_str).unwrap_or("");
    let value = body.get("value").cloned().unwrap_or(Value::Null);
    let text = value.as_str().unwrap_or("").to_string();
    match (page(&address).as_str(), command) {
        ("settings", "theme") => {
            if theme::all().iter().any(|t| t.name == text) {
                b.state.borrow_mut().settings.set(settings::THEME, json!(text));
                browser::settings_changed(b);
            }
        }
        ("settings", "switch") => {
            let on = value.as_bool().unwrap_or(false);
            let key = body.get("key").and_then(Value::as_str).unwrap_or("");
            {
                let mut s = b.state.borrow_mut();
                match key {
                    "blocking" => s.settings.set(settings::BLOCKING, json!(on)),
                    "cleanLinks" => s.settings.set(settings::CLEAN_LINKS, json!(on)),
                    "httpsOnly" => s.settings.set(settings::HTTPS_ONLY, json!(on)),
                    "pigeon" => s.settings.set_flag(settings::PIGEON_FLAG, on),
                    _ => return,
                }
            }
            browser::settings_changed(b);
        }
        ("settings", "name") => {
            let name: String = text.chars().filter(|c| !c.is_control()).take(24).collect();
            b.state.borrow_mut().settings.set(settings::NAME, json!(name));
        }
        ("settings", "disallow") => {
            b.state.borrow_mut().settings.set_allowed(&text, false);
            browser::settings_changed(b);
        }
        ("settings", "openFolder") => browser::open_user_folder(b),
        ("settings", "clearData") => {
            let session = b.state.borrow().session.clone();
            if let Some(manager) = session.website_data_manager() {
                manager.clear(webkit::WebsiteDataTypes::all(), gtk::glib::TimeSpan::from_seconds(0), None::<&gtk::gio::Cancellable>, |_| {});
                browser::toast(b, "Website data cleared.");
            }
        }
        ("settings" | "history", "clearHistory") => {
            b.state.borrow_mut().history.clear();
            browser::toast(b, "History cleared.");
            browser::refresh_internal_pages(b);
        }
        ("history" | "bookmarks", "open") => {
            if matches!(address::surface(&text), Some(address::Surface::Web)) {
                browser::navigate(b, &text);
            }
        }
        ("bookmarks", "removeBookmark") => {
            b.state.borrow_mut().bookmarks.remove(&text);
            browser::refresh_internal_pages(b);
            browser::schedule_sync(b);
        }
        _ => {}
    }
}

#[cfg(test)]
mod tests {
    #[test]
    fn the_pigeon_learns_before_it_starts() {
        let page = super::letters(&serde_json::json!({ "mode": "home", "name": "</script><b>" }));
        let setup = page.find("self.ASHA").unwrap();
        let own = page.find("const host = self.webkit").unwrap();
        assert!(setup < own);
        assert!(!page.contains("</script><b>"));
        assert!(page.contains("Ctrl+L"));
        assert!(!page.contains("⌘L"));
    }
}
