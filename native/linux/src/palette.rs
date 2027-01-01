// Ctrl+K: every command and every open tab in one list, filtered as you type.
use crate::browser;
use gtk::{gdk, glib, prelude::*};
use std::rc::Rc;

enum Entry {
    Command(&'static str),
    Tab(String),
}

pub fn show(b: &browser::Browser) {
    let (chrome, window) = {
        let s = b.state.borrow();
        (s.chrome.clone(), s.window.clone())
    };
    let mut entries: Vec<(String, String, Entry)> = browser::SHORTCUTS
        .iter()
        .filter(|(name, _, _)| *name != "commands")
        .map(|(name, title, keys)| (title.to_string(), keys.to_string(), Entry::Command(name)))
        .collect();
    for tab in &b.state.borrow().tabs {
        entries.push((tab.title(), crate::address::detail(&tab.address()), Entry::Tab(tab.id.clone())));
    }
    let entries = Rc::new(entries);

    let search = gtk::SearchEntry::new();
    search.set_placeholder_text(Some("Type a command or a tab"));
    let list = gtk::ListBox::new();
    list.set_selection_mode(gtk::SelectionMode::Browse);
    for (title, detail, _) in entries.iter() {
        let row = gtk::Box::new(gtk::Orientation::Horizontal, 12);
        row.set_margin_top(6);
        row.set_margin_bottom(6);
        row.set_margin_start(10);
        row.set_margin_end(10);
        let name = gtk::Label::new(Some(title));
        name.set_hexpand(true);
        name.set_xalign(0.0);
        name.set_ellipsize(gtk::pango::EllipsizeMode::End);
        let hint = gtk::Label::new(Some(detail));
        hint.add_css_class("dim-label");
        row.append(&name);
        row.append(&hint);
        list.append(&row);
    }
    let scroller = gtk::ScrolledWindow::builder().child(&list).min_content_height(320).max_content_height(420).propagate_natural_height(true).build();
    let column = gtk::Box::new(gtk::Orientation::Vertical, 8);
    column.append(&search);
    column.append(&scroller);
    column.set_size_request(460, -1);

    let popover = gtk::Popover::new();
    popover.add_css_class("asha-palette");
    popover.set_child(Some(&column));
    popover.set_parent(&chrome);
    popover.set_has_arrow(false);
    let width = window.width();
    popover.set_pointing_to(Some(&gdk::Rectangle::new(width / 2, browser::TOOLBAR_HEIGHT - 8, 1, 1)));
    popover.connect_closed(|popover| {
        let popover = popover.clone();
        glib::idle_add_local_once(move || popover.unparent());
    });

    let filtered = entries.clone();
    let query = search.clone();
    list.set_filter_func(move |row| {
        let text = query.text().to_lowercase();
        let (title, detail, _) = &filtered[row.index() as usize];
        text.is_empty() || title.to_lowercase().contains(&text) || detail.to_lowercase().contains(&text)
    });
    let shown = list.clone();
    search.connect_search_changed(move |_| {
        shown.invalidate_filter();
        let mut index = 0;
        while let Some(row) = shown.row_at_index(index) {
            if row.is_child_visible() {
                shown.select_row(Some(&row));
                break;
            }
            index += 1;
        }
    });
    let choose = {
        let weak = Rc::downgrade(b);
        let entries = entries.clone();
        let popover = popover.clone();
        move |index: i32| {
            popover.popdown();
            let Some(b) = weak.upgrade() else { return };
            match &entries[index as usize].2 {
                Entry::Command(name) => {
                    let name = *name;
                    glib::idle_add_local_once(move || browser::run(&b, name));
                }
                Entry::Tab(id) => {
                    let id = id.clone();
                    glib::idle_add_local_once(move || browser::select_tab(&b, &id));
                }
            }
        }
    };
    let pick = choose.clone();
    list.connect_row_activated(move |_, row| pick(row.index()));
    let rows = list.clone();
    search.connect_activate(move |_| {
        if let Some(row) = rows.selected_row() {
            choose(row.index());
        }
    });
    let rows = list.clone();
    let keys = gtk::EventControllerKey::new();
    keys.connect_key_pressed(move |_, key, _, _| {
        let step = match key {
            gdk::Key::Down => 1,
            gdk::Key::Up => -1,
            _ => return glib::Propagation::Proceed,
        };
        let mut index = rows.selected_row().map(|r| r.index()).unwrap_or(-1) + step;
        while let Some(row) = rows.row_at_index(index) {
            if row.is_child_visible() {
                rows.select_row(Some(&row));
                row.grab_focus();
                break;
            }
            index += step;
        }
        glib::Propagation::Stop
    });
    search.add_controller(keys);
    if let Some(first) = list.row_at_index(0) {
        list.select_row(Some(&first));
    }
    popover.popup();
    search.grab_focus();
}
