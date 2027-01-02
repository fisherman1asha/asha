// The browser window: the shared web interface (chrome/chrome.html) draws the toolbar
// and the sidebar, and each tab is a WebKitGTK view laid over the rest. This file plays
// the part BrowserWindowController plays on the Mac: it owns all browser state, pushes
// snapshots to the interface and acts on the closed set of commands it sends back.
use crate::{address, assets, icons, pages, settings, store, theme, userscripts};
use gtk::{gdk, gio, glib, prelude::*};
use serde_json::{json, Value};
use std::{
    cell::{Cell, RefCell},
    path::PathBuf,
    rc::{Rc, Weak},
};
use webkit::prelude::*;

pub const TOOLBAR_HEIGHT: i32 = 64;
pub const SIDEBAR_WIDTH: i32 = 238;
const READER_WORLD: &str = "asha-reader";

pub struct Tab {
    pub id: String,
    pub view: webkit::WebView,
    pub content: webkit::UserContentManager,
    // What a tab restored from the last session will open when it is first shown.
    pub pending: Option<(String, String)>,
    pub icon: Option<String>,
    pub reader: Option<webkit::WebView>,
    pub blocking: Option<bool>,
}

impl Tab {
    pub fn address(&self) -> String {
        if let Some((url, _)) = &self.pending {
            return url.clone();
        }
        self.view.uri().map(|u| u.to_string()).unwrap_or_default()
    }
    pub fn title(&self) -> String {
        if let Some((url, title)) = &self.pending {
            return if title.is_empty() { url.clone() } else { title.clone() };
        }
        let title = self.view.title().map(|t| t.to_string()).unwrap_or_default();
        if !title.is_empty() {
            return title;
        }
        let address = self.address();
        if address == address::HOME || address.is_empty() { "New Tab".into() } else { address::display(&address) }
    }
}

pub struct State {
    pub window: gtk::ApplicationWindow,
    pub chrome: webkit::WebView,
    pub stack: gtk::Stack,
    pub frame: gtk::Overlay,
    pub session: webkit::NetworkSession,
    pub ad_filter: Option<webkit::UserContentFilter>,
    pub https_filter: Option<webkit::UserContentFilter>,
    pub tabs: Vec<Tab>,
    pub active: Option<String>,
    pub closed: Vec<String>,
    pub settings: settings::Settings,
    pub history: store::History,
    pub bookmarks: store::Bookmarks,
    pub scripts: Vec<userscripts::Script>,
    pub chrome_loaded: bool,
    pub sidebar_visible: bool,
    pub fullscreen: bool,
    pub find: FindBar,
    pub toast: gtk::Label,
    pub toast_generation: u32,
    pub status: gtk::Label,
    pub progress: gtk::ProgressBar,
    pub pointer: (f64, f64),
    pub welcome: Option<webkit::WebView>,
    pub css: gtk::CssProvider,
    pub monitors: Vec<gio::FileMonitor>,
    // Addresses that just failed: their error page isn't a visit.
    pub failed: Vec<String>,
}

pub struct FindBar {
    pub revealer: gtk::Revealer,
    pub entry: gtk::SearchEntry,
    pub count: gtk::Label,
}

pub struct Shared {
    pub state: RefCell<State>,
    sync_pending: Cell<bool>,
    save_pending: Cell<bool>,
}

pub type Browser = Rc<Shared>;

fn upgrade(weak: &Weak<Shared>) -> Option<Browser> {
    weak.upgrade()
}

// Runs once the state is free: signal handlers can fire while it is borrowed.
fn later(b: &Browser, f: impl FnOnce(&Browser) + 'static) {
    let weak = Rc::downgrade(b);
    glib::idle_add_local_once(move || {
        if let Some(b) = weak.upgrade() {
            f(&b)
        }
    });
}

pub fn debug(text: &str) {
    if std::env::var_os("ASHA_DEBUG").is_some() {
        eprintln!("asha: {text}");
    }
}

pub fn theme_of(s: &State) -> theme::Theme {
    theme::named(s.settings.string(settings::THEME).as_deref())
}

fn rgba(rgb: theme::Rgb) -> gdk::RGBA {
    gdk::RGBA::new(rgb.0 as f32 / 255.0, rgb.1 as f32 / 255.0, rgb.2 as f32 / 255.0, 1.0)
}

pub fn build(app: &gtk::Application) -> Browser {
    settings::ensure_folders();
    let settings = settings::Settings::load();
    let session = make_session();
    let window = gtk::ApplicationWindow::builder().application(app).title("Asha").default_width(1280).default_height(820).build();
    window.set_icon_name(Some(crate::APP_ID));

    let chrome_content = webkit::UserContentManager::new();
    chrome_content.register_script_message_handler("ashaChrome", None);
    chrome_content.add_script(&webkit::UserScript::new(
        assets::CHROME_JS,
        webkit::UserContentInjectedFrames::TopFrame,
        webkit::UserScriptInjectionTime::End,
        &[],
        &[],
    ));
    let chrome = webkit::WebView::builder().user_content_manager(&chrome_content).network_session(&webkit::NetworkSession::new_ephemeral()).build();
    if let Some(s) = WebViewExt::settings(&chrome) {
        s.set_enable_developer_extras(std::env::var_os("ASHA_DEBUG_CHROME").is_some());
        s.set_javascript_can_open_windows_automatically(false);
    }
    chrome.set_hexpand(true);
    chrome.set_vexpand(true);

    let stack = gtk::Stack::new();
    stack.set_hexpand(true);
    stack.set_vexpand(true);
    stack.add_css_class("asha-pages");
    stack.set_overflow(gtk::Overflow::Hidden);

    let frame = gtk::Overlay::new();
    frame.set_child(Some(&stack));
    frame.set_margin_top(TOOLBAR_HEIGHT);
    frame.set_margin_start(SIDEBAR_WIDTH);
    let inset = settings.number(settings::INSET).unwrap_or(6.0).clamp(4.0, 14.0) as i32;
    frame.set_margin_end(inset);
    frame.set_margin_bottom(inset);
    frame.add_css_class("asha-frame");

    let progress = gtk::ProgressBar::new();
    progress.add_css_class("osd");
    progress.add_css_class("asha-progress");
    progress.set_valign(gtk::Align::Start);
    progress.set_visible(false);
    progress.set_can_target(false);
    frame.add_overlay(&progress);

    let status = gtk::Label::new(None);
    status.add_css_class("asha-status");
    status.set_halign(gtk::Align::Start);
    status.set_valign(gtk::Align::End);
    status.set_ellipsize(gtk::pango::EllipsizeMode::Middle);
    status.set_max_width_chars(80);
    status.set_visible(false);
    status.set_can_target(false);
    frame.add_overlay(&status);

    let toast = gtk::Label::new(None);
    toast.add_css_class("asha-toast");
    toast.set_halign(gtk::Align::Center);
    toast.set_valign(gtk::Align::End);
    toast.set_margin_bottom(18);
    toast.set_visible(false);
    toast.set_wrap(true);
    toast.set_can_target(false);
    frame.add_overlay(&toast);

    let find = make_find_bar();
    frame.add_overlay(&find.revealer);

    let root = gtk::Overlay::new();
    root.set_child(Some(&chrome));
    root.add_overlay(&frame);
    window.set_child(Some(&root));

    let css = gtk::CssProvider::new();
    gtk::style_context_add_provider_for_display(&gtk::prelude::WidgetExt::display(&window), &css, gtk::STYLE_PROVIDER_PRIORITY_APPLICATION);

    let sidebar_visible = settings.bool(settings::SIDEBAR, true);
    let b: Browser = Rc::new(Shared {
        state: RefCell::new(State {
            window: window.clone(),
            chrome: chrome.clone(),
            stack,
            frame,
            session,
            ad_filter: None,
            https_filter: None,
            tabs: Vec::new(),
            active: None,
            closed: Vec::new(),
            settings,
            history: store::History::load(),
            bookmarks: store::Bookmarks::load(),
            scripts: userscripts::load(),
            chrome_loaded: false,
            sidebar_visible,
            fullscreen: false,
            find,
            toast,
            toast_generation: 0,
            status,
            progress,
            pointer: (0.0, 0.0),
            welcome: None,
            css,
            monitors: Vec::new(),
            failed: Vec::new(),
        }),
        sync_pending: Cell::new(false),
        save_pending: Cell::new(false),
    });

    register_internal_scheme(&b);
    wire_chrome(&b, &chrome_content);
    wire_find(&b);
    wire_keys(&b);
    wire_actions(&b);
    wire_downloads(&b);
    watch_user_folder(&b);
    apply_theme(&b);
    layout(&b);

    let weak = Rc::downgrade(&b);
    window.connect_close_request(move |_| {
        if let Some(b) = upgrade(&weak) {
            save_session_now(&b);
        }
        glib::Propagation::Proceed
    });

    chrome.load_html(assets::CHROME_HTML, Some("asha-chrome://interface/"));
    restore_session(&b);
    crate::blocker::start(&b);
    update_https_filter(&b);
    if !b.state.borrow().settings.bool(settings::WELCOMED, false) {
        crate::welcome::show(&b);
    }
    window.present();
    b
}

fn make_session() -> webkit::NetworkSession {
    let data = settings::data_folder().join("web");
    let cache = std::env::var_os("XDG_CACHE_HOME").map(PathBuf::from).unwrap_or_else(|| settings::home().join(".cache")).join("asha-browser");
    let session = webkit::NetworkSession::new(data.to_str(), cache.to_str());
    session.set_itp_enabled(true);
    session.set_persistent_credential_storage_enabled(true);
    if let Some(cookies) = session.cookie_manager() {
        cookies.set_accept_policy(webkit::CookieAcceptPolicy::NoThirdParty);
        let jar = data.join("cookies.sqlite");
        cookies.set_persistent_storage(jar.to_str().unwrap_or_default(), webkit::CookiePersistentStorage::Sqlite);
    }
    if let Some(manager) = session.website_data_manager() {
        manager.set_favicons_enabled(true);
    }
    session
}

fn make_find_bar() -> FindBar {
    let entry = gtk::SearchEntry::new();
    entry.set_placeholder_text(Some("Find on page"));
    entry.set_width_chars(24);
    let count = gtk::Label::new(None);
    count.add_css_class("dim-label");
    let previous = gtk::Button::from_icon_name("go-up-symbolic");
    previous.set_action_name(Some("win.find-previous"));
    previous.set_tooltip_text(Some("Previous (Shift+Ctrl+G)"));
    let next = gtk::Button::from_icon_name("go-down-symbolic");
    next.set_action_name(Some("win.find-next"));
    next.set_tooltip_text(Some("Next (Ctrl+G)"));
    let close = gtk::Button::from_icon_name("window-close-symbolic");
    close.set_action_name(Some("win.find-close"));
    let bar = gtk::Box::new(gtk::Orientation::Horizontal, 6);
    bar.add_css_class("asha-find");
    for widget in [entry.upcast_ref::<gtk::Widget>(), count.upcast_ref(), previous.upcast_ref(), next.upcast_ref(), close.upcast_ref()] {
        bar.append(widget);
    }
    let revealer = gtk::Revealer::new();
    revealer.set_transition_type(gtk::RevealerTransitionType::SlideDown);
    revealer.set_halign(gtk::Align::End);
    revealer.set_valign(gtk::Align::Start);
    revealer.set_margin_end(12);
    revealer.set_margin_top(10);
    revealer.set_child(Some(&bar));
    FindBar { revealer, entry, count }
}

// ---- Theme and layout

pub fn apply_theme(b: &Browser) {
    let s = b.state.borrow();
    let t = theme_of(&s);
    let css = format!(
        "window.asha, window.asha > * {{ background: {bg}; }}
         .asha-pages {{ border-radius: 12px; background: {surface}; }}
         progressbar.asha-progress > trough > progress {{ background: {accent}; border-color: {accent}; }}
         progressbar.asha-progress > trough {{ background: transparent; border: none; }}
         .asha-status {{ background: {surface}; color: {secondary}; border: 1px solid {line}; border-radius: 0 8px 0 12px; padding: 3px 9px; font-size: 12px; }}
         .asha-toast {{ background: {surface}; color: {text}; border: 1px solid {line}; border-radius: 12px; padding: 9px 16px; }}
         .asha-find {{ background: {surface}; color: {text}; border: 1px solid {line}; border-radius: 12px; padding: 6px; }}
         .asha-palette, .asha-palette list, .asha-palette row {{ background: {surface}; color: {text}; }}
         .asha-palette row:selected {{ background: {line}; }}",
        bg = t.background.hex_string(),
        surface = t.surface.hex_string(),
        accent = t.accent.hex_string(),
        text = t.text.hex_string(),
        secondary = t.secondary.hex_string(),
        line = t.accent.css(0.3),
    );
    s.css.load_from_string(&css);
    s.window.add_css_class("asha");
    s.chrome.set_background_color(&rgba(t.background));
    if let Some(settings) = gtk::Settings::default() {
        settings.set_gtk_application_prefer_dark_theme(!t.light);
    }
    drop(s);
    push_styles(b);
    schedule_sync(b);
}

pub fn layout(b: &Browser) {
    let s = b.state.borrow();
    let inset = s.settings.number(settings::INSET).unwrap_or(6.0).clamp(4.0, 14.0) as i32;
    if s.fullscreen {
        s.frame.set_margin_top(0);
        s.frame.set_margin_start(0);
        s.frame.set_margin_end(0);
        s.frame.set_margin_bottom(0);
        s.stack.remove_css_class("asha-pages");
    } else {
        s.frame.set_margin_top(TOOLBAR_HEIGHT);
        s.frame.set_margin_start(if s.sidebar_visible { SIDEBAR_WIDTH } else { inset });
        s.frame.set_margin_end(inset);
        s.frame.set_margin_bottom(inset);
        s.stack.add_css_class("asha-pages");
    }
    s.chrome.set_visible(!s.fullscreen);
}

// chrome.css, then what Linux needs on top (no traffic lights, no glass), then the
// person's own ~/Asha/chrome.css, which wins.
fn push_styles(b: &Browser) {
    let s = b.state.borrow();
    if !s.chrome_loaded {
        return;
    }
    let own = std::fs::read_to_string(settings::user_folder().join("chrome.css")).unwrap_or_default();
    let sheet = format!("{}\n{}\n{}", assets::CHROME_CSS, assets::CHROME_LINUX_CSS, own);
    let script = format!("window.ashaChrome.setStyles({}, {});", pages::script_json(&json!(icons::stylesheet())), pages::script_json(&json!(sheet)));
    s.chrome.evaluate_javascript(&script, None, None, None::<&gio::Cancellable>, |_| {});
}

// ---- The interface

pub fn schedule_sync(b: &Browser) {
    if b.sync_pending.replace(true) {
        return;
    }
    let weak = Rc::downgrade(b);
    glib::idle_add_local_once(move || {
        if let Some(b) = weak.upgrade() {
            b.sync_pending.set(false);
            sync(&b);
        }
    });
}

fn active_tab(s: &State) -> Option<&Tab> {
    let id = s.active.as_ref()?;
    s.tabs.iter().find(|t| &t.id == id)
}

fn sync(b: &Browser) {
    let Ok(s) = b.state.try_borrow() else { return schedule_sync(b) };
    if !s.chrome_loaded {
        return;
    }
    let t = theme_of(&s);
    let tab = active_tab(&s);
    let current = tab.map(Tab::address).unwrap_or_default();
    let is_web = matches!(address::surface(&current), Some(address::Surface::Web)) && current.starts_with("http");
    let reader_on = tab.is_some_and(|t| t.reader.is_some());
    let loaded = tab.is_some_and(|t| t.pending.is_none());
    let bookmarked = s.bookmarks.find(&current).is_some();
    let blocking_on = s.settings.blocks(&current);
    let tabs: Vec<Value> = s
        .tabs
        .iter()
        .map(|tab| {
            let address = tab.address();
            let mut row = json!({
                "id": tab.id,
                "title": tab.title(),
                "detail": address::detail(&address),
                "active": Some(&tab.id) == s.active.as_ref(),
                "symbol": if address.starts_with("browser:") || address.is_empty() { "home" } else { "web" },
                "nested": false,
            });
            if let Some(icon) = &tab.icon {
                row["icon"] = json!(icon);
            }
            row
        })
        .collect();
    let bookmarks: Vec<Value> = s
        .bookmarks
        .items
        .iter()
        .take(30)
        .map(|b| {
            let mut row = json!({ "id": b.id, "title": b.title, "url": b.url });
            if let Some(icon) = &b.icon {
                row["icon"] = json!(icon);
            }
            row
        })
        .collect();
    let can_back = tab.is_some_and(|t| t.view.can_go_back());
    let can_forward = tab.is_some_and(|t| t.view.can_go_forward());
    let snapshot = json!({
        "address": address::display(&current),
        "url": if current == address::HOME { String::new() } else { current.clone() },
        "enabled": { "back": can_back, "forward": can_forward, "reload": tab.is_some() },
        "reader": { "enabled": is_web && loaded, "tip": if reader_on { "Leave Reader (Ctrl+Shift+R)" } else { "Reader Mode (Ctrl+Shift+R)" }, "on": reader_on },
        "sidebarVisible": s.sidebar_visible,
        "sidebarWidth": SIDEBAR_WIDTH,
        "tabSize": s.settings.string(settings::TAB_SIZE).unwrap_or_else(|| "large".into()),
        "toolbarVisible": true,
        "chat": { "available": false, "open": false, "split": false, "height": 0 },
        "placeholder": "Address or search",
        "addressTools": { "expanded": s.settings.bool(settings::TOOLS, true), "tip": "Show or Hide Page Tools" },
        "translation": { "available": false, "enabled": false, "on": false, "tip": "" },
        "shield": { "enabled": is_web && s.settings.bool(settings::BLOCKING, true), "on": blocking_on,
                    "tip": if blocking_on { "Ads are blocked here. Click to allow them on this site" } else { "Ads are allowed here. Click to block them" } },
        "star": { "enabled": is_web || current.starts_with("file:"), "on": bookmarked },
        "bookmarksCollapsed": s.settings.bool(settings::BOOKMARKS_COLLAPSED, false),
        "bookmarks": bookmarks,
        "inset": s.settings.number(settings::INSET).unwrap_or(6.0).clamp(4.0, 14.0),
        "titlebarOffset": 0,
        "theme": t.chrome(),
        "tabs": tabs,
    });
    let title = tab.map(Tab::title).unwrap_or_default();
    s.window.set_title(Some(&if title.is_empty() { "Asha".to_string() } else { format!("{title} — Asha") }));
    let script = format!("window.ashaChrome.update({});", pages::script_json(&snapshot));
    s.chrome.evaluate_javascript(&script, None, None, None::<&gio::Cancellable>, |_| {});
}

fn wire_chrome(b: &Browser, content: &webkit::UserContentManager) {
    let weak = Rc::downgrade(b);
    content.connect_script_message_received(Some("ashaChrome"), move |_, value| {
        let Some(b) = upgrade(&weak) else { return };
        let Some(text) = value.to_json(0) else { return };
        let Ok(body) = serde_json::from_str::<Value>(&text) else { return };
        let b2 = b.clone();
        later(&b, move |_| chrome_message(&b2, body));
    });
    let chrome = b.state.borrow().chrome.clone();
    let weak = Rc::downgrade(b);
    chrome.connect_load_changed(move |_, event| {
        if event != webkit::LoadEvent::Finished {
            return;
        }
        let Some(b) = upgrade(&weak) else { return };
        b.state.borrow_mut().chrome_loaded = true;
        push_styles(&b);
        schedule_sync(&b);
    });
    // The interface opens nothing itself.
    chrome.connect_decide_policy(|_, decision, kind| {
        if kind == webkit::PolicyDecisionType::Response {
            return false;
        }
        if let Some(navigation) = decision.downcast_ref::<webkit::NavigationPolicyDecision>() {
            let first = navigation.navigation_action().map(|a| a.navigation_type() == webkit::NavigationType::Other).unwrap_or(false);
            let uri = navigation.navigation_action().and_then(|a| a.request()).and_then(|r| r.uri()).unwrap_or_default();
            if first && uri.starts_with("asha-chrome:") {
                return false;
            }
        }
        decision.ignore();
        true
    });
    chrome.connect_context_menu(|_, _, _| true);
    let motion = gtk::EventControllerMotion::new();
    let weak = Rc::downgrade(b);
    motion.connect_motion(move |_, x, y| {
        if let Some(b) = upgrade(&weak) {
            if let Ok(mut s) = b.state.try_borrow_mut() {
                s.pointer = (x, y);
            }
        }
    });
    chrome.add_controller(motion);
}

fn chrome_message(b: &Browser, body: Value) {
    if let Some(event) = body.get("event").and_then(Value::as_str) {
        if event == "ready" {
            schedule_sync(b);
        }
        return;
    }
    let Some(command) = body.get("command").and_then(Value::as_str) else { return };
    let id = body.get("id").and_then(Value::as_str).map(str::to_string);
    let value = body.get("value").and_then(Value::as_str).map(str::to_string);
    match command {
        "back" => go_back(b),
        "forward" => go_forward(b),
        "reload" => reload(b, false),
        "toggleSidebar" => toggle_sidebar(b),
        "settings" => open_internal(b, "browser://settings"),
        "toggleReader" => toggle_reader(b),
        "newTab" => new_tab(b, address::HOME, true, None),
        "toggleBookmark" => toggle_bookmark(b),
        "toggleSiteBlocking" => toggle_site_blocking(b),
        "toggleAddressTools" => flip_setting(b, settings::TOOLS, true),
        "toggleBookmarksSection" => flip_setting(b, settings::BOOKMARKS_COLLAPSED, false),
        "selectTab" => {
            if let Some(id) = id {
                select_tab(b, &id)
            }
        }
        "closeTab" => {
            if let Some(id) = id {
                close_tab(b, &id)
            }
        }
        "openBookmark" => {
            let url = id.and_then(|id| b.state.borrow().bookmarks.items.iter().find(|m| m.id == id).map(|m| m.url.clone()));
            if let Some(url) = url {
                navigate(b, &url)
            }
        }
        "tabMenu" => {
            if let Some(id) = id {
                show_menu(b, "tab", &id)
            }
        }
        "bookmarkMenu" => {
            if let Some(id) = id {
                show_menu(b, "bookmark", &id)
            }
        }
        "typing" => typed(b, value.unwrap_or_default()),
        "address" => {
            if let Some(url) = value.and_then(|v| address::normalized(&v)) {
                navigate(b, &url);
                focus_page(b);
            }
        }
        _ => {}
    }
}

fn flip_setting(b: &Browser, key: &str, default: bool) {
    {
        let mut s = b.state.borrow_mut();
        let value = !s.settings.bool(key, default);
        s.settings.set(key, json!(value));
    }
    schedule_sync(b);
}

// The pigeon on a new tab spells what is being typed, with the rest of an address
// from history shown dim after it.
fn typed(b: &Browser, text: String) {
    let s = b.state.borrow();
    let Some(tab) = active_tab(&s) else { return };
    if tab.address() != address::HOME {
        return;
    }
    let rest = s.history.complete(&text).and_then(|host| host.get(text.trim().len()..).map(str::to_string)).unwrap_or_default();
    let script = format!("self.asha?.type({})", pages::script_json(&json!({ "text": text, "rest": rest })));
    tab.view.evaluate_javascript(&script, None, None, None::<&gio::Cancellable>, |_| {});
}

pub fn focus_address(b: &Browser) {
    let chrome = b.state.borrow().chrome.clone();
    chrome.grab_focus();
    chrome.evaluate_javascript("window.ashaChrome.focusAddress()", None, None, None::<&gio::Cancellable>, |_| {});
}

fn toggle_address(b: &Browser) {
    let chrome = b.state.borrow().chrome.clone();
    let weak = Rc::downgrade(b);
    chrome.evaluate_javascript("window.ashaChrome.leaveAddress()", None, None, None::<&gio::Cancellable>, move |result| {
        let Some(b) = upgrade(&weak) else { return };
        let left = result.map(|v| v.to_boolean()).unwrap_or(false);
        if left { focus_page(&b) } else { focus_address(&b) }
    });
}

pub fn focus_page(b: &Browser) {
    let s = b.state.borrow();
    if let Some(tab) = active_tab(&s) {
        let view = tab.reader.clone().unwrap_or_else(|| tab.view.clone());
        drop(s);
        view.grab_focus();
    }
}

// ---- Tabs

fn page_settings() -> webkit::Settings {
    let s = webkit::Settings::new();
    s.set_enable_developer_extras(true);
    s.set_javascript_can_open_windows_automatically(false);
    s.set_enable_back_forward_navigation_gestures(true);
    s.set_enable_smooth_scrolling(true);
    s.set_enable_webgl(true);
    s.set_enable_media_stream(true);
    s.set_enable_webrtc(true);
    s.set_enable_encrypted_media(true);
    s.set_user_agent_with_application_details(Some("Asha"), Some(env!("CARGO_PKG_VERSION")));
    s
}

fn make_tab(b: &Browser, related: Option<&webkit::WebView>) -> Tab {
    let id = store::new_id();
    let content = webkit::UserContentManager::new();
    content.register_script_message_handler("asha", None);
    content.register_script_message_handler("ashaPage", None);
    let view = {
        let s = b.state.borrow();
        let builder = webkit::WebView::builder().user_content_manager(&content).settings(&page_settings());
        let builder = match related {
            Some(parent) => builder.related_view(parent),
            None => builder.network_session(&s.session),
        };
        builder.build()
    };
    fill_content(&b.state.borrow(), &content);
    wire_tab(b, &id, &view, &content);
    Tab { id, view, content, pending: None, icon: None, reader: None, blocking: None }
}

// Scripts every tab gets: the keyboard labels (F), the focus guard, Global Privacy
// Control, and the person's own page scripts.
fn fill_content(s: &State, content: &webkit::UserContentManager) {
    content.remove_all_scripts();
    let start = webkit::UserScriptInjectionTime::Start;
    let top = webkit::UserContentInjectedFrames::TopFrame;
    for source in [assets::HINTS_JS, assets::FOCUS_GUARD_JS, assets::GPC_JS] {
        content.add_script(&webkit::UserScript::new(source, top, start, &[], &[]));
    }
    for script in &s.scripts {
        let time = if script.at_start { start } else { webkit::UserScriptInjectionTime::End };
        content.add_script(&webkit::UserScript::new(&script.source, top, time, &[], &[]));
    }
    if let Some(filter) = &s.https_filter {
        content.add_filter(filter);
    }
}

// A site the person allowed gets no ad filter; every other page gets it.
fn apply_blocking(s: &mut State, index: usize, target: &str) {
    let wants = s.settings.blocks(target) && address::surface(target) == Some(address::Surface::Web);
    let Some(filter) = s.ad_filter.clone() else { return };
    let tab = &mut s.tabs[index];
    if tab.blocking == Some(wants) {
        return;
    }
    if wants { tab.content.add_filter(&filter) } else { tab.content.remove_filter(&filter) }
    tab.blocking = Some(wants);
}

pub fn ad_filter_ready(b: &Browser, filter: webkit::UserContentFilter) {
    let mut reload = Vec::new();
    {
        let mut s = b.state.borrow_mut();
        s.ad_filter = Some(filter);
        for index in 0..s.tabs.len() {
            let target = s.tabs[index].address();
            apply_blocking(&mut s, index, &target);
            // Pages that opened while the rules compiled raced them.
            if s.tabs[index].blocking == Some(true) && s.tabs[index].pending.is_none() {
                reload.push(s.tabs[index].view.clone());
            }
        }
    }
    for view in reload {
        view.reload();
    }
}

pub fn update_https_filter(b: &Browser) {
    let wants = b.state.borrow().settings.bool(settings::HTTPS_ONLY, false);
    if !wants {
        let mut s = b.state.borrow_mut();
        if let Some(filter) = s.https_filter.take() {
            for tab in &s.tabs {
                tab.content.remove_filter(&filter);
            }
        }
        return;
    }
    let weak = Rc::downgrade(b);
    crate::blocker::compile_https_only(move |filter| {
        let Some(b) = upgrade(&weak) else { return };
        let mut s = b.state.borrow_mut();
        for tab in &s.tabs {
            tab.content.add_filter(&filter);
        }
        s.https_filter = Some(filter);
    });
}

fn index_of(s: &State, id: &str) -> Option<usize> {
    s.tabs.iter().position(|t| t.id == id)
}

pub fn new_tab(b: &Browser, url: &str, select: bool, after: Option<&str>) {
    let tab = make_tab(b, None);
    let id = tab.id.clone();
    let view = tab.view.clone();
    {
        let mut s = b.state.borrow_mut();
        s.stack.add_named(&tab.view, Some(&id));
        let position = after.or(s.active.as_deref()).and_then(|a| index_of(&s, a)).map(|i| i + 1).unwrap_or(s.tabs.len());
        s.tabs.insert(position, tab);
        let index = index_of(&s, &id).unwrap();
        apply_blocking(&mut s, index, url);
    }
    view.load_uri(url);
    if select {
        select_tab(b, &id);
        if url == address::HOME {
            focus_address(b);
        }
    }
    schedule_sync(b);
    schedule_save(b);
}

// A page's window.open or target=_blank: a tab next to it that keeps window.opener,
// so sign-in popups can report back.
fn opened_by(b: &Browser, parent: &webkit::WebView, parent_id: &str) -> webkit::WebView {
    let tab = make_tab(b, Some(parent));
    let id = tab.id.clone();
    let view = tab.view.clone();
    {
        let mut s = b.state.borrow_mut();
        s.stack.add_named(&tab.view, Some(&id));
        let position = index_of(&s, parent_id).map(|i| i + 1).unwrap_or(s.tabs.len());
        s.tabs.insert(position, tab);
        let index = index_of(&s, &id).unwrap();
        let parent_address = s.tabs.get(position.saturating_sub(1)).map(Tab::address).unwrap_or_default();
        apply_blocking(&mut s, index, &parent_address);
    }
    let weak = Rc::downgrade(b);
    let shown = id.clone();
    view.connect_ready_to_show(move |_| {
        if let Some(b) = upgrade(&weak) {
            select_tab(&b, &shown);
        }
    });
    schedule_sync(b);
    view
}

pub fn select_tab(b: &Browser, id: &str) {
    let (view, pending) = {
        let mut s = b.state.borrow_mut();
        let Some(index) = index_of(&s, id) else { return };
        s.active = Some(id.to_string());
        let pending = s.tabs[index].pending.take();
        if let Some((url, _)) = &pending {
            apply_blocking(&mut s, index, url);
        }
        let tab = &s.tabs[index];
        let shown = tab.reader.clone().unwrap_or_else(|| tab.view.clone());
        s.stack.set_visible_child(&shown);
        s.find.revealer.set_reveal_child(false);
        (tab.view.clone(), pending)
    };
    if let Some((url, _)) = pending {
        view.load_uri(&url);
    }
    update_progress(b);
    schedule_sync(b);
    schedule_save(b);
}

pub fn close_tab(b: &Browser, id: &str) {
    let (removed, next) = {
        let mut s = b.state.borrow_mut();
        let Some(index) = index_of(&s, id) else { return };
        let tab = s.tabs.remove(index);
        let address = tab.address();
        if !address.is_empty() && address != address::HOME {
            s.closed.push(address);
        }
        s.stack.remove(&tab.view);
        if let Some(reader) = &tab.reader {
            s.stack.remove(reader);
        }
        let next = if s.active.as_deref() == Some(id) {
            s.tabs.get(index).or_else(|| s.tabs.get(index.wrapping_sub(1))).or_else(|| s.tabs.last()).map(|t| t.id.clone())
        } else {
            s.active.clone()
        };
        if s.active.as_deref() == Some(id) {
            s.active = None;
        }
        (tab, next)
    };
    removed.view.try_close();
    match next {
        Some(next) => select_tab(b, &next),
        None => new_tab(b, address::HOME, true, None),
    }
    schedule_sync(b);
    schedule_save(b);
}

fn reopen_tab(b: &Browser) {
    let url = b.state.borrow_mut().closed.pop();
    if let Some(url) = url {
        new_tab(b, &url, true, None);
    }
}

fn adjacent_tab(b: &Browser, offset: isize) {
    let id = {
        let s = b.state.borrow();
        let count = s.tabs.len() as isize;
        if count == 0 {
            return;
        }
        let index = s.active.as_deref().and_then(|a| index_of(&s, a)).unwrap_or(0) as isize;
        s.tabs[((index + offset).rem_euclid(count)) as usize].id.clone()
    };
    select_tab(b, &id);
}

// Ctrl+N picks a tab by position; Ctrl+9 is always the last one.
pub fn tab_index_for_shortcut(number: usize, count: usize) -> Option<usize> {
    if count == 0 || !(1..=9).contains(&number) {
        return None;
    }
    Some(if number == 9 || number > count { count - 1 } else { number - 1 })
}

fn numbered_tab(b: &Browser, number: usize) {
    let id = {
        let s = b.state.borrow();
        tab_index_for_shortcut(number, s.tabs.len()).map(|i| s.tabs[i].id.clone())
    };
    if let Some(id) = id {
        select_tab(b, &id);
    }
}

fn active_view(b: &Browser) -> Option<webkit::WebView> {
    let s = b.state.borrow();
    active_tab(&s).map(|t| t.view.clone())
}

pub fn navigate(b: &Browser, url: &str) {
    let view = {
        let mut s = b.state.borrow_mut();
        let Some(id) = s.active.clone() else { return };
        let Some(index) = index_of(&s, &id) else { return };
        s.tabs[index].pending = None;
        apply_blocking(&mut s, index, url);
        s.tabs[index].view.clone()
    };
    leave_reader(b);
    view.load_uri(url);
}

fn open_internal(b: &Browser, url: &str) {
    let existing = b.state.borrow().tabs.iter().find(|t| t.address().starts_with(url)).map(|t| t.id.clone());
    match existing {
        Some(id) => {
            select_tab(b, &id);
            if let Some(view) = active_view(b) {
                view.reload();
            }
        }
        None => {
            let current = b.state.borrow().tabs.iter().find(|t| Some(&t.id) == b.state.borrow().active.as_ref()).map(Tab::address);
            if current.as_deref() == Some(address::HOME) { navigate(b, url) } else { new_tab(b, url, true, None) }
        }
    }
}

fn go_back(b: &Browser) {
    if leave_reader(b) {
        return;
    }
    if let Some(view) = active_view(b) {
        view.go_back();
    }
}

fn go_forward(b: &Browser) {
    if let Some(view) = active_view(b) {
        view.go_forward();
    }
}

fn reload(b: &Browser, bypass: bool) {
    let Some(view) = active_view(b) else { return };
    if view.is_loading() && !bypass {
        view.stop_loading();
    } else if bypass {
        view.reload_bypass_cache();
    } else {
        view.reload();
    }
}

fn toggle_sidebar(b: &Browser) {
    {
        let mut s = b.state.borrow_mut();
        s.sidebar_visible = !s.sidebar_visible;
        let visible = s.sidebar_visible;
        s.settings.set(settings::SIDEBAR, json!(visible));
    }
    layout(b);
    schedule_sync(b);
}

fn toggle_bookmark(b: &Browser) {
    {
        let mut s = b.state.borrow_mut();
        let Some((url, title, icon)) = active_tab(&s).map(|t| (t.address(), t.title(), t.icon.clone())) else { return };
        if url.is_empty() || url.starts_with("browser:") {
            return;
        }
        s.bookmarks.toggle(&url, &title, icon);
    }
    schedule_sync(b);
}

fn toggle_site_blocking(b: &Browser) {
    let view = {
        let mut s = b.state.borrow_mut();
        let Some(url) = active_tab(&s).map(Tab::address) else { return };
        let Some(host) = address::host(&url) else { return };
        let allowed = s.settings.is_allowed(&host);
        s.settings.set_allowed(&host, !allowed);
        let index = s.active.clone().and_then(|a| index_of(&s, &a)).unwrap();
        apply_blocking(&mut s, index, &url);
        s.tabs[index].view.clone()
    };
    view.reload();
    schedule_sync(b);
}

// ---- Reader

pub fn leave_reader(b: &Browser) -> bool {
    let mut s = b.state.borrow_mut();
    let Some(index) = s.active.clone().and_then(|a| index_of(&s, &a)) else { return false };
    let Some(reader) = s.tabs[index].reader.take() else { return false };
    let view = s.tabs[index].view.clone();
    s.stack.set_visible_child(&view);
    s.stack.remove(&reader);
    drop(s);
    schedule_sync(b);
    true
}

fn toggle_reader(b: &Browser) {
    if leave_reader(b) {
        return;
    }
    let Some((view, id)) = ({
        let s = b.state.borrow();
        active_tab(&s).map(|t| (t.view.clone(), t.id.clone()))
    }) else {
        return;
    };
    debug(&format!("reader: extracting from {}", view.uri().unwrap_or_default()));
    // Readability and the article step run as one function in their own world, so the
    // page's scripts can't interfere, as on the Mac.
    let body = format!("{}\n{}", assets::READABILITY_JS, assets::ARTICLE_JS);
    let weak = Rc::downgrade(b);
    view.call_async_javascript_function(&body, None, Some(READER_WORLD), Some("asha://reader/article.js"), None::<&gio::Cancellable>, move |result| {
        let Some(b) = upgrade(&weak) else { return };
        debug(&format!("reader: article: {:?}", result.as_ref().map(|v| v.to_str().len()).map_err(|e| e.to_string())));
        let article = result.ok().map(|v| v.to_str().to_string()).filter(|t| !t.is_empty()).and_then(|t| serde_json::from_str::<Value>(&t).ok());
        match article {
            Some(article) => show_reader(&b, &id, &article),
            None => toast(&b, "This page has no article to read."),
        }
    });
}

fn show_reader(b: &Browser, id: &str, article: &Value) {
    let html = pages::reader(&theme_of(&b.state.borrow()), article);
    let base = article.get("url").and_then(Value::as_str).unwrap_or("about:blank").to_string();
    let reader = {
        let s = b.state.borrow();
        let settings = webkit::Settings::new();
        settings.set_enable_javascript(false);
        settings.set_enable_developer_extras(true);
        webkit::WebView::builder().network_session(&s.session).settings(&settings).build()
    };
    let weak = Rc::downgrade(b);
    // Links in the article open in the tab itself, and the reading page closes.
    reader.connect_decide_policy(move |_, decision, kind| {
        let Some(navigation) = decision.downcast_ref::<webkit::NavigationPolicyDecision>() else { return false };
        let Some(action) = navigation.navigation_action() else { return false };
        if kind == webkit::PolicyDecisionType::NavigationAction && action.navigation_type() == webkit::NavigationType::Other {
            return false;
        }
        let uri = action.request().and_then(|r| r.uri()).map(|u| u.to_string()).unwrap_or_default();
        decision.ignore();
        if let Some(b) = upgrade(&weak) {
            if uri.starts_with("http") {
                later(&b, move |b| navigate(b, &uri));
            }
        }
        true
    });
    reader.set_background_color(&rgba(theme_of(&b.state.borrow()).background));
    reader.load_html(&html, Some(&base));
    {
        let mut s = b.state.borrow_mut();
        let Some(index) = index_of(&s, id) else { return };
        s.stack.add_named(&reader, Some(&format!("{id}-reader")));
        s.tabs[index].reader = Some(reader.clone());
        if s.active.as_deref() == Some(id) {
            s.stack.set_visible_child(&reader);
        }
    }
    reader.grab_focus();
    schedule_sync(b);
}

// ---- Page events

fn wire_tab(b: &Browser, id: &str, view: &webkit::WebView, content: &webkit::UserContentManager) {
    let weak = Rc::downgrade(b);
    let key = id.to_string();
    view.connect_decide_policy(move |view, decision, kind| {
        let Some(b) = upgrade(&weak) else { return false };
        decide(&b, &key, view, decision, kind)
    });

    let weak = Rc::downgrade(b);
    let key = id.to_string();
    view.connect_create(move |view, _| {
        let b = upgrade(&weak)?;
        Some(opened_by(&b, view, &key).upcast())
    });

    let weak = Rc::downgrade(b);
    let key = id.to_string();
    view.connect_close(move |_| {
        if let Some(b) = upgrade(&weak) {
            let key = key.clone();
            later(&b, move |b| close_tab(b, &key));
        }
    });

    let weak = Rc::downgrade(b);
    let key = id.to_string();
    view.connect_load_changed(move |view, event| {
        let Some(b) = upgrade(&weak) else { return };
        if event == webkit::LoadEvent::Started {
            if let Ok(s) = b.state.try_borrow() {
                s.status.set_visible(false);
            }
        }
        if event == webkit::LoadEvent::Committed {
            let key = key.clone();
            later(&b, move |b| {
                let reading = b.state.borrow().active.as_deref() == Some(key.as_str());
                if reading {
                    leave_reader(b);
                }
            });
        }
        if event == webkit::LoadEvent::Finished {
            let url = view.uri().map(|u| u.to_string()).unwrap_or_default();
            let title = view.title().map(|t| t.to_string()).unwrap_or_default();
            if let Ok(mut s) = b.state.try_borrow_mut() {
                if let Some(index) = s.failed.iter().position(|f| *f == url) {
                    s.failed.remove(index);
                } else {
                    s.history.record(&url, &title);
                }
            }
        }
        update_progress(&b);
        schedule_sync(&b);
        schedule_save(&b);
    });

    for property in ["title", "uri", "is-loading"] {
        let weak = Rc::downgrade(b);
        view.connect_notify_local(Some(property), move |view, spec| {
            let Some(b) = upgrade(&weak) else { return };
            if spec.name() == "title" {
                let url = view.uri().map(|u| u.to_string()).unwrap_or_default();
                let title = view.title().map(|t| t.to_string()).unwrap_or_default();
                if let Ok(mut s) = b.state.try_borrow_mut() {
                    s.history.retitle(&url, &title);
                }
            }
            schedule_sync(&b);
        });
    }

    let weak = Rc::downgrade(b);
    view.connect_estimated_load_progress_notify(move |_| {
        if let Some(b) = upgrade(&weak) {
            update_progress(&b);
        }
    });

    let weak = Rc::downgrade(b);
    let key = id.to_string();
    view.connect_favicon_notify(move |view| {
        let Some(b) = upgrade(&weak) else { return };
        let icon = view.favicon().and_then(|texture| favicon_data_url(&texture));
        let key = key.clone();
        later(&b, move |b| {
            let mut s = b.state.borrow_mut();
            if let Some(index) = index_of(&s, &key) {
                s.tabs[index].icon = icon;
            }
            drop(s);
            schedule_sync(b);
        });
    });

    let weak = Rc::downgrade(b);
    view.connect_load_failed(move |view, _, failing, error| {
        let Some(b) = upgrade(&weak) else { return false };
        // Stopped by Asha itself, or turned into a download: nothing to show.
        if error.matches(webkit::NetworkError::Cancelled) || error.matches(webkit::PolicyError::FrameLoadInterruptedByPolicyChange) {
            return false;
        }
        let html = pages::error(&theme_of(&b.state.borrow()), failing, error.message());
        if let Ok(mut s) = b.state.try_borrow_mut() {
            s.failed.push(failing.to_string());
        }
        view.load_alternate_html(&html, failing, None);
        true
    });

    let weak = Rc::downgrade(b);
    view.connect_web_process_terminated(move |view, reason| {
        let Some(b) = upgrade(&weak) else { return };
        let failing = view.uri().map(|u| u.to_string()).unwrap_or_default();
        let message = if reason == webkit::WebProcessTerminationReason::ExceededMemoryLimit { "The page used too much memory and was stopped." } else { "The page stopped working." };
        let html = pages::error(&theme_of(&b.state.borrow()), &failing, message);
        view.load_alternate_html(&html, &failing, None);
    });

    let weak = Rc::downgrade(b);
    view.connect_mouse_target_changed(move |_, hit, _| {
        let Some(b) = upgrade(&weak) else { return };
        let Ok(s) = b.state.try_borrow() else { return };
        match hit.link_uri().filter(|_| hit.context_is_link()) {
            Some(link) => {
                s.status.set_text(&link);
                s.status.set_visible(true);
            }
            None => s.status.set_visible(false),
        }
    });

    let weak = Rc::downgrade(b);
    view.connect_permission_request(move |_, request| {
        let Some(b) = upgrade(&weak) else { return false };
        ask_permission(&b, request);
        true
    });

    let weak = Rc::downgrade(b);
    view.connect_enter_fullscreen(move |_| {
        if let Some(b) = upgrade(&weak) {
            b.state.borrow_mut().fullscreen = true;
            layout(&b);
        }
        false
    });
    let weak = Rc::downgrade(b);
    view.connect_leave_fullscreen(move |_| {
        if let Some(b) = upgrade(&weak) {
            b.state.borrow_mut().fullscreen = false;
            layout(&b);
        }
        false
    });

    let weak = Rc::downgrade(b);
    let key = id.to_string();
    content.connect_script_message_received(Some("asha"), move |_, value| {
        let Some(b) = upgrade(&weak) else { return };
        let Some(body) = value.to_json(0).and_then(|t| serde_json::from_str::<Value>(&t).ok()) else { return };
        let key = key.clone();
        later(&b, move |b| pigeon_message(b, &key, body));
    });
    let weak = Rc::downgrade(b);
    let key = id.to_string();
    content.connect_script_message_received(Some("ashaPage"), move |_, value| {
        let Some(b) = upgrade(&weak) else { return };
        let Some(body) = value.to_json(0).and_then(|t| serde_json::from_str::<Value>(&t).ok()) else { return };
        let key = key.clone();
        later(&b, move |b| crate::internal::page_message(b, &key, body));
    });
}

fn favicon_data_url(texture: &gdk::Texture) -> Option<String> {
    let bytes = texture.save_to_png_bytes();
    if bytes.len() > 200_000 {
        return None;
    }
    Some(format!("data:image/png;base64,{}", glib::base64_encode(&bytes)))
}

fn decide(b: &Browser, id: &str, view: &webkit::WebView, decision: &webkit::PolicyDecision, kind: webkit::PolicyDecisionType) -> bool {
    if kind == webkit::PolicyDecisionType::Response {
        let Some(response) = decision.downcast_ref::<webkit::ResponsePolicyDecision>() else { return false };
        if !response.is_mime_type_supported() && response.is_main_frame_main_resource() {
            decision.download();
            return true;
        }
        return false;
    }
    let Some(navigation) = decision.downcast_ref::<webkit::NavigationPolicyDecision>() else { return false };
    let Some(action) = navigation.navigation_action() else { return false };
    let uri = action.request().and_then(|r| r.uri()).map(|u| u.to_string()).unwrap_or_default();
    if kind == webkit::PolicyDecisionType::NewWindowAction {
        return false;
    }
    let current = view.uri().map(|u| u.to_string()).unwrap_or_default();
    let scheme = uri.split(':').next().unwrap_or("").to_lowercase();
    let link = action.navigation_type() == webkit::NavigationType::LinkClicked;
    // The middle button or Ctrl opens the link in a tab behind this one.
    let modifiers = gdk::ModifierType::from_bits_truncate(action.modifiers());
    if link && (action.mouse_button() == 2 || modifiers.contains(gdk::ModifierType::CONTROL_MASK)) && matches!(scheme.as_str(), "http" | "https") {
        decision.ignore();
        let key = id.to_string();
        later(b, move |b| new_tab(b, &uri, false, Some(&key)));
        return true;
    }
    match scheme.as_str() {
        // Asha's own pages open only from Asha: a website can't lead there.
        "browser" => {
            if !current.is_empty() && !current.starts_with("browser:") && action.navigation_type() != webkit::NavigationType::Other {
                decision.ignore();
                return true;
            }
        }
        "http" | "https" | "file" | "about" | "data" | "blob" => {}
        "javascript" => return false,
        _ => {
            // mailto:, tel:, magnet: and the like go to the system, and only on a click.
            decision.ignore();
            if action.is_user_gesture() {
                let window = b.state.borrow().window.clone();
                gtk::UriLauncher::new(&uri).launch(Some(&window), None::<&gio::Cancellable>, |_| {});
            }
            return true;
        }
    }
    let clean = b.state.borrow().settings.bool(settings::CLEAN_LINKS, true);
    if clean && matches!(action.navigation_type(), webkit::NavigationType::LinkClicked | webkit::NavigationType::Other) {
        if let Some(cleaned) = address::cleaned(&uri) {
            decision.ignore();
            let view = view.clone();
            glib::idle_add_local_once(move || view.load_uri(&cleaned));
            return true;
        }
    }
    if let Ok(mut s) = b.state.try_borrow_mut() {
        if let Some(index) = index_of(&s, id) {
            apply_blocking(&mut s, index, &uri);
        }
    }
    false
}

fn ask_permission(b: &Browser, request: &webkit::PermissionRequest) {
    let host = b.state.borrow().tabs.iter().find(|t| Some(&t.id) == b.state.borrow().active.as_ref()).map(|t| address::display(&t.address())).unwrap_or_default();
    let what = if request.is::<webkit::UserMediaPermissionRequest>() {
        "use your camera or microphone"
    } else if request.is::<webkit::GeolocationPermissionRequest>() {
        "know your location"
    } else if request.is::<webkit::NotificationPermissionRequest>() {
        "show notifications"
    } else if request.is::<webkit::ClipboardPermissionRequest>() {
        "read your clipboard"
    } else if request.is::<webkit::PointerLockPermissionRequest>() {
        "hide and capture the pointer"
    } else if request.is::<webkit::MediaKeySystemPermissionRequest>() {
        "play protected video"
    } else {
        request.deny();
        return;
    };
    let dialog = gtk::AlertDialog::builder()
        .message(format!("Allow {} to {what}?", if host.is_empty() { "this page".into() } else { host }))
        .buttons(["Don't Allow", "Allow"])
        .cancel_button(0)
        .default_button(1)
        .modal(true)
        .build();
    let window = b.state.borrow().window.clone();
    let request = request.clone();
    dialog.choose(Some(&window), None::<&gio::Cancellable>, move |choice| {
        if choice == Ok(1) { request.allow() } else { request.deny() }
    });
}

fn pigeon_message(b: &Browser, id: &str, body: Value) {
    let s = b.state.borrow();
    let Some(index) = index_of(&s, id) else { return };
    if !s.tabs[index].address().starts_with("browser://home") {
        return;
    }
    drop(s);
    if body.get("type").and_then(Value::as_str) == Some("focus") {
        focus_address(b);
    }
}

fn update_progress(b: &Browser) {
    let Ok(s) = b.state.try_borrow() else { return };
    let Some(tab) = active_tab(&s) else { return };
    let loading = tab.view.is_loading() && tab.address().starts_with("http");
    s.progress.set_visible(loading);
    s.progress.set_fraction(tab.view.estimated_load_progress().max(0.08));
}

pub fn toast(b: &Browser, text: &str) {
    let generation = {
        let mut s = b.state.borrow_mut();
        s.toast_generation += 1;
        s.toast.set_text(text);
        s.toast.set_visible(true);
        s.toast_generation
    };
    let weak = Rc::downgrade(b);
    glib::timeout_add_local_once(std::time::Duration::from_millis(3800), move || {
        if let Some(b) = upgrade(&weak) {
            let s = b.state.borrow();
            if s.toast_generation == generation {
                s.toast.set_visible(false);
            }
        }
    });
}

// ---- Find on page

fn wire_find(b: &Browser) {
    let (entry, count) = {
        let s = b.state.borrow();
        (s.find.entry.clone(), s.find.count.clone())
    };
    let weak = Rc::downgrade(b);
    entry.connect_search_changed(move |entry| {
        let Some(b) = upgrade(&weak) else { return };
        let Some(view) = active_view(&b) else { return };
        let Some(finder) = view.find_controller() else { return };
        let text = entry.text();
        if text.is_empty() {
            finder.search_finish();
            b.state.borrow().find.count.set_text("");
            return;
        }
        let options = (webkit::FindOptions::CASE_INSENSITIVE | webkit::FindOptions::WRAP_AROUND).bits();
        finder.count_matches(&text, options, 1000);
        finder.search(&text, options, 1000);
    });
    let weak = Rc::downgrade(b);
    entry.connect_activate(move |_| {
        if let Some(b) = upgrade(&weak) {
            find_step(&b, true);
        }
    });
    let weak = Rc::downgrade(b);
    entry.connect_stop_search(move |_| {
        if let Some(b) = upgrade(&weak) {
            close_find(&b);
        }
    });
    let _ = count;
}

fn show_find(b: &Browser) {
    let Some(view) = active_view(b) else { return };
    let (revealer, entry, count) = {
        let s = b.state.borrow();
        (s.find.revealer.clone(), s.find.entry.clone(), s.find.count.clone())
    };
    if let Some(finder) = view.find_controller() {
        let label = count.clone();
        finder.connect_counted_matches(move |_, n| label.set_text(&if n == 1 { "1 match".into() } else { format!("{n} matches") }));
        let label = count.clone();
        finder.connect_failed_to_find_text(move |_| label.set_text("Not found"));
    }
    revealer.set_reveal_child(true);
    entry.grab_focus();
    entry.select_region(0, -1);
}

fn find_step(b: &Browser, forward: bool) {
    let Some(view) = active_view(b) else { return };
    if let Some(finder) = view.find_controller() {
        if forward { finder.search_next() } else { finder.search_previous() }
    }
}

fn close_find(b: &Browser) {
    if let Some(view) = active_view(b) {
        if let Some(finder) = view.find_controller() {
            finder.search_finish();
        }
    }
    b.state.borrow().find.revealer.set_reveal_child(false);
    focus_page(b);
}

// ---- Keys and actions

pub const SHORTCUTS: &[(&str, &str, &str)] = &[
    ("new-tab", "New Tab", "Ctrl+T"),
    ("close-tab", "Close Tab", "Ctrl+W"),
    ("reopen-tab", "Reopen Closed Tab", "Ctrl+Shift+T"),
    ("address", "Address Bar", "Ctrl+L"),
    ("commands", "Every Command", "Ctrl+K"),
    ("reload", "Reload", "Ctrl+R"),
    ("reload-bypass", "Reload Without Cache", "Ctrl+Alt+R"),
    ("stop", "Stop", "Ctrl+."),
    ("back", "Back", "Alt+Left"),
    ("forward", "Forward", "Alt+Right"),
    ("home", "Home", "Ctrl+Shift+H"),
    ("reader", "Reader Mode", "Ctrl+Shift+R"),
    ("find", "Find on Page", "Ctrl+F"),
    ("find-next", "Find Next", "Ctrl+G"),
    ("find-previous", "Find Previous", "Ctrl+Shift+G"),
    ("bookmark", "Add or Remove Bookmark", "Ctrl+D"),
    ("bookmarks", "Show All Bookmarks", "Ctrl+Alt+B"),
    ("collapse-bookmarks", "Collapse or Expand Bookmarks", "Ctrl+Shift+B"),
    ("history", "Show All History", "Ctrl+Y"),
    ("sidebar", "Show or Hide Tabs", "Ctrl+E"),
    ("site-blocking", "Ad Blocking on This Site", "Ctrl+Alt+A"),
    ("settings", "Settings", "Ctrl+,"),
    ("user-folder", "Open User Folder", "Ctrl+Alt+U"),
    ("open-file", "Open File…", "Ctrl+O"),
    ("zoom-in", "Zoom In", "Ctrl+="),
    ("zoom-out", "Zoom Out", "Ctrl+-"),
    ("zoom-reset", "Actual Size", "Ctrl+0"),
    ("print", "Print…", "Ctrl+P"),
    ("fullscreen", "Enter Full Screen", "F11"),
    ("inspector", "Developer Tools", "Ctrl+Alt+I"),
    ("next-tab", "Next Tab", "Ctrl+Tab"),
    ("previous-tab", "Previous Tab", "Ctrl+Shift+Tab"),
    ("quit", "Quit Asha", "Ctrl+Q"),
];

fn wire_keys(b: &Browser) {
    let window = b.state.borrow().window.clone();
    let keys = gtk::EventControllerKey::new();
    keys.set_propagation_phase(gtk::PropagationPhase::Capture);
    let weak = Rc::downgrade(b);
    keys.connect_key_pressed(move |_, key, _, state| {
        let Some(b) = upgrade(&weak) else { return glib::Propagation::Proceed };
        let ctrl = state.contains(gdk::ModifierType::CONTROL_MASK);
        let shift = state.contains(gdk::ModifierType::SHIFT_MASK);
        let alt = state.contains(gdk::ModifierType::ALT_MASK);
        let lower = key.to_lower();
        let action: Option<&str> = match (ctrl, shift, alt, lower) {
            (true, false, false, gdk::Key::t) => Some("new-tab"),
            (true, false, false, gdk::Key::w) => Some("close-tab"),
            (true, true, false, gdk::Key::t) => Some("reopen-tab"),
            (true, false, false, gdk::Key::l) | (false, false, true, gdk::Key::d) => Some("address"),
            (false, false, false, gdk::Key::F6) => Some("address"),
            (true, false, false, gdk::Key::k) => Some("commands"),
            (true, false, false, gdk::Key::r) | (false, false, false, gdk::Key::F5) => Some("reload"),
            (true, false, true, gdk::Key::r) | (true, false, false, gdk::Key::F5) => Some("reload-bypass"),
            (true, false, false, gdk::Key::period) => Some("stop"),
            (false, false, true, gdk::Key::Left) | (true, false, false, gdk::Key::bracketleft) => Some("back"),
            (false, false, true, gdk::Key::Right) | (true, false, false, gdk::Key::bracketright) => Some("forward"),
            (true, true, false, gdk::Key::h) | (false, false, true, gdk::Key::Home) => Some("home"),
            (true, true, false, gdk::Key::r) => Some("reader"),
            (true, false, false, gdk::Key::f) => Some("find"),
            (true, false, false, gdk::Key::g) => Some("find-next"),
            (true, true, false, gdk::Key::g) => Some("find-previous"),
            (true, false, false, gdk::Key::d) => Some("bookmark"),
            (true, false, true, gdk::Key::b) => Some("bookmarks"),
            (true, true, false, gdk::Key::b) => Some("collapse-bookmarks"),
            (true, false, false, gdk::Key::y) | (true, false, false, gdk::Key::h) => Some("history"),
            (true, false, false, gdk::Key::e) => Some("sidebar"),
            (true, false, true, gdk::Key::a) => Some("site-blocking"),
            (true, false, false, gdk::Key::comma) => Some("settings"),
            (true, false, true, gdk::Key::u) => Some("user-folder"),
            (true, false, false, gdk::Key::o) => Some("open-file"),
            (true, _, false, gdk::Key::equal) | (true, _, false, gdk::Key::plus) | (true, _, false, gdk::Key::KP_Add) => Some("zoom-in"),
            (true, false, false, gdk::Key::minus) | (true, false, false, gdk::Key::KP_Subtract) => Some("zoom-out"),
            (true, false, false, gdk::Key::_0) | (true, false, false, gdk::Key::KP_0) => Some("zoom-reset"),
            (true, false, false, gdk::Key::p) => Some("print"),
            (false, false, false, gdk::Key::F11) => Some("fullscreen"),
            (true, true, false, gdk::Key::i) | (true, false, true, gdk::Key::i) | (false, false, false, gdk::Key::F12) => Some("inspector"),
            (true, false, false, gdk::Key::Tab) | (true, false, false, gdk::Key::Page_Down) => Some("next-tab"),
            (true, true, false, gdk::Key::Tab) | (true, true, false, gdk::Key::ISO_Left_Tab) | (true, false, false, gdk::Key::Page_Up) => Some("previous-tab"),
            (true, false, false, gdk::Key::q) => Some("quit"),
            _ => None,
        };
        if let Some(name) = action {
            let b2 = b.clone();
            later(&b, move |_| run(&b2, name));
            return glib::Propagation::Stop;
        }
        if ctrl && !shift && !alt {
            if let Some(digit) = key.to_unicode().and_then(|c| c.to_digit(10)).filter(|d| (1..=9).contains(d)) {
                let b2 = b.clone();
                later(&b, move |_| numbered_tab(&b2, digit as usize));
                return glib::Propagation::Stop;
            }
        }
        if key == gdk::Key::Escape && b.state.borrow().find.revealer.reveals_child() {
            let b2 = b.clone();
            later(&b, move |_| close_find(&b2));
            return glib::Propagation::Stop;
        }
        glib::Propagation::Proceed
    });
    window.add_controller(keys);
}

pub fn run(b: &Browser, name: &str) {
    match name {
        "new-tab" => new_tab(b, address::HOME, true, None),
        "close-tab" => {
            let id = b.state.borrow().active.clone();
            if let Some(id) = id {
                close_tab(b, &id)
            }
        }
        "reopen-tab" => reopen_tab(b),
        "address" => toggle_address(b),
        "commands" => crate::palette::show(b),
        "reload" => reload(b, false),
        "reload-bypass" => reload(b, true),
        "stop" => {
            if let Some(view) = active_view(b) {
                view.stop_loading()
            }
        }
        "back" => go_back(b),
        "forward" => go_forward(b),
        "home" => navigate(b, address::HOME),
        "reader" => toggle_reader(b),
        "find" => show_find(b),
        "find-next" => find_step(b, true),
        "find-previous" => find_step(b, false),
        "find-close" => close_find(b),
        "bookmark" => toggle_bookmark(b),
        "bookmarks" => open_internal(b, "browser://bookmarks"),
        "collapse-bookmarks" => flip_setting(b, settings::BOOKMARKS_COLLAPSED, false),
        "history" => open_internal(b, "browser://history"),
        "sidebar" => toggle_sidebar(b),
        "site-blocking" => toggle_site_blocking(b),
        "settings" => open_internal(b, "browser://settings"),
        "user-folder" => open_user_folder(b),
        "open-file" => open_file(b),
        "zoom-in" => zoom(b, Some(1.1)),
        "zoom-out" => zoom(b, Some(1.0 / 1.1)),
        "zoom-reset" => zoom(b, None),
        "print" => {
            if let Some(view) = active_view(b) {
                let window = b.state.borrow().window.clone();
                webkit::PrintOperation::new(&view).run_dialog(Some(&window));
            }
        }
        "fullscreen" => {
            let window = b.state.borrow().window.clone();
            if window.is_fullscreen() { window.unfullscreen() } else { window.fullscreen() }
        }
        "inspector" => {
            if let Some(inspector) = active_view(b).and_then(|v| v.inspector()) {
                inspector.show();
            }
        }
        "next-tab" => adjacent_tab(b, 1),
        "previous-tab" => adjacent_tab(b, -1),
        "quit" => {
            save_session_now(b);
            let window = b.state.borrow().window.clone();
            if let Some(app) = window.application() {
                app.quit();
            }
        }
        _ => {}
    }
}

fn zoom(b: &Browser, factor: Option<f64>) {
    let Some(view) = active_view(b) else { return };
    let level = factor.map(|f| (view.zoom_level() * f).clamp(0.3, 5.0)).unwrap_or(1.0);
    view.set_zoom_level(level);
    toast(b, &format!("{}%", (level * 100.0).round()));
}

pub fn open_user_folder(b: &Browser) {
    let window = b.state.borrow().window.clone();
    gtk::FileLauncher::new(Some(&gio::File::for_path(settings::user_folder()))).launch(Some(&window), None::<&gio::Cancellable>, |_| {});
}

fn open_file(b: &Browser) {
    let window = b.state.borrow().window.clone();
    let filter = gtk::FileFilter::new();
    filter.set_name(Some("Web pages"));
    for pattern in ["*.html", "*.htm", "*.xhtml"] {
        filter.add_pattern(pattern);
    }
    let filters = gio::ListStore::new::<gtk::FileFilter>();
    filters.append(&filter);
    let dialog = gtk::FileDialog::builder().title("Open File").filters(&filters).modal(true).build();
    let weak = Rc::downgrade(b);
    dialog.open(Some(&window), None::<&gio::Cancellable>, move |result| {
        let (Some(b), Ok(file)) = (upgrade(&weak), result) else { return };
        new_tab(&b, &file.uri(), true, None);
    });
}

fn wire_actions(b: &Browser) {
    let window = b.state.borrow().window.clone();
    for name in ["find-next", "find-previous", "find-close"] {
        let action = gio::SimpleAction::new(name, None);
        let weak = Rc::downgrade(b);
        action.connect_activate(move |action, _| {
            if let Some(b) = upgrade(&weak) {
                run(&b, &action.name());
            }
        });
        window.add_action(&action);
    }
    for name in ["tab-reload", "tab-duplicate", "tab-close", "tab-close-others", "tab-copy-address", "bookmark-open", "bookmark-open-tab", "bookmark-delete"] {
        let action = gio::SimpleAction::new(name, Some(glib::VariantTy::STRING));
        let weak = Rc::downgrade(b);
        action.connect_activate(move |action, parameter| {
            let (Some(b), Some(id)) = (upgrade(&weak), parameter.and_then(|p| p.str().map(str::to_string))) else { return };
            menu_action(&b, &action.name(), &id);
        });
        window.add_action(&action);
    }
}

fn show_menu(b: &Browser, kind: &str, id: &str) {
    let menu = gio::Menu::new();
    let item = |label: &str, action: &str| {
        let item = gio::MenuItem::new(Some(label), None);
        item.set_action_and_target_value(Some(&format!("win.{action}")), Some(&id.to_variant()));
        item
    };
    if kind == "tab" {
        menu.append_item(&item("Reload", "tab-reload"));
        menu.append_item(&item("Duplicate", "tab-duplicate"));
        menu.append_item(&item("Copy Address", "tab-copy-address"));
        let closing = gio::Menu::new();
        closing.append_item(&item("Close Tab", "tab-close"));
        closing.append_item(&item("Close Other Tabs", "tab-close-others"));
        menu.append_section(None, &closing);
    } else {
        menu.append_item(&item("Open", "bookmark-open"));
        menu.append_item(&item("Open in New Tab", "bookmark-open-tab"));
        menu.append_item(&item("Delete Bookmark", "bookmark-delete"));
    }
    let (chrome, pointer) = {
        let s = b.state.borrow();
        (s.chrome.clone(), s.pointer)
    };
    let popover = gtk::PopoverMenu::from_model(Some(&menu));
    popover.set_parent(&chrome);
    popover.set_has_arrow(false);
    popover.set_pointing_to(Some(&gdk::Rectangle::new(pointer.0 as i32, pointer.1 as i32, 1, 1)));
    popover.connect_closed(|popover| {
        let popover = popover.clone();
        glib::idle_add_local_once(move || popover.unparent());
    });
    popover.popup();
}

fn menu_action(b: &Browser, action: &str, id: &str) {
    match action {
        "tab-reload" => {
            if let Some(view) = b.state.borrow().tabs.iter().find(|t| t.id == id).map(|t| t.view.clone()) {
                view.reload();
            }
        }
        "tab-duplicate" => {
            let url = b.state.borrow().tabs.iter().find(|t| t.id == id).map(Tab::address);
            if let Some(url) = url {
                new_tab(b, &url, true, Some(id));
            }
        }
        "tab-copy-address" => {
            let url = b.state.borrow().tabs.iter().find(|t| t.id == id).map(Tab::address);
            if let Some(url) = url {
                let window = b.state.borrow().window.clone();
                gtk::prelude::WidgetExt::display(&window).clipboard().set_text(&url);
            }
        }
        "tab-close" => close_tab(b, id),
        "tab-close-others" => {
            let others: Vec<String> = b.state.borrow().tabs.iter().filter(|t| t.id != id).map(|t| t.id.clone()).collect();
            select_tab(b, id);
            for other in others {
                close_tab(b, &other);
            }
        }
        "bookmark-open" | "bookmark-open-tab" => {
            let url = b.state.borrow().bookmarks.items.iter().find(|m| m.id == id).map(|m| m.url.clone());
            if let Some(url) = url {
                if action == "bookmark-open" { navigate(b, &url) } else { new_tab(b, &url, true, None) }
            }
        }
        "bookmark-delete" => {
            b.state.borrow_mut().bookmarks.remove(id);
            schedule_sync(b);
        }
        _ => {}
    }
}

// ---- Downloads

fn wire_downloads(b: &Browser) {
    let session = b.state.borrow().session.clone();
    let weak = Rc::downgrade(b);
    session.connect_download_started(move |_, download| {
        let deciding = weak.clone();
        download.connect_decide_destination(move |download, suggested| {
            let folder = settings::user_folder().join("Downloads");
            let _ = std::fs::create_dir_all(&folder);
            let name = sanitize_file_name(suggested);
            let target = unique_path(&folder, &name);
            download.set_destination(&target.to_string_lossy());
            if let Some(b) = upgrade(&deciding) {
                toast(&b, &format!("Downloading {name}…"));
            }
            true
        });
        let finishing = weak.clone();
        download.connect_finished(move |download| {
            let Some(b) = finishing.upgrade() else { return };
            let name = download.destination().and_then(|d| PathBuf::from(d.as_str()).file_name().map(|n| n.to_string_lossy().to_string())).unwrap_or_default();
            if !name.is_empty() {
                toast(&b, &format!("Saved {name} in ~/Asha/Downloads"));
            }
        });
        let weak2 = weak.clone();
        download.connect_failed(move |_, error| {
            if let Some(b) = weak2.upgrade() {
                if !error.matches(webkit::DownloadError::CancelledByUser) {
                    toast(&b, &format!("The download failed: {}", error.message()));
                }
            }
        });
    });
}

pub fn sanitize_file_name(name: &str) -> String {
    let cleaned: String = name.chars().map(|c| if c == '/' || c == '\0' || c.is_control() { '_' } else { c }).collect();
    let trimmed = cleaned.trim().trim_start_matches('.').to_string();
    if trimmed.is_empty() { "download".into() } else { trimmed.chars().take(200).collect() }
}

fn unique_path(folder: &std::path::Path, name: &str) -> PathBuf {
    let first = folder.join(name);
    if !first.exists() {
        return first;
    }
    let (stem, extension) = match name.rfind('.') {
        Some(dot) if dot > 0 => (&name[..dot], &name[dot..]),
        _ => (name, ""),
    };
    (2..10_000).map(|n| folder.join(format!("{stem} {n}{extension}"))).find(|p| !p.exists()).unwrap_or(first)
}

// ---- The User Folder: chrome.css and Scripts apply as soon as they are saved

fn watch_user_folder(b: &Browser) {
    let mut monitors = Vec::new();
    let folder = settings::user_folder();
    if let Ok(monitor) = gio::File::for_path(folder.join("chrome.css")).monitor_file(gio::FileMonitorFlags::NONE, None::<&gio::Cancellable>) {
        let weak = Rc::downgrade(b);
        monitor.connect_changed(move |_, _, _, event| {
            if matches!(event, gio::FileMonitorEvent::ChangesDoneHint | gio::FileMonitorEvent::Created | gio::FileMonitorEvent::Deleted) {
                if let Some(b) = upgrade(&weak) {
                    push_styles(&b);
                }
            }
        });
        monitors.push(monitor);
    }
    if let Ok(monitor) = gio::File::for_path(folder.join("Scripts")).monitor_directory(gio::FileMonitorFlags::NONE, None::<&gio::Cancellable>) {
        let weak = Rc::downgrade(b);
        monitor.connect_changed(move |_, _, _, event| {
            if matches!(event, gio::FileMonitorEvent::ChangesDoneHint | gio::FileMonitorEvent::Deleted | gio::FileMonitorEvent::Renamed | gio::FileMonitorEvent::MovedIn | gio::FileMonitorEvent::MovedOut) {
                if let Some(b) = upgrade(&weak) {
                    reload_scripts(&b);
                }
            }
        });
        monitors.push(monitor);
    }
    b.state.borrow_mut().monitors = monitors;
}

pub fn reload_scripts(b: &Browser) {
    let mut s = b.state.borrow_mut();
    s.scripts = userscripts::load();
    for index in 0..s.tabs.len() {
        let content = s.tabs[index].content.clone();
        fill_content(&s, &content);
    }
}

// ---- Session

pub fn schedule_save(b: &Browser) {
    if b.save_pending.replace(true) {
        return;
    }
    let weak = Rc::downgrade(b);
    glib::timeout_add_local_once(std::time::Duration::from_millis(800), move || {
        if let Some(b) = weak.upgrade() {
            b.save_pending.set(false);
            save_session_now(&b);
        }
    });
}

fn save_session_now(b: &Browser) {
    let Ok(s) = b.state.try_borrow() else { return };
    let tabs: Vec<store::SavedTab> = s.tabs.iter().map(|t| store::SavedTab { url: t.address(), title: t.title() }).collect();
    let active = s.active.as_deref().and_then(|a| index_of(&s, a)).unwrap_or(0);
    store::save_session(&store::Session { tabs, active });
}

fn restore_session(b: &Browser) {
    let session = store::load_session();
    let saved: Vec<store::SavedTab> = session.tabs.into_iter().filter(|t| address::surface(&t.url).is_some()).collect();
    if saved.is_empty() {
        new_tab(b, address::HOME, true, None);
        return;
    }
    let mut ids = Vec::new();
    for entry in &saved {
        let mut tab = make_tab(b, None);
        tab.pending = Some((entry.url.clone(), entry.title.clone()));
        ids.push(tab.id.clone());
        let mut s = b.state.borrow_mut();
        s.stack.add_named(&tab.view, Some(&tab.id));
        s.tabs.push(tab);
    }
    let active = ids.get(session.active).or(ids.last()).cloned().unwrap();
    select_tab(b, &active);
}

pub fn open_uris(b: &Browser, uris: &[String]) {
    for uri in uris {
        if let Some(url) = address::normalized(uri) {
            new_tab(b, &url, true, None);
        }
    }
    b.state.borrow().window.present();
}

// ---- browser:// pages

fn register_internal_scheme(b: &Browser) {
    let Some(context) = webkit::WebContext::default() else { return };
    if let Some(security) = context.security_manager() {
        security.register_uri_scheme_as_local("browser");
        security.register_uri_scheme_as_secure("browser");
    }
    let weak = Rc::downgrade(b);
    context.register_uri_scheme("browser", move |request| {
        let html = upgrade(&weak).and_then(|b| crate::internal::serve(&b, request.uri().as_deref().unwrap_or("")));
        match html {
            Some(html) => {
                let bytes = glib::Bytes::from_owned(html.into_bytes());
                let length = bytes.len() as i64;
                let stream = gio::MemoryInputStream::from_bytes(&bytes);
                request.finish(&stream, length, Some("text/html"));
            }
            None => {
                let mut error = glib::Error::new(gio::IOErrorEnum::NotFound, "There is no such page in Asha.");
                request.finish_error(&mut error);
            }
        }
    });
}

pub fn refresh_internal_pages(b: &Browser) {
    let views: Vec<webkit::WebView> = b.state.borrow().tabs.iter().filter(|t| t.address().starts_with("browser:")).map(|t| t.view.clone()).collect();
    for view in views {
        view.reload();
    }
}

pub fn tab_address(b: &Browser, id: &str) -> Option<String> {
    b.state.borrow().tabs.iter().find(|t| t.id == id).map(Tab::address)
}

pub fn settings_changed(b: &Browser) {
    apply_theme(b);
    update_https_filter(b);
    let reload: Vec<webkit::WebView> = {
        let mut s = b.state.borrow_mut();
        for index in 0..s.tabs.len() {
            let target = s.tabs[index].address();
            apply_blocking(&mut s, index, &target);
        }
        s.tabs.iter().filter(|t| t.address().starts_with("browser:")).map(|t| t.view.clone()).collect()
    };
    for view in reload {
        view.reload();
    }
}

#[cfg(test)]
mod tests {
    #[test]
    fn numbered_tabs_follow_the_mac() {
        use super::tab_index_for_shortcut as pick;
        assert_eq!(pick(1, 3), Some(0));
        assert_eq!(pick(5, 3), Some(2));
        assert_eq!(pick(9, 12), Some(11));
        assert_eq!(pick(1, 0), None);
    }

    #[test]
    fn download_names_stay_in_the_folder() {
        assert_eq!(super::sanitize_file_name("../../etc/passwd"), "_.._etc_passwd");
        assert_eq!(super::sanitize_file_name(""), "download");
        assert_eq!(super::sanitize_file_name("report.pdf"), "report.pdf");
    }
}
