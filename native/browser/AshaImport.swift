import AppKit
import Foundation
import SQLite3

// Bringing bookmarks, history and passwords over from another browser.
//
//   Chromium browsers (Chrome, Brave, Edge, Arc, Vivaldi, Yandex): the
//     profile's Bookmarks (JSON) and History (SQLite) files.
//   Firefox and Zen: the profile's places.sqlite.
//   Safari: Bookmarks.plist and History.db when Asha has Full Disk Access,
//     or the folder Safari writes with File → Export Browsing Data.
//   Any browser's exported bookmarks (.html) and passwords (.csv).
//
// Databases are copied before reading, so a browser that is open is never
// disturbed and its lock never gets in the way.

struct AshaImportedBookmark: Equatable {
    var url: String
    var title: String
    var folder: String?
    var created: Date
}

struct AshaImportedVisit: Equatable {
    var url: String
    var title: String
    var date: Date
}

struct AshaImportedLogin: Equatable {
    var url: String
    var username: String
    var password: String
}

struct AshaImportBatch {
    var bookmarks: [AshaImportedBookmark] = []
    var history: [AshaImportedVisit] = []
    var logins: [AshaImportedLogin] = []
    var isEmpty: Bool { bookmarks.isEmpty && history.isEmpty && logins.isEmpty }
}

struct AshaImportSource: Equatable {
    enum Kind: Equatable { case chromium, firefox, safari }
    let kind: Kind
    let name: String        // "Chrome", "Firefox — default-release"
    let browser: String     // "Chrome", used as the folder for top-level bookmarks
    let folder: URL
}

enum AshaImportError: Error, Equatable {
    case noAccess           // Safari's files need Full Disk Access
    case nothingFound
}

enum AshaImporter {
    // MARK: Finding browsers

    static func sources(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> [AshaImportSource] {
        let support = home.appendingPathComponent("Library/Application Support")
        let manager = FileManager.default
        var found: [AshaImportSource] = []
        let chromium: [(String, String)] = [
            ("Chrome", "Google/Chrome"), ("Brave", "BraveSoftware/Brave-Browser"), ("Edge", "Microsoft Edge"),
            ("Arc", "Arc/User Data"), ("Vivaldi", "Vivaldi"), ("Yandex Browser", "Yandex/YandexBrowser"), ("Chromium", "Chromium"), ("Opera", "com.operasoftware.Opera"),
            ("Helium", "net.imput.helium"), ("Thorium", "Thorium"), ("Comet", "Comet")
        ]
        for (browser, path) in chromium {
            let root = support.appendingPathComponent(path)
            let profiles = ((try? manager.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []) + [root]
            for profile in profiles.sorted(by: { $0.lastPathComponent < $1.lastPathComponent })
            where manager.fileExists(atPath: profile.appendingPathComponent("Bookmarks").path) || manager.fileExists(atPath: profile.appendingPathComponent("History").path) {
                let profileName = profile == root ? nil : profile.lastPathComponent
                let name = profileName == nil || profileName == "Default" ? browser : "\(browser) — \(profileName!)"
                found.append(AshaImportSource(kind: .chromium, name: name, browser: browser, folder: profile))
            }
        }
        for (browser, path) in [("Firefox", "Firefox/Profiles"), ("Zen", "zen/Profiles"), ("LibreWolf", "librewolf/Profiles"), ("Floorp", "Floorp/Profiles"), ("Waterfox", "Waterfox/Profiles")] {
            let root = support.appendingPathComponent(path)
            // macOS may not let Asha look inside another app's folder until
            // asked; then the browser is still listed, and reading asks.
            guard let profiles = try? manager.contentsOfDirectory(at: root, includingPropertiesForKeys: nil) else {
                if manager.fileExists(atPath: root.deletingLastPathComponent().path) {
                    found.append(AshaImportSource(kind: .firefox, name: browser, browser: browser, folder: root))
                }
                continue
            }
            for profile in profiles.sorted(by: { $0.lastPathComponent < $1.lastPathComponent })
            where manager.fileExists(atPath: profile.appendingPathComponent("places.sqlite").path) {
                let label = profile.lastPathComponent.split(separator: ".", maxSplits: 1).last.map(String.init) ?? profile.lastPathComponent
                found.append(AshaImportSource(kind: .firefox, name: "\(browser) — \(label)", browser: browser, folder: profile))
            }
        }
        let safari = home.appendingPathComponent("Library/Safari")
        if manager.fileExists(atPath: safari.appendingPathComponent("Bookmarks.plist").path) {
            found.append(AshaImportSource(kind: .safari, name: "Safari", browser: "Safari", folder: safari))
        }
        return found
    }

    static func read(_ source: AshaImportSource, bookmarks: Bool = true, history: Bool = true) throws -> AshaImportBatch {
        var batch = AshaImportBatch()
        switch source.kind {
        case .chromium:
            guard FileManager.default.isReadableFile(atPath: source.folder.path) else { throw AshaImportError.noAccess }
            if bookmarks, let data = try? Data(contentsOf: source.folder.appendingPathComponent("Bookmarks")) {
                batch.bookmarks = chromiumBookmarks(data, browser: source.browser)
            }
            if history { batch.history = chromiumHistory(source.folder.appendingPathComponent("History")) }
        case .firefox:
            // A browser listed by its Profiles folder: pick the profile used most recently.
            if !FileManager.default.fileExists(atPath: source.folder.appendingPathComponent("places.sqlite").path) {
                guard let profiles = try? FileManager.default.contentsOfDirectory(at: source.folder, includingPropertiesForKeys: [.contentModificationDateKey]) else { throw AshaImportError.noAccess }
                let latest = profiles.filter { FileManager.default.fileExists(atPath: $0.appendingPathComponent("places.sqlite").path) }
                    .max { a, b in
                        let da = (try? a.appendingPathComponent("places.sqlite").resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                        let db = (try? b.appendingPathComponent("places.sqlite").resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                        return da < db
                    }
                guard let latest else { throw AshaImportError.nothingFound }
                return try read(AshaImportSource(kind: .firefox, name: source.name, browser: source.browser, folder: latest), bookmarks: bookmarks, history: history)
            }
            let places = source.folder.appendingPathComponent("places.sqlite")
            guard FileManager.default.isReadableFile(atPath: places.path) else { throw AshaImportError.noAccess }
            if bookmarks { batch.bookmarks = firefoxBookmarks(places, browser: source.browser) }
            if history { batch.history = firefoxHistory(places) }
        case .safari:
            let plist = source.folder.appendingPathComponent("Bookmarks.plist")
            guard FileManager.default.isReadableFile(atPath: plist.path), let data = try? Data(contentsOf: plist) else { throw AshaImportError.noAccess }
            if bookmarks { batch.bookmarks = safariBookmarks(data) }
            if history { batch.history = safariHistory(source.folder.appendingPathComponent("History.db")) }
        }
        if batch.isEmpty { throw AshaImportError.nothingFound }
        return batch
    }

    // A file or folder someone picked: an exported bookmarks page, a passwords
    // CSV, Safari's export folder (or its zip), or a browser profile folder.
    static func read(file url: URL) throws -> AshaImportBatch {
        let manager = FileManager.default
        var isFolder: ObjCBool = false
        manager.fileExists(atPath: url.path, isDirectory: &isFolder)
        var batch = AshaImportBatch()
        if url.pathExtension.lowercased() == "zip" {
            let unpacked = manager.temporaryDirectory.appendingPathComponent("asha-import-\(UUID().uuidString)")
            defer { try? manager.removeItem(at: unpacked) }
            let ditto = Process()
            ditto.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
            ditto.arguments = ["-x", "-k", url.path, unpacked.path]
            try ditto.run(); ditto.waitUntilExit()
            return try read(file: unpacked)
        }
        if isFolder.boolValue {
            if manager.fileExists(atPath: url.appendingPathComponent("places.sqlite").path) {
                return try read(AshaImportSource(kind: .firefox, name: "Firefox", browser: "Firefox", folder: url))
            }
            if manager.fileExists(atPath: url.appendingPathComponent("Bookmarks").path) {
                return try read(AshaImportSource(kind: .chromium, name: url.lastPathComponent, browser: "Chrome", folder: url))
            }
            // Safari's export: Bookmarks.html, History.json, Passwords.csv, maybe one level down.
            let files = manager.enumerator(at: url, includingPropertiesForKeys: nil)?.compactMap { $0 as? URL } ?? []
            for file in files where !file.path.contains("__MACOSX") {
                let name = file.lastPathComponent.lowercased()
                if name.hasSuffix(".html") || name.hasSuffix(".htm"), let html = try? String(contentsOf: file, encoding: .utf8) {
                    batch.bookmarks += htmlBookmarks(html, browser: "Safari")
                } else if name == "history.json", let data = try? Data(contentsOf: file) {
                    batch.history += safariExportHistory(data)
                } else if name.hasSuffix(".csv"), name.contains("password"), let text = try? String(contentsOf: file, encoding: .utf8) {
                    batch.logins += csvLogins(text)
                }
            }
        } else {
            let text = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
            switch url.pathExtension.lowercased() {
            case "html", "htm": batch.bookmarks = htmlBookmarks(text, browser: browserName(fromHTML: text))
            case "csv": batch.logins = csvLogins(text)
            case "json": if let data = text.data(using: .utf8) { batch.history = safariExportHistory(data) }
            default: break
            }
        }
        if batch.isEmpty { throw AshaImportError.nothingFound }
        return batch
    }

    // MARK: Chromium

    static func chromiumBookmarks(_ data: Data, browser: String) -> [AshaImportedBookmark] {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let roots = json["roots"] as? [String: Any] else { return [] }
        var out: [AshaImportedBookmark] = []
        func walk(_ node: [String: Any], folder: String?) {
            if node["type"] as? String == "url", let url = node["url"] as? String {
                let added = (node["date_added"] as? String).flatMap(Double.init).map(chromiumDate) ?? Date()
                out.append(AshaImportedBookmark(url: url, title: node["name"] as? String ?? "", folder: folder, created: added))
            }
            for child in node["children"] as? [[String: Any]] ?? [] {
                let name = (child["type"] as? String) == "folder" ? (child["name"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? folder : folder
                walk(child, folder: name)
            }
        }
        // The bar, Other and Mobile are where bookmarks live, not folders people made.
        for key in ["bookmark_bar", "other", "synced"] {
            if let root = roots[key] as? [String: Any] { walk(root, folder: browser) }
        }
        return out
    }

    static func chromiumDate(_ microseconds: Double) -> Date {
        Date(timeIntervalSince1970: microseconds / 1_000_000 - 11_644_473_600)
    }

    static func chromiumHistory(_ file: URL) -> [AshaImportedVisit] {
        query(file, "SELECT url, title, last_visit_time FROM urls WHERE hidden = 0 ORDER BY last_visit_time DESC LIMIT 5000") { row in
            AshaImportedVisit(url: row.text(0), title: row.text(1), date: chromiumDate(row.double(2)))
        }
    }

    // MARK: Firefox

    static func firefoxBookmarks(_ places: URL, browser: String) -> [AshaImportedBookmark] {
        // Folders by id, so each bookmark can name the one it sits in. The roots
        // (menu, toolbar, other, mobile) count as no folder; tags are skipped.
        var folders: [Int64: (title: String, parent: Int64, guid: String)] = [:]
        _ = query(places, "SELECT id, IFNULL(title, ''), parent, guid FROM moz_bookmarks WHERE type = 2") { row -> Int in
            folders[row.int(0)] = (row.text(1), row.int(2), row.text(3)); return 0
        }
        let roots: Set<String> = ["root________", "menu________", "toolbar_____", "unfiled_____", "mobile______"]
        func underTags(_ id: Int64) -> Bool {
            var current = id, steps = 0
            while let folder = folders[current], steps < 64 {
                if folder.guid == "tags________" { return true }
                current = folder.parent; steps += 1
            }
            return false
        }
        return query(places, """
            SELECT p.url, IFNULL(b.title, IFNULL(p.title, '')), b.parent, b.dateAdded
            FROM moz_bookmarks b JOIN moz_places p ON p.id = b.fk WHERE b.type = 1
            """) { row -> AshaImportedBookmark? in
            let parent = row.int(2)
            guard !underTags(parent) else { return nil }
            let folder = folders[parent].flatMap { roots.contains($0.guid) || $0.title.isEmpty ? nil : $0.title } ?? browser
            return AshaImportedBookmark(url: row.text(0), title: row.text(1), folder: folder, created: Date(timeIntervalSince1970: row.double(3) / 1_000_000))
        }.compactMap { $0 }
    }

    static func firefoxHistory(_ places: URL) -> [AshaImportedVisit] {
        query(places, """
            SELECT url, IFNULL(title, ''), last_visit_date FROM moz_places
            WHERE last_visit_date IS NOT NULL AND hidden = 0 ORDER BY last_visit_date DESC LIMIT 5000
            """) { row in
            AshaImportedVisit(url: row.text(0), title: row.text(1), date: Date(timeIntervalSince1970: row.double(2) / 1_000_000))
        }
    }

    // MARK: Safari

    static func safariBookmarks(_ data: Data) -> [AshaImportedBookmark] {
        guard let root = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else { return [] }
        var out: [AshaImportedBookmark] = []
        func walk(_ node: [String: Any], folder: String?, depth: Int) {
            switch node["WebBookmarkType"] as? String {
            case "WebBookmarkTypeLeaf":
                guard let url = node["URLString"] as? String else { return }
                let title = (node["URIDictionary"] as? [String: Any])?["title"] as? String ?? ""
                out.append(AshaImportedBookmark(url: url, title: title, folder: folder, created: Date()))
            case "WebBookmarkTypeList":
                let title = node["Title"] as? String ?? ""
                // Reading List is not bookmarks.
                guard title != "com.apple.ReadingList" else { return }
                // BookmarksBar and BookmarksMenu are Safari's own places.
                let next = depth < 1 || title.hasPrefix("Bookmarks") || title.isEmpty ? folder : title
                for child in node["Children"] as? [[String: Any]] ?? [] { walk(child, folder: next, depth: depth + 1) }
            default: break
            }
        }
        walk(root, folder: "Safari", depth: 0)
        return out
    }

    static func safariHistory(_ file: URL) -> [AshaImportedVisit] {
        // Times count seconds from 2001.
        query(file, """
            SELECT i.url, IFNULL(v.title, ''), MAX(v.visit_time) FROM history_items i
            JOIN history_visits v ON v.history_item = i.id GROUP BY i.id ORDER BY 3 DESC LIMIT 5000
            """) { row in
            AshaImportedVisit(url: row.text(0), title: row.text(1), date: Date(timeIntervalSinceReferenceDate: row.double(2)))
        }
    }

    // Safari's History.json from File → Export Browsing Data.
    static func safariExportHistory(_ data: Data) -> [AshaImportedVisit] {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let items = json["history"] as? [[String: Any]] else { return [] }
        return items.compactMap { item in
            guard let url = item["url"] as? String else { return nil }
            let micro = (item["time_usec"] as? NSNumber)?.doubleValue ?? 0
            return AshaImportedVisit(url: url, title: item["title"] as? String ?? "", date: Date(timeIntervalSince1970: micro / 1_000_000))
        }
    }

    // MARK: Exported files

    static func browserName(fromHTML html: String) -> String {
        let lower = html.prefix(4_000).lowercased()
        if lower.contains("mozilla") || lower.contains("firefox") { return "Firefox" }
        if lower.contains("safari") { return "Safari" }
        return "Imported"
    }

    // The Netscape bookmarks page every browser exports.
    static func htmlBookmarks(_ html: String, browser: String) -> [AshaImportedBookmark] {
        let pattern = try! NSRegularExpression(pattern: #"<H3[^>]*>(.*?)</H3>|<A\s[^>]*?HREF="([^"]*)"([^>]*)>(.*?)</A>|</DL>"#, options: [.caseInsensitive, .dotMatchesLineSeparators])
        let added = try! NSRegularExpression(pattern: #"ADD_DATE="(\d+)""#, options: .caseInsensitive)
        var stack: [String?] = []
        var pending: String??
        var out: [AshaImportedBookmark] = []
        let range = NSRange(html.startIndex..., in: html)
        for match in pattern.matches(in: html, range: range) {
            let whole = String(html[Range(match.range, in: html)!])
            if let r = Range(match.range(at: 1), in: html) {
                pending = .some(decodeEntities(String(html[r])))
                // The next <DL> opens it; Safari's and Chrome's bar folders stay unnamed.
                let name = pending!!
                let builtIn = ["Bookmarks Bar", "Bookmarks bar", "Favorites", "Bookmarks Menu", "Other Bookmarks", "Mobile Bookmarks", "Панель закладок", "Избранное"].contains(name) || name.isEmpty
                stack.append(builtIn ? stack.last ?? nil : name)
            } else if let r = Range(match.range(at: 2), in: html) {
                let url = decodeEntities(String(html[r]))
                let attributes = match.range(at: 3).location != NSNotFound ? String(html[Range(match.range(at: 3), in: html)!]) : ""
                let title = Range(match.range(at: 4), in: html).map { decodeEntities(String(html[$0])) } ?? url
                var date = Date()
                if let d = added.firstMatch(in: attributes, range: NSRange(attributes.startIndex..., in: attributes)),
                   let seconds = Double(attributes[Range(d.range(at: 1), in: attributes)!]) { date = Date(timeIntervalSince1970: seconds) }
                out.append(AshaImportedBookmark(url: url, title: title, folder: (stack.last ?? nil) ?? browser, created: date))
            } else if whole.lowercased() == "</dl>", !stack.isEmpty {
                stack.removeLast()
            }
        }
        _ = pending
        return out
    }

    static func decodeEntities(_ text: String) -> String {
        var s = text.replacingOccurrences(of: #"<[^>]+>"#, with: "", options: .regularExpression)
        for (entity, value) in [("&amp;", "&"), ("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\""), ("&#39;", "'"), ("&apos;", "'"), ("&nbsp;", " ")] {
            s = s.replacingOccurrences(of: entity, with: value)
        }
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // Chrome: name,url,username,password,note. Firefox: url,username,password,…
    // Safari: Title,URL,Username,Password,Notes,OTPAuth. Columns go by header.
    static func csvLogins(_ text: String) -> [AshaImportedLogin] {
        let rows = csvRows(text)
        guard let header = rows.first?.map({ $0.lowercased().trimmingCharacters(in: .whitespaces) }) else { return [] }
        func column(_ names: [String]) -> Int? { header.firstIndex { names.contains($0) } }
        guard let url = column(["url", "origin", "website", "login_uri"]),
              let user = column(["username", "login", "user", "login_username"]),
              let pass = column(["password", "login_password"]) else { return [] }
        return rows.dropFirst().compactMap { row in
            guard row.count > max(url, user, pass), !row[pass].isEmpty, !row[url].isEmpty else { return nil }
            return AshaImportedLogin(url: row[url], username: row[user], password: row[pass])
        }
    }

    static func csvRows(_ text: String) -> [[String]] {
        var rows: [[String]] = [], row: [String] = [], field = ""
        var quoted = false
        var chars = Array(text.replacingOccurrences(of: "\r\n", with: "\n"))
        if chars.first == "\u{FEFF}" { chars.removeFirst() }
        var i = 0
        while i < chars.count {
            let c = chars[i]
            if quoted {
                if c == "\"" {
                    if i + 1 < chars.count, chars[i + 1] == "\"" { field.append("\""); i += 1 } else { quoted = false }
                } else { field.append(c) }
            } else if c == "\"" { quoted = true }
            else if c == "," { row.append(field); field = "" }
            else if c == "\n" { row.append(field); rows.append(row); row = []; field = "" }
            else { field.append(c) }
            i += 1
        }
        if !field.isEmpty || !row.isEmpty { row.append(field); rows.append(row) }
        return rows.filter { !($0.count == 1 && $0[0].isEmpty) }
    }

    // MARK: SQLite

    struct Row {
        let statement: OpaquePointer
        func text(_ i: Int32) -> String { sqlite3_column_text(statement, i).map { String(cString: $0) } ?? "" }
        func double(_ i: Int32) -> Double { sqlite3_column_double(statement, i) }
        func int(_ i: Int32) -> Int64 { sqlite3_column_int64(statement, i) }
    }

    // Copies the database (with its write-ahead log) and reads the copy.
    static func query<T>(_ file: URL, _ sql: String, _ map: (Row) -> T) -> [T] {
        let manager = FileManager.default
        guard manager.isReadableFile(atPath: file.path) else { return [] }
        let copy = manager.temporaryDirectory.appendingPathComponent("asha-import-\(UUID().uuidString).sqlite")
        defer { for suffix in ["", "-wal", "-shm"] { try? manager.removeItem(atPath: copy.path + suffix) } }
        do {
            try manager.copyItem(at: file, to: copy)
            for suffix in ["-wal", "-shm"] where manager.fileExists(atPath: file.path + suffix) {
                try? manager.copyItem(atPath: file.path + suffix, toPath: copy.path + suffix)
            }
        } catch { return [] }
        var db: OpaquePointer?
        guard sqlite3_open_v2(copy.path, &db, SQLITE_OPEN_READWRITE, nil) == SQLITE_OK, let db else { return [] }
        defer { sqlite3_close(db) }
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &statement, nil) == SQLITE_OK, let statement else { return [] }
        defer { sqlite3_finalize(statement) }
        var out: [T] = []
        while sqlite3_step(statement) == SQLITE_ROW { out.append(map(Row(statement: statement))) }
        return out
    }
}

// Putting a batch into Asha.
struct AshaImportResult: Equatable {
    var bookmarks = 0, history = 0, passwords = 0, skippedPasswords = 0
}

extension AshaImporter {
    static func apply(_ batch: AshaImportBatch, bookmarks: AshaBookmarkStore = .shared, history: AshaHistoryStore = .shared,
                      passwords: AshaPasswordStore = .shared) -> AshaImportResult {
        var result = AshaImportResult()
        result.bookmarks = bookmarks.importBookmarks(batch.bookmarks)
        result.history = history.importVisits(batch.history)
        for login in batch.logins {
            // Saved logins are kept per secure origin, like the ones Asha saves itself.
            guard let url = URL(string: login.url), let origin = AshaPasswordOrigin(url: url),
                  passwords.save(AshaSavedLogin(origin: origin, account: login.username), password: login.password) else {
                result.skippedPasswords += 1; continue
            }
            result.passwords += 1
        }
        return result
    }
}

// MARK: Import window

enum AshaImportWindow {
    // Pick a browser (or a file it exported), what to bring over, and go.
    static func run(for window: NSWindow?) {
        let sources = AshaImporter.sources()
        let alert = NSAlert()
        alert.messageText = ashaText("Import from Another Browser")
        alert.informativeText = ashaText("Bookmarks and history come over directly. For passwords, export them from the other browser as a CSV file and choose it here.")
        let picker = NSPopUpButton(frame: .zero, pullsDown: false)
        picker.addItems(withTitles: sources.map(\.name))
        if !sources.isEmpty { picker.menu?.addItem(.separator()) }
        picker.addItem(withTitle: ashaText("Exported File or Folder…"))
        let bookmarks = NSButton(checkboxWithTitle: ashaText("Bookmarks"), target: nil, action: nil)
        let history = NSButton(checkboxWithTitle: ashaText("History"), target: nil, action: nil)
        bookmarks.state = .on; history.state = .on
        let checks = NSStackView(views: [bookmarks, history]); checks.orientation = .horizontal; checks.spacing = 14
        let stack = NSStackView(views: [picker, checks]); stack.orientation = .vertical; stack.alignment = .leading; stack.spacing = 10
        stack.frame = NSRect(x: 0, y: 0, width: 320, height: 56)
        picker.widthAnchor.constraint(equalToConstant: 320).isActive = true
        alert.accessoryView = stack
        alert.addButton(withTitle: ashaText("Import"))
        alert.addButton(withTitle: ashaText("Cancel"))
        let finish: (NSApplication.ModalResponse) -> Void = { response in
            guard response == .alertFirstButtonReturn else { return }
            let index = picker.indexOfSelectedItem
            guard sources.indices.contains(index) else { chooseFile(for: window); return }
            let source = sources[index]
            do {
                var batch = try AshaImporter.read(source, bookmarks: bookmarks.state == .on, history: history.state == .on)
                if bookmarks.state == .off { batch.bookmarks = [] }
                if history.state == .off { batch.history = [] }
                report(AshaImporter.apply(batch), from: source.name, for: window)
            } catch AshaImportError.noAccess {
                explainAccess(source, for: window)
            } catch {
                show(ashaText("Nothing to import"), ashaText("%@ has no bookmarks or history to bring over.", source.name), for: window)
            }
        }
        if let window { alert.beginSheetModal(for: window, completionHandler: finish) } else { finish(alert.runModal()) }
    }

    static func chooseFile(for window: NSWindow?) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.message = ashaText("Choose exported bookmarks (.html), passwords (.csv), Safari's export folder or .zip, or a browser profile folder.")
        let finish: (NSApplication.ModalResponse) -> Void = { response in
            guard response == .OK, let url = panel.url else { return }
            do { report(AshaImporter.apply(try AshaImporter.read(file: url)), from: url.lastPathComponent, for: window) }
            catch { show(ashaText("Nothing to import"), ashaText("No bookmarks, history or passwords were found in %@.", url.lastPathComponent), for: window) }
        }
        if let window { panel.beginSheetModal(for: window, completionHandler: finish) } else { finish(panel.runModal()) }
    }

    private static func explainAccess(_ source: AshaImportSource, for window: NSWindow?) {
        let alert = NSAlert()
        alert.messageText = ashaText("macOS keeps %@'s data private", source.browser)
        if source.kind == .safari {
            alert.informativeText = ashaText("Either give Asha Full Disk Access in System Settings, or in Safari choose File → Export Browsing Data and pick the exported folder here.")
        } else {
            alert.informativeText = ashaText("Allow Asha to access data from other apps when macOS asks, or turn it on in System Settings → Privacy & Security. You can also export bookmarks from %@ and pick the file here.", source.browser)
        }
        alert.addButton(withTitle: ashaText("Choose Exported File…"))
        alert.addButton(withTitle: ashaText("Open Privacy Settings"))
        alert.addButton(withTitle: ashaText("Cancel"))
        let finish: (NSApplication.ModalResponse) -> Void = { response in
            switch response {
            case .alertFirstButtonReturn: chooseFile(for: window)
            case .alertSecondButtonReturn:
                let pane = source.kind == .safari ? "Privacy_AllFiles" : "Privacy_AppBundles"
                if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)") { NSWorkspace.shared.open(url) }
            default: break
            }
        }
        if let window { alert.beginSheetModal(for: window, completionHandler: finish) } else { finish(alert.runModal()) }
    }

    private static func report(_ result: AshaImportResult, from name: String, for window: NSWindow?) {
        var lines: [String] = []
        if result.bookmarks > 0 { lines.append(ashaText("Bookmarks: %d", result.bookmarks)) }
        if result.history > 0 { lines.append(ashaText("History: %d pages", result.history)) }
        if result.passwords > 0 { lines.append(ashaText("Passwords: %d", result.passwords)) }
        if result.skippedPasswords > 0 { lines.append(ashaText("Passwords skipped: %d (not HTTPS or not saved)", result.skippedPasswords)) }
        if lines.isEmpty { lines.append(ashaText("Everything from here is already in Asha.")) }
        show(ashaText("Imported from %@", name), lines.joined(separator: "\n"), for: window)
    }

    private static func show(_ title: String, _ text: String, for window: NSWindow?) {
        // After a sheet closes, the next one waits a moment for it to go.
        DispatchQueue.main.async {
            let alert = NSAlert()
            alert.messageText = title
            alert.informativeText = text
            if let window { alert.beginSheetModal(for: window) } else { alert.runModal() }
        }
    }
}
