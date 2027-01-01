// The Mac and Linux versions share one copy of every page script. Some of them live
// inside Swift raw strings (#""" ... """#); this pulls them out at build time, so a
// change on the Mac side reaches Linux with no second copy to keep in step.
use std::{env, fs, path::Path};

fn raw_strings(swift: &str) -> Vec<String> {
    let mut out = Vec::new();
    let mut rest = swift;
    while let Some(start) = rest.find("#\"\"\"\n") {
        let body = &rest[start + 5..];
        let Some(end) = body.find("\"\"\"#") else { break };
        let block = &body[..end];
        // The closing delimiter's indentation is removed from every line, as Swift does.
        let indent = block.rsplit('\n').next().unwrap_or("").len();
        let text: Vec<&str> = block.lines().map(|line| if line.len() >= indent { &line[indent..] } else { line.trim_start() }).collect();
        out.push(text.join("\n").trim_end().to_string());
        rest = &body[end + 4..];
    }
    out
}

fn main() {
    let shared = Path::new(env!("CARGO_MANIFEST_DIR")).join("../browser");
    let out = Path::new(&env::var("OUT_DIR").unwrap()).to_path_buf();
    let nav = shared.join("AshaKeyboardNav.swift");
    println!("cargo:rerun-if-changed={}", nav.display());
    let text = fs::read_to_string(&nav).expect("AshaKeyboardNav.swift");
    let blocks = raw_strings(&text);
    let hints = blocks.iter().find(|b| b.contains("__ashaHints")).expect("hints script");
    let guard = blocks.iter().find(|b| b.contains("__ashaFocusGuard")).expect("focus guard script");
    fs::write(out.join("hints.js"), hints).unwrap();
    fs::write(out.join("focus_guard.js"), guard).unwrap();
    for name in ["chrome/chrome.html", "chrome/chrome.css", "chrome/chrome.js", "pigeon/letters.html",
                 "reader/Readability.js", "reader/article.js", "adblock/rules.json.deflate"] {
        println!("cargo:rerun-if-changed={}", shared.join(name).display());
    }
}
