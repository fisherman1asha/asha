// The first launch: the pigeon introduces himself over the whole window, asks the
// language and a name, and folds into the address bar. Shown once.
use crate::{browser, internal, settings};
use gtk::{gio, prelude::*};
use serde_json::{json, Value};
use std::rc::Rc;
use webkit::prelude::*;

pub fn show(b: &browser::Browser) {
    let content = webkit::UserContentManager::new();
    content.register_script_message_handler("asha", None);
    let view = webkit::WebView::builder().user_content_manager(&content).network_session(&webkit::NetworkSession::new_ephemeral()).build();
    let russian = std::env::var("LANG").unwrap_or_default().starts_with("ru") || std::env::var("LANG").unwrap_or_default().starts_with("uk");
    let setup = json!({ "mode": "welcome", "language": if russian { "ru" } else { "en" }, "sources": [], "engines": [], "colors": {} });
    view.set_background_color(&gtk::gdk::RGBA::WHITE);
    view.connect_decide_policy(|_, decision, kind| {
        if kind == webkit::PolicyDecisionType::Response {
            return false;
        }
        let first = decision
            .downcast_ref::<webkit::NavigationPolicyDecision>()
            .and_then(|n| n.navigation_action())
            .map(|a| a.navigation_type() == webkit::NavigationType::Other)
            .unwrap_or(false);
        if first {
            return false;
        }
        decision.ignore();
        true
    });
    view.load_html(&internal::letters(&setup), Some("asha-welcome://pigeon/"));
    let weak = Rc::downgrade(b);
    let page = view.clone();
    content.connect_script_message_received(Some("asha"), move |_, value| {
        let Some(b) = weak.upgrade() else { return };
        let Some(body) = value.to_json(0).and_then(|t| serde_json::from_str::<Value>(&t).ok()) else { return };
        let kind = body.get("type").and_then(Value::as_str).unwrap_or("").to_string();
        let value = body.get("value").cloned().unwrap_or(Value::Null);
        let page = page.clone();
        gtk::glib::idle_add_local_once(move || received(&b, &page, &kind, value));
    });
    let root = b.state.borrow().window.child().and_downcast::<gtk::Overlay>();
    if let Some(root) = root {
        root.add_overlay(&view);
    }
    view.grab_focus();
    b.state.borrow_mut().welcome = Some(view);
}

fn received(b: &browser::Browser, page: &webkit::WebView, kind: &str, value: Value) {
    match kind {
        "language" => {
            if let Some(language) = value.as_str().filter(|l| *l == "ru" || *l == "en") {
                b.state.borrow_mut().settings.set(settings::LANGUAGE, json!(language));
            }
        }
        "name" => {
            let name: String = value.as_str().unwrap_or("").chars().filter(|c| !c.is_control()).take(24).collect();
            b.state.borrow_mut().settings.set(settings::NAME, json!(name));
        }
        "pigeon" => b.state.borrow_mut().settings.set_flag(settings::PIGEON_FLAG, value.as_bool().unwrap_or(true)),
        // Linux has no other browsers to import from yet.
        "sources" => page.evaluate_javascript("self.asha?.sources([])", None, None, None::<&gio::Cancellable>, |_| {}),
        "finish" => close(b),
        _ => {}
    }
}

fn close(b: &browser::Browser) {
    let view = b.state.borrow_mut().welcome.take();
    b.state.borrow_mut().settings.set(settings::WELCOMED, json!(true));
    if let Some(view) = view {
        if let Some(root) = b.state.borrow().window.child().and_downcast::<gtk::Overlay>() {
            root.remove_overlay(&view);
        }
    }
    browser::refresh_internal_pages(b);
    browser::focus_address(b);
}
