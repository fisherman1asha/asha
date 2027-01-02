// Page scripts from ~/Asha/Scripts, with the same headers as on the Mac
// (AshaUserScripts): a script runs everywhere unless // @match or // @include lines
// name places, and // @run-at document-start runs it before the page's own code.
use crate::settings::user_folder;
use std::fs;

pub struct Script {
    pub source: String,
    pub at_start: bool,
}

pub fn header(source: &str, key: &str) -> Vec<String> {
    source
        .lines()
        .take(40)
        .filter_map(|line| {
            let parts: Vec<&str> = line.split_whitespace().collect();
            (parts.len() >= 3 && parts[0] == "//" && parts[1] == format!("@{key}")).then(|| parts[2..].join(" "))
        })
        .collect()
}

// * stands for anything; the rest is literal. Matched against the whole address or the host.
pub fn pattern_regex(pattern: &str) -> String {
    let mut out = String::from("^");
    for ch in pattern.chars() {
        match ch {
            '*' => out.push_str(".*"),
            '\\' | '^' | '$' | '.' | '|' | '?' | '+' | '(' | ')' | '[' | ']' | '{' | '}' | '/' => {
                out.push('\\');
                out.push(ch);
            }
            _ => out.push(ch),
        }
    }
    out.push('$');
    out
}

pub fn wrap(source: &str) -> String {
    let patterns: Vec<String> = header(source, "match").into_iter().chain(header(source, "include")).collect();
    let regexes: Vec<String> = patterns.iter().map(|p| format!("/{}/i", pattern_regex(p))).collect();
    format!(
        "(() => {{ if (!/^(https?|file):$/.test(location.protocol)) return; const places = [{}]; if (places.length && !places.some(r => r.test(location.href) || r.test(location.hostname))) return;\n{}\n}})();",
        regexes.join(","),
        source
    )
}

pub fn load() -> Vec<Script> {
    let Ok(entries) = fs::read_dir(user_folder().join("Scripts")) else { return Vec::new() };
    let mut files: Vec<_> = entries.filter_map(Result::ok).map(|e| e.path()).filter(|p| p.extension().is_some_and(|e| e == "js")).collect();
    files.sort();
    files
        .into_iter()
        .filter_map(|file| fs::read_to_string(file).ok())
        .map(|source| Script { at_start: header(&source, "run-at").first().map(String::as_str) == Some("document-start"), source: wrap(&source) })
        .collect()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn headers_and_patterns() {
        let source = "// @match *://*.youtube.com/*\n// @run-at document-start\nalert(1)";
        assert_eq!(header(source, "match"), vec!["*://*.youtube.com/*"]);
        assert_eq!(header(source, "run-at"), vec!["document-start"]);
        assert_eq!(pattern_regex("*.example.com"), "^.*\\.example\\.com$");
        assert!(wrap(source).contains("/^.*:\\/\\/.*\\.youtube\\.com\\/.*$/i"));
        assert!(wrap("x()").contains("const places = [];"));
    }
}
