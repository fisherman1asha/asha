// Everything the Linux version shares with the Mac version, built into the binary,
// so Asha is one file that needs nothing beside it.
pub const CHROME_HTML: &str = include_str!("../../browser/chrome/chrome.html");
pub const CHROME_CSS: &str = include_str!("../../browser/chrome/chrome.css");
pub const CHROME_JS: &str = include_str!("../../browser/chrome/chrome.js");
pub const LETTERS_HTML: &str = include_str!("../../browser/pigeon/letters.html");
pub const READABILITY_JS: &str = include_str!("../../browser/reader/Readability.js");
pub const ARTICLE_JS: &str = include_str!("../../browser/reader/article.js");
pub const AD_RULES: &[u8] = include_bytes!("../../browser/adblock/rules.json.deflate");
pub const HINTS_JS: &str = include_str!(concat!(env!("OUT_DIR"), "/hints.js"));
pub const FOCUS_GUARD_JS: &str = include_str!(concat!(env!("OUT_DIR"), "/focus_guard.js"));

// Sites may read that the person doesn't want to be sold or shared, as on the Mac.
pub const GPC_JS: &str = "try { Object.defineProperty(Navigator.prototype, 'globalPrivacyControl', { get: () => true, configurable: true }); } catch (_) {}";

// On Linux the window has its own title bar, so the toolbar doesn't leave room for
// traffic lights, and there is no glass behind the page, so it gets the theme's colour.
pub const CHROME_LINUX_CSS: &str = r#"
/* Linux */
html { background: var(--background); }
.toolbar { padding-left: calc(var(--chrome-inset) + 4px); }
"#;
