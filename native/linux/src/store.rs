// Tabs, history and bookmarks, each a small JSON file in the data folder.
use crate::settings::data_folder;
use serde::{de::DeserializeOwned, Deserialize, Serialize};
use std::{fs, path::PathBuf, time::{SystemTime, UNIX_EPOCH}};

fn path(name: &str) -> PathBuf {
    data_folder().join(name)
}

fn read<T: DeserializeOwned + Default>(name: &str) -> T {
    fs::read_to_string(path(name)).ok().and_then(|t| serde_json::from_str(&t).ok()).unwrap_or_default()
}

fn write<T: Serialize>(name: &str, value: &T) {
    let Ok(text) = serde_json::to_string(value) else { return };
    let target = path(name);
    let temporary = target.with_extension("tmp");
    if fs::write(&temporary, text).is_ok() {
        let _ = fs::rename(temporary, target);
    }
}

pub fn now() -> u64 {
    SystemTime::now().duration_since(UNIX_EPOCH).map(|d| d.as_secs()).unwrap_or(0)
}

#[derive(Serialize, Deserialize, Default, Clone)]
pub struct Session {
    pub tabs: Vec<SavedTab>,
    pub active: usize,
}

#[derive(Serialize, Deserialize, Clone)]
pub struct SavedTab {
    pub url: String,
    pub title: String,
}

pub fn load_session() -> Session {
    read("session.json")
}
pub fn save_session(session: &Session) {
    write("session.json", session)
}

#[derive(Serialize, Deserialize, Clone)]
pub struct Visit {
    pub url: String,
    pub title: String,
    pub time: u64,
}

pub struct History {
    pub visits: Vec<Visit>,
}

impl History {
    const LIMIT: usize = 20_000;
    pub fn load() -> History {
        History { visits: read("history.json") }
    }
    pub fn record(&mut self, url: &str, title: &str) {
        if !url.starts_with("http") && !url.starts_with("file:") {
            return;
        }
        // Reloading or returning to the newest page updates it instead of adding a row.
        if let Some(last) = self.visits.last_mut() {
            if last.url == url {
                last.time = now();
                if !title.is_empty() {
                    last.title = title.to_string();
                }
                return self.save();
            }
        }
        self.visits.push(Visit { url: url.to_string(), title: title.to_string(), time: now() });
        if self.visits.len() > Self::LIMIT {
            let extra = self.visits.len() - Self::LIMIT;
            self.visits.drain(..extra);
        }
        self.save();
    }
    pub fn retitle(&mut self, url: &str, title: &str) {
        if let Some(visit) = self.visits.iter_mut().rev().take(20).find(|v| v.url == url) {
            if visit.title != title && !title.is_empty() {
                visit.title = title.to_string();
                self.save();
            }
        }
    }
    pub fn clear(&mut self) {
        self.visits.clear();
        self.save();
    }
    fn save(&self) {
        write("history.json", &self.visits)
    }
    // The first address in history that starts with what is being typed, for the
    // pigeon's dim completion and the address bar.
    pub fn complete(&self, typed: &str) -> Option<String> {
        let typed = typed.trim().to_lowercase();
        if typed.len() < 2 || typed.contains(' ') {
            return None;
        }
        for visit in self.visits.iter().rev() {
            let bare = visit.url.trim_start_matches("https://").trim_start_matches("http://").trim_start_matches("www.");
            if bare.to_lowercase().starts_with(&typed) {
                let host_end = bare.find('/').unwrap_or(bare.len());
                let host = &bare[..host_end];
                if host.len() >= typed.len() {
                    return Some(host.to_string());
                }
            }
        }
        None
    }
}

#[derive(Serialize, Deserialize, Clone)]
pub struct Bookmark {
    pub id: String,
    pub title: String,
    pub url: String,
    #[serde(default)]
    pub folder: Option<String>,
    #[serde(default)]
    pub icon: Option<String>,
}

pub struct Bookmarks {
    pub items: Vec<Bookmark>,
}

impl Bookmarks {
    pub fn load() -> Bookmarks {
        Bookmarks { items: read("bookmarks.json") }
    }
    pub fn find(&self, url: &str) -> Option<&Bookmark> {
        self.items.iter().find(|b| b.url == url)
    }
    pub fn toggle(&mut self, url: &str, title: &str, icon: Option<String>) {
        if let Some(index) = self.items.iter().position(|b| b.url == url) {
            self.items.remove(index);
        } else {
            let title = if title.is_empty() { url.to_string() } else { title.to_string() };
            self.items.push(Bookmark { id: new_id(), title, url: url.to_string(), folder: None, icon });
        }
        self.save();
    }
    pub fn remove(&mut self, id: &str) {
        self.items.retain(|b| b.id != id);
        self.save();
    }
    fn save(&self) {
        write("bookmarks.json", &self.items)
    }
}

// A UUID-shaped id, as the chrome page and the Mac version use.
pub fn new_id() -> String {
    use std::sync::atomic::{AtomicU64, Ordering};
    static COUNTER: AtomicU64 = AtomicU64::new(0);
    let nanos = SystemTime::now().duration_since(UNIX_EPOCH).map(|d| d.as_nanos()).unwrap_or(0) as u64;
    let count = COUNTER.fetch_add(1, Ordering::Relaxed);
    let mut x = nanos ^ (count.wrapping_mul(0x9E37_79B9_7F4A_7C15)) ^ (std::process::id() as u64) << 32;
    let mut part = || {
        x ^= x << 13;
        x ^= x >> 7;
        x ^= x << 17;
        x
    };
    let (a, b) = (part(), part());
    format!("{:08X}-{:04X}-4{:03X}-A{:03X}-{:012X}", a >> 32, (a >> 16) & 0xFFFF, a & 0xFFF, b >> 52, b & 0xFFFF_FFFF_FFFF)
}

#[cfg(test)]
mod tests {
    #[test]
    fn ids_are_unique_and_uuid_shaped() {
        let a = super::new_id();
        let b = super::new_id();
        assert_ne!(a, b);
        assert_eq!(a.len(), 36);
        assert_eq!(a.matches('-').count(), 4);
    }

    #[test]
    fn completion_uses_the_host() {
        let history = super::History {
            visits: vec![super::Visit { url: "https://www.github.com/fisherman1asha".into(), title: "".into(), time: 0 }],
        };
        assert_eq!(history.complete("git").as_deref(), Some("github.com"));
        assert_eq!(history.complete("g"), None);
        assert_eq!(history.complete("hello world"), None);
    }
}
