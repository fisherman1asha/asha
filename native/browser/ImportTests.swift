import AppKit

// Run: swiftc -parse-as-library ImportTests.swift <every Asha*.swift in build.sh except AshaBrowser.swift> -o /tmp/import && /tmp/import
final class MemoryPasswords: AshaPasswordBackend {
    var items: [AshaSavedLogin: String] = [:]
    func logins() -> [AshaSavedLogin] { Array(items.keys) }
    func password(for login: AshaSavedLogin) -> String? { items[login] }
    func save(_ login: AshaSavedLogin, password: String) -> Bool { items[login] = password; return true }
    func remove(_ login: AshaSavedLogin) -> Bool { items[login] = nil; return true }
}

@main struct ImportTests {
    static let manager = FileManager.default
    static func sqlite(_ file: URL, _ sql: String) {
        let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/bin/sqlite3"); p.arguments = [file.path, sql]
        try! p.run(); p.waitUntilExit(); precondition(p.terminationStatus == 0, "sqlite fixture")
    }
    static func write(_ text: String, _ url: URL) { try! manager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true); try! text.write(to: url, atomically: true, encoding: .utf8) }

    static func main() {
        let home = manager.temporaryDirectory.appendingPathComponent("asha-import-\(UUID().uuidString)")
        defer { try? manager.removeItem(at: home) }
        let support = home.appendingPathComponent("Library/Application Support")

        // Chromium (here Helium): bar, a folder in it, Other; history in microseconds since 1601.
        let helium = support.appendingPathComponent("net.imput.helium/Default")
        write("""
        {"roots":{"bookmark_bar":{"type":"folder","name":"Bookmarks bar","children":[
          {"type":"url","name":"Asha","url":"https://asha.app/","date_added":"13340000000000000"},
          {"type":"folder","name":"Music","children":[{"type":"url","name":"Bandcamp","url":"https://bandcamp.com/"}]}]},
         "other":{"type":"folder","name":"Other","children":[{"type":"url","name":"Wiki","url":"https://wikipedia.org/"},{"type":"url","name":"Bad","url":"javascript:alert(1)"}]},
         "synced":{"type":"folder","name":"Mobile","children":[]}}}
        """, helium.appendingPathComponent("Bookmarks"))
        let chromeTime = (Date(timeIntervalSince1970: 1_750_000_000).timeIntervalSince1970 + 11_644_473_600) * 1_000_000
        sqlite(helium.appendingPathComponent("History"), """
            CREATE TABLE urls(id INTEGER PRIMARY KEY, url TEXT, title TEXT, visit_count INTEGER, typed_count INTEGER, last_visit_time INTEGER, hidden INTEGER);
            INSERT INTO urls VALUES(1,'https://youtube.com/watch?v=1','Song',5,0,\(Int64(chromeTime)),0);
            INSERT INTO urls VALUES(2,'https://hidden.example/','Hidden',1,0,\(Int64(chromeTime)),1);
            INSERT INTO urls VALUES(3,'chrome://settings/','Settings',1,0,\(Int64(chromeTime)),0);
            """)

        // Firefox: roots by guid, a folder of my own, a tag that is not a bookmark.
        let firefox = support.appendingPathComponent("Firefox/Profiles/abcd.default-release")
        try! manager.createDirectory(at: firefox, withIntermediateDirectories: true)
        sqlite(firefox.appendingPathComponent("places.sqlite"), """
            CREATE TABLE moz_places(id INTEGER PRIMARY KEY, url TEXT, title TEXT, visit_count INTEGER, last_visit_date INTEGER, hidden INTEGER DEFAULT 0);
            CREATE TABLE moz_bookmarks(id INTEGER PRIMARY KEY, type INTEGER, fk INTEGER, parent INTEGER, title TEXT, dateAdded INTEGER, guid TEXT);
            INSERT INTO moz_places VALUES(1,'https://mozilla.org/','Mozilla',3,1750000000000000,0);
            INSERT INTO moz_places VALUES(2,'https://music.example/','Music site',1,1749000000000000,0);
            INSERT INTO moz_places VALUES(3,'https://tagged.example/','Tagged',1,NULL,0);
            INSERT INTO moz_bookmarks VALUES(1,2,NULL,0,'',0,'root________');
            INSERT INTO moz_bookmarks VALUES(2,2,NULL,1,'menu',0,'menu________');
            INSERT INTO moz_bookmarks VALUES(3,2,NULL,1,'toolbar',0,'toolbar_____');
            INSERT INTO moz_bookmarks VALUES(4,2,NULL,1,'tags',0,'tags________');
            INSERT INTO moz_bookmarks VALUES(10,2,NULL,3,'Listening',0,'folder000001');
            INSERT INTO moz_bookmarks VALUES(11,1,1,3,'Mozilla',1700000000000000,'bm1');
            INSERT INTO moz_bookmarks VALUES(12,1,2,10,'Music site',1700000000000000,'bm2');
            INSERT INTO moz_bookmarks VALUES(13,2,NULL,4,'rock',0,'tag1');
            INSERT INTO moz_bookmarks VALUES(14,1,3,13,NULL,0,'tagref');
            """)

        // Safari: Bookmarks.plist and History.db (seconds since 2001).
        let safari = home.appendingPathComponent("Library/Safari")
        try! manager.createDirectory(at: safari, withIntermediateDirectories: true)
        let plist: [String: Any] = ["WebBookmarkType": "WebBookmarkTypeList", "Title": "", "Children": [
            ["WebBookmarkType": "WebBookmarkTypeList", "Title": "BookmarksBar", "Children": [
                ["WebBookmarkType": "WebBookmarkTypeLeaf", "URLString": "https://apple.com/", "URIDictionary": ["title": "Apple"]],
                ["WebBookmarkType": "WebBookmarkTypeList", "Title": "Radio", "Children": [
                    ["WebBookmarkType": "WebBookmarkTypeLeaf", "URLString": "https://radio.example/", "URIDictionary": ["title": "Radio"]]]]]],
            ["WebBookmarkType": "WebBookmarkTypeList", "Title": "com.apple.ReadingList", "Children": [
                ["WebBookmarkType": "WebBookmarkTypeLeaf", "URLString": "https://later.example/", "URIDictionary": ["title": "Later"]]]]]]
        try! PropertyListSerialization.data(fromPropertyList: plist, format: .binary, options: 0).write(to: safari.appendingPathComponent("Bookmarks.plist"))
        sqlite(safari.appendingPathComponent("History.db"), """
            CREATE TABLE history_items(id INTEGER PRIMARY KEY, url TEXT, visit_count INTEGER);
            CREATE TABLE history_visits(id INTEGER PRIMARY KEY, history_item INTEGER, visit_time REAL, title TEXT);
            INSERT INTO history_items VALUES(1,'https://apple.com/music',2);
            INSERT INTO history_visits VALUES(1,1,770000000,'Apple Music');
            INSERT INTO history_visits VALUES(2,1,780000000,'Apple Music');
            """)

        // Finding them.
        let sources = AshaImporter.sources(home: home, hasChrome: false)
        precondition(AshaImporter.sources(home: home, hasChrome: true).first?.name == "Chrome", "Chrome is always offered where it is installed")
        precondition(sources.map(\.name) == ["Safari", "Firefox", "Helium"], "sources: \(sources.map(\.name))")

        let chromium = try! AshaImporter.read(sources[2])
        precondition(chromium.bookmarks.map(\.title) == ["Asha", "Bandcamp", "Wiki", "Bad"])
        precondition(chromium.bookmarks.map { $0.folder ?? "-" } == ["Helium", "Music", "Helium", "Helium"], "bar and Other are the browser's own")
        precondition(abs(chromium.history[0].date.timeIntervalSince1970 - 1_750_000_000) < 1, "1601 microseconds")
        precondition(chromium.history.map(\.url) == ["https://youtube.com/watch?v=1", "chrome://settings/"], "hidden rows skipped")

        let fox = try! AshaImporter.read(sources[1])
        precondition(Set(fox.bookmarks.map(\.title)) == ["Mozilla", "Music site"], "tags are not bookmarks: \(fox.bookmarks.map(\.title))")
        precondition(fox.bookmarks.first { $0.title == "Music site" }?.folder == "Listening" && fox.bookmarks.first { $0.title == "Mozilla" }?.folder == "Firefox")
        precondition(fox.history.map(\.title) == ["Mozilla", "Music site"], "never-visited places skipped, newest first")

        let apple = try! AshaImporter.read(sources[0])
        precondition(apple.bookmarks.map(\.title) == ["Apple", "Radio"] && apple.bookmarks.map { $0.folder ?? "-" } == ["Safari", "Radio"], "reading list skipped")
        precondition(apple.history.count == 1 && abs(apple.history[0].date.timeIntervalSinceReferenceDate - 780_000_000) < 1, "latest visit, 2001 seconds")

        // A Profiles folder listed without its profile (as when macOS hides it) still reads the newest one.
        let listed = AshaImportSource(kind: .firefox, name: "Firefox", browser: "Firefox", folder: support.appendingPathComponent("Firefox/Profiles"))
        precondition((try? AshaImporter.read(listed))?.bookmarks.count == 2)
        precondition((try? AshaImporter.read(AshaImportSource(kind: .safari, name: "Safari", browser: "Safari", folder: home.appendingPathComponent("nowhere")))) == nil)

        // Exported files: a bookmarks page, Safari's export folder in a zip, and password CSVs.
        let page = """
        <!DOCTYPE NETSCAPE-Bookmark-file-1><DL><p>
        <DT><H3 PERSONAL_TOOLBAR_FOLDER="true">Bookmarks bar</H3><DL><p>
          <DT><A HREF="https://a.example/?x=1&amp;y=2" ADD_DATE="1700000000">A &amp; B</A>
          <DT><H3>Jazz</H3><DL><p><DT><A HREF="https://jazz.example/">Jazz FM</A></DL><p>
          <DT><A HREF="https://after.example/">After</A>
        </DL><p></DL><p>
        """
        let marks = AshaImporter.htmlBookmarks(page, browser: "Chrome")
        precondition(marks.map(\.url) == ["https://a.example/?x=1&y=2", "https://jazz.example/", "https://after.example/"])
        precondition(marks.map(\.title) == ["A & B", "Jazz FM", "After"] && marks.map { $0.folder ?? "-" } == ["Chrome", "Jazz", "Chrome"], "folders close: \(marks.map { $0.folder ?? "-" })")
        precondition(abs(marks[0].created.timeIntervalSince1970 - 1_700_000_000) < 1)

        let export = root(home, "Safari Export")
        write(page, export.appendingPathComponent("Bookmarks.html"))
        write(#"{"metadata":{"browser_name":"Safari","data_type":"history"},"history":[{"url":"https://x.example/","title":"X","time_usec":1750000000000000,"visit_count":2}]}"#, export.appendingPathComponent("History.json"))
        write("Title,URL,Username,Password,Notes,OTPAuth\nExample,https://login.example/,me@example.com,\"pa,ss\"\"word\",,\n", export.appendingPathComponent("Passwords.csv"))
        let zip = home.appendingPathComponent("export.zip")
        let ditto = Process(); ditto.executableURL = URL(fileURLWithPath: "/usr/bin/ditto"); ditto.arguments = ["-c", "-k", "--keepParent", export.path, zip.path]
        try! ditto.run(); ditto.waitUntilExit()
        let exported = try! AshaImporter.read(file: zip)
        precondition(exported.bookmarks.count == 3 && exported.history.map(\.title) == ["X"] && exported.logins == [AshaImportedLogin(url: "https://login.example/", username: "me@example.com", password: "pa,ss\"word")])

        let chromeCSV = "name,url,username,password,note\nsite,https://c.example/,ann,secret,\n"
        let firefoxCSV = "\"url\",\"username\",\"password\",\"httpRealm\",\"formActionOrigin\",\"guid\",\"timeCreated\",\"timeLastUsed\",\"timePasswordChanged\"\r\n\"http://plain.example\",\"bob\",\"pw\",,\"\",\"{1}\",\"1\",\"1\",\"1\"\r\n"
        precondition(AshaImporter.csvLogins(chromeCSV) == [AshaImportedLogin(url: "https://c.example/", username: "ann", password: "secret")])
        precondition(AshaImporter.csvLogins(firefoxCSV) == [AshaImportedLogin(url: "http://plain.example", username: "bob", password: "pw")])
        precondition(AshaImporter.csvLogins("a,b\n1,2\n").isEmpty, "unknown columns")

        // Into Asha: no duplicates, insecure logins skipped, history merged by date.
        let bookmarks = AshaBookmarkStore(file: nil, defaults: UserDefaults(suiteName: "asha.import.tests")!)
        let history = AshaHistoryStore(file: nil)
        let backend = MemoryPasswords()
        let passwords = AshaPasswordStore(backend: backend, defaults: UserDefaults(suiteName: "asha.import.tests")!)
        history.visit(URL(string: "https://youtube.com/watch?v=1")!)
        var batch = chromium
        batch.logins = AshaImporter.csvLogins(chromeCSV) + AshaImporter.csvLogins(firefoxCSV)
        let first = AshaImporter.apply(batch, bookmarks: bookmarks, history: history, passwords: passwords)
        precondition(first == AshaImportResult(bookmarks: 3, history: 0, passwords: 1, skippedPasswords: 1), "first: \(first)")
        precondition(bookmarks.bookmarks.first { $0.title == "Bandcamp" }?.folder == "Music")
        precondition(backend.items.count == 1 && backend.items.values.first == "secret")
        let foxResult = AshaImporter.apply(fox, bookmarks: bookmarks, history: history, passwords: passwords)
        precondition(foxResult.bookmarks == 2 && foxResult.history == 2)
        precondition(history.entries.map(\.date) == history.entries.map(\.date).sorted(by: >), "history stays newest first")
        let again = AshaImporter.apply(batch, bookmarks: bookmarks, history: history, passwords: passwords)
        precondition(again.bookmarks == 0 && again.history == 0, "importing twice adds nothing")
        UserDefaults.standard.removePersistentDomain(forName: "asha.import.tests")
        print("ImportTests passed")
    }

    static func root(_ home: URL, _ name: String) -> URL { home.appendingPathComponent(name, isDirectory: true) }
}
