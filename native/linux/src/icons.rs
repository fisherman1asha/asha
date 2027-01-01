// The Mac version draws SF Symbols into CSS masks (AshaChromeController.symbolStylesheet).
// Linux has no SF Symbols, so the same names get simple line drawings of its own,
// as SVG masks: chrome.css colours them with the theme, exactly as on the Mac.

// name, size in px, SVG body in a 24×24 box (stroke paths unless marked fill)
const ICONS: &[(&str, u32, &str)] = &[
    ("sidebar", 16, r#"<rect x="3" y="4.5" width="18" height="15" rx="3"/><path d="M9.5 4.5v15M5.5 8.5h2M5.5 11.5h2"/>"#),
    ("back", 14, r#"<path d="M15 4.5 7.5 12l7.5 7.5"/>"#),
    ("forward", 14, r#"<path d="M9 4.5 16.5 12 9 19.5"/>"#),
    ("reload", 15, r#"<path d="M19.5 12a7.5 7.5 0 1 1-2.2-5.3"/><path d="M19.8 3.8v4.5h-4.5"/>"#),
    ("settings", 16, r#"<circle cx="12" cy="12" r="3"/><path d="M12 2.8v2.6M12 18.6v2.6M21.2 12h-2.6M5.4 12H2.8M18.5 5.5l-1.8 1.8M7.3 16.7l-1.8 1.8M18.5 18.5l-1.8-1.8M7.3 7.3 5.5 5.5"/><circle cx="12" cy="12" r="6.6"/>"#),
    ("reader", 15, r#"<rect x="5" y="3" width="14" height="18" rx="2.5"/><path d="M8.5 8h7M8.5 11.5h7M8.5 15h4.5"/>"#),
    ("reader-on", 15, r#"<rect x="5" y="3" width="14" height="18" rx="2.5" fill="black"/><path d="M8.5 8h7M8.5 11.5h7M8.5 15h4.5" stroke="white"/>"#),
    ("new-tab", 14, r#"<path d="M12 4.5v15M4.5 12h15"/>"#),
    ("chat", 15, r#"<path d="M4 6.5A2.5 2.5 0 0 1 6.5 4h11A2.5 2.5 0 0 1 20 6.5v7a2.5 2.5 0 0 1-2.5 2.5H10l-4.5 4v-4A2.5 2.5 0 0 1 4 13.5z"/>"#),
    ("close", 10, r#"<path d="M6 6l12 12M18 6 6 18"/>"#),
    ("tab-web", 16, r#"<circle cx="12" cy="12" r="8.5"/><path d="M3.5 12h17M12 3.5c-2.8 2.5-2.8 14.5 0 17M12 3.5c2.8 2.5 2.8 14.5 0 17"/>"#),
    ("tab-home", 16, r#"<path d="M4 11 12 4l8 7M6.5 9v10.5h11V9"/><path d="M10 19.5v-5h4v5"/>"#),
    ("translate", 15, r#"<path d="M4 6h9M8.5 4v2M6 6c.5 3 2.5 5.5 5 7M11 6c-.8 3.5-3 6.5-6 8M12.5 20l3.8-9 3.7 9M13.8 17h5"/>"#),
    ("tools-open", 14, r#"<path d="M15 4.5 7.5 12l7.5 7.5"/>"#),
    ("tools-close", 14, r#"<path d="M9 4.5 16.5 12 9 19.5"/>"#),
    ("shield", 15, r#"<path d="M12 3 5 6v5.5c0 4.4 3 8 7 9.5 4-1.5 7-5.1 7-9.5V6z"/><path d="M12 3v18" /><path d="M12 3 5 6v5.5c0 4.4 3 8 7 9.5z" fill="black"/>"#),
    ("shield-off", 15, r#"<path d="M12 3 5 6v5.5c0 4.4 3 8 7 9.5 4-1.5 7-5.1 7-9.5V6z"/><path d="M4 4l16 16"/>"#),
    ("star", 15, r#"<path d="m12 3.5 2.6 5.3 5.9.9-4.3 4.1 1 5.8L12 16.8l-5.2 2.8 1-5.8-4.3-4.1 5.9-.9z"/>"#),
    ("star-on", 15, r#"<path d="m12 3.5 2.6 5.3 5.9.9-4.3 4.1 1 5.8L12 16.8l-5.2 2.8 1-5.8-4.3-4.1 5.9-.9z" fill="black"/>"#),
    ("section-open", 13, r#"<path d="M5 9l7 7 7-7"/>"#),
    ("section-closed", 13, r#"<path d="M9 5l7 7-7 7"/>"#),
    ("bookmark-web", 14, r#"<circle cx="12" cy="12" r="8.5"/><path d="M3.5 12h17M12 3.5c-2.8 2.5-2.8 14.5 0 17M12 3.5c2.8 2.5 2.8 14.5 0 17"/>"#),
];

fn percent_encode(svg: &str) -> String {
    let mut out = String::with_capacity(svg.len() * 2);
    for ch in svg.chars() {
        match ch {
            '"' => out.push('\''),
            '<' => out.push_str("%3C"),
            '>' => out.push_str("%3E"),
            '#' => out.push_str("%23"),
            '%' => out.push_str("%25"),
            '\n' => {}
            _ => out.push(ch),
        }
    }
    out
}

pub fn stylesheet() -> String {
    let mut rules = String::from(":root{");
    for (name, size, body) in ICONS {
        let svg = format!(
            r#"<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24" width="{size}" height="{size}" fill="none" stroke="black" stroke-width="2" stroke-linecap="round" stroke-linejoin="round">{body}</svg>"#
        );
        rules.push_str(&format!("--i-{name}:url(\"data:image/svg+xml;utf8,{}\");--i-{name}-size:{size}px {size}px;", percent_encode(&svg)));
    }
    rules.push('}');
    rules
}

#[cfg(test)]
pub fn names() -> impl Iterator<Item = &'static str> {
    ICONS.iter().map(|(name, _, _)| *name)
}

#[cfg(test)]
mod tests {
    #[test]
    fn every_icon_chrome_css_asks_for_exists() {
        let css = include_str!("../../browser/chrome/chrome.css");
        let names: Vec<&str> = super::names().collect();
        for part in css.split("var(--i-").skip(1) {
            let name = part.split(')').next().unwrap().trim_end_matches("-size");
            assert!(names.contains(&name), "missing icon {name}");
        }
    }
}
