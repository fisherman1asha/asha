import AppKit

// Address bar suggestions: open tabs, bookmarks and history ranked by how often
// and how recently a page was opened, inline completion of the most likely
// site, and search engine suggestions.

struct AshaSuggestion: Equatable {
    enum Kind: Equatable { case go, search, history, bookmark, tab(UUID), searchSuggestion, command(String) }
    let kind: Kind
    let title: String
    let detail: String
    let url: URL
    // For commands: their own icon and keyboard shortcut.
    var symbol: String? = nil
    var trailing: String? = nil
}

struct AshaSuggestionInput {
    struct Tab { let id: UUID; let title: String; let url: URL }
    var history: [AshaHistoryEntry]
    var bookmarks: [AshaBookmark]
    var tabs: [Tab]
    var now = Date()
}

// The part of an address people type: no scheme, no "www.", no trailing slash.
func ashaTypedForm(_ address: String) -> String {
    var value = address
    for prefix in ["https://", "http://"] where value.lowercased().hasPrefix(prefix) { value.removeFirst(prefix.count) }
    if value.lowercased().hasPrefix("www.") { value.removeFirst(4) }
    if value.hasSuffix("/") { value.removeLast() }
    return value
}

// A place within a page (arc.net/#sidebar) is the same page. Some sites keep
// their real addresses after the #, as #/inbox or #!/inbox: those stay.
func ashaWithoutAnchor(_ address: String) -> String {
    guard let hash = address.firstIndex(of: "#") else { return address }
    let anchor = address[address.index(after: hash)...]
    return anchor.contains("/") || anchor.hasPrefix("!") ? address : String(address[..<hash])
}

final class AshaSuggestionEngine {
    struct Result: Equatable {
        var rows: [AshaSuggestion]
        // Text to add after what was typed, and the address it stands for.
        var completion: String?
        var completionURL: URL?
    }

    private struct Site {
        let url: String
        var title: String
        var score: Double
        var bookmarked = false
        let typed: String
    }

    private let input: AshaSuggestionInput
    private let sites: [Site]
    private let hosts: [(typed: String, url: URL, score: Double)]

    init(_ input: AshaSuggestionInput) {
        self.input = input
        var byURL: [String: Site] = [:]
        var order: [String] = []
        // Frecency: every visit counts, recent ones more (a week's half-life).
        for var entry in input.history {
            entry.url = ashaWithoutAnchor(entry.url)
            let age = max(0, input.now.timeIntervalSince(entry.date)) / 86_400
            let weight = pow(0.5, age / 7)
            if byURL[entry.url] == nil {
                byURL[entry.url] = Site(url: entry.url, title: entry.title, score: 0, typed: ashaTypedForm(entry.url))
                order.append(entry.url)
            }
            byURL[entry.url]!.score += weight
            if byURL[entry.url]!.title.isEmpty { byURL[entry.url]!.title = entry.title }
        }
        for bookmark in input.bookmarks {
            if byURL[bookmark.url] == nil {
                byURL[bookmark.url] = Site(url: bookmark.url, title: bookmark.title, score: 0, typed: ashaTypedForm(bookmark.url))
                order.append(bookmark.url)
            }
            byURL[bookmark.url]!.bookmarked = true
            byURL[bookmark.url]!.score += 2
            if !bookmark.title.isEmpty { byURL[bookmark.url]!.title = bookmark.title }
        }
        sites = order.compactMap { byURL[$0] }

        var hostScores: [String: (url: URL, score: Double, best: Double)] = [:]
        for site in sites {
            guard let url = URL(string: site.url), let host = url.host, let scheme = url.scheme, ["http", "https"].contains(scheme) else { continue }
            let authority = url.port.map { "\(host):\($0)" } ?? host
            let typed = ashaTypedForm(authority)
            guard let root = URL(string: "\(scheme)://\(authority)/") else { continue }
            var entry = hostScores[typed] ?? (root, 0, 0)
            entry.score += site.score
            // The scheme and "www." people actually reach the site with.
            if site.score > entry.best { entry.url = root; entry.best = site.score }
            hostScores[typed] = entry
        }
        hosts = hostScores.map { ($0.key, $0.value.url, $0.value.score) }.sorted { $0.score > $1.score }
    }

    func suggest(_ rawQuery: String, defaultURL: URL?, searchName: String, completing: Bool = true) -> Result {
        let query = rawQuery.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty else { return Result(rows: []) }
        let lower = query.lowercased()
        var result = Result(rows: [])

        // Inline completion only for something that looks like the start of an address.
        if completing, !query.contains(" "), let (completion, url) = complete(lower) {
            result.completion = completion
            result.completionURL = url
        }

        var seen = Set<String>()
        func key(_ url: URL) -> String { ashaTypedForm(url.absoluteString).lowercased() }

        if let url = result.completionURL {
            let typed = ashaTypedForm(url.absoluteString)
            let title = sites.first { ashaTypedForm($0.url).lowercased() == typed.lowercased() }?.title ?? ""
            result.rows.append(AshaSuggestion(kind: .go, title: title.isEmpty ? typed : title, detail: typed, url: url))
            seen.insert(key(url))
        } else if let url = defaultURL {
            if url.host == "duckduckgo.com", url.path == "/", let terms = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "q" })?.value {
                result.rows.append(AshaSuggestion(kind: .search, title: terms, detail: searchName, url: url))
            } else {
                result.rows.append(AshaSuggestion(kind: .go, title: ashaTypedForm(url.absoluteString), detail: url.absoluteString, url: url))
                seen.insert(key(url))
            }
        }

        let words = lower.split(separator: " ").map(String.init)
        func matchStrength(title: String, typed: String) -> Double? {
            let title = title.lowercased(), typed = typed.lowercased()
            var strength = 1.0
            for word in words {
                if typed.hasPrefix(word) { strength *= 4 }
                else if title.hasPrefix(word) || title.contains(" " + word) || typed.contains("." + word) || typed.contains("/" + word) { strength *= 2 }
                else if !title.contains(word) && !typed.contains(word) { return nil }
            }
            return strength
        }

        var tabRows: [AshaSuggestion] = []
        for tab in input.tabs where tab.url.scheme == "http" || tab.url.scheme == "https" {
            guard matchStrength(title: tab.title, typed: ashaTypedForm(tab.url.absoluteString)) != nil, !seen.contains(key(tab.url)) else { continue }
            seen.insert(key(tab.url))
            tabRows.append(AshaSuggestion(kind: .tab(tab.id), title: tab.title.isEmpty ? ashaTypedForm(tab.url.absoluteString) : tab.title, detail: ashaTypedForm(tab.url.absoluteString), url: tab.url))
            if tabRows.count == 2 { break }
        }
        result.rows += tabRows

        let ranked = sites.compactMap { site -> (Site, Double)? in
            guard let strength = matchStrength(title: site.title, typed: site.typed) else { return nil }
            return (site, strength * (site.score + 0.1))
        }.sorted { $0.1 > $1.1 }
        var siteRows = 0
        for (site, _) in ranked {
            guard siteRows < 6 - tabRows.count, let url = URL(string: site.url), !seen.contains(key(url)) else { continue }
            seen.insert(key(url))
            result.rows.append(AshaSuggestion(kind: site.bookmarked ? .bookmark : .history, title: site.title.isEmpty ? site.typed : site.title, detail: site.typed, url: url))
            siteRows += 1
        }
        return result
    }

    private func complete(_ lower: String) -> (String, URL)? {
        // Return follows the completion, so it takes more than one letter, and a site
        // that is really visited: one stray visit doesn't turn a search into a site.
        // A name typed with its dot is an address already.
        guard lower.count >= 2 else { return nil }
        if let host = hosts.first(where: { $0.typed.lowercased().hasPrefix(lower) && $0.typed.count > lower.count && ($0.score >= 1.5 || lower.contains(".")) }) {
            return (String(host.typed.dropFirst(lower.count)), host.url)
        }
        // A whole visited address completes only once its path is begun: "youtube.com"
        // is YouTube, not the last video.
        guard lower.contains("/"), lower.last != "/" else { return nil }
        let best = sites.filter { $0.typed.lowercased().hasPrefix(lower) && $0.typed.count > lower.count }.max { $0.score < $1.score }
        guard let best, let url = URL(string: best.url) else { return nil }
        return (String(best.typed.dropFirst(lower.count)), url)
    }

    static func searchURL(_ terms: String) -> URL? {
        var search = URLComponents(string: "https://duckduckgo.com/")
        search?.queryItems = [URLQueryItem(name: "q", value: terms)]
        return search?.url
    }
}

// DuckDuckGo, the browser's search engine, suggests completions for search
// terms. Only typed text that doesn't look like an address is sent.
final class AshaSearchSuggestions {
    private var task: URLSessionDataTask?
    private var pending: DispatchWorkItem?
    private let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 3
        configuration.httpCookieStorage = nil
        configuration.urlCache = nil
        return URLSession(configuration: configuration)
    }()

    static func parse(_ data: Data) -> [String] {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [Any], json.count > 1, let list = json[1] as? [String] else { return [] }
        return list
    }

    func cancel() {
        pending?.cancel(); pending = nil
        task?.cancel(); task = nil
    }

    func fetch(_ query: String, completion: @escaping ([String]) -> Void) {
        cancel()
        let terms = query.trimmingCharacters(in: .whitespaces)
        guard terms.count >= 2, terms.count <= 120, !terms.hasPrefix("/"), !terms.contains("://") else { return }
        var parts = URLComponents(string: "https://duckduckgo.com/ac/")!
        parts.queryItems = [URLQueryItem(name: "q", value: terms), URLQueryItem(name: "type", value: "list")]
        guard let url = parts.url else { return }
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.task = self.session.dataTask(with: url) { data, _, _ in
                let list = data.map(Self.parse) ?? []
                DispatchQueue.main.async { completion(list) }
            }
            self.task?.resume()
        }
        pending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12, execute: work)
    }
}

// MARK: Dropdown

private final class SuggestionRow: NSView {
    var onClick: (() -> Void)?
    var onHover: (() -> Void)?
    private let highlight = NSView()
    private var tracking: NSTrackingArea?

    init(_ suggestion: AshaSuggestion, palette: AshaPalette) {
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        highlight.wantsLayer = true
        highlight.layer?.cornerRadius = 7
        highlight.translatesAutoresizingMaskIntoConstraints = false
        addSubview(highlight)

        let symbol: String
        var trailing: String?
        switch suggestion.kind {
        case .go: symbol = "globe"
        case .search, .searchSuggestion: symbol = "magnifyingglass"
        case .history: symbol = "clock"
        case .bookmark: symbol = "star"
        case .tab: symbol = "square.on.square"; trailing = ashaText("Switch to Tab")
        case .command: symbol = suggestion.symbol ?? "command"; trailing = suggestion.trailing
        }
        let icon = NSImageView(image: NSImage(systemSymbolName: symbol, accessibilityDescription: nil) ?? NSImage())
        icon.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 12, weight: .medium)
        icon.contentTintColor = palette.secondary
        let title = NSTextField(labelWithString: suggestion.title)
        title.font = .systemFont(ofSize: 13.5, weight: .medium)
        title.textColor = palette.text
        title.lineBreakMode = .byTruncatingTail
        title.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let detailText = suggestion.kind == .searchSuggestion ? "" : suggestion.detail
        let detail = NSTextField(labelWithString: detailText == suggestion.title ? "" : detailText)
        detail.font = .systemFont(ofSize: 12)
        detail.textColor = palette.secondary
        detail.lineBreakMode = .byTruncatingMiddle
        detail.setContentCompressionResistancePriority(.defaultLow - 1, for: .horizontal)
        detail.setContentHuggingPriority(.defaultLow, for: .horizontal)
        var views: [NSView] = [icon, title, detail]
        if let trailing {
            let label = NSTextField(labelWithString: trailing)
            label.font = .systemFont(ofSize: 12, weight: .medium)
            if case .command = suggestion.kind { label.textColor = palette.secondary } else { label.textColor = palette.accent }
            views.append(label)
        }
        let stack = NSStackView(views: views)
        stack.orientation = .horizontal
        stack.spacing = 9
        stack.alignment = .centerY
        stack.translatesAutoresizingMaskIntoConstraints = false
        stack.setCustomSpacing(12, after: title)
        addSubview(stack)
        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 32),
            highlight.topAnchor.constraint(equalTo: topAnchor), highlight.bottomAnchor.constraint(equalTo: bottomAnchor),
            highlight.leadingAnchor.constraint(equalTo: leadingAnchor), highlight.trailingAnchor.constraint(equalTo: trailingAnchor),
            icon.widthAnchor.constraint(equalToConstant: 18),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -10),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel([suggestion.title, detailText, trailing ?? ""].filter { !$0.isEmpty }.joined(separator: ", "))
    }
    required init?(coder: NSCoder) { fatalError() }

    func setSelected(_ selected: Bool, palette: AshaPalette) {
        highlight.layer?.backgroundColor = selected ? palette.accent.withAlphaComponent(0.2).cgColor : NSColor.clear.cgColor
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        tracking = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self)
        addTrackingArea(tracking!)
    }
    override func mouseEntered(with event: NSEvent) { onHover?() }
    override func mouseDown(with event: NSEvent) {}
    override func mouseUp(with event: NSEvent) { if bounds.contains(convert(event.locationInWindow, from: nil)) { onClick?() } }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

private final class SuggestionPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

final class AshaAddressSuggestionsController {
    var onChoose: ((AshaSuggestion) -> Void)?
    private(set) var rows: [AshaSuggestion] = []
    private(set) var selected = 0
    private var panel: SuggestionPanel?
    private var rowViews: [SuggestionRow] = []
    private weak var anchor: NSView?
    // Where the pointer was when the list last changed.
    private var pointer: NSPoint?

    var isVisible: Bool { panel?.isVisible == true && !rows.isEmpty }
    var selectedSuggestion: AshaSuggestion? { rows.indices.contains(selected) ? rows[selected] : nil }

    func show(_ rows: [AshaSuggestion], below anchor: NSView, keepSelection: Bool = false) {
        let previous = keepSelection ? selectedSuggestion : nil
        self.rows = rows
        self.anchor = anchor
        selected = previous.flatMap { rows.firstIndex(of: $0) } ?? 0
        guard !rows.isEmpty, let window = anchor.window else { hide(); return }
        pointer = NSEvent.mouseLocation
        let panel = self.panel ?? makePanel()
        let palette = AshaThemeStore.shared.selected.palette
        let glass = panel.contentView as! AshaGlassView
        glass.applyTint(AshaThemeStore.shared.selected.glassTint, opacity: 0.72)
        glass.subviews.filter { $0 is NSStackView }.forEach { $0.removeFromSuperview() }
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.spacing = 1
        stack.translatesAutoresizingMaskIntoConstraints = false
        rowViews = rows.enumerated().map { index, suggestion in
            let row = SuggestionRow(suggestion, palette: palette)
            // The list opens under a resting pointer; only a moving one chooses.
            row.onHover = { [weak self] in
                guard let self, self.pointer != NSEvent.mouseLocation else { return }
                self.pointer = nil
                self.select(index)
            }
            row.onClick = { [weak self] in self?.onChoose?(suggestion) }
            stack.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
            return row
        }
        glass.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: glass.topAnchor, constant: 6),
            stack.leadingAnchor.constraint(equalTo: glass.leadingAnchor, constant: 6),
            stack.trailingAnchor.constraint(equalTo: glass.trailingAnchor, constant: -6)
        ])
        select(selected)
        let rect = window.convertToScreen(anchor.convert(anchor.bounds, to: nil))
        let width = max(rect.width, 420)
        let height = CGFloat(rows.count) * 33 + 11
        panel.setFrame(NSRect(x: rect.minX, y: rect.minY - 6 - height, width: width, height: height), display: true)
        if panel.parent !== window {
            panel.parent?.removeChildWindow(panel)
            window.addChildWindow(panel, ordered: .above)
        }
        panel.orderFront(nil)
    }

    func hide() {
        rows = []
        // Even when it can't be seen: macOS takes it off the screen itself when another app
        // comes to the front, and puts back a list that wasn't closed then.
        guard let panel else { return }
        panel.parent?.removeChildWindow(panel)
        panel.orderOut(nil)
    }

    // Moves the selection; returns false when there is no list to move in.
    func move(by delta: Int) -> Bool {
        guard isVisible else { return false }
        select((selected + delta + rows.count) % rows.count)
        return true
    }

    private func select(_ index: Int) {
        selected = index
        let palette = AshaThemeStore.shared.selected.palette
        for (offset, view) in rowViews.enumerated() { view.setSelected(offset == index, palette: palette) }
    }

    private func makePanel() -> SuggestionPanel {
        let panel = SuggestionPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.isFloatingPanel = false
        panel.hasShadow = true
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hidesOnDeactivate = true
        panel.isReleasedWhenClosed = false
        let glass = AshaGlassView()
        glass.material = .popover
        glass.blendingMode = .behindWindow
        glass.wantsLayer = true
        glass.layer?.cornerRadius = 12
        glass.layer?.masksToBounds = true
        panel.contentView = glass
        self.panel = panel
        return panel
    }
}
