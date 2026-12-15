import AppKit

@main struct NavigationTests {
    static func main() {
        let home = URL(string: "asha://home")!
        let about = URL(string: "asha://about")!
        let site = URL(string: "https://example.com")!
        var history = AshaNavigationHistory()
        precondition(!history.canGoBack && !history.canGoForward)
        precondition(history.move(-1) == nil && history.move(1) == nil)
        history.record(home)
        history.record(home)
        precondition(history.entries == [home])
        history.record(about)
        precondition(history.canGoBack && !history.canGoForward)
        precondition(history.move(-1) == home)
        precondition(!history.canGoBack && history.canGoForward)
        precondition(history.move(1) == about)
        precondition(history.move(-1) == home)
        history.record(site)
        precondition(history.entries == [home, site] && !history.canGoForward)
        let redirected = URL(string: "https://www.example.com/")!
        history.replaceCurrent(redirected)
        precondition(history.entries == [home, redirected])
        precondition(history.move(-1) == home && history.move(1) == redirected)
        var otherTab = AshaNavigationHistory()
        otherTab.record(about)
        precondition(!otherTab.canGoBack && history.canGoBack)
        for allowed in ["about:srcdoc", "about:blank", "about:blank#top", "blob:http://127.0.0.1/1d2e", "data:text/html,hi"] {
            precondition(AshaNavigationPolicy.allowsInSubframe(URL(string: allowed)!), allowed)
        }
        for blocked in ["javascript:alert(1)", "about:config", "asha://home", "ftp://example.com/"] {
            precondition(!AshaNavigationPolicy.allowsInSubframe(URL(string: blocked)!), blocked)
        }
        precondition(ashaTabIndex(forShortcut: 1, tabCount: 0) == nil)
        precondition(ashaTabIndex(forShortcut: 3, tabCount: 5) == 2)
        for number in 6...9 { precondition(ashaTabIndex(forShortcut: number, tabCount: 5) == 4) }
        precondition(ashaTabIndex(forShortcut: 8, tabCount: 12) == 7)
        precondition(ashaTabIndex(forShortcut: 9, tabCount: 12) == 11)
        precondition(ashaTabIndex(forShortcut: 9, tabCount: 9) == 8)
        let suite = "asha-zoom-test-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        precondition(AshaPageZoom.saved(in: defaults) == 1, "no saved zoom means actual size")
        AshaPageZoom.save(1.21, in: defaults)
        precondition(AshaPageZoom.saved(in: defaults) == 1.21)
        AshaPageZoom.save(40, in: defaults)
        precondition(AshaPageZoom.saved(in: defaults) == 3, "a damaged value stays in range")
        AshaPageZoom.save(1.5, for: "www.youtube.com", in: defaults)
        precondition(AshaPageZoom.saved(for: "m.youtube.com", in: defaults) == 1.5, "www. and m. are the same site")
        precondition(AshaPageZoom.saved(for: "en.wikipedia.org", in: defaults) == 1, "other sites keep their own zoom")
        AshaPageZoom.save(1, for: "youtube.com", in: defaults)
        precondition(AshaPageZoom.saved(for: "youtube.com", in: defaults) == 1, "back to actual size")
        AshaPageZoom.save(0.01, in: defaults)
        precondition(AshaPageZoom.saved(in: defaults) == 0.5)
        print("Navigation history: traversal, branching, reload, redirect and tab isolation OK")
    }
}
