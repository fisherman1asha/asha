// What the address bar turns into, and how an address is shown. The rules are the
// Mac version's (normalizedURL, AshaPrivacy.cleaned, VerticalTabRow.detail), so a
// word typed on either system lands on the same page.
use url::Url;

pub const HOME: &str = "browser://home";

#[derive(Debug, PartialEq, Eq, Clone, Copy)]
pub enum Surface {
    Internal,
    Web,
}

pub fn surface(url: &str) -> Option<Surface> {
    let parsed = Url::parse(url).ok()?;
    match parsed.scheme() {
        "browser" => Some(Surface::Internal),
        "http" | "https" => Some(Surface::Web),
        "file" => {
            let path = parsed.path().to_lowercase();
            if [".html", ".htm", ".xhtml"].iter().any(|ext| path.ends_with(ext)) { Some(Surface::Web) } else { None }
        }
        _ => None,
    }
}

pub fn search_url(terms: &str) -> String {
    let mut url = Url::parse("https://duckduckgo.com/").unwrap();
    url.query_pairs_mut().append_pair("q", terms);
    // The Mac version writes spaces as %20, like URLComponents does.
    url.as_str().replace('+', "%20")
}

pub fn normalized(raw: &str) -> Option<String> {
    let value = raw.trim();
    if value.is_empty() {
        return None;
    }
    if value.starts_with('/') {
        return Url::from_file_path(value).ok().map(|u| u.to_string());
    }
    if !value.contains(' ') && surface(value).is_some() {
        return Url::parse(value).ok().map(|url| keep_slash(value, url.to_string()));
    }
    // A single word is a search unless it is a host name: has a dot, a port, or is localhost.
    if !value.contains(' ') {
        if let Ok(url) = Url::parse(&format!("https://{value}")) {
            if let Some(host) = url.host_str() {
                let literal_v6 = value.starts_with('[');
                if (host.contains('.') && !host.ends_with('.') && !host.starts_with('.')) || host == "localhost" || url.port().is_some() || literal_v6 {
                    return Some(keep_slash(&format!("https://{value}"), url.to_string()));
                }
            }
        }
    }
    Some(search_url(value))
}

// Url adds a trailing slash to a bare host; the Mac version keeps what was typed.
fn keep_slash(typed: &str, parsed: String) -> String {
    if parsed.ends_with('/') && !typed.ends_with('/') {
        if let Ok(url) = Url::parse(&parsed) {
            if url.path() == "/" && url.query().is_none() && url.fragment().is_none() {
                return parsed[..parsed.len() - 1].to_string();
            }
        }
    }
    parsed
}

const TRACKING: &[&str] = &[
    "fbclid", "gclid", "dclid", "gbraid", "wbraid", "msclkid", "mc_cid", "mc_eid", "yclid", "_hsenc", "_hsmi", "igshid",
    "twclid", "ttclid", "li_fat_id", "vero_id", "oly_enc_id", "oly_anon_id", "_openstat",
];

// The address without tracking parameters, or None when there were none.
pub fn cleaned(address: &str) -> Option<String> {
    let mut url = Url::parse(address).ok()?;
    if !matches!(url.scheme(), "http" | "https") {
        return None;
    }
    let pairs: Vec<(String, String)> = url.query_pairs().into_owned().collect();
    if pairs.is_empty() {
        return None;
    }
    let kept: Vec<&(String, String)> = pairs
        .iter()
        .filter(|(name, _)| {
            let lower = name.to_lowercase();
            !lower.starts_with("utm_") && !TRACKING.contains(&lower.as_str())
        })
        .collect();
    if kept.len() == pairs.len() {
        return None;
    }
    if kept.is_empty() {
        url.set_query(None);
    } else {
        url.query_pairs_mut().clear().extend_pairs(kept.iter().map(|(k, v)| (k.as_str(), v.as_str())));
    }
    Some(url.to_string())
}

// What the address bar shows while it is not being edited: the host, or the search.
pub fn display(address: &str) -> String {
    if address == HOME || address.is_empty() {
        return String::new();
    }
    let Ok(url) = Url::parse(address) else { return address.to_string() };
    if url.host_str() == Some("duckduckgo.com") && url.path() == "/" {
        if let Some((_, q)) = url.query_pairs().find(|(k, _)| k == "q") {
            return q.into_owned();
        }
    }
    match url.scheme() {
        "http" | "https" => url.host_str().map(|h| h.trim_start_matches("www.").to_string()).unwrap_or_default(),
        _ => address.to_string(),
    }
}

// The second line under a tab's title.
pub fn detail(address: &str) -> String {
    let Ok(url) = Url::parse(address) else { return String::new() };
    match url.scheme() {
        "browser" => String::new(),
        "file" => url.path_segments().and_then(|mut s| s.next_back().map(str::to_string)).unwrap_or_default(),
        _ => url.host_str().map(|h| h.trim_start_matches("www.").to_string()).unwrap_or_default(),
    }
}

pub fn host(address: &str) -> Option<String> {
    Url::parse(address).ok()?.host_str().map(str::to_lowercase)
}

// example.com and www.example.com are one site.
pub fn site_key(host: &str) -> String {
    let lower = host.to_lowercase();
    lower.strip_prefix("www.").map(str::to_string).unwrap_or(lower)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn routing_matches_the_mac_self_test() {
        assert_eq!(normalized("browser://about").as_deref(), Some("browser://about"));
        assert_eq!(normalized("example.com").as_deref(), Some("https://example.com"));
        assert_eq!(normalized("hello world").as_deref(), Some("https://duckduckgo.com/?q=hello%20world"));
        assert_eq!(normalized("/tmp/page.html").as_deref(), Some("file:///tmp/page.html"));
        assert_eq!(surface("browser://about"), Some(Surface::Internal));
        assert_eq!(surface("file:///tmp/page.html"), Some(Surface::Web));
    }

    #[test]
    fn single_words_are_searches_unless_hosts() {
        assert_eq!(normalized("rust").as_deref(), Some("https://duckduckgo.com/?q=rust"));
        assert_eq!(normalized("localhost:8080").as_deref(), Some("https://localhost:8080"));
        assert_eq!(normalized("localhost").as_deref(), Some("https://localhost"));
        assert_eq!(normalized("https://example.com/a?b=1").as_deref(), Some("https://example.com/a?b=1"));
        assert_eq!(normalized("github.com/fisherman1asha").as_deref(), Some("https://github.com/fisherman1asha"));
        assert_eq!(normalized("   "), None);
        assert!(normalized("javascript:alert(1)").unwrap().starts_with("https://duckduckgo.com/"));
    }

    #[test]
    fn tracking_parameters_go() {
        assert_eq!(cleaned("https://a.com/?utm_source=x&id=3&fbclid=1").as_deref(), Some("https://a.com/?id=3"));
        assert_eq!(cleaned("https://a.com/?gclid=1").as_deref(), Some("https://a.com/"));
        assert_eq!(cleaned("https://a.com/?id=3"), None);
        assert_eq!(cleaned("https://a.com/"), None);
    }

    #[test]
    fn shown_addresses() {
        assert_eq!(display("https://www.example.com/path"), "example.com");
        assert_eq!(display("https://duckduckgo.com/?q=hello%20world"), "hello world");
        assert_eq!(display(HOME), "");
        assert_eq!(detail("https://news.ycombinator.com/item"), "news.ycombinator.com");
        assert_eq!(site_key("WWW.Example.com"), "example.com");
    }
}
