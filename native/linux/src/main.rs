// Asha for Linux: the same browser as the Mac version, on WebKitGTK.
mod address;
mod assets;
mod blocker;
mod browser;
mod icons;
mod internal;
mod pages;
mod palette;
mod settings;
mod store;
mod theme;
mod userscripts;
mod welcome;

use gtk::{gio, glib, prelude::*};
use std::{cell::RefCell, rc::Rc};

pub const APP_ID: &str = "io.github.fisherman1asha.Asha";

fn self_test() -> i32 {
    let checks = [
        ("browser://about", "browser://about", address::Surface::Internal),
        ("example.com", "https://example.com", address::Surface::Web),
        ("hello world", "https://duckduckgo.com/?q=hello%20world", address::Surface::Web),
        ("/tmp/page.html", "file:///tmp/page.html", address::Surface::Web),
    ];
    for (input, expected, kind) in checks {
        let url = address::normalized(input);
        if url.as_deref() != Some(expected) || url.as_deref().and_then(address::surface) != Some(kind) {
            eprintln!("self-test failed for {input}");
            return 1;
        }
    }
    if blocker::inflate(assets::AD_RULES).is_none() {
        eprintln!("self-test failed: the ad rules don't unpack");
        return 1;
    }
    println!("Asha self-test: native/web routing OK, ad rules OK");
    0
}

fn main() -> glib::ExitCode {
    let arguments: Vec<String> = std::env::args().collect();
    if arguments.iter().any(|a| a == "--self-test") {
        return glib::ExitCode::from(self_test() as u8);
    }
    if arguments.iter().any(|a| a == "--version") {
        println!("Asha {}", env!("CARGO_PKG_VERSION"));
        return glib::ExitCode::SUCCESS;
    }
    glib::set_application_name("Asha");
    glib::set_prgname(Some("asha"));
    let app = gtk::Application::builder().application_id(APP_ID).flags(gio::ApplicationFlags::HANDLES_OPEN).build();
    let window: Rc<RefCell<Option<browser::Browser>>> = Rc::new(RefCell::new(None));
    let started = window.clone();
    app.connect_activate(move |app| {
        let existing = started.borrow().clone();
        match existing {
            Some(b) => b.state.borrow().window.present(),
            None => *started.borrow_mut() = Some(browser::build(app)),
        }
    });
    let opened = window.clone();
    app.connect_open(move |app, files, _| {
        let uris: Vec<String> = files.iter().map(|f| if f.uri_scheme().as_deref() == Some("file") { f.path().map(|p| p.to_string_lossy().to_string()).unwrap_or_default() } else { f.uri().to_string() }).collect();
        if opened.borrow().is_none() {
            *opened.borrow_mut() = Some(browser::build(app));
        }
        let b = opened.borrow().clone().unwrap();
        browser::open_uris(&b, &uris);
    });
    // Arguments that aren't addresses (--self-test and the like) never reach GTK.
    let passed: Vec<String> = arguments.into_iter().filter(|a| !a.starts_with("--")).collect();
    app.run_with_args(&passed)
}
