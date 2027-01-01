// Ad and tracker blocking with the Mac version's rule list (EasyList and EasyPrivacy
// turned into WebKit content rules). WebKitGTK reads the same format, so the list is
// compiled once, kept in the data folder, and compiled again only when it changes.
use crate::{assets, browser, settings};
use gtk::{gio, glib};
use std::io::Read;
use std::rc::Rc;

fn fingerprint(data: &[u8]) -> String {
    let mut hash: u64 = 0xcbf29ce484222325;
    for byte in data {
        hash ^= *byte as u64;
        hash = hash.wrapping_mul(0x100000001b3);
    }
    format!("{hash:016x}")
}

fn store() -> webkit::UserContentFilterStore {
    let folder = settings::data_folder().join("content-rules");
    let _ = std::fs::create_dir_all(&folder);
    webkit::UserContentFilterStore::new(folder.to_str().unwrap_or("."))
}

pub fn inflate(data: &[u8]) -> Option<Vec<u8>> {
    let mut out = Vec::new();
    flate2::read::DeflateDecoder::new(data).read_to_end(&mut out).ok()?;
    Some(out)
}

pub fn start(b: &browser::Browser) {
    let weak = Rc::downgrade(b);
    glib::spawn_future_local(async move {
        let store = store();
        let identifier = format!("asha-rules-{}", fingerprint(assets::AD_RULES));
        let filter = match store.load_future(&identifier).await {
            Ok(filter) => Some(filter),
            Err(_) => {
                let began = std::time::Instant::now();
                let json = gio::spawn_blocking(|| inflate(assets::AD_RULES)).await.ok().flatten();
                let compiled = match json {
                    Some(json) => store.save_future(&identifier, &glib::Bytes::from_owned(json)).await.map_err(|e| e.to_string()),
                    None => Err("the rule list could not be unpacked".into()),
                };
                match &compiled {
                    Ok(_) => eprintln!("asha: ad rules compiled in {:.1}s", began.elapsed().as_secs_f64()),
                    Err(error) => eprintln!("asha: ad rules failed to compile: {error}"),
                }
                compiled.ok()
            }
        };
        if let (Some(filter), Some(b)) = (filter, weak.upgrade()) {
            browser::ad_filter_ready(&b, filter);
        }
    });
}

const HTTPS_ONLY: &str = r#"[{"trigger":{"url-filter":"^http://","unless-domain":["*localhost","*127.0.0.1"]},"action":{"type":"make-https"}}]"#;

pub fn compile_https_only(done: impl FnOnce(webkit::UserContentFilter) + 'static) {
    glib::spawn_future_local(async move {
        if let Ok(filter) = store().save_future("asha-https-only", &glib::Bytes::from_static(HTTPS_ONLY.as_bytes())).await {
            done(filter);
        }
    });
}

#[cfg(test)]
mod tests {
    #[test]
    fn the_shared_rule_list_unpacks_to_json() {
        let json = super::inflate(crate::assets::AD_RULES).expect("inflate");
        assert!(json.len() > 1_000_000);
        let rules: serde_json::Value = serde_json::from_slice(&json).expect("json");
        assert!(rules.as_array().unwrap().len() > 100);
    }
}
