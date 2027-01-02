// Where Asha keeps things on Linux, and its settings file.
//
//   ~/Asha                      the User Folder, as on the Mac: chrome.css, Scripts,
//                               Downloads and settings.json
//   ~/.local/share/asha-browser tabs, history, bookmarks and the compiled ad rules
//
// settings.json uses the Mac version's key names, so the file can be carried from a
// Mac to Linux and back. Keys this version doesn't know are kept as they are.
use serde_json::{Map, Value};
use std::{env, fs, path::PathBuf};

pub fn home() -> PathBuf {
    env::var_os("HOME").map(PathBuf::from).unwrap_or_else(|| PathBuf::from("/tmp"))
}

pub fn user_folder() -> PathBuf {
    env::var_os("ASHA_SUPPORT_DIR").map(PathBuf::from).unwrap_or_else(|| home().join("Asha"))
}

pub fn data_folder() -> PathBuf {
    if let Some(dir) = env::var_os("ASHA_DATA_DIR") {
        return PathBuf::from(dir);
    }
    let base = env::var_os("XDG_DATA_HOME").map(PathBuf::from).unwrap_or_else(|| home().join(".local/share"));
    base.join("asha-browser")
}

pub fn ensure_folders() {
    for dir in [user_folder(), user_folder().join("Scripts"), user_folder().join("Downloads"), data_folder()] {
        let _ = fs::create_dir_all(dir);
    }
    let example = user_folder().join("Scripts/example.js.off");
    let scripts_empty = fs::read_dir(user_folder().join("Scripts")).map(|mut d| d.next().is_none()).unwrap_or(false);
    if scripts_empty {
        let _ = fs::write(
            example,
            "// An example; rename it to .js to run it. Lines starting with // @match say where.\n// @match *://example.com/*\ndocument.body.style.outline = \"2px solid\";\n",
        );
    }
}

pub const THEME: &str = "asha-browser-theme";
pub const BLOCKING: &str = "asha-browser-blocking-enabled";
pub const ALLOWED: &str = "asha-browser-blocking-allowed-sites";
pub const NAME: &str = "asha-user-name";
pub const LANGUAGE: &str = "asha-browser-language";
pub const WELCOMED: &str = "asha-letters-welcome-seen";
pub const FLAGS: &str = "asha-browser-flags";
pub const TAB_SIZE: &str = "asha-tab-size";
pub const INSET: &str = "asha-browser-chrome-inset";
pub const TOOLS: &str = "asha-browser-address-tools-expanded";
pub const SIDEBAR: &str = "asha-linux-sidebar-visible";
pub const BOOKMARKS_COLLAPSED: &str = "asha-linux-bookmarks-collapsed";
pub const HTTPS_ONLY: &str = "asha-linux-https-only";
pub const CLEAN_LINKS: &str = "asha-linux-clean-links";
pub const PIGEON_FLAG: &str = "asha.pigeon";

pub struct Settings {
    values: Map<String, Value>,
    path: PathBuf,
}

impl Settings {
    pub fn load() -> Settings {
        let path = user_folder().join("settings.json");
        let values = fs::read_to_string(&path)
            .ok()
            .and_then(|text| serde_json::from_str::<Value>(&text).ok())
            .and_then(|value| value.as_object().cloned())
            .unwrap_or_default();
        Settings { values, path }
    }

    pub fn bool(&self, key: &str, default: bool) -> bool {
        self.values.get(key).and_then(Value::as_bool).unwrap_or(default)
    }
    pub fn string(&self, key: &str) -> Option<String> {
        self.values.get(key).and_then(Value::as_str).map(str::to_string)
    }
    pub fn number(&self, key: &str) -> Option<f64> {
        self.values.get(key).and_then(Value::as_f64)
    }
    pub fn strings(&self, key: &str) -> Vec<String> {
        self.values.get(key).and_then(Value::as_array).map(|a| a.iter().filter_map(|v| v.as_str().map(str::to_string)).collect()).unwrap_or_default()
    }
    pub fn flag(&self, name: &str, default: bool) -> bool {
        self.values.get(FLAGS).and_then(|f| f.get(name)).and_then(Value::as_bool).unwrap_or(default)
    }

    pub fn set(&mut self, key: &str, value: Value) {
        self.values.insert(key.to_string(), value);
        self.save();
    }
    pub fn set_flag(&mut self, name: &str, value: bool) {
        let flags = self.values.entry(FLAGS.to_string()).or_insert_with(|| Value::Object(Map::new()));
        if !flags.is_object() {
            *flags = Value::Object(Map::new());
        }
        flags.as_object_mut().unwrap().insert(name.to_string(), Value::Bool(value));
        self.save();
    }

    fn save(&self) {
        let Ok(text) = serde_json::to_string_pretty(&Value::Object(self.values.clone())) else { return };
        let temporary = self.path.with_extension("json.tmp");
        if fs::write(&temporary, text).is_ok() {
            let _ = fs::rename(&temporary, &self.path);
        }
    }

    // Allowing example.com also covers its subdomains.
    pub fn is_allowed(&self, host: &str) -> bool {
        let key = crate::address::site_key(host);
        self.strings(ALLOWED).iter().any(|site| key == *site || key.ends_with(&format!(".{site}")))
    }
    pub fn set_allowed(&mut self, host: &str, allowed: bool) {
        let key = crate::address::site_key(host);
        let mut sites: Vec<String> = self.strings(ALLOWED).into_iter().filter(|s| *s != key && !key.ends_with(&format!(".{s}"))).collect();
        if allowed {
            sites.push(key);
        }
        self.set(ALLOWED, Value::from(sites));
    }
    pub fn blocks(&self, address: &str) -> bool {
        if !self.bool(BLOCKING, true) {
            return false;
        }
        match crate::address::host(address) {
            Some(host) => !self.is_allowed(&host),
            None => true,
        }
    }
}
