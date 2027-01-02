import Foundation

// The tabs left open in Chrome and its relatives, from the journal they keep to bring
// tabs back after a restart (Default/Sessions/Session_*). It is a list of small commands:
// this tab is in that window, it went to this address, it was closed. Only addresses and
// titles are taken; form texts and page state in the same records are skipped.
enum AshaChromeTabs {
    struct Tab: Equatable { var url: String, title: String }

    // The newest journal that still has tabs in it: a browser that was just opened writes an empty one.
    static func read(profile: URL) -> [Tab] {
        let files = (try? FileManager.default.contentsOfDirectory(at: profile.appendingPathComponent("Sessions"), includingPropertiesForKeys: nil)) ?? []
        // The name ends in the time it was begun.
        let journals = files.filter { $0.lastPathComponent.hasPrefix("Session_") }.sorted { $0.lastPathComponent > $1.lastPathComponent }
        for file in journals.prefix(3) {
            guard let data = try? Data(contentsOf: file) else { continue }
            let tabs = parse(data)
            if !tabs.isEmpty { return tabs }
        }
        return []
    }

    static func parse(_ data: Data) -> [Tab] {
        let bytes = [UInt8](data)
        // Versions 1 and 3 are plain; the others are encrypted, and stay so.
        guard bytes.count > 8, bytes[0...3].elementsEqual("SNSS".utf8), let version = int(bytes, 4), version == 1 || version == 3 else { return [] }
        struct Page { var pages: [Int: Tab] = [:], current: Int?, window: Int?, place = 0, order = 0 }
        var tabs: [Int: Page] = [:], closed = Set<Int>(), closedWindows = Set<Int>(), at = 8, count = 0
        func tab(_ id: Int, _ change: (inout Page) -> Void) { change(&tabs[id, default: Page(order: count)]); count += 1 }
        while at + 3 <= bytes.count {
            let size = Int(bytes[at]) | Int(bytes[at + 1]) << 8, kind = bytes[at + 2], from = at + 3, to = at + 2 + size
            guard size > 0, to <= bytes.count else { break }
            at = to
            switch kind {
            case 0: // the tab's window: window, tab
                if to - from >= 8, let window = int(bytes, from), let id = int(bytes, from + 4) { tab(id) { $0.window = window } }
            case 2: // the tab's place in it: tab, index
                if to - from >= 8, let id = int(bytes, from), let place = int(bytes, from + 4) { tab(id) { $0.place = place } }
            case 6: // a page it went to: size, tab, index, address, title…
                var cursor = from + 4
                guard let id = take(bytes, &cursor, to), let index = take(bytes, &cursor, to),
                      let url = text(bytes, &cursor, to, wide: false), let title = text(bytes, &cursor, to, wide: true) else { continue }
                tab(id) { $0.pages[index] = Tab(url: url, title: title); $0.current = index }
            case 7: // the page it shows now: tab, index
                if to - from >= 8, let id = int(bytes, from), let index = int(bytes, from + 4) { tab(id) { $0.current = index } }
            case 16: if to - from >= 4, let id = int(bytes, from) { closed.insert(id) }
            case 17: if to - from >= 4, let id = int(bytes, from) { closedWindows.insert(id) }
            default: break
            }
        }
        var seen = Set<String>()
        return tabs.filter { !closed.contains($0.key) && !($0.value.window.map(closedWindows.contains) ?? false) }.values
            .sorted { ($0.window ?? 0, $0.place, $0.order) < ($1.window ?? 0, $1.place, $1.order) }
            .compactMap { page in page.current.flatMap { page.pages[$0] } ?? page.pages.max { $0.key < $1.key }?.value }
            .filter { ($0.url.hasPrefix("https://") || $0.url.hasPrefix("http://")) && seen.insert($0.url).inserted }
    }

    private static func int(_ bytes: [UInt8], _ at: Int) -> Int? {
        guard at >= 0, at + 4 <= bytes.count else { return nil }
        return Int(Int32(bitPattern: UInt32(bytes[at]) | UInt32(bytes[at + 1]) << 8 | UInt32(bytes[at + 2]) << 16 | UInt32(bytes[at + 3]) << 24))
    }
    private static func take(_ bytes: [UInt8], _ cursor: inout Int, _ end: Int) -> Int? {
        guard cursor + 4 <= end, let value = int(bytes, cursor) else { return nil }
        cursor += 4
        return value
    }
    // A length, then the letters, filled up to a multiple of four bytes.
    private static func text(_ bytes: [UInt8], _ cursor: inout Int, _ end: Int, wide: Bool) -> String? {
        guard let length = take(bytes, &cursor, end), length >= 0, length < 1 << 20 else { return nil }
        let size = wide ? length * 2 : length
        guard cursor + size <= end else { return nil }
        let part = bytes[cursor..<cursor + size]
        cursor += (size + 3) / 4 * 4
        if !wide { return String(decoding: part, as: UTF8.self) }
        let first = part.startIndex
        return String(decoding: (0..<length).map { UInt16(part[first + $0 * 2]) | UInt16(part[first + $0 * 2 + 1]) << 8 }, as: UTF16.self)
    }
}
