import AppKit

// Run: swiftc -parse-as-library SuggestionTests.swift <every Asha*.swift in build.sh except AshaBrowser.swift> -o /tmp/s && /tmp/s [--network]
@main struct SuggestionTests {
    static func main() {
        NSApplication.shared.setActivationPolicy(.accessory)
        let now = Date()
        func visit(_ url: String, _ title: String, daysAgo: Double, times: Int = 1) -> [AshaHistoryEntry] {
            (0..<times).map { _ in AshaHistoryEntry(id: UUID(), url: url, title: title, date: now.addingTimeInterval(-daysAgo * 86_400)) }
        }
        let history = visit("https://www.youtube.com/watch?v=1", "Cats - YouTube", daysAgo: 0, times: 6)
            + visit("https://www.youtube.com/", "YouTube", daysAgo: 1, times: 3)
            + visit("https://yandex.ru/", "Яндекс", daysAgo: 30, times: 2)
            + visit("https://github.com/apple/swift", "apple/swift: The Swift Programming Language", daysAgo: 2, times: 2)
            + visit("https://developer.apple.com/documentation/webkit", "WebKit | Apple Developer Documentation", daysAgo: 3)
            + visit("http://localhost:3000/admin", "Admin", daysAgo: 0)
        let bookmark = AshaBookmark(id: UUID(), kind: "link", url: "https://news.ycombinator.com/", title: "Hacker News", folder: nil, icon: nil, created: now)
        let tabID = UUID()
        let engine = AshaSuggestionEngine(AshaSuggestionInput(history: history, bookmarks: [bookmark],
            tabs: [.init(id: tabID, title: "Swift Forums", url: URL(string: "https://forums.swift.org/")!)], now: now))
        let search = { (q: String) in AshaSuggestionEngine.searchURL(q) }

        // Inline completion picks the most used site and keeps its real address.
        precondition(engine.suggest("y", defaultURL: nil, searchName: "S").completion == nil, "one letter is too little")
        var r = engine.suggest("yo", defaultURL: nil, searchName: "S")
        precondition(r.completion == "utube.com", "yo → youtube.com, got \(r.completion ?? "nil")")
        precondition(r.completionURL?.absoluteString == "https://www.youtube.com/")
        precondition(r.rows.first?.kind == .go && r.rows.first?.url.absoluteString == "https://www.youtube.com/")
        precondition(engine.suggest("ya", defaultURL: nil, searchName: "S").completion == nil, "a rare site doesn't take over")
        precondition(engine.suggest("yandex.", defaultURL: nil, searchName: "S").completion == "ru")
        precondition(engine.suggest("YOU", defaultURL: nil, searchName: "S").completion == "tube.com", "case-insensitive")
        precondition(engine.suggest("loc", defaultURL: nil, searchName: "S").completion == nil)
        // Past the site name a whole address completes.
        r = engine.suggest("youtube.com/w", defaultURL: nil, searchName: "S")
        precondition(r.completion == "atch?v=1" && r.completionURL?.absoluteString == "https://www.youtube.com/watch?v=1", "path completion: \(r.completion ?? "nil")")
        precondition(engine.suggest("youtube.com", defaultURL: nil, searchName: "S").completion == nil, "the site, not its last page")
        precondition(engine.suggest("y", defaultURL: nil, searchName: "S", completing: false).completion == nil, "no completion when deleting")
        precondition(engine.suggest("zzz", defaultURL: search("zzz"), searchName: "S").completion == nil)

        // The site itself, not a place on its page visited before.
        let arc = AshaSuggestionEngine(AshaSuggestionInput(history: visit("https://arc.net/#sidebar", "Arc", daysAgo: 0, times: 9), bookmarks: [], tabs: [], now: now))
        r = arc.suggest("arc.net", defaultURL: URL(string: "https://arc.net"), searchName: "S")
        precondition(r.completion == nil && r.rows.first?.url.absoluteString == "https://arc.net")
        precondition(!r.rows.contains { $0.url.absoluteString.contains("#") } && r.rows.count == 1)
        precondition(ashaWithoutAnchor("https://a.b/#/inbox") == "https://a.b/#/inbox" && ashaWithoutAnchor("https://a.b/c#d") == "https://a.b/c")

        // Without a completion the first row is what Return does.
        r = engine.suggest("swift language", defaultURL: search("swift language"), searchName: "Search")
        precondition(r.rows.first == AshaSuggestion(kind: .search, title: "swift language", detail: "Search", url: search("swift language")!))
        precondition(r.rows.contains { $0.url.absoluteString == "https://github.com/apple/swift" }, "words match titles")

        // Open tabs come before history, as Switch to Tab.
        r = engine.suggest("swift", defaultURL: search("swift"), searchName: "S", completing: false)
        precondition(r.rows[1].kind == .tab(tabID), "tab row second: \(r.rows.map(\.kind))")
        precondition(r.rows.contains { $0.kind == .history && $0.detail == "github.com/apple/swift" })

        // Bookmarks are marked and found by title.
        r = engine.suggest("hacker", defaultURL: search("hacker"), searchName: "S", completing: false)
        precondition(r.rows.contains { $0.kind == .bookmark && $0.title == "Hacker News" })

        // Frequent and recent pages rank first; no address repeats.
        r = engine.suggest("youtube", defaultURL: search("youtube"), searchName: "S", completing: false)
        let sites = r.rows.filter { $0.kind == .history }
        precondition(sites.first?.url.absoluteString == "https://www.youtube.com/watch?v=1", "frecency order")
        precondition(Set(r.rows.map { $0.url }).count == r.rows.count, "no duplicates")
        precondition(r.rows.count <= 7)
        precondition(engine.suggest("   ", defaultURL: nil, searchName: "S").rows.isEmpty)

        // An empty history still gives the Return row.
        let empty = AshaSuggestionEngine(AshaSuggestionInput(history: [], bookmarks: [], tabs: []))
        r = empty.suggest("example.org", defaultURL: URL(string: "https://example.org"), searchName: "S")
        precondition(r.rows == [AshaSuggestion(kind: .go, title: "example.org", detail: "https://example.org", url: URL(string: "https://example.org")!)])
        precondition(ashaTypedForm("https://www.Example.com/") == "Example.com")

        precondition(AshaSearchSuggestions.parse(Data(#"["cat",["cat videos","cats"]]"#.utf8)) == ["cat videos", "cats"])
        precondition(AshaSearchSuggestions.parse(Data("oops".utf8)).isEmpty)

        // 5,000 history entries stay fast enough to rank on every keystroke.
        let big = (0..<5_000).map { AshaHistoryEntry(id: UUID(), url: "https://site\($0 % 900).example.com/page\($0)", title: "Page \($0)", date: now.addingTimeInterval(Double(-$0 * 600))) }
        let started = Date()
        let bigEngine = AshaSuggestionEngine(AshaSuggestionInput(history: big, bookmarks: [], tabs: [], now: now))
        for query in ["s", "si", "sit", "site1", "page 4", "example"] { _ = bigEngine.suggest(query, defaultURL: nil, searchName: "S") }
        let elapsed = Date().timeIntervalSince(started)
        precondition(elapsed < 0.5, "ranking too slow: \(elapsed)s")

        // The list: arrows move, wrap, and a click chooses.
        let window = NSWindow(contentRect: NSRect(x: 200, y: 400, width: 700, height: 200), styleMask: [.titled], backing: .buffered, defer: false)
        let anchor = NSView(frame: NSRect(x: 20, y: 150, width: 600, height: 30))
        window.contentView!.addSubview(anchor)
        window.orderFrontRegardless()
        let list = AshaAddressSuggestionsController()
        var chosen: AshaSuggestion?
        list.onChoose = { chosen = $0 }
        r = engine.suggest("swift", defaultURL: search("swift"), searchName: "S", completing: false)
        list.show(r.rows, below: anchor)
        precondition(list.isVisible && list.selected == 0)
        precondition(list.move(by: 1) && list.selectedSuggestion == r.rows[1])
        precondition(list.move(by: -2) && list.selected == r.rows.count - 1, "wraps")
        precondition(window.childWindows?.first?.frame.maxY ?? 0 <= window.convertToScreen(anchor.frame).minY, "list below the field")
        list.onChoose?(list.selectedSuggestion!)
        precondition(chosen == r.rows.last)
        list.hide()
        precondition(!list.isVisible && !list.move(by: 1))

        if CommandLine.arguments.contains("--network") {
            var got: [String]?
            let fetcher = AshaSearchSuggestions()
            fetcher.fetch("weather in") { got = $0 }
            let end = Date().addingTimeInterval(6)
            while got == nil, Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
            precondition((got?.count ?? 0) > 0, "DuckDuckGo suggestions arrive: \(String(describing: got))")
            print("network:", got!.prefix(4))
        }
        print("SuggestionTests passed")
        exit(0)
    }
}
