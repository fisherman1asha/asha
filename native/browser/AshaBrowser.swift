import AppKit
import Carbon
import WebKit
import UniformTypeIdentifiers
import ImageIO

private let appName = "Asha Browser"
private let homeURL = URL(string: "browser://home")!

private enum SurfaceKind: Equatable {
    case internalPage
    case web
}

private func surfaceKind(for url: URL) -> SurfaceKind? {
    switch url.scheme?.lowercased() {
    case "browser": return .internalPage
    case "http", "https": return .web
    case "file" where ["html", "htm", "xhtml"].contains(url.pathExtension.lowercased()): return .web
    default: return nil
    }
}

private func normalizedURL(_ rawValue: String) -> URL? {
    let value = rawValue.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !value.isEmpty else { return nil }
    if value.hasPrefix("/") { return URL(fileURLWithPath: value) }
    if let url = URL(string: value), surfaceKind(for: url) != nil { return url }
    // A single word is a search unless it is a host name: has a dot, a port, or is localhost.
    if !value.contains(" "), let url = URL(string: "https://\(value)"), let host = url.host,
       host.contains(".") || host == "localhost" || url.port != nil || host.hasPrefix("[") { return url }
    var search = URLComponents(string: "https://duckduckgo.com/")
    search?.queryItems = [URLQueryItem(name: "q", value: value)]
    return search?.url
}

private final class ClosureButton: NSButton {
    private let handler: () -> Void

    init(title: String, handler: @escaping () -> Void) {
        self.handler = handler
        super.init(frame: .zero)
        self.title = title
        target = self
        action = #selector(invoke)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    @objc private func invoke() { handler() }
}

private final class TrafficLightButton: NSButton {
    enum Kind {
        case close, minimize, zoom

        var color: NSColor {
            switch self {
            case .close: return NSColor(srgbRed: 1.00, green: 0.37, blue: 0.34, alpha: 1)
            case .minimize: return NSColor(srgbRed: 1.00, green: 0.74, blue: 0.18, alpha: 1)
            case .zoom: return NSColor(srgbRed: 0.16, green: 0.78, blue: 0.25, alpha: 1)
            }
        }

        var symbol: String {
            switch self {
            case .close: return "xmark"
            case .minimize: return "minus"
            case .zoom: return "arrow.up.left.and.arrow.down.right"
            }
        }

        var label: String {
            switch self {
            case .close: return ashaText("Close Window")
            case .minimize: return ashaText("Minimize Window")
            case .zoom: return ashaText("Enter Full Screen")
            }
        }
    }

    private let kind: Kind
    private var windowActive = true
    private var glyphVisible = false

    init(kind: Kind) {
        self.kind = kind
        super.init(frame: .zero)
        title = ""
        isBordered = false
        setAccessibilityLabel(kind.label)
        toolTip = kind.label
        translatesAutoresizingMaskIntoConstraints = false
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    // The system shows all three glyphs together when the pointer is over the group.
    func setGlyphVisible(_ visible: Bool) {
        glyphVisible = visible
        needsDisplay = true
    }

    func setWindowActive(_ active: Bool) {
        windowActive = active
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        let fill = windowActive || glyphVisible ? kind.color : NSColor(calibratedWhite: 0.5, alpha: 0.55)
        let rim = windowActive || glyphVisible ? fill.blended(withFraction: 0.3, of: .black) ?? fill : NSColor.black.withAlphaComponent(0.35)
        let circle = NSBezierPath(ovalIn: bounds.insetBy(dx: 0.25, dy: 0.25))
        fill.setFill()
        circle.fill()
        rim.setStroke()
        circle.lineWidth = 0.5
        circle.stroke()
        if isHighlighted {
            NSColor.black.withAlphaComponent(0.2).setFill()
            circle.fill()
        }
        guard glyphVisible else { return }
        let configuration = NSImage.SymbolConfiguration(pointSize: kind == .zoom ? 7 : 8, weight: .bold)
            .applying(NSImage.SymbolConfiguration(paletteColors: [NSColor.black.withAlphaComponent(0.6)]))
        guard let glyph = NSImage(systemSymbolName: kind.symbol, accessibilityDescription: nil)?.withSymbolConfiguration(configuration) else { return }
        glyph.draw(in: NSRect(x: (bounds.width - glyph.size.width) / 2, y: (bounds.height - glyph.size.height) / 2, width: glyph.size.width, height: glyph.size.height))
    }
}

private final class TrafficLightHoverArea: NSView {
    var onHover: ((Bool) -> Void)?
    private var tracking: NSTrackingArea?
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func updateTrackingAreas() {
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: .zero, options: [.activeAlways, .mouseEnteredAndExited, .inVisibleRect], owner: self)
        addTrackingArea(area)
        tracking = area
        super.updateTrackingAreas()
    }
    override func mouseEntered(with event: NSEvent) { onHover?(true) }
    override func mouseExited(with event: NSEvent) { onHover?(false) }
}

private final class TabFolderRow: NSView {
    private let toggle: () -> Void
    private let showMenu: (NSView) -> Void

    init(folder: AshaTabFolder, count: Int, toggle: @escaping () -> Void, menu: @escaping (NSView) -> Void) {
        self.toggle = toggle
        showMenu = menu
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        let palette = AshaThemeStore.shared.selected.palette
        let button = NSButton(title: "", target: self, action: #selector(activate))
        button.isBordered = false
        button.setAccessibilityLabel(folder.name)
        let chevron = NSImageView(image: NSImage(systemSymbolName: folder.collapsed ? "chevron.right" : "chevron.down", accessibilityDescription: nil) ?? NSImage())
        chevron.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 12, weight: .semibold)
        chevron.contentTintColor = palette.accent
        let name = NSTextField(labelWithString: folder.name)
        name.font = .systemFont(ofSize: 12, weight: .semibold)
        name.textColor = palette.text
        name.lineBreakMode = .byTruncatingTail
        let number = NSTextField(labelWithString: String(count))
        number.font = .systemFont(ofSize: 11)
        number.textColor = palette.secondary
        for view in [button, chevron, name, number] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 28),
            button.topAnchor.constraint(equalTo: topAnchor), button.bottomAnchor.constraint(equalTo: bottomAnchor),
            button.leadingAnchor.constraint(equalTo: leadingAnchor), button.trailingAnchor.constraint(equalTo: trailingAnchor),
            chevron.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            chevron.centerYAnchor.constraint(equalTo: centerYAnchor),
            chevron.widthAnchor.constraint(equalToConstant: 18),
            name.leadingAnchor.constraint(equalTo: chevron.trailingAnchor, constant: 6),
            name.trailingAnchor.constraint(lessThanOrEqualTo: number.leadingAnchor, constant: -6),
            name.centerYAnchor.constraint(equalTo: centerYAnchor),
            number.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            number.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
    }
    required init?(coder: NSCoder) { fatalError() }
    @objc private func activate() { toggle() }
    override func rightMouseDown(with event: NSEvent) { showMenu(self) }
}

// In WebView mode the hidden native controls stay the source of truth, so every
// place that updates them reaches the interface without knowing it exists.
private final class MirroredTextField: NSTextField {
    var onChange: (() -> Void)?
    override var stringValue: String { didSet { onChange?() } }
    // The first click selects the whole address; later clicks place the caret.
    // The click sets the caret while the button is down, so select after release.
    override func becomeFirstResponder() -> Bool {
        let accepted = super.becomeFirstResponder()
        if accepted, NSApp.currentEvent?.type == .leftMouseDown { selectAfterRelease() }
        return accepted
    }

    private func selectAfterRelease() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
            if NSEvent.pressedMouseButtons != 0 { self?.selectAfterRelease() }
            else { self?.currentEditor()?.selectAll(nil) }
        }
    }
}

private final class MirroredButton: NSButton {
    var onChange: (() -> Void)?
    override var isEnabled: Bool { didSet { onChange?() } }
    override var toolTip: String? { didSet { onChange?() } }
}

private final class BrowserTab {
    let id: UUID
    // Kept detached when the tab is in the background: not rendered, throttled by
    // WebKit, and its audio keeps playing.
    var parked: WKWebView?
    // The same for a tab shown by the Blink engine.
    var parkedBlink: AshaBlinkView?
    var folder: UUID?
    var lastActive = Date()
    var url: URL
    var title: String
    var icon: NSImage? { didSet { cachedIconDataURL = nil } }
    private var cachedIconDataURL: String?
    var iconDataURL: String? {
        if cachedIconDataURL == nil, let icon { cachedIconDataURL = AshaChromeController.faviconDataURL(icon) }
        return cachedIconDataURL
    }
    var history = AshaNavigationHistory()
    // The page shows a video in Picture in Picture, and whether Asha opened it
    // when the tab was left (it is closed again when the tab comes back).
    var pictureInPicture = false
    var automaticPictureInPicture = false
    // The last subframe that played a video, for embedded players.
    var mediaFrame: WKFrameInfo?

    init(url: URL, title: String? = nil, id: UUID = UUID()) {
        self.id = id
        self.url = url
        self.title = title ?? (url.scheme == "browser" ? ashaInternalPageTitle(url.host) : url.host ?? ashaText("New Tab"))
    }
}

func ashaInternalPageTitle(_ route: String?) -> String {
    switch route {
    case "about": return ashaText("About the Browser")
    case "history": return ashaText("History")
    case "bookmarks": return ashaText("Bookmarks")
    case "passwords": return ashaText("Passwords")
    case "flags": return ashaText("Flags")
    case "chat": return ashaText("Chat")
    default: return ashaText("New Tab")
    }
}

enum AshaTabDragPhase { case began, moved, ended }

// How large tabs are in the sidebar: two lines, one line, or icons in rows,
// as many to a row as the sidebar's width allows.
enum AshaTabSize: String, CaseIterable {
    case large, compact, icons
    static let changed = Notification.Name("AshaTabSizeChanged")
    static var current: AshaTabSize {
        get { AshaTabSize(rawValue: UserDefaults.standard.string(forKey: "asha-tab-size") ?? "") ?? .large }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: "asha-tab-size"); NotificationCenter.default.post(name: changed, object: nil) }
    }
    static func step(_ by: Int) {
        let all = allCases
        let index = all.firstIndex(of: current)! + by
        if all.indices.contains(index) { current = all[index] }
    }
    static let tile: CGFloat = 40
}

private final class VerticalTabRow: NSView {
    private let selectionButton: ClosureButton
    private let closeButton: ClosureButton
    private let showMenu: (NSView) -> Void
    private let select: () -> Void
    // Dragging the row moves the tab; a click without movement selects it.
    var onDrag: ((AshaTabDragPhase, NSEvent) -> Void)?

    override func rightMouseDown(with event: NSEvent) { showMenu(self) }

    // The row takes the mouse itself, so it can tell a click from a drag; the
    // selection button stays for accessibility and the keyboard.
    override func hitTest(_ point: NSPoint) -> NSView? {
        let local = convert(point, from: superview)
        guard bounds.contains(local) else { return nil }
        if closeButton.frame.insetBy(dx: -3, dy: -3).contains(local) { return closeButton }
        return self
    }

    override func mouseDown(with event: NSEvent) {
        guard let window else { return }
        let start = event.locationInWindow
        var dragging = false
        while let next = window.nextEvent(matching: [.leftMouseDragged, .leftMouseUp]) {
            if next.type == .leftMouseUp {
                if dragging { onDrag?(.ended, next) } else { select() }
                return
            }
            if !dragging, hypot(next.locationInWindow.x - start.x, next.locationInWindow.y - start.y) > 4 {
                dragging = true
                onDrag?(.began, next)
            }
            if dragging { onDrag?(.moved, next) }
        }
    }

    init(tab: BrowserTab, selected: Bool, nested: Bool, size: AshaTabSize = .large, select: @escaping () -> Void, close: @escaping () -> Void, menu: @escaping (NSView) -> Void) {
        showMenu = menu
        self.select = select
        selectionButton = ClosureButton(title: "", handler: select)
        closeButton = ClosureButton(title: "", handler: close)
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        layer?.cornerRadius = 11
        layer?.backgroundColor = selected
            ? AshaThemeStore.shared.selected.palette.accent.withAlphaComponent(0.14).cgColor
            : NSColor.clear.cgColor

        selectionButton.isBordered = false
        selectionButton.translatesAutoresizingMaskIntoConstraints = false
        selectionButton.setAccessibilityLabel(tab.title)
        selectionButton.setAccessibilityRole(.radioButton)
        selectionButton.setAccessibilityValue(selected ? "selected" : "")
        addSubview(selectionButton)

        let icon = NSImageView()
        icon.image = tab.icon ?? NSImage(systemSymbolName: tab.url.scheme == "browser" ? "house" : "globe", accessibilityDescription: nil)
        icon.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 14, weight: .medium)
        let palette = AshaThemeStore.shared.selected.palette
        // Website artwork keeps its original colors; system/template icons follow the theme.
        icon.contentTintColor = tab.icon == nil || tab.icon?.isTemplate == true
            ? (selected ? palette.accent : palette.secondary)
            : nil
        icon.imageScaling = .scaleProportionallyDown
        icon.translatesAutoresizingMaskIntoConstraints = false
        addSubview(icon)

        let title = NSTextField(labelWithString: tab.title)
        title.font = NSFont.systemFont(ofSize: 13, weight: selected ? .semibold : .medium)
        title.textColor = AshaThemeStore.shared.selected.palette.text
        title.lineBreakMode = .byTruncatingTail
        title.translatesAutoresizingMaskIntoConstraints = false
        addSubview(title)

        let detail = NSTextField(labelWithString: Self.detail(for: tab.url))
        detail.font = NSFont.systemFont(ofSize: 10.5, weight: .regular)
        detail.textColor = AshaThemeStore.shared.selected.palette.secondary
        detail.lineBreakMode = .byTruncatingMiddle
        detail.translatesAutoresizingMaskIntoConstraints = false
        addSubview(detail)

        closeButton.isBordered = false
        closeButton.image = NSImage(systemSymbolName: "xmark", accessibilityDescription: ashaText("Close Tab"))
        closeButton.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 9, weight: .semibold)
        closeButton.contentTintColor = AshaThemeStore.shared.selected.palette.secondary
        closeButton.toolTip = ashaText("Close Tab")
        closeButton.translatesAutoresizingMaskIntoConstraints = false
        addSubview(closeButton)

        toolTip = tab.title
        if size == .icons {
            // A tile: the icon alone; the title shows on hover and to VoiceOver.
            [title, detail, closeButton].forEach { $0.isHidden = true }
            NSLayoutConstraint.activate([
                heightAnchor.constraint(equalToConstant: AshaTabSize.tile),
                widthAnchor.constraint(equalToConstant: AshaTabSize.tile),
                selectionButton.topAnchor.constraint(equalTo: topAnchor),
                selectionButton.leadingAnchor.constraint(equalTo: leadingAnchor),
                selectionButton.trailingAnchor.constraint(equalTo: trailingAnchor),
                selectionButton.bottomAnchor.constraint(equalTo: bottomAnchor),
                icon.centerXAnchor.constraint(equalTo: centerXAnchor),
                icon.centerYAnchor.constraint(equalTo: centerYAnchor),
                icon.widthAnchor.constraint(equalToConstant: 20),
                icon.heightAnchor.constraint(equalToConstant: 20)
            ])
            layer?.cornerRadius = 10
            return
        }
        detail.isHidden = size == .compact
        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: size == .compact ? 32 : 52),
            selectionButton.topAnchor.constraint(equalTo: topAnchor),
            selectionButton.leadingAnchor.constraint(equalTo: leadingAnchor),
            selectionButton.trailingAnchor.constraint(equalTo: trailingAnchor),
            selectionButton.bottomAnchor.constraint(equalTo: bottomAnchor),
            icon.leadingAnchor.constraint(equalTo: leadingAnchor, constant: nested ? 23 : 11),
            icon.centerYAnchor.constraint(equalTo: centerYAnchor),
            icon.widthAnchor.constraint(equalToConstant: 18),
            icon.heightAnchor.constraint(equalToConstant: 18),
            title.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 9),
            title.trailingAnchor.constraint(lessThanOrEqualTo: closeButton.leadingAnchor, constant: -5),
            size == .compact ? title.centerYAnchor.constraint(equalTo: centerYAnchor) : title.topAnchor.constraint(equalTo: topAnchor, constant: 9),
            detail.leadingAnchor.constraint(equalTo: title.leadingAnchor),
            detail.trailingAnchor.constraint(lessThanOrEqualTo: closeButton.leadingAnchor, constant: -5),
            detail.topAnchor.constraint(equalTo: title.bottomAnchor, constant: 1),
            closeButton.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8),
            closeButton.centerYAnchor.constraint(equalTo: centerYAnchor),
            closeButton.widthAnchor.constraint(equalToConstant: 22),
            closeButton.heightAnchor.constraint(equalToConstant: 22)
        ])
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    fileprivate static func detail(for url: URL) -> String {
        if url.scheme == "browser" { return url.host == "home" ? ashaText("Start Page") : ashaText("Browser") }
        if url.isFileURL { return url.lastPathComponent }
        let host = url.host?.replacingOccurrences(of: "www.", with: "") ?? url.absoluteString
        return host
    }
}

private final class NativeAshaPage: NSView {
    private let pageSelection = AshaPageSelection()
    private let accent = AshaThemeStore.shared.selected.palette.accent
    private let ink = AshaThemeStore.shared.selected.palette.text
    private let muted = AshaThemeStore.shared.selected.palette.secondary
    private var historyView: AshaHistoryView?
    private var bookmarksView: AshaBookmarksView?
    private var passwordsView: AshaPasswordsView?
    private var letters: AshaLettersView?
    var onFocusAddress: (() -> Void)?
    var onAskWatch: (() -> Void)?

    // The line under the pigeon, where the suggestions open.
    private let typingLine = NSView()
    private var typingLineEdges: [NSLayoutConstraint] = []
    var suggestionAnchor: NSView? { letters != nil && !typingLineEdges.isEmpty ? typingLine : nil }
    var showsTyping: Bool { letters != nil }
    // Where the line under the pigeon stands, in this view's points from its top left corner.
    private(set) var greeting: [String: Any]?

    // The pigeon on the start page rebuilds himself from what is being typed.
    func typed(_ text: String, rest: String = "") { letters?.call("type", ["text": text, "rest": rest]) }

    private func placeTypingLine(_ place: [String: Any]) {
        guard let x = (place["x"] as? NSNumber)?.doubleValue, let y = (place["y"] as? NSNumber)?.doubleValue, let width = (place["w"] as? NSNumber)?.doubleValue else { return }
        if typingLine.superview == nil {
            typingLine.translatesAutoresizingMaskIntoConstraints = false
            addSubview(typingLine)
        }
        NSLayoutConstraint.deactivate(typingLineEdges)
        typingLineEdges = [
            typingLine.leadingAnchor.constraint(equalTo: leadingAnchor, constant: x), typingLine.topAnchor.constraint(equalTo: topAnchor, constant: y),
            typingLine.widthAnchor.constraint(equalToConstant: width), typingLine.heightAnchor.constraint(equalToConstant: 1)
        ]
        NSLayoutConstraint.activate(typingLineEdges)
    }

    init(url: URL, isPrivate: Bool, navigate: @escaping (URL) -> Void, openInNewTab: @escaping (URL) -> Void) {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor
        translatesAutoresizingMaskIntoConstraints = false

        let route = url.host?.lowercased() ?? "home"
        // The big chat lies over this empty page while its tab is in front.
        if route == "chat" { return }
        if route == "history" || route == "bookmarks" || route == "passwords" || route == "flags" {
            let view: NSView
            if route == "flags" {
                view = AshaFlagsView(frame: .zero)
            } else if route == "history" {
                let page = AshaHistoryView(navigate: navigate)
                historyView = page
                view = page
            } else if route == "passwords" {
                let page = AshaPasswordsView(navigate: navigate)
                passwordsView = page
                view = page
            } else {
                let page = AshaBookmarksView(navigate: navigate, openInNewTab: openInNewTab)
                bookmarksView = page
                view = page
            }
            addSubview(view)
            NSLayoutConstraint.activate([
                view.topAnchor.constraint(equalTo: topAnchor), view.bottomAnchor.constraint(equalTo: bottomAnchor),
                view.leadingAnchor.constraint(equalTo: leadingAnchor), view.trailingAnchor.constraint(equalTo: trailingAnchor)
            ])
            return
        }
        if route == "home" || route.isEmpty, AshaPigeon.isOn, let page = AshaLettersView.homePage(isPrivate: isPrivate) {
            letters = page
            page.onMessage = { [weak self] type, value in
                switch type {
                case "focus": self?.onFocusAddress?()
                case "watch": self?.onAskWatch?()
                case "greet": self?.greeting = value as? [String: Any]
                case "line": if let place = value as? [String: Any] { self?.placeTypingLine(place) }
                case "seen": AshaReport.shared.seen()
                case "update": AshaUpdate.shared.act()
                case "open": if let index = (value as? NSNumber)?.intValue, let url = AshaReport.shared.address(index) { navigate(url) }
                default: break
                }
            }
            addSubview(page)
            NSLayoutConstraint.activate([
                page.topAnchor.constraint(equalTo: topAnchor), page.bottomAnchor.constraint(equalTo: bottomAnchor),
                page.leadingAnchor.constraint(equalTo: leadingAnchor), page.trailingAnchor.constraint(equalTo: trailingAnchor)
            ])
            return
        }
        let card = AshaGlassView()
        card.material = .popover
        card.blendingMode = .withinWindow
        card.wantsLayer = true
        card.applyTint(AshaThemeStore.shared.selected.glassTint, opacity: 0.38)
        card.layer?.cornerRadius = 28
        card.layer?.masksToBounds = true
        card.layer?.borderWidth = 0.5
        card.layer?.borderColor = AshaThemeStore.shared.selected.palette.line.cgColor
        card.translatesAutoresizingMaskIntoConstraints = false
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 22
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(card)
        card.addSubview(stack)

        switch route {
        case "home", "":
            stack.addArrangedSubview(label(ashaText("Less browser.\nMore page."), size: 52, weight: .bold, color: ink))
            stack.addArrangedSubview(label(
                ashaText("System WebKit, with bookmarks, history and passwords on this Mac."),
                size: 20, color: muted
            ))

            let actions = NSStackView()
            actions.orientation = .horizontal
            actions.spacing = 12
            actions.distribution = .fillEqually
            actions.translatesAutoresizingMaskIntoConstraints = false
            actions.addArrangedSubview(action(ashaText("Open example.com  →")) {
                navigate(URL(string: "https://example.com/")!)
            })
            actions.addArrangedSubview(action(ashaText("About the Browser  →")) {
                navigate(URL(string: "browser://about")!)
            })
            stack.addArrangedSubview(actions)
            actions.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true

            stack.addArrangedSubview(label(
                ashaText("⌘L — address or search"),
                size: 13, color: muted
            ))

        case "about":
            stack.addArrangedSubview(label("Asha Browser", size: 32, weight: .medium, color: ink))
            stack.addArrangedSubview(label(
                ashaText("A browser on the system WebKit. Bookmarks, history and your session stay on this Mac, and passwords are kept in the macOS keychain."),
                size: 20, color: muted
            ))
            stack.addArrangedSubview(action(ashaText("Go to Start Page")) { navigate(homeURL) })

        default:
            stack.addArrangedSubview(label(ashaText("Page Not Found"), size: 32, weight: .medium, color: ink))
            stack.addArrangedSubview(label(url.absoluteString, size: 16, color: muted))
            stack.addArrangedSubview(action(ashaText("Go to Start Page")) { navigate(homeURL) })
        }

        NSLayoutConstraint.activate([
            card.centerXAnchor.constraint(equalTo: centerXAnchor),
            card.centerYAnchor.constraint(equalTo: centerYAnchor),
            card.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: 28),
            card.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -28),
            card.widthAnchor.constraint(lessThanOrEqualToConstant: 920),
            stack.topAnchor.constraint(equalTo: card.topAnchor, constant: 42),
            stack.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 42),
            stack.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -42),
            stack.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -38),
            stack.widthAnchor.constraint(lessThanOrEqualToConstant: 820)
        ])
        pageSelection.attach(to: self)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func focusPageSearch() -> Bool {
        if let historyView { historyView.focusSearch(); return true }
        if let bookmarksView { bookmarksView.focusSearch(); return true }
        if let passwordsView { passwordsView.focusSearch(); return true }
        return false
    }

    private func label(
        _ value: String,
        size: CGFloat,
        weight: NSFont.Weight = .regular,
        color: NSColor,
        monospaced: Bool = false
    ) -> AshaSelectableTextView {
        let field = AshaSelectableTextView(NSAttributedString(string: value))
        field.font = monospaced
            ? NSFont.monospacedSystemFont(ofSize: size, weight: weight)
            : NSFont.systemFont(ofSize: size, weight: weight)
        field.textColor = color
        field.maximumNumberOfLines = 0
        field.lineBreakMode = .byWordWrapping
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return field
    }

    private func action(_ title: String, handler: @escaping () -> Void) -> NSButton {
        let button = ClosureButton(title: title, handler: handler)
        button.isBordered = false
        button.wantsLayer = true
        button.layer?.backgroundColor = accent.withAlphaComponent(0.92).cgColor
        button.layer?.cornerRadius = 13
        button.controlSize = .large
        button.attributedTitle = NSAttributedString(string: title, attributes: [
            .font: NSFont.systemFont(ofSize: 15, weight: .semibold),
            .foregroundColor: AshaThemeStore.shared.selected.isLight ? NSColor.white : AshaThemeStore.shared.selected.palette.background
        ])
        button.heightAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
        return button
    }


}

private final class FlippedDocumentView: NSView {
    override var isFlipped: Bool { true }
}

// Favicons load with no cookies, so fetching one cannot identify the person to the site.
private let faviconSession: URLSession = {
    let configuration = URLSessionConfiguration.ephemeral
    configuration.httpCookieStorage = nil
    return URLSession(configuration: configuration)
}()

private let faviconCache: NSCache<NSString, NSImage> = {
    let cache = NSCache<NSString, NSImage>()
    cache.countLimit = 128
    cache.totalCostLimit = 8 * 1_024 * 1_024
    return cache
}()

// A favicon is drawn at 18 points, whatever size the site serves.
private func downsampledFavicon(_ data: Data) -> NSImage? {
    let options = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 64,
                   kCGImageSourceCreateThumbnailWithTransform: true] as CFDictionary
    if let source = CGImageSourceCreateWithData(data as CFData, nil),
       let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options) {
        return NSImage(cgImage: image, size: NSSize(width: image.width, height: image.height))
    }
    return NSImage(data: data)
}

private let safariUserAgentSuffix: String = {
    let installed = Bundle(path: "/Applications/Safari.app")?.infoDictionary?["CFBundleShortVersionString"] as? String
    return "Version/\(installed ?? "18.0") Safari/605.1.15"
}()

private final class BrowserWindowController: NSWindowController, NSWindowDelegate, WKNavigationDelegate, WKUIDelegate, NSTextFieldDelegate, AshaBlinkViewDelegate {
    private let rootMaterial = AshaGlassView()
    private let toolbar = AshaGlassView()
    private let sidebar = AshaGlassView()
    private let tabsScroll = NSScrollView()
    private let tabsDocument = FlippedDocumentView()
    private let tabStack = NSStackView()
    private let contentContainer = AshaNavigationSurface()
    private let addressField = MirroredTextField()
    private let addressCapsule = AshaGlassView()
    private let addressSlot = NSView()
    // The address line in the bar: the capsule follows it there, and the
    // window buttons and controls keep to it when the capsule is in the sidebar.
    private let addressGuide = NSLayoutGuide()
    private let addressTools = NSStackView()
    private let sidebarButton = NSButton()
    private let backButton = MirroredButton()
    private let forwardButton = MirroredButton()
    private let reloadButton = MirroredButton()
    private let readerButton = MirroredButton()
    private let settingsButton = NSButton()
    private let downloadsButton = NSButton()
    private let extensionsButton = NSButton()
    private let controlButton = NSButton()
    private var downloadsPopover: NSPopover?
    private let starButton = NSButton()
    private let shieldButton = NSButton()
    private let translateButton = NSButton()
    private let addressToolsToggle = NSButton()
    private let addressToolsStack = NSStackView()
    private static let addressToolsKey = "asha-browser-address-tools-expanded"
    private static let addressToolsChanged = Notification.Name("AshaAddressToolsChanged")
    private static var addressToolsExpanded: Bool { UserDefaults.standard.bool(forKey: addressToolsKey) }
    private var pageTranslatorStorage: AnyObject?
    @available(macOS 15.0, *)
    private var pageTranslator: AshaPageTranslator? {
        if let existing = pageTranslatorStorage as? AshaPageTranslator { return existing }
        guard let created = AshaPageTranslator() else { return nil }
        created.engine.onFailure = { [weak self] error in self?.translationFailed(error) }
        pageTranslatorStorage = created
        return created
    }

    // The SwiftUI host joins the window only once someone actually translates.
    @available(macOS 15.0, *)
    private func attachTranslationHost(_ translator: AshaPageTranslator) {
        guard translator.hostView.superview == nil else { return }
        translator.hostView.translatesAutoresizingMaskIntoConstraints = false
        rootMaterial.addSubview(translator.hostView)
        NSLayoutConstraint.activate([
            translator.hostView.widthAnchor.constraint(equalToConstant: 1), translator.hostView.heightAnchor.constraint(equalToConstant: 1),
            translator.hostView.topAnchor.constraint(equalTo: contentContainer.topAnchor), translator.hostView.trailingAnchor.constraint(equalTo: contentContainer.trailingAnchor)
        ])
    }
    private let bookmarksSection = AshaBookmarksSection()
    private let addressSteps = AshaAddressSteps()
    private var addressInSidebar: Bool { AshaFlags.shared.isEnabled(AshaFlags.addressInSidebar) && !webChromeVisible }
    private var settingsWindow: AshaSettingsWindow?
    private var chrome: AshaChromeController?
    private var webChromeVisible = false
    private var chromeSyncScheduled = false
    private var controlsView: NSView?
    private var tabFolders: [AshaTabFolder] = []
    // Spaces, once there are two. `tabs`, the folders and the active tab are the ones of
    // the space in front; the others wait on their shelves.
    private var spaces: [AshaSpace] = []
    private var spaceID: UUID?
    private var shelves: [UUID: (tabs: [BrowserTab], folders: [AshaTabFolder], active: UUID?)] = [:]
    private var everyTab: [BrowserTab] { tabs + shelves.values.flatMap(\.tabs) }
    private var menuSpaceID: UUID?
    private let spaceBar = AshaSpaceBar()
    private lazy var spaceBarHeight = spaceBar.heightAnchor.constraint(equalToConstant: 0)
    private var menuTabID: UUID?
    private var menuFolderID: UUID?
    var onSessionChange: (() -> Void)?
    private var tabsRenderScheduled = false
    private var lastTabsSnapshot = ""
    private let findBar = AshaFindBar()
    private let passwordAutofill = AshaPasswordAutofill()
    private var upgradedToHTTPS: [ObjectIdentifier: URL] = [:]
    private var insecureAllowedHosts = Set<String>()
    private let fastFullscreenHandler = AshaFastFullscreenHandler()
    private let pictureInPictureHandler = AshaPictureInPictureHandler()
    private let musicHandler = AshaMusicHandler()
    private let musicColumn = AshaGlassView()
    private let musicPanel = AshaMusicPanel()
    let extensionPanel = AshaExtensionPanel()
    let controlDesk = AshaControlDesk()
    private lazy var extensionWidth = extensionPanel.widthAnchor.constraint(equalToConstant: 0)
    private var lyricsView: AshaLyricsView?
    private var musicWidthConstraint: NSLayoutConstraint?
    private var musicVisible = false
    // The tab whose player was closed: it stays closed for that tab, whatever
    // plays there next (YouTube Shorts are a new track every swipe), until the
    // player is opened again by hand.
    private var musicDismissedSource: ObjectIdentifier?
    private struct MusicSource {
        weak var view: WKWebView?
        var frame: WKFrameInfo
        var state: AshaMusicState
        var mode = "normal"
        var updated = Date()
        var muffled = false
    }
    private var musicSources: [ObjectIdentifier: MusicSource] = [:]
    private var nowPlaying: ObjectIdentifier?
    private var artworkAddress = ""
    private let artworkLoader = AshaArtworkLoader()
    private let suggestions = AshaAddressSuggestionsController()
    private var commandCache: [AshaCommand]?
    private var commandMatches: [String: AshaCommandMatch] = [:]
    private let searchSuggestions = AshaSearchSuggestions()
    private var suggestionEngine: AshaSuggestionEngine?
    private var typedAddress = ""
    private var suppressCompletion = false
    private var suggestionResult = AshaSuggestionEngine.Result(rows: [])
    private var fullscreenTransitioning = false
    private var fullscreenGeneration = 0
    private var frameBeforeFullscreen: NSRect?
    private var enteredInstantFullscreen = false
    private weak var fastFullscreenView: WKWebView?
    private var fastFullscreenFrame: NSRect?
    private var toolbarTopConstraint: NSLayoutConstraint?
    private var toolbarVisible = true
    private var sidebarBeforeHidingToolbar = true
    private var closedTabURLs: [URL] = []
    private var pageZoom: CGFloat = 1
    var onBecameActive: ((BrowserWindowController) -> Void)?
    var onClosed: ((BrowserWindowController) -> Void)?
    private var tabsTitleLabel: NSTextField?
    private let newTabButton = NSButton()
    private let closeTrafficLight = TrafficLightButton(kind: .close)
    private let minimizeTrafficLight = TrafficLightButton(kind: .minimize)
    private let zoomTrafficLight = TrafficLightButton(kind: .zoom)
    private let progress = AshaProgressBar()
    private var addressTopConstraint: NSLayoutConstraint?
    private var addressBottomConstraint: NSLayoutConstraint?
    private var controlsTrailingConstraint: NSLayoutConstraint?
    private var controlsLeadingConstraint: NSLayoutConstraint?
    // What moves when the sidebar slides or floats.
    private lazy var toolbarLeading = toolbar.leadingAnchor.constraint(equalTo: rootMaterial.leadingAnchor)
    private lazy var toolbarHeight = toolbar.heightAnchor.constraint(equalToConstant: 64)
    private lazy var sidebarLeading = sidebar.leadingAnchor.constraint(equalTo: rootMaterial.leadingAnchor)
    private lazy var sidebarTop = sidebar.topAnchor.constraint(equalTo: toolbar.bottomAnchor)
    private lazy var sidebarBottom = sidebar.bottomAnchor.constraint(equalTo: rootMaterial.bottomAnchor)
    private lazy var contentBesideSidebar = contentContainer.leadingAnchor.constraint(equalTo: sidebar.trailingAnchor)
    private lazy var contentAtEdge = contentContainer.leadingAnchor.constraint(equalTo: rootMaterial.leadingAnchor)
    private let peekShadow = NSView()
    private var peeking = false, peekBringsBar = false
    private var peekTimer: Timer?, peekLeft: Date?, peekEntered = false
    // What a slide still has to do at its end; a new one lets it finish first.
    private var settle: (() -> Void)?
    private var glides = 0
    private var transparentTitlebarOffset: CGFloat = 0
    private var trafficLightsConfigured = false
    private let trafficLightHover = TrafficLightHoverArea()
    // NSWindow's visible right stroke sits one point outside contentView.
    // Keep this separate from the user-controlled optical inset.
    private let windowRightStrokeCompensation: CGFloat = 1
    private var chromeInset = CGFloat(max(4, min(14, UserDefaults.standard.double(forKey: "asha-browser-chrome-inset") == 0
        ? 6 : UserDefaults.standard.double(forKey: "asha-browser-chrome-inset"))))
    private var sidebarWidthConstraint: NSLayoutConstraint?
    private var sidebarEdge: AshaSidebarEdge?
    static let defaultSidebarWidth: CGFloat = 238
    static var sidebarWidth: CGFloat {
        get { let saved = UserDefaults.standard.double(forKey: "asha-sidebar-width"); return saved > 0 ? CGFloat(saved) : defaultSidebarWidth }
        set { UserDefaults.standard.set(Double(min(max(newValue, 160), 520)).rounded(), forKey: "asha-sidebar-width") }
    }
    private var sidebarVisible = true
    private var tabs: [BrowserTab] = [] { didSet { if tabs.count != oldValue.count { AshaLettersView.openTabs = tabs.count } } }
    private var activeTabID: UUID?
    private var faviconTask: URLSessionDataTask?
    private var nativePage: NativeAshaPage?
    private var readerPage: AshaReaderPage? {
        didSet {
            guard readerPage == nil else { return }
            readerJudge?.stop()
            readerJudge = nil
            readerAnalysis = nil
        }
    }
    private var readerAnalysis: AshaReaderAnalysis?
    private var readerJudge: AshaReaderJudge?
    private var failurePage: AshaPageFailureView?
    private var readerSourceURL: URL?
    private var webView: WKWebView?
    private let chatButton = MirroredButton()
    private var chatPanel: AshaChatPanel?
    private var chatWanted = false
    // The chat can share the sidebar with the tabs; it takes this part of its height.
    private static var chatSplit: Bool {
        get { UserDefaults.standard.bool(forKey: "asha-chat-split") }
        set { UserDefaults.standard.set(newValue, forKey: "asha-chat-split") }
    }
    // Or it sits under the music player's controls, and the tabs keep the sidebar.
    // Only for as long as it is open: it opens where it was called from, and closing it forgets the place.
    private static var chatInPlayer = false
    private var chatDocked: Bool { chatWanted && !chatTabShown && Self.chatInPlayer }
    private var musicEdge: AshaSidebarEdge?
    private lazy var musicPanelWidth = musicPanel.widthAnchor.constraint(equalToConstant: AshaMusicPanel.width)
    private var chatShownLarge = false
    // The full-window chat lies on its own glass, the window's own, under the
    // toolbar so the window's buttons stay where they are.
    private lazy var chatBackdrop: AshaGlassView = {
        let glass = AshaGlassView()
        glass.material = .underWindowBackground
        glass.blendingMode = .behindWindow
        glass.translatesAutoresizingMaskIntoConstraints = false
        return glass
    }()
    private static var chatShare: CGFloat {
        get { let value = UserDefaults.standard.double(forKey: "asha-chat-share"); return value == 0 ? 0.5 : CGFloat(value) }
        set { UserDefaults.standard.set(Double(newValue), forKey: "asha-chat-share") }
    }
    private lazy var tabsToBottom = spaceBar.bottomAnchor.constraint(equalTo: sidebar.bottomAnchor, constant: -8)
    private var tabsAboveChat: NSLayoutConstraint?
    private var chatTop: NSLayoutConstraint?
    // Alone in the sidebar it begins under the page's address.
    private var chatUnderAddress: NSLayoutConstraint?
    // Sidebar rows in order, for working out where a dragged tab lands.
    private var tabRowEntries: [(view: NSView, row: AshaTabRow)] = []
    private var tabDrop: AshaTabDrop?
    private let tabDropLine = NSView()
    private var tabDropHighlight: (view: NSView, color: CGColor?)?
    // The page when the tab runs on Blink; webView is nil then.
    private var blinkView: AshaBlinkView?
    // Private windows keep WebKit: their data never touches the disk.
    private var usesBlink: Bool { !isPrivate && AshaEngine.current == .blink }
    private var observations: [NSKeyValueObservation] = []
    private var currentURL = homeURL {
        // The big chat is a tab of its own: it shows while that tab is in front.
        didSet { if layoutReady, (oldValue == Self.chatURL) != (currentURL == Self.chatURL) { applyChat() } }
    }
    private static let chatURL = URL(string: "browser://chat")!
    private var chatTabShown: Bool { currentURL == Self.chatURL && !isPrivate }
    var pageURL: URL? { currentURL }
    private var compiling = false
    private var readerResources: AshaReaderResources?

    let isPrivate: Bool
    // A private window has its own store in memory, gone when the window closes.
    private lazy var privateDataStore = WKWebsiteDataStore.nonPersistent()

    init(initialURL: URL, cascadingFrom previousFrame: NSRect? = nil, restoring saved: AshaSavedWindow? = nil, isPrivate: Bool = false) {
        self.isPrivate = isPrivate
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1280, height: 820),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.title = appName
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.isOpaque = false
        window.backgroundColor = .clear
        window.minSize = NSSize(width: 560, height: 460)
        window.center()
        if let previousFrame { window.setFrameTopLeftPoint(NSPoint(x: previousFrame.minX + 28, y: previousFrame.maxY - 28)) }
        super.init(window: window)
        window.delegate = self

        configureInterface()
        contentContainer.canGoBack = { [weak self] in self?.activeTab?.history.canGoBack ?? false }
        contentContainer.canGoForward = { [weak self] in self?.activeTab?.history.canGoForward ?? false }
        contentContainer.webKitCanNavigate = { [weak self] offset in
            offset < 0 ? (self?.webView?.canGoBack ?? false) : (self?.webView?.canGoForward ?? false)
        }
        contentContainer.navigate = { [weak self] offset in self?.navigateHistory(offset) }
        NotificationCenter.default.addObserver(self, selector: #selector(applyBrowserTheme), name: AshaThemeStore.changed, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(applyChromeMode), name: AshaThemeStore.chromeModeChanged, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(bookmarksChanged), name: AshaBookmarkStore.changed, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(blockingChanged(_:)), name: AshaContentBlocker.changed, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(privacyChanged), name: AshaPrivacyStore.changed, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(pictureInPictureSettingsChanged), name: AshaPictureInPicture.changed, object: nil)
        applyBrowserTheme()
        bookmarksSection.refresh()
        if let saved, restore(saved, in: window) {
            applyChromeMode()
        } else {
            let firstTab = BrowserTab(url: initialURL)
            tabs = [firstTab]
            activeTabID = firstTab.id
            renderTabs()
            navigate(to: initialURL)
            applyChromeMode()
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private func configureInterface() {
        guard let window, let content = window.contentView else { return }
        // AppKit's content coordinates begin below the traffic-light strip even
        // with a transparent titlebar. Pull the material upward by that exact
        // system-owned height so our controls share the traffic lights' axis.
        let titlebarOverlap = max(0, window.frame.height - window.contentLayoutRect.height)
        let titlebarControlOffset = titlebarOverlap / 2
        transparentTitlebarOffset = titlebarControlOffset
        rootMaterial.material = .underWindowBackground
        rootMaterial.blendingMode = .behindWindow
        rootMaterial.state = .active
        rootMaterial.translatesAutoresizingMaskIntoConstraints = false

        toolbar.material = .headerView
        toolbar.blendingMode = .withinWindow
        toolbar.state = .active
        toolbar.translatesAutoresizingMaskIntoConstraints = false

        sidebar.material = .sidebar
        sidebar.blendingMode = .withinWindow
        sidebar.state = .active
        sidebar.translatesAutoresizingMaskIntoConstraints = false
        sidebar.wantsLayer = true
        sidebar.layer?.shadowColor = NSColor.black.cgColor
        sidebar.layer?.shadowOpacity = 0.10
        sidebar.layer?.shadowRadius = 14
        sidebar.layer?.shadowOffset = NSSize(width: 4, height: 0)

        configureButton(sidebarButton, symbol: "sidebar.left", action: #selector(toggleSidebar), help: ashaText("Show or Hide Tabs"))
        configureButton(backButton, symbol: "chevron.left", action: #selector(goBack), help: ashaText("Back"))
        configureButton(forwardButton, symbol: "chevron.right", action: #selector(goForward), help: ashaText("Forward"))
        configureButton(reloadButton, symbol: "arrow.clockwise", action: #selector(reload), help: ashaText("Reload"))
        configureButton(readerButton, symbol: "doc.plaintext", action: #selector(toggleReader), help: ashaText("Reader Mode"))
        readerButton.contentTintColor = AshaThemeStore.shared.selected.palette.accent
        readerButton.isEnabled = false
        configureButton(newTabButton, symbol: "plus", action: #selector(newTab), help: ashaText("New Tab"))
        configureButton(settingsButton, symbol: "gearshape", action: #selector(showSettings), help: ashaText("Settings"))
        configureButton(downloadsButton, symbol: "arrow.down.circle", action: #selector(toggleDownloads), help: ashaText("Downloads"))
        downloadsButton.isHidden = AshaDownloads.shared.items.isEmpty
        configureButton(extensionsButton, symbol: "puzzlepiece.extension", action: #selector(showExtensions), help: ashaText("Extensions"))
        extensionsButton.isHidden = true
        configureButton(controlButton, symbol: "wand.and.stars", action: #selector(toggleControl), help: "Asha Control")
        controlButton.isHidden = isPrivate
        if #available(macOS 15.4, *), !isPrivate {
            refreshExtensionsButton()
            NotificationCenter.default.addObserver(self, selector: #selector(refreshExtensionsButton), name: AshaExtensions.changed, object: nil)
        }
        NotificationCenter.default.addObserver(self, selector: #selector(downloadsChanged), name: AshaDownloads.changed, object: nil)
        configureButton(starButton, symbol: "star", action: #selector(toggleBookmark), help: ashaText("Add Bookmark"))
        configureButton(translateButton, symbol: "translate", action: #selector(toggleTranslation), help: ashaText("Translate Page"))
        translateButton.isHidden = !Self.translationAvailable
        configureButton(shieldButton, symbol: "shield.lefthalf.filled", action: #selector(toggleSiteBlocking), help: ashaText("Ad Blocking on This Site"))
        bookmarksSection.open = { [weak self] in self?.navigate(to: $0) }
        bookmarksSection.openInNewTab = { [weak self] in self?.openInNewTab($0) }
        addressField.onChange = { [weak self] in self?.scheduleChromeSync() }
        for button in [backButton, forwardButton, reloadButton, readerButton] { button.onChange = { [weak self] in self?.scheduleChromeSync() } }

        addressField.placeholderString = isPrivate ? ashaText("Private window · address or search") : ashaText("Address or search")
        addressField.font = NSFont.systemFont(ofSize: 13.5, weight: .medium)
        addressField.isBezeled = false
        addressField.drawsBackground = false
        addressField.focusRingType = .none
        addressField.target = self
        addressField.action = #selector(openAddress)
        addressField.delegate = self

        addressCapsule.material = .popover
        addressCapsule.blendingMode = .withinWindow
        addressCapsule.state = .active
        addressCapsule.translatesAutoresizingMaskIntoConstraints = false
        addressCapsule.wantsLayer = true
        addressCapsule.layer?.cornerRadius = 12
        addressCapsule.layer?.masksToBounds = true
        addressCapsule.layer?.borderWidth = 0.5
        addressCapsule.layer?.borderColor = NSColor.separatorColor.withAlphaComponent(0.5).cgColor
        addressField.translatesAutoresizingMaskIntoConstraints = false
        addressCapsule.addSubview(addressField)
        configureButton(addressToolsToggle, symbol: "chevron.left", action: #selector(toggleAddressTools), help: ashaText("Show Buttons"))
        addressToolsStack.orientation = .horizontal
        addressToolsStack.spacing = 0
        for button in [translateButton, shieldButton, starButton, readerButton] { addressToolsStack.addArrangedSubview(button) }
        addressTools.setViews([addressToolsStack, addressToolsToggle], in: .leading)
        addressTools.orientation = .horizontal
        addressTools.spacing = 0
        addressTools.setContentHuggingPriority(.required, for: .horizontal)
        // A stack's own hugging is another number: without it the tools could take the room of the address.
        addressTools.setHuggingPriority(NSLayoutConstraint.Priority(900), for: .horizontal)
        addressTools.translatesAutoresizingMaskIntoConstraints = false
        addressCapsule.addSubview(addressTools)
        applyAddressToolsState(animated: false)
        NotificationCenter.default.addObserver(self, selector: #selector(addressToolsChanged), name: Self.addressToolsChanged, object: nil)
        addressSlot.translatesAutoresizingMaskIntoConstraints = false
        addressSlot.setContentHuggingPriority(.defaultLow, for: .horizontal)

        let tabsTitle = NSTextField(labelWithString: ashaText("Tabs"))
        tabsTitle.font = NSFont.systemFont(ofSize: 12, weight: .semibold)
        tabsTitle.textColor = .secondaryLabelColor
        tabsTitle.lineBreakMode = .byTruncatingTail
        tabsTitle.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        tabsTitle.translatesAutoresizingMaskIntoConstraints = false
        tabStack.orientation = .vertical
        tabStack.alignment = .leading
        tabStack.spacing = 4
        tabStack.translatesAutoresizingMaskIntoConstraints = false
        tabsScroll.drawsBackground = false
        tabsScroll.hasVerticalScroller = true
        tabsScroll.autohidesScrollers = true
        tabsScroll.translatesAutoresizingMaskIntoConstraints = false
        tabsDocument.translatesAutoresizingMaskIntoConstraints = false
        tabsScroll.documentView = tabsDocument
        tabsDocument.addSubview(tabStack)
        sidebar.addSubview(addressSteps)
        sidebar.addSubview(bookmarksSection)
        sidebar.addSubview(tabsTitle)
        sidebar.addSubview(newTabButton)
        sidebar.addSubview(tabsScroll)
        spaceBar.isHidden = true
        spaceBar.onSelect = { [weak self] in self?.selectSpace($0) }
        spaceBar.onMenu = { [weak self] in self?.showSpaceMenu($0, in: $1) }
        spaceBar.onAdd = { [weak self] in self?.newSpace() }
        spaceBar.onSwipe = { [weak self] in self?.selectAdjacentSpace($0) }
        spaceBar.onMod = { AshaMods.shared.run($0) }
        NotificationCenter.default.addObserver(forName: AshaMods.changed, object: nil, queue: .main) { [weak self] _ in
            self?.commandCache = nil
            self?.refreshSpaceBar()
        }
        sidebar.addSubview(spaceBar)
        configureButton(chatButton, symbol: "bubble.left", action: #selector(pressPigeon), help: AshaPigeon.title)
        if AshaPigeon.isOn { chatButton.image = AshaPigeon.icon }
        chatButton.isHidden = isPrivate
        sidebar.addSubview(chatButton)

        progress.translatesAutoresizingMaskIntoConstraints = false
        progress.isHidden = true

        let controls = NSStackView(views: [sidebarButton, backButton, forwardButton, reloadButton, settingsButton, downloadsButton, extensionsButton, controlButton, addressSlot])
        controls.orientation = .horizontal
        controls.alignment = .centerY
        controls.spacing = 8
        controls.translatesAutoresizingMaskIntoConstraints = false
        controlsView = controls
        tabsTitleLabel = tabsTitle
        contentContainer.translatesAutoresizingMaskIntoConstraints = false
        contentContainer.wantsLayer = true
        contentContainer.layer?.backgroundColor = NSColor.clear.cgColor

        content.addSubview(rootMaterial)
        musicColumn.material = .sidebar
        musicColumn.blendingMode = .withinWindow
        musicColumn.translatesAutoresizingMaskIntoConstraints = false
        musicColumn.wantsLayer = true
        musicColumn.layer?.masksToBounds = true
        musicColumn.isHidden = true
        musicColumn.addSubview(musicPanel)
        rootMaterial.addSubview(musicColumn)
        controlDesk.host = self
        extensionPanel.isHidden = true
        extensionPanel.onClose = { [weak self] in self?.extensionShowPanel(false) }
        rootMaterial.addSubview(extensionPanel)
        let musicWidth = musicColumn.widthAnchor.constraint(equalToConstant: 0)
        musicWidth.isActive = true
        musicWidthConstraint = musicWidth
        musicPanel.onCommand = { [weak self] in self?.musicCommand($0) }
        musicHandler.onMessage = { [weak self] view, frame, body in self?.musicMessage(from: view, frame: frame, body: body) }
        NotificationCenter.default.addObserver(self, selector: #selector(audioTapChanged), name: AshaAudioTap.changed, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(musicStartedElsewhere(_:)), name: Self.musicStarted, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(appActivityChanged), name: NSApplication.didBecomeActiveNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(engineChanged), name: AshaEngine.didChange, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(applyPageFilter), name: AshaPageFilter.changed, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(applyPageFilter), name: AshaThemeStore.pageOpacityChanged, object: nil)
        applyPageFilter()
        NotificationCenter.default.addObserver(self, selector: #selector(appActivityChanged), name: NSApplication.didResignActiveNotification, object: nil)
        rootMaterial.addSubview(toolbar)
        toolbar.addSubview(controls)
        toolbar.addSubview(addressCapsule)
        toolbar.addLayoutGuide(addressGuide)
        toolbar.addSubview(progress)
        rootMaterial.addSubview(contentContainer)
        rootMaterial.addSubview(sidebar)
        rootMaterial.addSubview(findBar)

        let sidebarWidth = sidebar.widthAnchor.constraint(equalToConstant: Self.sidebarWidth)
        let addressTop = addressGuide.topAnchor.constraint(
            equalTo: toolbar.topAnchor,
            constant: transparentTitlebarOffset + chromeInset
        )
        let addressBottom = addressGuide.bottomAnchor.constraint(equalTo: toolbar.bottomAnchor, constant: -chromeInset)
        let controlsTrailing = controls.trailingAnchor.constraint(
            equalTo: toolbar.trailingAnchor,
            constant: -(chromeInset + windowRightStrokeCompensation)
        )
        let controlsLeading = controls.leadingAnchor.constraint(equalTo: toolbar.leadingAnchor, constant: 78)
        controlsLeadingConstraint = controlsLeading
        let toolbarTop = toolbar.topAnchor.constraint(equalTo: rootMaterial.topAnchor)
        toolbarTopConstraint = toolbarTop
        fastFullscreenHandler.onRequest = { [weak self] in self?.toggleFastFullscreen(for: $0) }
        suggestions.onChoose = { [weak self] in self?.chooseSuggestion($0) }
        pictureInPictureHandler.onChange = { [weak self] in self?.pictureInPictureChanged(in: $0, active: $1, playing: $2) }
        pictureInPictureHandler.onMedia = { [weak self] view, frame in
            if !frame.isMainFrame { self?.tab(for: view)?.mediaFrame = frame }
        }
        passwordAutofill.isActive = { [weak self] in $0 === self?.webView }
        passwordAutofill.onShowManager = { [weak self] in self?.showPasswords() }
        findBar.webView = { [weak self] in self?.readerPage == nil ? self?.webView : nil }
        findBar.nativeRoot = { [weak self] in self?.contentContainer }
        findBar.onClose = { [weak self] in self?.window?.makeFirstResponder(self?.readerPage ?? self?.webView ?? self?.nativePage) }
        sidebarWidthConstraint = sidebarWidth
        DispatchQueue.main.async { [weak self] in
            guard let self, self.toolbar.superview != nil, self.sidebar.superview != nil, self.contentContainer.superview != nil else { return }
            self.layoutReady = true
            self.refreshAddressSteps()
        }
        // The sidebar's right edge can be dragged; a double-click puts it back.
        let edge = AshaSidebarEdge()
        rootMaterial.addSubview(edge)
        NSLayoutConstraint.activate([
            edge.topAnchor.constraint(equalTo: sidebar.topAnchor),
            edge.bottomAnchor.constraint(equalTo: sidebar.bottomAnchor),
            edge.centerXAnchor.constraint(equalTo: sidebar.trailingAnchor),
            edge.widthAnchor.constraint(equalToConstant: 8)
        ])
        edge.onDrag = { [weak self] x in
            guard let self, self.sidebarVisible else { return }
            Self.sidebarWidth = x.isNaN ? Self.defaultSidebarWidth : x - self.sidebar.frame.minX
            self.fitBarButtons()
            self.refreshSpaceBar()
            self.scheduleChromeSync()
            if AshaTabSize.current == .icons { self.rootMaterial.layoutSubtreeIfNeeded(); self.drawTabs() }
        }
        sidebarEdge = edge
        peekShadow.isHidden = true
        peekShadow.wantsLayer = true
        peekShadow.translatesAutoresizingMaskIntoConstraints = false
        rootMaterial.addSubview(peekShadow, positioned: .above, relativeTo: contentContainer)
        let peekEdge = AshaPeekEdge()
        peekEdge.onEnter = { [weak self] in self?.pointerAtEdge() }
        rootMaterial.addSubview(peekEdge)
        NSLayoutConstraint.activate([
            peekShadow.leadingAnchor.constraint(equalTo: sidebar.leadingAnchor), peekShadow.trailingAnchor.constraint(equalTo: sidebar.trailingAnchor),
            peekShadow.bottomAnchor.constraint(equalTo: sidebar.bottomAnchor),
            peekEdge.leadingAnchor.constraint(equalTo: rootMaterial.leadingAnchor), peekEdge.widthAnchor.constraint(equalToConstant: 12),
            peekEdge.topAnchor.constraint(equalTo: rootMaterial.topAnchor), peekEdge.bottomAnchor.constraint(equalTo: rootMaterial.bottomAnchor)
        ])
        let playerEdge = AshaSidebarEdge()
        playerEdge.isHidden = true
        rootMaterial.addSubview(playerEdge)
        NSLayoutConstraint.activate([
            playerEdge.topAnchor.constraint(equalTo: musicColumn.topAnchor), playerEdge.bottomAnchor.constraint(equalTo: musicColumn.bottomAnchor),
            playerEdge.centerXAnchor.constraint(equalTo: musicColumn.leadingAnchor), playerEdge.widthAnchor.constraint(equalToConstant: 8)
        ])
        playerEdge.onDrag = { [weak self] x in
            guard let self, self.musicVisible else { return }
            AshaMusicPanel.width = x.isNaN ? AshaMusicPanel.defaultWidth : self.rootMaterial.bounds.width - x
            self.fitPlayer()
        }
        musicEdge = playerEdge
        NotificationCenter.default.addObserver(forName: AshaTabSize.changed, object: nil, queue: .main) { [weak self] _ in
            self?.lastTabsSnapshot = ""
            self?.renderTabs()
            self?.scheduleChromeSync()
        }
        NSLayoutConstraint.activate(capsuleInBar + toolsInCapsule + [stepsTrailingFull])
        addressTopConstraint = addressTop
        addressBottomConstraint = addressBottom
        controlsTrailingConstraint = controlsTrailing

        NSLayoutConstraint.activate([
            rootMaterial.topAnchor.constraint(equalTo: content.topAnchor, constant: -titlebarControlOffset),
            rootMaterial.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            rootMaterial.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            rootMaterial.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            toolbarTop,
            findBar.topAnchor.constraint(equalTo: contentContainer.topAnchor, constant: 10),
            findBar.trailingAnchor.constraint(equalTo: contentContainer.trailingAnchor, constant: -12),
            toolbarLeading,
            toolbarFullWidth,
            toolbarHeight,
            controlsLeading,
            controlsTrailing,
            controls.centerYAnchor.constraint(equalTo: addressGuide.centerYAnchor),
            addressGuide.leadingAnchor.constraint(equalTo: toolbar.leadingAnchor),
            addressGuide.trailingAnchor.constraint(equalTo: toolbar.trailingAnchor),
            addressSlot.heightAnchor.constraint(equalToConstant: 24),
            addressSlot.widthAnchor.constraint(greaterThanOrEqualToConstant: 260),
            addressTop,
            addressBottom,
            addressField.leadingAnchor.constraint(equalTo: addressCapsule.leadingAnchor, constant: 13),
            addressField.centerYAnchor.constraint(equalTo: addressCapsule.centerYAnchor),
            progress.leadingAnchor.constraint(equalTo: toolbar.leadingAnchor),
            progress.trailingAnchor.constraint(equalTo: toolbar.trailingAnchor),
            progress.bottomAnchor.constraint(equalTo: toolbar.bottomAnchor),
            progress.heightAnchor.constraint(equalToConstant: 2),
            contentBelowBar,
            contentBesideSidebar,
            contentContainer.trailingAnchor.constraint(equalTo: extensionPanel.leadingAnchor),
            extensionPanel.trailingAnchor.constraint(equalTo: musicColumn.leadingAnchor),
            extensionPanel.topAnchor.constraint(equalTo: musicColumn.topAnchor),
            extensionPanel.bottomAnchor.constraint(equalTo: musicColumn.bottomAnchor),
            extensionWidth,
            musicBelowBar,
            musicColumn.trailingAnchor.constraint(equalTo: rootMaterial.trailingAnchor),
            musicColumn.bottomAnchor.constraint(equalTo: rootMaterial.bottomAnchor),
            musicPanel.topAnchor.constraint(equalTo: musicColumn.topAnchor),
            musicPanel.leadingAnchor.constraint(equalTo: musicColumn.leadingAnchor),
            musicPanel.bottomAnchor.constraint(equalTo: musicColumn.bottomAnchor),
            musicPanelWidth,
            contentContainer.bottomAnchor.constraint(equalTo: rootMaterial.bottomAnchor),
            sidebarTop,
            sidebarLeading,
            sidebarBottom,
            sidebarWidth,
            addressSteps.topAnchor.constraint(equalTo: sidebar.topAnchor, constant: 4),
            addressSteps.leadingAnchor.constraint(equalTo: sidebar.leadingAnchor, constant: 18),
            bookmarksSection.topAnchor.constraint(equalTo: addressSteps.bottomAnchor),
            bookmarksSection.leadingAnchor.constraint(equalTo: sidebar.leadingAnchor),
            bookmarksSection.trailingAnchor.constraint(equalTo: sidebar.trailingAnchor),
            tabsTitle.topAnchor.constraint(equalTo: bookmarksSection.bottomAnchor, constant: 17),
            tabsTitle.leadingAnchor.constraint(equalTo: sidebar.leadingAnchor, constant: 15),
            newTabButton.centerYAnchor.constraint(equalTo: tabsTitle.centerYAnchor),
            chatButton.centerYAnchor.constraint(equalTo: tabsTitle.centerYAnchor),
            chatButton.trailingAnchor.constraint(equalTo: newTabButton.leadingAnchor, constant: -2),
            tabsTitle.trailingAnchor.constraint(lessThanOrEqualTo: chatButton.leadingAnchor, constant: -4),
            newTabButton.trailingAnchor.constraint(equalTo: sidebar.trailingAnchor, constant: -10),
            tabsScroll.topAnchor.constraint(equalTo: tabsTitle.bottomAnchor, constant: 9),
            tabsScroll.leadingAnchor.constraint(equalTo: sidebar.leadingAnchor),
            tabsScroll.trailingAnchor.constraint(equalTo: sidebar.trailingAnchor),
            tabsToBottom,
            spaceBar.topAnchor.constraint(equalTo: tabsScroll.bottomAnchor),
            spaceBar.leadingAnchor.constraint(equalTo: sidebar.leadingAnchor),
            spaceBar.trailingAnchor.constraint(equalTo: sidebar.trailingAnchor),
            spaceBarHeight,
            tabsDocument.widthAnchor.constraint(equalTo: tabsScroll.contentView.widthAnchor),
            tabStack.topAnchor.constraint(equalTo: tabsDocument.topAnchor, constant: 4),
            tabStack.leadingAnchor.constraint(equalTo: tabsDocument.leadingAnchor, constant: 8),
            tabStack.trailingAnchor.constraint(equalTo: tabsDocument.trailingAnchor, constant: -8),
            tabStack.bottomAnchor.constraint(equalTo: tabsDocument.bottomAnchor, constant: -8)
        ])
        updateResponsiveLayout(animated: false)
        configureTrafficLights()
    }

    private func configureTrafficLights() {
        guard let window else { return }
        for kind: NSWindow.ButtonType in [.closeButton, .miniaturizeButton, .zoomButton] {
            window.standardWindowButton(kind)?.isHidden = true
        }
        guard !trafficLightsConfigured else { return }
        closeTrafficLight.target = self
        closeTrafficLight.action = #selector(closeWindow)
        minimizeTrafficLight.target = self
        minimizeTrafficLight.action = #selector(minimizeWindow)
        zoomTrafficLight.target = self
        zoomTrafficLight.action = #selector(zoomWindow)
        for button in [closeTrafficLight, minimizeTrafficLight, zoomTrafficLight] { toolbar.addSubview(button) }
        trafficLightHover.translatesAutoresizingMaskIntoConstraints = false
        toolbar.addSubview(trafficLightHover)
        trafficLightHover.onHover = { [weak self] hovering in
            guard let self else { return }
            self.trafficLightsHovered = hovering
            for button in [self.closeTrafficLight, self.minimizeTrafficLight, self.zoomTrafficLight] { button.setGlyphVisible(hovering) }
            self.updateTrafficLightVisibility()
        }
        NotificationCenter.default.addObserver(self, selector: #selector(updateTrafficLightVisibility), name: AshaFlags.changed, object: nil)
        // Same size and spacing as this system's own window buttons.
        NSLayoutConstraint.activate([
            trafficLightHover.leadingAnchor.constraint(equalTo: toolbar.leadingAnchor),
            trafficLightHoverWidth,
            trafficLightHover.topAnchor.constraint(equalTo: toolbar.topAnchor),
            trafficLightHover.bottomAnchor.constraint(equalTo: closeTrafficLight.bottomAnchor, constant: 8),
            closeTrafficLight.leadingAnchor.constraint(equalTo: toolbar.leadingAnchor, constant: 9),
            closeTrafficLight.centerYAnchor.constraint(equalTo: addressGuide.centerYAnchor),
            closeTrafficLight.widthAnchor.constraint(equalToConstant: 14),
            closeTrafficLight.heightAnchor.constraint(equalToConstant: 14),
            minimizeTrafficLight.leadingAnchor.constraint(equalTo: closeTrafficLight.trailingAnchor, constant: 9),
            minimizeTrafficLight.centerYAnchor.constraint(equalTo: addressGuide.centerYAnchor),
            minimizeTrafficLight.widthAnchor.constraint(equalToConstant: 14),
            minimizeTrafficLight.heightAnchor.constraint(equalToConstant: 14),
            zoomTrafficLight.leadingAnchor.constraint(equalTo: minimizeTrafficLight.trailingAnchor, constant: 9),
            zoomTrafficLight.centerYAnchor.constraint(equalTo: addressGuide.centerYAnchor),
            zoomTrafficLight.widthAnchor.constraint(equalToConstant: 14),
            zoomTrafficLight.heightAnchor.constraint(equalToConstant: 14)
        ])
        trafficLightsConfigured = true
        setTrafficLightsActive(window.isKeyWindow)
        updateTrafficLightVisibility()
    }

    // With the flag on, the address is steps at the top of the sidebar and the
    // field shows only while typing in it.
    private var shownSteps = ""
    private lazy var addressStepsCollapse = addressSteps.heightAnchor.constraint(equalToConstant: 0)
    // With the address in the sidebar, the bar keeps to the sidebar's width and
    // the page rises to the top of the window.
    private lazy var toolbarFullWidth = toolbar.trailingAnchor.constraint(equalTo: rootMaterial.trailingAnchor)
    private lazy var toolbarSidebarWidth = toolbar.trailingAnchor.constraint(equalTo: sidebar.trailingAnchor)
    private lazy var contentBelowBar = contentContainer.topAnchor.constraint(equalTo: toolbar.bottomAnchor)
    // rootMaterial reaches above the window by the titlebar offset; the page
    // starts at the window's own top edge.
    private lazy var contentAtTop = contentContainer.topAnchor.constraint(equalTo: rootMaterial.topAnchor, constant: transparentTitlebarOffset)
    private lazy var musicBelowBar = musicColumn.topAnchor.constraint(equalTo: toolbar.bottomAnchor)
    private lazy var musicAtTop = musicColumn.topAnchor.constraint(equalTo: rootMaterial.topAnchor, constant: transparentTitlebarOffset)
    private var barBesideSidebar = false
    private lazy var capsuleInBar = [
        addressCapsule.leadingAnchor.constraint(equalTo: addressSlot.leadingAnchor),
        addressCapsule.trailingAnchor.constraint(equalTo: addressSlot.trailingAnchor),
        addressCapsule.topAnchor.constraint(equalTo: addressGuide.topAnchor),
        addressCapsule.bottomAnchor.constraint(equalTo: addressGuide.bottomAnchor)
    ]
    private lazy var capsuleInSidebar = [
        addressCapsule.topAnchor.constraint(equalTo: sidebar.topAnchor, constant: 2),
        addressCapsule.leadingAnchor.constraint(equalTo: sidebar.leadingAnchor, constant: 10),
        addressCapsule.trailingAnchor.constraint(equalTo: sidebar.trailingAnchor, constant: -10),
        addressCapsule.heightAnchor.constraint(equalToConstant: 30)
    ]
    private lazy var toolsInCapsule = [
        addressField.trailingAnchor.constraint(equalTo: addressTools.leadingAnchor, constant: -4),
        addressTools.trailingAnchor.constraint(equalTo: addressCapsule.trailingAnchor, constant: -5),
        addressTools.centerYAnchor.constraint(equalTo: addressCapsule.centerYAnchor)
    ]
    private lazy var toolsInSidebar = [
        addressField.trailingAnchor.constraint(equalTo: addressCapsule.trailingAnchor, constant: -10),
        addressTools.trailingAnchor.constraint(equalTo: sidebar.trailingAnchor, constant: -8),
        addressTools.centerYAnchor.constraint(equalTo: addressSteps.topAnchor, constant: 9.5),
        addressSteps.trailingAnchor.constraint(equalTo: addressTools.leadingAnchor, constant: -4)
    ]
    private lazy var stepsTrailingFull = addressSteps.trailingAnchor.constraint(equalTo: sidebar.trailingAnchor, constant: -12)
    // Room for the field over the steps while typing.
    private lazy var stepsTypingHeight = addressSteps.heightAnchor.constraint(greaterThanOrEqualToConstant: 32)
    private var addressPlacedInSidebar = false
    private func placeAddress(inSidebar side: Bool) {
        guard side != addressPlacedInSidebar else { return }
        addressPlacedInSidebar = side
        NSLayoutConstraint.deactivate(side ? capsuleInBar + toolsInCapsule + [stepsTrailingFull] : capsuleInSidebar + toolsInSidebar)
        if side {
            sidebar.addSubview(addressCapsule)
            sidebar.addSubview(addressTools)
        } else {
            toolbar.addSubview(addressCapsule)
            addressCapsule.addSubview(addressTools)
        }
        NSLayoutConstraint.activate(side ? capsuleInSidebar + toolsInSidebar : capsuleInBar + toolsInCapsule + [stepsTrailingFull])
    }
    // Beside the sidebar the bar is only as wide as the sidebar: its buttons draw
    // together first, and the sidebar stops narrowing where they would be cut off.
    private var barButtonCount: CGFloat { 5 + (downloadsButton.isHidden ? 0 : 1) + (extensionsButton.isHidden ? 0 : 1) + (controlButton.isHidden ? 0 : 1) }
    private var barButtonsRoom: CGFloat { shownSidebarWidth - 78 - chromeInset - windowRightStrokeCompensation }
    private var shownSidebarWidth: CGFloat {
        guard barBesideSidebar else { return Self.sidebarWidth }
        return max(Self.sidebarWidth, 78 + barButtonCount * 24 + (barButtonCount - 1) * 2 + chromeInset + windowRightStrokeCompensation)
    }
    private func fitBarButtons() {
        if sidebarVisible { sidebarWidthConstraint?.constant = shownSidebarWidth }
        (controlsView as? NSStackView)?.spacing = barBesideSidebar ? max(2, min(8, (barButtonsRoom - barButtonCount * 24) / (barButtonCount - 1))) : 8
    }
    private var layoutReady = false
    private func refreshAddressSteps() {
        // Nothing moves until the window's views are in place and tied together.
        guard layoutReady else { return }
        let on = addressInSidebar
        let editing = addressField.currentEditor() != nil && window?.firstResponder === addressField.currentEditor()
        // On the pigeon's start page the words appear under him, so the field takes the
        // keys unseen and nothing lights up where nobody is looking.
        let unseen = editing && nativePage?.showsTyping == true
        let typing = editing && !unseen
        addressCapsule.alphaValue = unseen ? 0 : 1
        // With the sidebar, the address lives there: the field opens over the
        // steps while typing, and the page buttons sit beside the first step.
        let beside = on && sidebarVisible && toolbarVisible
        placeAddress(inSidebar: beside)
        addressCapsule.isHidden = on && !editing
        addressTools.isHidden = beside && typing
        addressSteps.alphaValue = beside && typing ? 0 : 1
        stepsTypingHeight.isActive = beside && typing
        addressSlot.isHidden = beside
        if beside != barBesideSidebar {
            barBesideSidebar = beside
            NSLayoutConstraint.deactivate(beside ? [toolbarFullWidth, contentBelowBar, musicBelowBar] : [toolbarSidebarWidth, contentAtTop, musicAtTop])
            NSLayoutConstraint.activate(beside ? [toolbarSidebarWidth, contentAtTop, musicAtTop] : [toolbarFullWidth, contentBelowBar, musicBelowBar])
            fitBarButtons()
            rootMaterial.layoutSubtreeIfNeeded()
        }
        addressSteps.isHidden = !on
        addressStepsCollapse.isActive = !on
        if addressSteps.onOpen == nil { addressSteps.onOpen = { [weak self] in self?.navigate(to: $0) } }
        if addressSteps.onEdit == nil { addressSteps.onEdit = { [weak self] in self?.focusAddress() } }
        let key = "\(on)|\(currentURL.absoluteString)|\(AshaThemeStore.shared.selected.rawValue)"
        guard on, key != shownSteps else { return }
        shownSteps = key
        addressSteps.show(currentURL, fallback: displayAddress(for: currentURL).isEmpty ? (activeTab?.title ?? "") : displayAddress(for: currentURL))
    }

    // With the flag on, the window buttons show only under the pointer.
    private var trafficLightsHovered = false
    private var trafficLightsShown = true
    private lazy var trafficLightHoverWidth = trafficLightHover.widthAnchor.constraint(equalToConstant: Self.lightsWidth)
    private static let lightsWidth: CGFloat = 74, lightsEdge: CGFloat = 13
    @objc private func updateTrafficLightVisibility() {
        refreshAddressSteps()
        placeTrafficLights(animated: window?.isVisible == true)
    }

    // While they are away the buttons beside them move over, so no hole is left. The very edge
    // of the corner brings them back: it is clear of the first button, which would otherwise run
    // from under the pointer that came to press it.
    private func placeTrafficLights(animated: Bool) {
        let buttons = [closeTrafficLight, minimizeTrafficLight, zoomTrafficLight]
        let gone = closeTrafficLight.isHidden
        let shown = !gone && (trafficLightsHovered || !AshaFlags.shared.isEnabled(AshaFlags.hideWindowButtons))
        guard shown != trafficLightsShown else { return }
        trafficLightsShown = shown
        trafficLightHoverWidth.constant = shown ? Self.lightsWidth : Self.lightsEdge
        let place: CGFloat = shown ? 78 : Self.lightsEdge + 1
        guard animated, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion, let toolbar = closeTrafficLight.superview else {
            controlsLeadingConstraint?.constant = place
            buttons.forEach { $0.alphaValue = shown ? 1 : 0 }
            return
        }
        toolbar.layoutSubtreeIfNeeded()
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.24
            context.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.8, 0.2, 1)
            context.allowsImplicitAnimation = true
            controlsLeadingConstraint?.animator().constant = place
            buttons.forEach { $0.animator().alphaValue = shown ? 1 : 0 }
            toolbar.layoutSubtreeIfNeeded()
        }
    }

    private func setTrafficLightsActive(_ active: Bool) {
        closeTrafficLight.setWindowActive(active)
        minimizeTrafficLight.setWindowActive(active)
        zoomTrafficLight.setWindowActive(active)
    }

    @objc private func closeWindow() { window?.performClose(nil) }
    @objc private func minimizeWindow() { window?.miniaturize(nil) }
    @objc private func zoomWindow() {
        if NSEvent.modifierFlags.contains(.option) { window?.zoom(nil) }
        else { toggleFullscreen() }
    }

    private func configureButton(_ button: NSButton, symbol: String, action: Selector, help: String) {
        button.title = ""
        button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: help)
        button.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 12, weight: .semibold)
        button.isBordered = false
        button.target = self
        button.action = action
        button.toolTip = help
        button.setAccessibilityLabel(help)
        button.setContentHuggingPriority(.required, for: .horizontal)
        button.translatesAutoresizingMaskIntoConstraints = false
        button.widthAnchor.constraint(equalToConstant: 24).isActive = true
        button.heightAnchor.constraint(equalToConstant: 24).isActive = true
    }

    private var activeTab: BrowserTab? {
        guard let activeTabID else { return nil }
        return tabs.first { $0.id == activeTabID }
    }

    // Title, URL and progress changes arrive in bursts during one navigation.
    // They collapse into one pass, and an unchanged list is not rebuilt at all.
    private func renderTabs() {
        onSessionChange?()
        tellExtensions()
        if webChromeVisible { scheduleChromeSync(); return }
        guard !tabsRenderScheduled else { return }
        tabsRenderScheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.tabsRenderScheduled = false
            self.drawTabs()
        }
    }

    private func drawTabs() {
        let store = AshaThemeStore.shared
        let size = AshaTabSize.current
        let perRow = max(1, Int((tabStack.bounds.width + 4) / (AshaTabSize.tile + 4)))
        let snapshot = "\(size.rawValue):\(size == .icons ? perRow : 0)|\(store.selected.rawValue):\(store.neonRGB)|\(tabFolders)|" + tabs.map { tab in
            "\(tab.id):\(tab.title):\(tab.url.absoluteString):\(tab.folder?.uuidString ?? ""):\(tab.id == activeTabID):\(tab.icon.map { ObjectIdentifier($0).hashValue } ?? 0)"
        }.joined(separator: "|")
        guard !webChromeVisible, snapshot != lastTabsSnapshot else { return }
        lastTabsSnapshot = snapshot
        for view in tabStack.arrangedSubviews {
            tabStack.removeArrangedSubview(view)
            view.removeFromSuperview()
        }
        tabRowEntries.removeAll()
        // Icons go in rows of tiles; a folder still takes a line of its own.
        var tileRow: NSStackView?
        func addTile(_ tile: NSView) {
            if tileRow == nil || tileRow!.arrangedSubviews.count >= perRow {
                let row = NSStackView()
                row.orientation = .horizontal
                row.spacing = 4
                row.alignment = .centerY
                tabStack.addArrangedSubview(row)
                tileRow = row
            }
            tileRow?.addArrangedSubview(tile)
        }
        for entry in tabLayout {
            let row: NSView
            switch entry {
            case let .folder(folder, count):
                row = TabFolderRow(folder: folder, count: count,
                                   toggle: { [weak self] in self?.toggleFolder(folder.id) },
                                   menu: { [weak self] in self?.showFolderMenu(folder.id, in: $0) })
            case let .tab(id, nested):
                guard let tab = tabs.first(where: { $0.id == id }) else { continue }
                row = VerticalTabRow(
                    tab: tab,
                    selected: tab.id == activeTabID,
                    nested: nested && size != .icons,
                    size: size,
                    select: { [weak self] in self?.selectTab(tab.id) },
                    close: { [weak self] in self?.closeTab(tab.id) },
                    menu: { [weak self] in self?.showTabMenu(tab.id, in: $0) }
                )
                // Tiles aren't dragged: the order is the list's, read in rows.
                if size != .icons { (row as? VerticalTabRow)?.onDrag = { [weak self, weak row] phase, event in
                    guard let self, let row else { return }
                    self.dragTab(tab.id, row: row, phase: phase, event: event)
                } }
            }
            tabRowEntries.append((row, entry))
            if size == .icons, case .tab = entry { addTile(row); continue }
            tileRow = nil
            tabStack.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: tabStack.widthAnchor).isActive = true
        }
    }

    @objc private func bookmarksChanged() {
        if !webChromeVisible { bookmarksSection.refresh() }
        updateBookmarkControls()
    }

    private func updateBookmarkControls() {
        updateShieldButton()
        let saved = AshaBookmarkStore.shared.bookmark(for: currentURL) != nil
        starButton.isEnabled = AshaBookmarkStore.canBookmark(currentURL)
        starButton.image = NSImage(systemSymbolName: saved ? "star.fill" : "star", accessibilityDescription: nil)
        let help = saved ? ashaText("Remove Bookmark") : ashaText("Add Bookmark")
        starButton.toolTip = help
        starButton.setAccessibilityLabel(help)
        scheduleChromeSync()
    }

    private func recordVisit(_ url: URL) {
        guard !isPrivate, AshaPrivacyStore.shared.settings.keepHistory else { return }
        AshaHistoryStore.shared.visit(url)
    }

    private var pageHost: String? {
        currentURL.scheme == "http" || currentURL.scheme == "https" ? currentURL.host : nil
    }

    // MARK: Address bar buttons

    // Collapsed by default. The choice is remembered and shared by all windows.
    @objc func toggleAddressTools() {
        UserDefaults.standard.set(!Self.addressToolsExpanded, forKey: Self.addressToolsKey)
        NotificationCenter.default.post(name: Self.addressToolsChanged, object: nil)
    }

    @objc private func addressToolsChanged() { applyAddressToolsState(animated: true) }

    private func applyAddressToolsState(animated: Bool) {
        let expanded = Self.addressToolsExpanded
        let help = expanded ? ashaText("Hide Buttons") : ashaText("Show Buttons")
        addressToolsToggle.image = NSImage(systemSymbolName: expanded ? "chevron.right" : "chevron.left", accessibilityDescription: help)
        addressToolsToggle.toolTip = help
        addressToolsToggle.setAccessibilityLabel(help)
        scheduleChromeSync()
        guard animated else {
            addressToolsStack.isHidden = !expanded
            return
        }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.16
            context.allowsImplicitAnimation = true
            addressToolsStack.isHidden = !expanded
            addressCapsule.layoutSubtreeIfNeeded()
        }
    }

    // MARK: Translation

    private static var translationAvailable: Bool {
        if #available(macOS 15.0, *) { return true }
        return false
    }

    private var pageIsTranslated: Bool {
        if readerPage?.isTranslated == true { return true }
        guard #available(macOS 15.0, *), let webView, let translator = pageTranslatorStorage as? AshaPageTranslator else { return false }
        return translator.isTranslating(webView)
    }

    private func updateTranslateButton() {
        let on = pageIsTranslated
        translateButton.isEnabled = webView != nil || readerPage != nil
        translateButton.contentTintColor = on ? AshaThemeStore.shared.selected.palette.accent : AshaThemeStore.shared.selected.palette.secondary
        let help = on ? ashaText("Show Original") : ashaText("Translate Page")
        translateButton.toolTip = help
        translateButton.setAccessibilityLabel(help)
    }

    @objc func toggleTranslation() {
        guard #available(macOS 15.0, *), let translator = pageTranslator else { return }
        attachTranslationHost(translator)
        if let page = readerPage {
            if page.isTranslated {
                translator.stop()
                page.showOriginal()
            } else {
                translateReader(page, with: translator)
            }
        } else if let webView {
            if translator.isTranslating(webView) { translator.stop(in: webView) }
            else { translator.start(in: webView) { [weak self] in self?.showTranslationNotice(ashaText("This page is already in this language")) } }
        }
        updateBookmarkControls()
    }

    @available(macOS 15.0, *)
    private func translateReader(_ page: AshaReaderPage, with translator: AshaPageTranslator) {
        let target = AshaTranslationText.target
        let source = AshaTranslationText.detectLanguage(page.sampleText, declared: "")
        guard source != target else { showTranslationNotice(ashaText("This page is already in this language")); return }
        translator.engine.start(source: source, target: target)
        translator.engine.translate(page.translationItems()) { [weak self, weak page] results in
            page?.showTranslation(results)
            self?.updateBookmarkControls()
        }
    }

    private func translationFailed(_ error: Error) {
        showTranslationNotice(ashaText("Couldn't translate this page"), detail: ashaText("This language pair may be unavailable, or the language model couldn't be downloaded."))
        if #available(macOS 15.0, *), let translator = pageTranslatorStorage as? AshaPageTranslator { translator.stop() }
        updateBookmarkControls()
    }

    private func showTranslationNotice(_ message: String, detail: String = "") {
        guard let window else { return }
        let alert = NSAlert()
        alert.messageText = message
        alert.informativeText = detail
        alert.beginSheetModal(for: window)
        updateBookmarkControls()
    }

    private func updateShieldButton() {
        updateTranslateButton()
        let blocker = AshaContentBlocker.shared
        let on = blocker.blocks(url: currentURL)
        shieldButton.isEnabled = blocker.isEnabled && pageHost != nil
        shieldButton.image = NSImage(systemSymbolName: on ? "shield.lefthalf.filled" : "shield.slash", accessibilityDescription: nil)
        let help = !blocker.isEnabled ? ashaText("Blocking is off in Settings") : on ? ashaText("Turn Off Blocking on This Site") : ashaText("Turn On Blocking on This Site")
        shieldButton.toolTip = help
        shieldButton.setAccessibilityLabel(help)
    }

    @objc private func blockingChanged(_ notification: Notification) {
        updateBookmarkControls()
        let blocker = AshaContentBlocker.shared
        let reload = notification.userInfo?[AshaContentBlocker.reloadPagesKey] as? Bool == true
        let views = [webView].compactMap { $0 } + everyTab.compactMap(\.parked)
        for view in views {
            blocker.apply(to: view, for: view.url)
            if reload, view.url?.scheme == "http" || view.url?.scheme == "https" { view.reload() }
        }
    }

    // Rules change what the next load fetches, so the page reloads to show the result.
    @objc func toggleSiteBlocking() {
        guard let host = pageHost else { return }
        let blocker = AshaContentBlocker.shared
        blocker.setAllowed(!blocker.isAllowed(host: host), host: host)
        hideReader()
        webView?.reload()
    }

    @objc func toggleBookmark() {
        // The tab can still carry the previous page's title while this one loads.
        let title = webView?.title.flatMap { $0.isEmpty ? nil : $0 } ?? activeTab?.title ?? ""
        AshaBookmarkStore.shared.toggle(url: currentURL, title: title, icon: activeTab?.iconDataURL)
    }

    func toggleBookmarksSection() { AshaBookmarkStore.shared.collapsed.toggle() }

    // "Hello?" A private window does not say where it was.
    func callPigeon() { AshaHello.shared.show(over: window, host: isPrivate || !(currentURL.scheme ?? "").hasPrefix("http") ? nil : currentURL.host) { [weak self] in self?.openInNewTab($0) } }
    func openInNewTab(_ url: URL) {
        faviconTask?.cancel()
        parkActiveSurface()
        let tab = BrowserTab(url: url)
        tabs.append(tab)
        activeTabID = tab.id
        renderTabs()
        navigate(to: url)
    }

    // A link's tab goes right after the page it came from, in the same folder.
    // One opened behind loads when you first switch to it.
    func openLinkInNewTab(_ url: URL, inBackground: Bool) {
        let tab = BrowserTab(url: url, title: url.host ?? url.absoluteString)
        tab.folder = activeTab?.folder
        let index = tabs.firstIndex { $0.id == activeTabID }.map { $0 + 1 } ?? tabs.count
        tabs.insert(tab, at: index)
        if inBackground { renderTabs() } else { selectTab(tab.id) }
    }

    private static func opensBehind(_ action: WKNavigationAction) -> Bool {
        action.modifierFlags.contains(.command) || action.buttonNumber == 4  // WebKit reports buttons as a mask: left 1, right 2, middle 4
    }

    private var tabLayout: [AshaTabRow] {
        ashaTabRows(tabs.map { (id: $0.id, folder: $0.folder) }, folders: tabFolders)
    }

    // MARK: Chat

    // The chat takes the place of the bookmarks and tabs; its own button brings them back.
    // The pigeon in the sidebar opens the chat in the sidebar, and calls it back there from the player.
    @objc private func pressPigeon() {
        if chatDocked { moveChat() } else { toggleChat() }
    }

    @objc func toggleChat() {
        guard !isPrivate else { return }
        if chatWanted { showChat(false); return }
        if !sidebarVisible, !Self.chatInPlayer { setSidebarVisible(true, animated: true) }
        showChat(true)
    }

    func showChats() {
        guard !isPrivate else { return }
        if !sidebarVisible, !Self.chatInPlayer { setSidebarVisible(true, animated: true) }
        if !chatWanted { showChat(true) }
        chatPanel?.showChats()
    }

    // Files go to the chat; with none given, a file dialog opens.
    func attachFiles(_ urls: [URL]) {
        guard !isPrivate else { return }
        if !sidebarVisible, !Self.chatInPlayer { setSidebarVisible(true, animated: true) }
        if !chatWanted { showChat(true) }
        chatPanel?.attachFiles(urls)
    }

    func toggleVoice() {
        guard !isPrivate else { return }
        if !sidebarVisible, !Self.chatInPlayer { setSidebarVisible(true, animated: true) }
        if !chatWanted { showChat(true) }
        chatPanel?.toggleVoice()
    }

    // Chromium's DevTools for a Blink page, console included, in a window of
    // their own; a WebKit page has the Web Inspector from its context menu.
    func showDeveloperTools() {
        if let blinkView { blinkView.showDevTools(); return }
        guard let webView else { return }
        if #available(macOS 13.3, *) { webView.isInspectable = true }
        let alert = NSAlert()
        alert.messageText = ashaText("Developer Tools")
        alert.informativeText = ashaText("For a WebKit page, Control-click it and choose Inspect Element. Pages open in Blink get Chromium's own developer tools.")
        alert.beginSheetModal(for: window ?? NSWindow()) { _ in }
    }

    // Option-Command-J: the chat in a tab of its own, larger; from that tab,
    // back into the sidebar. Other tabs stay as they are around it.
    func toggleLargeChat() {
        guard !isPrivate else { return }
        if chatTabShown, let id = activeTabID {
            closeTab(id)
            showChat(true)
            return
        }
        makeChatPanel()
        chatWanted = false
        showSystemPage(Self.chatURL)
        applyChat()
        chatPanel?.focusInput()
    }

    // Command-J: into the chat's message field, and back to the page from it.
    func focusChat() {
        guard !isPrivate else { return }
        if let panel = chatPanel, chatWanted, panel.isTyping {
            if webChromeVisible { window?.makeFirstResponder(nil) }
            if let page = webView ?? blinkView { window?.makeFirstResponder(page) }
            return
        }
        if !sidebarVisible, !Self.chatInPlayer { setSidebarVisible(true, animated: true) }
        if chatWanted || chatTabShown { chatPanel?.focusInput() } else { showChat(true) }
    }

    private func makeChatPanel() {
        guard chatPanel == nil else { return }
        let panel = AshaChatPanel(frame: .zero)
        panel.onClose = { [weak self] in
            guard let self else { return }
            if self.chatTabShown, let id = self.activeTabID { self.closeTab(id) } else { self.showChat(false) }
        }
        panel.onSplit = { [weak self] in
            if self?.chatDocked == true { self?.moveChat(); return }
            Self.chatSplit.toggle()
            self?.applyChat()
        }
        panel.onExpand = { [weak self] in self?.toggleLargeChat() }
        panel.onDivider = { [weak self] y in
            guard let self else { return }
            // Under the player it makes the record bigger or smaller, and takes the rest.
            if self.chatDocked {
                AshaMusicPanel.chatStage = y.isNaN ? nil : self.musicPanel.recordHeight(endingAt: y)
                self.fitPlayer()
                return
            }
            if y.isNaN { Self.chatShare = 0.5 } else {
                let frame = self.sidebar.convert(self.sidebar.bounds, to: nil)
                guard frame.height > 0 else { return }
                Self.chatShare = min(max((y - frame.minY) / frame.height, 0.22), 0.85)
            }
            self.applyChat()
        }
        panel.currentTab = { [weak self] in
            // A private window's tab is never described to the model.
            guard let self, !self.isPrivate, let tab = self.activeTab else { return nil }
            return "\(tab.id.uuidString.lowercased().prefix(8)) “\(tab.title)” — \(tab.url.absoluteString)"
        }
        chatPanel = panel
        panel.zoom(1)
        panel.findBackends()
    }

    // Between the sidebar and the player.
    func moveChat() {
        guard !isPrivate else { NSSound.beep(); return }
        let toPlayer = !chatDocked
        if chatTabShown, let id = activeTabID { closeTab(id) }
        Self.chatInPlayer = toPlayer
        if !toPlayer, !sidebarVisible { setSidebarVisible(true, animated: true) }
        showChat(true)
    }

    // The page keeps a usable width whatever the player asks for.
    private var shownPlayerWidth: CGFloat {
        let room = rootMaterial.bounds.width - (sidebarVisible ? shownSidebarWidth : 0) - (extensionPanel.owner == nil ? 0 : AshaExtensionPanel.width) - 280
        return min(AshaMusicPanel.width, max(room, 240))
    }

    private func fitPlayer() {
        let width = shownPlayerWidth
        musicPanelWidth.constant = width
        if musicVisible { musicWidthConstraint?.constant = width }
        musicPanel.fit(width: width, chatBelow: chatDocked, height: musicColumn.bounds.height, chatAllowed: !isPrivate)
        if chatDocked { rootMaterial.layoutSubtreeIfNeeded(); chatPanel?.refreshWrapping() }
    }

    private func showChat(_ show: Bool) {
        if show, chatPanel == nil { makeChatPanel() }
        else if show, !chatWanted { chatPanel?.findBackends() }
        // A player with no music, opened for the chat alone, closes with it.
        let alone = !show && chatDocked && nowPlaying == nil
        chatWanted = show
        if !show { Self.chatInPlayer = false }
        applyChat()
        if alone { setMusicVisible(false, animated: true) }
        if show { chatPanel?.focusInput() }
    }

    // The chat lives in the sidebar; with the HTML interface it lies over the
    // page that draws the sidebar, so any chrome.css keeps it.
    private func applyChat() {
        let large = chatTabShown
        if large { makeChatPanel() }
        // In the sidebar when wanted there and its own tab isn't in front.
        let docked = chatDocked
        let side = chatWanted && !large && !docked
        if let panel = chatPanel {
            let parent: NSView = docked ? musicColumn : webChromeVisible || large ? rootMaterial : sidebar
            if panel.superview !== parent || large != chatShownLarge
                || (webChromeVisible && !docked && rootMaterial.subviews.last(where: { $0 === panel || $0 === chrome?.webView }) !== panel) {
                panel.removeFromSuperview()
                chatBackdrop.removeFromSuperview()
                // Large, it takes the page's place; the tabs stay beside it.
                if large {
                    rootMaterial.addSubview(chatBackdrop)
                    rootMaterial.addSubview(panel)
                    applyBrowserTheme()
                    NSLayoutConstraint.activate([
                        chatBackdrop.topAnchor.constraint(equalTo: contentContainer.topAnchor),
                        chatBackdrop.leadingAnchor.constraint(equalTo: contentContainer.leadingAnchor),
                        chatBackdrop.trailingAnchor.constraint(equalTo: contentContainer.trailingAnchor),
                        chatBackdrop.bottomAnchor.constraint(equalTo: rootMaterial.bottomAnchor)
                    ])
                }
                else if webChromeVisible, !docked, let web = chrome?.webView { rootMaterial.addSubview(panel, positioned: .above, relativeTo: web) }
                else { parent.addSubview(panel) }
                tabsAboveChat?.isActive = false
                chatUnderAddress = parent === sidebar ? panel.topAnchor.constraint(equalTo: addressSteps.bottomAnchor, constant: 4) : nil
                let area: NSView = large ? contentContainer : sidebar
                chatTop = large ? panel.topAnchor.constraint(equalTo: contentContainer.topAnchor) : panel.topAnchor.constraint(equalTo: area.topAnchor)
                tabsAboveChat = spaceBar.bottomAnchor.constraint(equalTo: panel.topAnchor, constant: -2)
                if docked {
                    // Gives way in a window too low for both.
                    chatTop = panel.topAnchor.constraint(equalTo: musicPanel.controlsBottom, constant: 8)
                    chatTop?.priority = .defaultHigh
                    NSLayoutConstraint.activate([
                        chatTop!,
                        panel.leadingAnchor.constraint(equalTo: musicPanel.leadingAnchor),
                        panel.trailingAnchor.constraint(equalTo: musicPanel.trailingAnchor),
                        panel.bottomAnchor.constraint(equalTo: musicColumn.bottomAnchor, constant: -8)
                    ])
                } else { NSLayoutConstraint.activate([
                    chatTop!,
                    panel.leadingAnchor.constraint(equalTo: area.leadingAnchor),
                    panel.trailingAnchor.constraint(equalTo: area.trailingAnchor),
                    panel.bottomAnchor.constraint(equalTo: large ? rootMaterial.bottomAnchor : area.bottomAnchor, constant: -8)
                ]) }
                chatShownLarge = large
            }
            panel.isHidden = !(side || large || docked) || (webChromeVisible && !sidebarVisible && !large && !docked)
            // The big chat has no divider over its header.
            panel.setLarge(large)
            panel.setSplit((Self.chatSplit || docked) && !large)
            panel.setDocked(docked)
        }
        // A page raised beside the toolbar would show above the big chat.
        contentContainer.isHidden = large
        if large { findBar.isHidden = true }
        let split = side && Self.chatSplit
        let height = sidebar.bounds.height
        chatTop?.constant = docked ? 8 : split ? (height * (1 - Self.chatShare)).rounded() : 0
        if let chatUnderAddress {
            let under = side && !split
            (under ? chatTop : chatUnderAddress)?.isActive = false
            (under ? chatUnderAddress : chatTop)?.isActive = true
        }
        tabsToBottom.isActive = !split
        tabsAboveChat?.isActive = split
        if !webChromeVisible {
            for view in [bookmarksSection, tabsTitleLabel, newTabButton, tabsScroll] as [NSView?] { view?.isHidden = side && !split }
            spaceBar.isHidden = side && !split || spaceBarEmpty
        }
        chatButton.isHidden = isPrivate || (side && !split) || webChromeVisible
        fitPlayer()
        if docked, !musicVisible { setMusicVisible(true, animated: true) } else { refreshMusic() }
        scheduleChromeSync()
    }

    // MARK: Dragging tabs

    private func dragTab(_ id: UUID, row: NSView, phase: AshaTabDragPhase, event: NSEvent) {
        switch phase {
        case .began:
            row.alphaValue = 0.45
        case .moved:
            tabsScroll.contentView.autoscroll(with: event)
            showTabDrop(tabDrop(at: event.locationInWindow, moving: id))
        case .ended:
            let drop = tabDrop(at: event.locationInWindow, moving: id)
            showTabDrop(nil)
            row.alphaValue = 1
            if let drop { applyTabDrop(drop, moving: id) }
        }
    }

    // A tab row's top and bottom quarters are gaps between rows; its middle is
    // the tab itself, and a folder heading is the folder.
    private func tabDrop(at point: NSPoint, moving id: UUID) -> AshaTabDrop? {
        var above = 0
        for (index, entry) in tabRowEntries.enumerated() {
            let local = entry.view.convert(point, from: nil)
            let height = entry.view.bounds.height
            let fromTop = entry.view.isFlipped ? local.y : height - local.y
            if fromTop < 0 { continue }
            if fromTop <= height {
                switch entry.row {
                case let .folder(folder, _): return .onFolder(folder.id)
                case let .tab(tab, _):
                    if fromTop < height * 0.25 { return .insert(beforeRow: index) }
                    if fromTop > height * 0.75 { return .insert(beforeRow: index + 1) }
                    return tab == id ? nil : .onTab(tab)
                }
            }
            above = index + 1
        }
        return .insert(beforeRow: above)
    }

    private func showTabDrop(_ drop: AshaTabDrop?) {
        if let (view, color) = tabDropHighlight { view.layer?.backgroundColor = color }
        tabDropHighlight = nil
        tabDropLine.isHidden = true
        tabDrop = drop
        guard let drop, let document = tabStack.superview else { return }
        let accent = AshaThemeStore.shared.selected.palette.accent
        switch drop {
        case let .insert(index):
            guard !tabRowEntries.isEmpty else { return }
            let edges = tabRowEntries.map { document.convert($0.view.bounds, from: $0.view) }
            let top: (NSRect) -> CGFloat = { document.isFlipped ? $0.minY : $0.maxY }
            let bottom: (NSRect) -> CGFloat = { document.isFlipped ? $0.maxY : $0.minY }
            let y: CGFloat
            if index == 0 { y = top(edges[0]) }
            else if index >= edges.count { y = bottom(edges[edges.count - 1]) }
            else { y = (bottom(edges[index - 1]) + top(edges[index])) / 2 }
            if tabDropLine.superview !== document {
                tabDropLine.wantsLayer = true
                tabDropLine.layer?.cornerRadius = 1
                document.addSubview(tabDropLine)
            }
            tabDropLine.layer?.backgroundColor = accent.cgColor
            tabDropLine.frame = NSRect(x: edges[0].minX + 8, y: y - 1, width: edges[0].width - 16, height: 2)
            tabDropLine.isHidden = false
        case let .onTab(target):
            highlightDropRow { if case let .tab(id, _) = $0 { return id == target }; return false }
        case let .onFolder(target):
            highlightDropRow { if case let .folder(folder, _) = $0 { return folder.id == target }; return false }
        }
    }

    private func highlightDropRow(_ matches: (AshaTabRow) -> Bool) {
        guard let view = tabRowEntries.first(where: { matches($0.row) })?.view else { return }
        view.wantsLayer = true
        view.layer?.cornerRadius = 11
        tabDropHighlight = (view, view.layer?.backgroundColor)
        view.layer?.backgroundColor = AshaThemeStore.shared.selected.palette.accent.withAlphaComponent(0.28).cgColor
    }

    private func applyTabDrop(_ drop: AshaTabDrop, moving id: UUID) {
        var name = ashaText("New Folder")
        if case let .onTab(target) = drop,
           let first = tabs.first(where: { $0.id == id })?.url.host, let second = tabs.first(where: { $0.id == target })?.url.host,
           AshaPageZoom.site(first) == AshaPageZoom.site(second) {
            name = AshaPageZoom.site(first)
        }
        let folder = AshaTabFolder(id: UUID(), name: name, collapsed: false)
        guard let result = ashaTabDropResult(tabs.map { (id: $0.id, folder: $0.folder) }, folders: tabFolders,
                                             moving: id, drop: drop, newFolder: folder) else { return }
        if let new = result.newFolder { tabFolders.append(new) }
        reorderTabs(result.order)
        for (tab, folder) in result.folders { tabs.first { $0.id == tab }?.folder = folder }
        pruneFolders()
        renderTabs()
    }

    // MARK: Tab folders

    private func reorderTabs(_ order: [UUID]) {
        tabs = order.compactMap { id in tabs.first { $0.id == id } }
    }

    private func moveTab(_ id: UUID, toFolder folder: UUID?) {
        guard let tab = tabs.first(where: { $0.id == id }), tab.folder != folder else { return }
        reorderTabs(ashaTabOrder(tabs.map { (id: $0.id, folder: $0.folder) }, moving: id, to: folder))
        tab.folder = folder
        pruneFolders()
        renderTabs()
    }

    private func pruneFolders() {
        let used = Set(tabs.compactMap(\.folder))
        tabFolders.removeAll { !used.contains($0.id) }
    }

    private func createFolder(with id: UUID) {
        ashaAskForText(title: ashaText("New Folder"), value: "", confirm: ashaText("Create"), window: window) { [weak self] raw in
            guard let self else { return }
            let name = String(raw.trimmingCharacters(in: .whitespacesAndNewlines).prefix(100))
            guard !name.isEmpty else { return }
            let folder = AshaTabFolder(id: UUID(), name: name, collapsed: false)
            self.tabFolders.append(folder)
            guard let tab = self.tabs.first(where: { $0.id == id }) else { return }
            tab.folder = folder.id
            self.pruneFolders()
            self.renderTabs()
        }
    }

    func createFolderForActiveTab() {
        if let activeTabID { createFolder(with: activeTabID) }
    }

    private func toggleFolder(_ id: UUID) {
        guard let index = tabFolders.firstIndex(where: { $0.id == id }) else { return }
        tabFolders[index].collapsed.toggle()
        renderTabs()
    }

    private func expandFolder(of tab: BrowserTab) {
        guard let index = tabFolders.firstIndex(where: { $0.id == tab.folder }), tabFolders[index].collapsed else { return }
        tabFolders[index].collapsed = false
    }

    private func popUpMenu(_ menu: NSMenu, in view: NSView) {
        guard let window = view.window else { return }
        menu.popUp(positioning: nil, at: view.convert(window.mouseLocationOutsideOfEventStream, from: nil), in: view)
    }

    private func menuItem(_ title: String, _ action: Selector, _ value: Any? = nil, on: Bool = false) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        item.representedObject = value
        item.state = on ? .on : .off
        return item
    }

    private func showTabMenu(_ id: UUID, in view: NSView) {
        guard let tab = tabs.first(where: { $0.id == id }) else { return }
        menuTabID = id
        let menu = NSMenu()
        menu.autoenablesItems = false
        menu.addItem(menuItem(ashaText("New Folder with This Tab…"), #selector(newFolderFromMenu)))
        let move = NSMenu()
        move.autoenablesItems = false
        move.addItem(menuItem(ashaText("No Folder"), #selector(moveTabFromMenu(_:)), nil, on: tab.folder == nil))
        for folder in tabFolders { move.addItem(menuItem(folder.name, #selector(moveTabFromMenu(_:)), folder.id, on: tab.folder == folder.id)) }
        let moveItem = NSMenuItem(title: ashaText("Move to Folder"), action: nil, keyEquivalent: "")
        moveItem.submenu = move
        menu.addItem(moveItem)
        if !isPrivate {
            let there = NSMenu()
            there.autoenablesItems = false
            for space in spaces where space.id != spaceID { there.addItem(menuItem(space.name, #selector(moveTabToSpaceFromMenu(_:)), space.id)) }
            there.addItem(menuItem(ashaText("New Space…"), #selector(moveTabToSpaceFromMenu(_:))))
            let spaceItem = NSMenuItem(title: ashaText("Move to Space"), action: nil, keyEquivalent: "")
            spaceItem.submenu = there
            menu.addItem(spaceItem)
        }
        menu.addItem(.separator())
        menu.addItem(menuItem(ashaText("Close Tab"), #selector(closeTabFromMenu)))
        popUpMenu(menu, in: view)
    }

    private func showFolderMenu(_ id: UUID, in view: NSView) {
        menuFolderID = id
        let menu = NSMenu()
        menu.autoenablesItems = false
        menu.addItem(menuItem(ashaText("Rename…"), #selector(renameFolderFromMenu)))
        menu.addItem(menuItem(ashaText("Save to Bookmarks…"), #selector(saveFolderToBookmarks)))
        menu.addItem(.separator())
        menu.addItem(menuItem(ashaText("Remove Folder, Keep Tabs"), #selector(ungroupFolder)))
        menu.addItem(menuItem(ashaText("Close All Tabs in Folder"), #selector(closeFolderTabs)))
        popUpMenu(menu, in: view)
    }

    @objc private func newFolderFromMenu() { if let menuTabID { createFolder(with: menuTabID) } }
    @objc private func moveTabFromMenu(_ sender: NSMenuItem) { if let menuTabID { moveTab(menuTabID, toFolder: sender.representedObject as? UUID) } }
    @objc private func closeTabFromMenu() { if let menuTabID { closeTab(menuTabID) } }
    @objc private func renameFolderFromMenu() {
        guard let id = menuFolderID, let folder = tabFolders.first(where: { $0.id == id }) else { return }
        ashaAskForText(title: ashaText("Folder Name"), value: folder.name, confirm: ashaText("Save"), window: window) { [weak self] raw in
            let name = String(raw.trimmingCharacters(in: .whitespacesAndNewlines).prefix(100))
            guard let self, !name.isEmpty, let index = self.tabFolders.firstIndex(where: { $0.id == id }) else { return }
            self.tabFolders[index].name = name
            self.renderTabs()
        }
    }
    @objc private func ungroupFolder() {
        guard let id = menuFolderID else { return }
        tabs.filter { $0.folder == id }.forEach { $0.folder = nil }
        pruneFolders()
        renderTabs()
    }
    @objc private func closeFolderTabs() {
        guard let id = menuFolderID else { return }
        tabs.filter { $0.folder == id }.map(\.id).forEach(closeTab)
    }
    @objc private func saveFolderToBookmarks() {
        guard let id = menuFolderID, let folder = tabFolders.first(where: { $0.id == id }) else { return }
        saveToBookmarks(tabs.filter { $0.folder == id }, defaultName: folder.name)
    }

    func saveAllTabsToBookmarks() {
        let formatter = DateFormatter()
        formatter.locale = AshaLanguage.current.locale
        formatter.setLocalizedDateFormatFromTemplate("dMMMM")
        saveToBookmarks(tabs, defaultName: ashaText("Tabs %@", formatter.string(from: Date())))
    }

    private func saveToBookmarks(_ source: [BrowserTab], defaultName: String) {
        let pages = source.map { (url: $0.url, title: $0.title, icon: $0.iconDataURL) }
        ashaAskForText(title: ashaText("Save Tabs to a Bookmark Folder"), value: defaultName, confirm: ashaText("Save"), window: window) { name in
            AshaBookmarkStore.shared.saveAll(pages, toFolder: name)
        }
    }

    // MARK: Spaces

    func newSpace() { askForSpace { [weak self] in self?.makeSpace(named: $0, moving: nil) } }

    private func askForSpace(_ done: @escaping (String) -> Void) {
        guard !isPrivate else { NSSound.beep(); return }
        ashaAskForText(title: ashaText("Space Name"), value: "", confirm: ashaText("Create"), window: window) { raw in
            let name = String(raw.trimmingCharacters(in: .whitespacesAndNewlines).prefix(40))
            if !name.isEmpty { done(name) }
        }
    }

    // The tabs already open become the first space.
    private func makeSpace(named name: String, moving tab: UUID?) {
        if spaces.isEmpty {
            let first = AshaSpace(id: UUID(), name: ashaText("Main"), icon: AshaSpace.icons[0])
            spaces = [first]
            spaceID = first.id
        }
        let space = AshaSpace(id: UUID(), name: name, icon: AshaSpace.freshIcon(besides: spaces))
        spaces.append(space)
        shelves[space.id] = (tabs: [], folders: [], active: nil)
        if let tab { moveTab(tab, toSpace: space.id); refreshSpaceBar() } else { selectSpace(space.id) }
    }

    func selectSpace(_ id: UUID, tab wanted: UUID? = nil) {
        guard id != spaceID, let here = spaceID, let shelf = shelves[id] else { return }
        defer { DispatchQueue.main.async { [weak self] in self?.updateMuffling() } }
        let forward = (spaces.firstIndex { $0.id == id } ?? 0) > (spaces.firstIndex { $0.id == here } ?? 0)
        faviconTask?.cancel()
        parkActiveSurface()
        if let index = spaces.firstIndex(where: { $0.id == here }) { spaces[index].theme = AshaThemeStore.shared.selected.rawValue }
        shelves[id] = nil
        shelves[here] = (tabs: tabs, folders: tabFolders, active: activeTabID)
        spaceID = id
        tabs = shelf.tabs.isEmpty ? [BrowserTab(url: homeURL, title: ashaText("New Tab"))] : shelf.tabs
        tabFolders = shelf.folders
        let active = tabs.first { $0.id == wanted ?? shelf.active } ?? tabs[tabs.count - 1]
        activeTabID = active.id
        expandFolder(of: active)
        // Each space keeps the theme it was left in.
        if !AshaThemeStore.shared.followsSystem, let theme = spaces.first(where: { $0.id == id })?.theme.flatMap(AshaTheme.init(rawValue:)), theme != AshaThemeStore.shared.selected {
            AshaThemeStore.shared.select(theme)
        }
        refreshSpaceBar()
        renderTabs()
        if !webChromeVisible, sidebarVisible, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            tabsScroll.wantsLayer = true
            let turn = CATransition()
            turn.type = .push
            turn.subtype = forward ? .fromRight : .fromLeft
            turn.duration = 0.22
            turn.timingFunction = CAMediaTimingFunction(name: .easeOut)
            tabsScroll.layer?.add(turn, forKey: "space")
            drawTabs()
        }
        show(active)
        hibernateBackgroundTabs(olderThan: 15 * 60)
    }

    func selectAdjacentSpace(_ offset: Int) {
        guard spaces.count > 1, let index = spaces.firstIndex(where: { $0.id == spaceID }) else { return }
        selectSpace(spaces[(index + offset + spaces.count) % spaces.count].id)
    }

    func selectSpace(shortcut number: Int) {
        if spaces.indices.contains(number - 1) { selectSpace(spaces[number - 1].id) }
    }

    private func moveTab(_ id: UUID, toSpace space: UUID) {
        guard shelves[space] != nil, let index = tabs.firstIndex(where: { $0.id == id }) else { return }
        let tab = tabs[index]
        if id == activeTabID {
            if tabs.count == 1 { tabs.append(BrowserTab(url: homeURL, title: ashaText("New Tab"))) }
            selectTab(tabs[index + 1 < tabs.count ? index + 1 : index - 1].id)
        }
        tabs.removeAll { $0.id == id }
        tab.folder = nil
        shelves[space]?.tabs.append(tab)
        pruneFolders()
        renderTabs()
    }

    private var modButtons: [AshaModCommand] { isPrivate ? [] : AshaMods.shared.buttons }
    private var spaceBarEmpty: Bool { spaces.isEmpty && modButtons.isEmpty }

    private func refreshSpaceBar() {
        spaceBarHeight.constant = spaceBarEmpty ? 0 : 32
        spaceBar.isHidden = spaceBarEmpty || tabsScroll.isHidden
        tabsTitleLabel?.stringValue = spaces.first { $0.id == spaceID }?.name ?? ashaText("Tabs")
        guard !spaceBarEmpty else { return }
        spaceBar.show(spaces, current: spaceID, mods: modButtons, palette: AshaThemeStore.shared.selected.palette, width: shownSidebarWidth)
    }

    private func showSpaceMenu(_ id: UUID, in view: NSView) {
        menuSpaceID = id
        let menu = NSMenu()
        menu.autoenablesItems = false
        menu.addItem(menuItem(ashaText("Rename…"), #selector(renameSpace)))
        let icons = NSMenu()
        icons.autoenablesItems = false
        for icon in AshaSpace.icons {
            // A menu item without a title draws nothing at all, its picture included.
            let item = menuItem(AshaSpace.iconName(icon), #selector(setSpaceIcon(_:)), icon, on: spaces.first { $0.id == id }?.icon == icon)
            item.image = NSImage(systemSymbolName: icon, accessibilityDescription: nil)
            icons.addItem(item)
        }
        let iconItem = NSMenuItem(title: ashaText("Icon"), action: nil, keyEquivalent: "")
        iconItem.submenu = icons
        menu.addItem(iconItem)
        menu.addItem(.separator())
        menu.addItem(menuItem(ashaText("Remove Space, Keep Tabs"), #selector(removeSpace)))
        popUpMenu(menu, in: view)
    }

    @objc private func renameSpace() {
        guard let id = menuSpaceID, let space = spaces.first(where: { $0.id == id }) else { return }
        ashaAskForText(title: ashaText("Space Name"), value: space.name, confirm: ashaText("Save"), window: window) { [weak self] raw in
            let name = String(raw.trimmingCharacters(in: .whitespacesAndNewlines).prefix(40))
            guard let self, !name.isEmpty, let index = self.spaces.firstIndex(where: { $0.id == id }) else { return }
            self.spaces[index].name = name
            self.refreshSpaceBar()
            self.renderTabs()
        }
    }

    @objc private func setSpaceIcon(_ sender: NSMenuItem) {
        guard let icon = sender.representedObject as? String, let index = spaces.firstIndex(where: { $0.id == menuSpaceID }) else { return }
        spaces[index].icon = icon
        refreshSpaceBar()
        renderTabs()
    }

    // Its tabs join the space beside it.
    @objc private func removeSpace() {
        guard let id = menuSpaceID, spaces.count > 1, let index = spaces.firstIndex(where: { $0.id == id }) else { return }
        let heir = spaces[index > 0 ? index - 1 : 1].id
        if id == spaceID { selectSpace(heir) }
        guard let shelf = shelves.removeValue(forKey: id) else { return }
        if heir == spaceID {
            tabs += shelf.tabs
            tabFolders += shelf.folders
        } else {
            shelves[heir]?.tabs += shelf.tabs
            shelves[heir]?.folders += shelf.folders
        }
        spaces.remove(at: index)
        if spaces.count == 1 { spaces = []; spaceID = nil }
        refreshSpaceBar()
        renderTabs()
    }

    @objc private func moveTabToSpaceFromMenu(_ sender: NSMenuItem) {
        guard let tab = menuTabID else { return }
        if let space = sender.representedObject as? UUID { moveTab(tab, toSpace: space) }
        else { askForSpace { [weak self] in self?.makeSpace(named: $0, moving: tab) } }
    }

    // MARK: Session

    var savedState: AshaSavedWindow {
        let frame = window?.frame ?? .zero
        return AshaSavedWindow(
            tabs: tabs.map(saved),
            folders: tabFolders, activeTab: activeTabID, sidebarVisible: sidebarVisible && !peeking || sidebarBeforeHidingToolbar && (!toolbarVisible || peeking && peekBringsBar),
            frame: [frame.minX, frame.minY, frame.width, frame.height],
            spaces: spaces.isEmpty ? nil : spaces.map { space in
                let shelf = shelves[space.id]
                return AshaSavedSpace(id: space.id, name: space.name, icon: space.icon, theme: space.id == spaceID ? AshaThemeStore.shared.selected.rawValue : space.theme,
                                      tabs: shelf?.tabs.map(saved) ?? [], folders: shelf?.folders ?? [], activeTab: shelf?.active)
            },
            space: spaceID)
    }

    private func saved(_ tab: BrowserTab) -> AshaSavedTab {
        AshaSavedTab(id: tab.id, url: tab.url.absoluteString, title: tab.title, folder: tab.folder, icon: tab.iconDataURL)
    }

    private func restored(_ saved: [AshaSavedTab]) -> [BrowserTab] {
        saved.compactMap { item -> BrowserTab? in
            // Tabs saved while internal pages used the old address.
            let address = item.url.hasPrefix("asha://") ? "browser://" + item.url.dropFirst("asha://".count) : item.url
            guard let url = URL(string: address), surfaceKind(for: url) != nil else { return nil }
            let tab = BrowserTab(url: url, title: url.scheme == "browser" ? ashaInternalPageTitle(url.host) : item.title, id: item.id)
            tab.folder = item.folder
            if let icon = item.icon, let comma = icon.firstIndex(of: ","), let data = Data(base64Encoded: String(icon[icon.index(after: comma)...])) { tab.icon = NSImage(data: data) }
            return tab
        }
    }

    private func restore(_ saved: AshaSavedWindow, in window: NSWindow) -> Bool {
        let front = restored(saved.tabs)
        guard !front.isEmpty else { return false }
        tabs = front
        if let kept = saved.spaces, kept.count > 1, let current = saved.space {
            spaces = kept.map { AshaSpace(id: $0.id, name: $0.name, icon: $0.icon, theme: $0.theme) }
            spaceID = current
            for space in kept where space.id != current { shelves[space.id] = (tabs: restored(space.tabs), folders: space.folders, active: space.activeTab) }
            refreshSpaceBar()
        }
        tabFolders = saved.folders
        pruneFolders()
        let active = tabs.first { $0.id == saved.activeTab } ?? tabs[tabs.count - 1]
        activeTabID = active.id
        expandFolder(of: active)
        if let frame = saved.frame, frame.count == 4 {
            let rect = NSRect(x: frame[0], y: frame[1], width: frame[2], height: frame[3])
            if NSScreen.screens.contains(where: { $0.visibleFrame.intersects(rect) }) { window.setFrame(rect, display: false) }
        }
        sidebarVisible = saved.sidebarVisible
        updateResponsiveLayout(animated: false)
        renderTabs()
        navigate(to: active.url, countsAsVisit: false)
        return true
    }

    private func updateActiveTab(url: URL? = nil, title: String? = nil, icon: NSImage? = nil) {
        guard let tab = activeTab else { return }
        defer { updateBookmarkControls() }
        if let url { tab.url = url }
        if let title, !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            tab.title = title
            if !isPrivate { AshaHistoryStore.shared.updateTitle(title, for: tab.url) }
        }
        if let icon { tab.icon = icon }
        renderTabs()
    }

    private func selectTab(_ id: UUID) {
        if let home = shelves.first(where: { $0.value.tabs.contains { $0.id == id } })?.key { selectSpace(home, tab: id); return }
        guard id != activeTabID, let tab = tabs.first(where: { $0.id == id }) else { return }
        defer { DispatchQueue.main.async { [weak self] in self?.updateMuffling() } }
        faviconTask?.cancel()
        parkActiveSurface()
        activeTabID = id
        expandFolder(of: tab)
        renderTabs()
        show(tab)
        controlDesk.pageChanged()
        hibernateBackgroundTabs(olderThan: 15 * 60)
        if (window?.frame.width ?? 1000) < 820 { setSidebarVisible(false, animated: true) }
    }

    @objc private func newTab() {
        faviconTask?.cancel()
        parkActiveSurface()
        let tab = BrowserTab(url: homeURL, title: ashaText("New Tab"))
        tabs.append(tab)
        activeTabID = tab.id
        renderTabs()
        navigate(to: homeURL)
        focusAddress()
    }

    // A draft document asks before its tab closes: Save keeps it in the User
    // Folder, Don't Save deletes it. One with nothing written just goes.
    private func closeTab(_ id: UUID) {
        guard let tab = tabs.first(where: { $0.id == id }) else { return }
        let active = id == activeTabID
        let url = (active ? webView?.url : nil) ?? tab.url
        guard url.isFileURL, AshaDocuments.isDraft(url), let page = active ? webView : tab.parked, let window else { removeTab(id); return }
        guard window.attachedSheet == nil else { return }
        let probe = "(() => { window.__ashaEditor?.save(); const b = document.body; return [b.innerText.replace(/\\s+/g, ' ').trim(), b.querySelectorAll('img,video,audio,iframe,table,hr,pre').length, (b.querySelector('h1')?.innerText || document.title).trim()]; })()"
        page.evaluateJavaScript(probe) { [weak self] result, _ in
            guard let self else { return }
            let parts = result as? [Any] ?? []
            let text = parts.first as? String ?? ""
            let blocks = parts.count > 1 ? (parts[1] as? NSNumber)?.intValue ?? 0 : 0
            let heading = parts.count > 2 ? parts[2] as? String ?? "" : ""
            let name = heading.isEmpty ? tab.title : heading
            let untitled = [ashaText("Untitled"), "Untitled", ""]
            if blocks == 0, untitled.contains(text) {
                AshaDocuments.discard(url)
                self.removeTab(id)
                self.closedTabURLs.removeAll { $0.standardizedFileURL == url.standardizedFileURL }
                return
            }
            if !active { self.selectTab(id) }
            let alert = NSAlert()
            alert.messageText = ashaText("Save the document “%@”?", name)
            alert.informativeText = ashaText("It stays in the User Folder, in Documents. If you don't save it, it's deleted for good.")
            alert.addButton(withTitle: ashaText("Save"))
            let discard = alert.addButton(withTitle: ashaText("Don't Save"))
            discard.keyEquivalent = "d"
            discard.keyEquivalentModifierMask = .command
            alert.addButton(withTitle: ashaText("Cancel")).keyEquivalent = "\u{1b}"
            alert.beginSheetModal(for: window) { [weak self] response in
                guard let self else { return }
                switch response {
                case .alertFirstButtonReturn:
                    AshaDocuments.setDraft(url, false)
                    self.removeTab(id)
                case .alertSecondButtonReturn:
                    AshaDocuments.discard(url)
                    self.removeTab(id)
                    self.closedTabURLs.removeAll { $0.standardizedFileURL == url.standardizedFileURL }
                default: break
                }
            }
        }
    }

    private func removeTab(_ id: UUID) {
        guard let index = tabs.firstIndex(where: { $0.id == id }) else { return }
        let wasActive = id == activeTabID
        closedTabURLs.append(tabs[index].url)
        releaseParked(tabs[index])
        defer { pruneFolders(); renderTabs() }
        if closedTabURLs.count > 25 { closedTabURLs.removeFirst() }
        tabs.remove(at: index)
        if tabs.isEmpty {
            let replacement = BrowserTab(url: homeURL, title: ashaText("New Tab"))
            tabs = [replacement]
            activeTabID = replacement.id
        } else if wasActive {
            activeTabID = tabs[min(index, tabs.count - 1)].id
        }
        renderTabs()
        if wasActive, let tab = activeTab {
            faviconTask?.cancel()
            releaseWebSurface()
            clearActiveSurface()
            show(tab)
        }
    }

    // MARK: Background tabs

    private func parkActiveSurface() {
        observations.forEach { $0.invalidate() }
        observations.removeAll(keepingCapacity: false)
        guard let tab = activeTab else { releaseWebSurface(); return }
        tab.lastActive = Date()
        if #available(macOS 15.0, *), let webView, let translator = pageTranslatorStorage as? AshaPageTranslator { translator.forget(webView) }
        stopFastFullscreen()
        hideReader()
        // A tab whose page never opened has nothing to keep; it tries again when selected.
        if failurePage != nil, let webView, webView.backForwardList.currentItem == nil { releaseWebSurface() }
        if let webView {
            enterPictureInPictureOnLeave(tab, webView)
            if let url = webView.url { tab.url = url }
            webView.removeFromSuperview()
            tab.parked = webView
            self.webView = nil
            contentContainer.usesWebKitGestures = false
        }
        if let blinkView {
            if let url = blinkView.currentURL { tab.url = url }
            blinkView.removeFromSuperview()
            tab.parkedBlink = blinkView
            self.blinkView = nil
            updateWindowOpacity()
        }
        clearActiveSurface()
    }

    private func clearActiveSurface() {
        readerPage?.removeFromSuperview(); readerPage = nil
        readerSourceURL = nil
        nativePage?.removeFromSuperview(); nativePage = nil
        hideFailure()
        findBar.pageChanged()
    }

    private func pin(_ view: NSView) {
        contentContainer.addSubview(view)
        constrainToContent(view)
    }

    private func constrainToContent(_ view: NSView) {
        view.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            view.topAnchor.constraint(equalTo: contentContainer.topAnchor),
            view.leadingAnchor.constraint(equalTo: contentContainer.leadingAnchor),
            view.trailingAnchor.constraint(equalTo: contentContainer.trailingAnchor),
            view.bottomAnchor.constraint(equalTo: contentContainer.bottomAnchor)
        ])
    }

    // Bring a tab back as it was left, or load it if it has nothing kept.
    private func show(_ tab: BrowserTab) {
        if let view = tab.parkedBlink {
            tab.parkedBlink = nil
            tab.lastActive = Date()
            showBlink(view)
            return
        }
        guard let view = tab.parked else {
            navigate(to: tab.url, countsAsVisit: false)
            return
        }
        tab.parked = nil
        tab.lastActive = Date()
        currentURL = view.url ?? tab.url
        tab.url = currentURL
        webView = view
        contentContainer.usesWebKitGestures = true
        pin(view)
        pageZoom = AshaPageZoom.saved(for: view.url?.host)
        view.pageZoom = pageZoom
        observeWebView(view)
        if let title = view.title, !title.isEmpty { tab.title = title }
        window?.title = "\(tab.title) — \(appName)"
        updateReaderButton()
        progress.doubleValue = view.estimatedProgress
        progress.isHidden = !view.isLoading
        window?.makeFirstResponder(view)
        if tab.automaticPictureInPicture { runPictureInPicture(AshaPictureInPicture.autoExitScript, in: view, tab: tab) }
        reloadButton.isEnabled = true
        addressField.stringValue = displayAddress(for: currentURL)
        updateNavigationButtons()
        updateBookmarkControls()
    }

    private func releaseParked(_ tab: BrowserTab) {
        tab.parkedBlink?.close()
        tab.parkedBlink?.removeFromSuperview()
        tab.parkedBlink = nil
        if let view = tab.parked {
            stopMedia(in: view)
            view.stopLoading()
            view.navigationDelegate = nil
            view.uiDelegate = nil
            view.removeFromSuperview()
        }
        tab.parked = nil
        tab.pictureInPicture = false
        tab.automaticPictureInPicture = false
        tab.mediaFrame = nil
    }

    // A page with sound or unsent input is not safe to discard, whatever its age.
    private static let hibernationProbe = """
    [...document.querySelectorAll('video,audio')].some(m => !m.paused && !m.muted && !m.ended) ||
    [...document.querySelectorAll('textarea,input:not([type=hidden]):not([type=checkbox]):not([type=radio])')].some(f => f.value !== f.defaultValue)
    """

    // SoundCloud and others play through an audio element that is never on the page,
    // and widgets play inside a frame: the probe above sees neither, the player does.
    // Two minutes cover the silence between tracks and a slow connection.
    private func playsMusic(_ view: WKWebView) -> Bool {
        musicSources.values.contains { $0.view === view && ($0.state.playing || Date().timeIntervalSince($0.updated) < 120) }
    }

    func hibernateBackgroundTabs(olderThan age: TimeInterval, always: Bool = false) {
        guard always || AshaFlags.shared.isEnabled(AshaFlags.tabHibernation) else { return }
        let cutoff = Date().addingTimeInterval(-age)
        for tab in everyTab where tab.id != activeTabID && tab.lastActive <= cutoff && !tab.pictureInPicture {
            guard let view = tab.parked, !playsMusic(view) else { continue }
            view.evaluateJavaScript(Self.hibernationProbe) { [weak self, weak tab] value, _ in
                guard let self, let tab, tab.id != self.activeTabID, !tab.pictureInPicture, value as? Bool != true, tab.parked === view, !self.playsMusic(view) else { return }
                self.releaseParked(tab)
            }
        }
    }

    // With the address in the sidebar there is no bar to keep: Command-E
    // takes the sidebar and the bar away together and brings both back.
    @objc private func toggleSidebar() {
        settleNow()
        if peeking { return dockPeek() }
        guard addressInSidebar else { return setSidebarVisible(!sidebarVisible, animated: true) }
        if sidebarVisible && toolbarVisible { return slideAway { $0.setToolbarVisible(false) } }
        sidebarBeforeHidingToolbar = true
        if toolbarVisible { setSidebarVisible(true, animated: true) } else { setToolbarVisible(true); slideIn() }
    }

    private func setSidebarVisible(_ visible: Bool, animated: Bool) {
        settleNow()
        if peeking {
            if visible { dockPeek() } else { endPeek() }
            return
        }
        guard animated, visible != sidebarVisible, !addressInSidebar, layoutReady else {
            sidebarVisible = visible
            updateResponsiveLayout(animated: animated)
            return
        }
        if visible {
            sidebarVisible = true
            updateResponsiveLayout(animated: false)
            slideIn()
        } else {
            slideAway { $0.sidebarVisible = false; $0.updateResponsiveLayout(animated: false) }
        }
    }

    // MARK: The sidebar slides

    private func settleNow() {
        let rest = settle
        settle = nil
        rest?()
    }

    private func glide(_ change: () -> Void, then done: @escaping () -> Void) {
        settleNow()
        rootMaterial.layoutSubtreeIfNeeded()
        guard window?.isVisible == true, !webChromeVisible, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else {
            change()
            rootMaterial.layoutSubtreeIfNeeded()
            done()
            return
        }
        glides += 1
        let turn = glides
        settle = done
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.26
            context.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.8, 0.2, 1)
            context.allowsImplicitAnimation = true
            change()
            rootMaterial.layoutSubtreeIfNeeded()
        }, completionHandler: { [weak self] in
            guard let self, self.glides == turn else { return }
            self.settleNow()
        })
    }

    // The page follows the sidebar's edge, so both arrive together.
    private func slideAway(_ then: @escaping (BrowserWindowController) -> Void) {
        let width = shownSidebarWidth, withBar = barBesideSidebar
        sidebarEdge?.isHidden = true
        glide({
            sidebarLeading.constant = -width
            if withBar { toolbarLeading.constant = -width }
        }, then: { [weak self] in
            guard let self else { return }
            self.sidebarLeading.constant = 0
            self.toolbarLeading.constant = 0
            then(self)
        })
    }

    private func slideIn() {
        let width = shownSidebarWidth
        sidebarLeading.constant = -width
        if barBesideSidebar { toolbarLeading.constant = -width }
        glide({
            sidebarLeading.constant = 0
            toolbarLeading.constant = 0
        }, then: {})
    }

    // MARK: The hidden sidebar looks out from the window's edge

    private static let peekInset: CGFloat = 8

    // A quick hand throws the pointer past the edge, so just outside the window counts as well.
    private static let peekThrow: CGFloat = 140

    private func pointerAtEdge() {
        guard let window, NSEvent.pressedMouseButtons == 0 else { return }
        let point = window.mouseLocationOutsideOfEventStream
        guard point.x >= -Self.peekThrow, point.x <= 13, point.y >= 0, point.y <= window.frame.height else { return }
        beginPeek()
    }

    // It lies over the page, which doesn't move, and goes when the pointer does. Command-E keeps it.
    private func beginPeek() {
        guard !peeking, !sidebarVisible, !webChromeVisible, layoutReady, settle == nil, window?.attachedSheet == nil, fastFullscreenView == nil,
              !addressInSidebar || !toolbarVisible else { return }
        peeking = true
        peekBringsBar = addressInSidebar
        contentBesideSidebar.isActive = false
        contentAtEdge.isActive = true
        sidebarVisible = true
        if peekBringsBar {
            toolbarVisible = true
            toolbar.isHidden = false
            toolbarTopConstraint?.constant = transparentTitlebarOffset + Self.peekInset
            toolbarHeight.constant = 64 - transparentTitlebarOffset
            addressTopConstraint?.constant = chromeInset
        } else { sidebarTop.constant = Self.peekInset }
        updateResponsiveLayout(animated: false)
        sidebarBottom.constant = -Self.peekInset
        dressPeek(true)
        let away = -(shownSidebarWidth + 30)
        sidebarLeading.constant = away
        if peekBringsBar { toolbarLeading.constant = away }
        glide({
            sidebarLeading.constant = Self.peekInset
            if peekBringsBar { toolbarLeading.constant = Self.peekInset }
        }, then: {})
        peekLeft = nil
        peekEntered = false
        peekTimer = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { [weak self] _ in self?.watchPeek() }
    }

    // A menu, a drag and typing in it all keep it open.
    private func watchPeek() {
        guard let window else { return }
        let point = rootMaterial.convert(window.mouseLocationOutsideOfEventStream, from: nil)
        if point.x > 0 { peekEntered = true }
        // Until it first comes in, the pointer may wait outside, where the throw left it.
        let left = peekEntered ? -30 : -Self.peekThrow
        let near = point.x >= left && point.x <= sidebar.frame.maxX + 14 && point.y >= rootMaterial.bounds.minY - 8 && point.y <= rootMaterial.bounds.maxY + 8
        var typing = false
        if let editor = window.firstResponder as? NSTextView {
            let field = editor.isFieldEditor ? editor.delegate as? NSView ?? editor : editor
            // On the start page the address field holds the keys unseen: that is not typing here.
            typing = (field.isDescendant(of: sidebar) || field.isDescendant(of: toolbar)) && !field.isHiddenOrHasHiddenAncestor
                && !(field.isDescendant(of: addressCapsule) && (addressCapsule.alphaValue == 0 || addressField.stringValue.isEmpty))
        }
        guard !near, !typing, NSEvent.pressedMouseButtons == 0, window.attachedSheet == nil else { peekLeft = nil; return }
        if let left = peekLeft { if Date().timeIntervalSince(left) > 0.18 { endPeek() } } else { peekLeft = Date() }
    }

    private func endPeek() {
        guard peeking else { return }
        peekTimer?.invalidate()
        peekTimer = nil
        closeSuggestions()
        let away = -(shownSidebarWidth + 30), withBar = peekBringsBar
        glide({
            sidebarLeading.constant = away
            if withBar { toolbarLeading.constant = away }
        }, then: { [weak self] in
            guard let self, self.peeking else { return }
            self.peeking = false
            self.sidebarVisible = false
            self.standStill()
            if withBar {
                self.toolbarVisible = false
                self.toolbar.isHidden = true
                self.toolbarTopConstraint?.constant = self.transparentTitlebarOffset - 64
            }
            self.dressPeek(false)
            self.updateResponsiveLayout(animated: false)
            // It came back while the sidebar was leaving.
            self.pointerAtEdge()
        })
    }

    // It stays: the page makes room.
    private func dockPeek() {
        settleNow()
        peekTimer?.invalidate()
        peekTimer = nil
        peeking = false
        sidebarBeforeHidingToolbar = true
        glide({
            standStill()
            if peekBringsBar { toolbarTopConstraint?.constant = 0 }
            peekShadow.alphaValue = 0
        }, then: { [weak self] in
            self?.dressPeek(false)
            self?.updateResponsiveLayout(animated: false)
        })
        scheduleChromeSync()
    }

    private func standStill() {
        contentAtEdge.isActive = false
        contentBesideSidebar.isActive = true
        sidebarLeading.constant = 0
        toolbarLeading.constant = 0
        sidebarTop.constant = 0
        sidebarBottom.constant = 0
        toolbarHeight.constant = 64
        addressTopConstraint?.constant = transparentTitlebarOffset + chromeInset
    }

    private lazy var peekShadowTop = [peekShadow.topAnchor.constraint(equalTo: toolbar.topAnchor), peekShadow.topAnchor.constraint(equalTo: sidebar.topAnchor)]
    private func dressPeek(_ on: Bool) {
        NSLayoutConstraint.deactivate(peekShadowTop)
        peekShadowTop[peekBringsBar ? 0 : 1].isActive = true
        peekShadow.isHidden = !on
        peekShadow.alphaValue = 1
        if on, let layer = peekShadow.layer {
            let theme = AshaThemeStore.shared.selected
            layer.backgroundColor = theme.glassTint.withAlphaComponent(theme.isLight ? 0.9 : 0.86).cgColor
            layer.cornerRadius = 12
            layer.borderWidth = 0.5
            layer.borderColor = theme.palette.line.cgColor
            layer.shadowColor = NSColor.black.cgColor
            layer.shadowOpacity = 0.35
            layer.shadowRadius = 22
            layer.shadowOffset = NSSize(width: 0, height: -4)
        }
        for (view, corners) in [(toolbar, [.layerMinXMaxYCorner, .layerMaxXMaxYCorner] as CACornerMask),
                                (sidebar, peekBringsBar ? [.layerMinXMinYCorner, .layerMaxXMinYCorner] : [.layerMinXMinYCorner, .layerMaxXMinYCorner, .layerMinXMaxYCorner, .layerMaxXMaxYCorner])]
        where view === sidebar || peekBringsBar {
            view.layer?.cornerRadius = on ? 12 : 0
            view.layer?.maskedCorners = corners
            view.layer?.masksToBounds = on
        }
        // The bar usually lies under the page's surface; floating, it lies over it.
        let order = AshaViewOrder(rootMaterial.subviews, lift: on && peekBringsBar ? toolbar : nil, lower: on ? nil : toolbar, over: peekShadow, under: contentContainer)
        rootMaterial.sortSubviews({ a, b, context in
            let ranks = Unmanaged<AshaViewOrder>.fromOpaque(context!).takeUnretainedValue().ranks
            let x = ranks[ObjectIdentifier(a)] ?? 0, y = ranks[ObjectIdentifier(b)] ?? 0
            return x < y ? .orderedAscending : x > y ? .orderedDescending : .orderedSame
        }, context: Unmanaged.passUnretained(order).toOpaque())
        withExtendedLifetime(order) {}
    }

    private func updateResponsiveLayout(animated: Bool) {
        let width: CGFloat = sidebarVisible ? shownSidebarWidth : 0
        rootMaterial.layoutSubtreeIfNeeded()
        if sidebarVisible { sidebar.isHidden = false }
        applyChat()
        sidebar.setAccessibilityHidden(!sidebarVisible)
        refreshAddressSteps()
        sidebarEdge?.isHidden = !sidebarVisible || peeking
        sidebarWidthConstraint?.constant = width
        fitBarButtons()
        sidebarButton.contentTintColor = AshaThemeStore.shared.selected.palette.accent
        scheduleChromeSync()
        settingsWindow?.refreshValues()
        guard animated else {
            sidebar.alphaValue = sidebarVisible ? 1 : 0
            sidebar.isHidden = !sidebarVisible
            rootMaterial.layoutSubtreeIfNeeded()
            return
        }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.24
            context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            self.sidebar.animator().alphaValue = self.sidebarVisible ? 1 : 0
            self.rootMaterial.layoutSubtreeIfNeeded()
        } completionHandler: {
            if !self.sidebarVisible { self.sidebar.isHidden = true }
        }
    }

    func windowDidResize(_ notification: Notification) {
        closeSuggestions()
        updateResponsiveLayout(animated: true)
    }

    func windowWillClose(_ notification: Notification) {
        if #available(macOS 15.4, *), !isPrivate { MainActor.assumeIsolated { AshaExtensions.shared.closed(self) } }
        releaseWebSurface()
        everyTab.forEach(releaseParked)
        stopWebChrome()
        onClosed?(self)
    }

    func windowDidBecomeKey(_ notification: Notification) {
        onBecameActive?(self)
        configureTrafficLights()
        setTrafficLightsActive(true)
    }

    func windowDidResignKey(_ notification: Notification) {
        setTrafficLightsActive(false)
        closeSuggestions()
    }

    // In full screen the system moves window buttons into the menu bar.
    // MARK: Fullscreen

    // AppKit queues another toggle during a transition: a double click would enter
    // and leave at once, sometimes leaving WebKit mid-resize. The timer is only a way
    // out if a transition is refused and no notification ever comes.
    func toggleFullscreen() {
        guard !fullscreenTransitioning else { return }
        fullscreenTransitioning = true
        fullscreenGeneration += 1
        let generation = fullscreenGeneration
        if window?.styleMask.contains(.fullScreen) == false {
            // Commit pending layout now, so the viewport change has nothing to catch up on.
            window?.contentView?.layoutSubtreeIfNeeded()
            webView?.evaluateJavaScript("document.documentElement?.getBoundingClientRect(); document.body?.offsetHeight") { _, _ in }
        }
        window?.toggleFullScreen(nil)
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
            guard let self, self.fullscreenGeneration == generation else { return }
            self.fullscreenTransitioning = false
        }
    }

    private func fullscreenFinished() {
        fullscreenGeneration += 1
        fullscreenTransitioning = false
        window?.contentView?.layoutSubtreeIfNeeded()
    }

    // Supplying our own "animation" makes the change immediate: no slide to a new
    // Space. After leaving and entering again, macOS could show the empty full
    // screen Space without the window, a black screen for the rest of the
    // session, so the system transition is the default and this is a flag.
    func customWindowsToEnterFullScreen(for window: NSWindow) -> [NSWindow]? {
        enteredInstantFullscreen = AshaFlags.shared.isEnabled(AshaFlags.instantFullScreen)
        return enteredInstantFullscreen ? [window] : nil
    }
    // Leaves the way it entered, whatever the flag says now.
    func customWindowsToExitFullScreen(for window: NSWindow) -> [NSWindow]? {
        enteredInstantFullscreen && frameBeforeFullscreen != nil ? [window] : nil
    }

    func window(_ window: NSWindow, startCustomAnimationToEnterFullScreenWithDuration duration: TimeInterval) {
        guard let screen = window.screen else { return }
        window.setFrame(screen.frame, display: true)
        window.contentView?.layoutSubtreeIfNeeded()
    }

    func window(_ window: NSWindow, startCustomAnimationToExitFullScreenWithDuration duration: TimeInterval) {
        guard let frame = frameBeforeFullscreen else { return }
        window.setFrame(frame, display: true)
        window.contentView?.layoutSubtreeIfNeeded()
        frameBeforeFullscreen = nil
    }

    func windowWillEnterFullScreen(_ notification: Notification) {
        frameBeforeFullscreen = window?.frame
        setTrafficLightsHidden(true)
    }
    func windowDidEnterFullScreen(_ notification: Notification) { fullscreenFinished() }
    func windowDidExitFullScreen(_ notification: Notification) {
        setTrafficLightsHidden(false)
        fullscreenFinished()
    }
    func windowDidFailToEnterFullScreen(_ window: NSWindow) {
        setTrafficLightsHidden(false)
        fullscreenFinished()
    }
    func windowDidFailToExitFullScreen(_ window: NSWindow) { fullscreenFinished() }

    // MARK: Fast fullscreen for video

    private func toggleFastFullscreen(for view: WKWebView) {
        guard AshaFastFullscreen.isEnabled, view === webView else { return }
        if fastFullscreenView === view { stopFastFullscreen(); return }
        stopFastFullscreen()
        view.evaluateJavaScript(AshaFastFullscreen.enterScript) { [weak self, weak view] result, _ in
            guard let self, let view, result as? Bool == true, view === self.webView, let window = self.window else { return }
            if self.fastFullscreenFrame == nil, let screen = window.screen ?? NSScreen.main {
                self.fastFullscreenFrame = window.frame
                window.setFrame(screen.visibleFrame, display: true, animate: false)
            }
            self.fastFullscreenView = view
        }
    }

    private func stopFastFullscreen() {
        guard let view = fastFullscreenView else { return }
        view.evaluateJavaScript(AshaFastFullscreen.exitScript) { _, _ in }
        if let frame = fastFullscreenFrame { window?.setFrame(frame, display: true, animate: false) }
        fastFullscreenFrame = nil
        fastFullscreenView = nil
    }

    private func setFastFullscreen(_ enabled: Bool) {
        AshaFastFullscreen.isEnabled = enabled
        if !enabled { stopFastFullscreen() }
        if let webView { AshaFastFullscreen.apply(to: webView) }
        for tab in everyTab { if let view = tab.parked { AshaFastFullscreen.apply(to: view) } }
    }

    // MARK: Music

    private static var autoMuffle: Bool {
        get { UserDefaults.standard.bool(forKey: "asha-browser-auto-muffle") }
        set { UserDefaults.standard.set(newValue, forKey: "asha-browser-auto-muffle") }
    }
    static var showsPlayerOnPlay: Bool {
        get { UserDefaults.standard.object(forKey: "asha-browser-player-on-play") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "asha-browser-player-on-play") }
    }

    private func musicMessage(from view: WKWebView, frame: WKFrameInfo, body: [String: Any]) {
        guard tab(for: view) != nil else { return }
        let id = ObjectIdentifier(view)
        let host = (frame.request.url?.host ?? view.url?.host ?? "").replacingOccurrences(of: "www.", with: "")
        guard let state = AshaMusicState(body, host: host) else {
            // The page went away or lost its media.
            if musicSources[id]?.frame.isMainFrame == true || frame.isMainFrame || musicSources[id]?.frame == frame {
                musicSources[id] = nil
                if nowPlaying == id { nowPlaying = latestMusicSource() }
                refreshMusic()
            }
            return
        }
        var source = musicSources[id] ?? MusicSource(view: view, frame: frame, state: state)
        // Another frame of the same page plays only if it is the one playing now.
        if source.frame != frame, source.state.playing, !state.playing { return }
        let wasAudible = musicSources[id].map { Self.audible($0.state) } ?? false
        let started = state.playing && !source.state.playing || musicSources[id] == nil
        source.frame = frame
        source.state = state
        source.mode = body["mode"] as? String ?? source.mode
        source.updated = Date()
        musicSources[id] = source
        // The card follows the track that just started; ticks from tracks that
        // were already playing don't take it away from the one shown.
        if (started && state.playing) || nowPlaying == nil { nowPlaying = id }
        // A new page starts in Original: give it the chosen mode.
        let listening = AshaListening.saved
        if source.mode != listening.key, state.playing { runMusic(AshaMusicScript.command("mode", listening.key), on: id) }
        if started || source.state.playing != (musicSources[id]?.state.playing ?? false) { updateNativeSound() }
        // One track at a time: music that starts (or is unmuted) pauses the rest,
        // in this window and in others. Silent previews and muted videos don't.
        if Self.audible(state), !wasAudible, Self.oneTrackAtATime {
            pauseOtherMusic(except: id)
            NotificationCenter.default.post(name: Self.musicStarted, object: self)
        }
        if started, state.playing {
            updateMuffling()
            if Self.showsPlayerOnPlay, !musicVisible, musicDismissedSource != id, view === webView || nowPlaying == id { setMusicVisible(true, animated: true) }
        }
        refreshMusic()
        if !isPrivate, state.playing, !state.title.isEmpty, nowPlaying == id, modSong != state.title + state.artist {
            modSong = state.title + state.artist
            AshaMods.shared.fire("song", ["title": state.title, "artist": state.artist, "host": state.host])
        }
    }
    private var modSong = ""

    static let musicStarted = Notification.Name("AshaMusicStarted")
    static var oneTrackAtATime: Bool {
        get { UserDefaults.standard.object(forKey: "asha-browser-one-track") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "asha-browser-one-track") }
    }
    private var pausedByAsha: [ObjectIdentifier: Date] = [:]

    private static func sourceKey(_ id: ObjectIdentifier) -> String { String(UInt(bitPattern: id.hashValue)) }
    private static func audible(_ state: AshaMusicState) -> Bool { state.playing && !state.muted && state.volume > 0.01 }

    private func pauseOtherMusic(except kept: ObjectIdentifier?) {
        for (id, source) in musicSources where id != kept && Self.audible(source.state) {
            // A page that resumes itself right after a pause is left alone,
            // rather than pausing the two in turn forever.
            if let paused = pausedByAsha[id], Date().timeIntervalSince(paused) < 2 { continue }
            pausedByAsha[id] = Date()
            runMusic(AshaMusicScript.command("pause"), on: id)
        }
    }

    @objc private func musicStartedElsewhere(_ notification: Notification) {
        guard (notification.object as AnyObject?) !== self, Self.oneTrackAtATime else { return }
        pauseOtherMusic(except: nil)
    }

    private func latestMusicSource() -> ObjectIdentifier? {
        musicSources = musicSources.filter { $0.value.view != nil && tab(for: $0.value.view!) != nil }
        return musicSources.max { a, b in
            (a.value.state.playing ? 1 : 0, a.value.updated) < (b.value.state.playing ? 1 : 0, b.value.updated)
        }?.key
    }

    private func refreshMusic() {
        if let id = nowPlaying, musicSources[id]?.view == nil || tab(for: musicSources[id]!.view!) == nil {
            musicSources[id] = nil
            // A later tab may reuse the closed tab's identity.
            if musicDismissedSource == id { musicDismissedSource = nil }
            nowPlaying = latestMusicSource()
        }
        let source = nowPlaying.flatMap { musicSources[$0] }
        var shown = source?.state ?? AshaMusicState()
        let tap = AshaAudioTap.shared
        if AshaAudioTap.isSupported, Self.nativeModes, AshaAudioTap.permission != .denied { shown.effects = true }
        var note = ""
        if case .unavailable(let reason) = tap.state, !AshaSoundSettings.listening(AshaListening.saved, muffled: false).isNeutral { note = reason }
        musicPanel.update(shown, hasSource: source != nil, autoMuffle: Self.autoMuffle, note: note)
        lyricsView?.update(shown, rate: AshaListening.saved.speed.rate)
        musicPanel.setOthers(musicSources.filter { $0.key != nowPlaying && $0.value.state.playing && $0.value.view != nil }
            .sorted { $0.value.updated > $1.value.updated }
            .map { AshaMusicPanel.Other(id: Self.sourceKey($0.key), title: $0.value.state.title, host: $0.value.state.host, playing: $0.value.state.playing) })
        let address = source?.state.artwork ?? ""
        guard address != artworkAddress else { return }
        artworkAddress = address
        musicPanel.setArtwork(nil)
        lyricsView?.setArtwork(nil)
        guard !address.isEmpty else { return }
        artworkLoader.load(address) { [weak self] image in
            guard let self, self.artworkAddress == address else { return }
            self.musicPanel.setArtwork(image)
            self.lyricsView?.setArtwork(image)
        }
    }

    private func runMusic(_ script: String, on id: ObjectIdentifier? = nil) {
        guard let id = id ?? nowPlaying, let source = musicSources[id], let view = source.view else { NSSound.beep(); return }
        view.evaluateJavaScript(script, in: source.frame, in: .page) { _ in }
    }

    private func musicCommand(_ command: AshaMusicCommand) {
        switch command {
        case .toggle: runMusic(AshaMusicScript.command("toggle"))
        case .next: runMusic(AshaMusicScript.command("next"))
        case .previous: runMusic(AshaMusicScript.command("previous"))
        case .skip(let seconds): runMusic(AshaMusicScript.command("skip", seconds))
        case .seek(let time): runMusic(AshaMusicScript.command("seek", time))
        case .volume(let value): runMusic(AshaMusicScript.command("volume", value))
        case .mute: runMusic(AshaMusicScript.command("mute"))
        case .listening(let listening):
            AshaListening.saved = listening
            for id in musicSources.keys { runMusic(AshaMusicScript.command("mode", listening.key), on: id) }
            updateNativeSound()
            refreshMusic()
        case .autoMuffle(let on):
            Self.autoMuffle = on
            updateMuffling()
            refreshMusic()
        case .focus(let key):
            if let id = musicSources.keys.first(where: { Self.sourceKey($0) == key }) { nowPlaying = id; refreshMusic() }
        case .toggleOther(let key):
            if let id = musicSources.keys.first(where: { Self.sourceKey($0) == key }) { runMusic(AshaMusicScript.command("toggle"), on: id) }
        case .showSource:
            if let view = nowPlaying.flatMap({ musicSources[$0]?.view }), let tab = tab(for: view) { selectTab(tab.id) }
        case .close:
            musicDismissedSource = nowPlaying
            setMusicVisible(false, animated: true)
        case .lyrics: toggleLyrics()
        case .scene: filmLyrics(.world)
        case .chat: moveChat()
        }
    }

    // Music in a tab you left, or while another app is in front, sounds as if
    // from the next room; it clears when you come back.
    private func updateMuffling() {
        let away = !NSApp.isActive
        for (id, source) in musicSources {
            guard let view = source.view else { continue }
            let muffle = Self.autoMuffle && !Self.backgroundListening && (away || view !== webView)
            guard muffle != source.muffled else { continue }
            musicSources[id]?.muffled = muffle
            runMusic(AshaMusicScript.command("muffle", muffle), on: id)
        }
        updateNativeSound()
    }

    // Every mode on every site: Asha filters WebKit's sound itself when macOS
    // allows it, and pages only change speed. Otherwise pages filter what they can.
    private var nativeSoundActive = false
    private func updateNativeSound() {
        let tap = AshaAudioTap.shared
        let playing = musicSources.values.contains { $0.state.playing && $0.view != nil }
        // Sound playing in the tab in front is never muffled.
        let frontPlaying = musicSources.values.contains { $0.view === webView && $0.state.playing }
        let muffled = Self.autoMuffle && !Self.backgroundListening && playing && (!NSApp.isActive || !frontPlaying)
        let settings = playing ? AshaSoundSettings.listening(AshaListening.saved, muffled: muffled) : AshaSoundSettings()
        let usable = AshaAudioTap.isSupported && AshaAudioTap.permission != .denied && Self.nativeModes
        if usable, !settings.isNeutral {
            let view = musicSources.values.compactMap(\.view).first ?? webView
            tap.apply(settings, process: AshaAudioTap.webAudioProcess(of: view))
        } else {
            tap.apply(AshaSoundSettings(), process: 0)
        }
        var unavailable = false
        if case .unavailable = tap.state { unavailable = true }
        let active = usable && !settings.isNeutral && !unavailable
        if active != nativeSoundActive || active {
            nativeSoundActive = active
            for id in musicSources.keys { runMusic(AshaMusicScript.command("native", active), on: id) }
        }
    }

    static var nativeModes: Bool {
        get { UserDefaults.standard.object(forKey: "asha-browser-native-modes") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "asha-browser-native-modes") }
    }

    @objc private func appActivityChanged() { updateMuffling() }
    @objc private func audioTapChanged() {
        // Permission answered or the tap failed: pages take over if needed.
        var unavailable = false
        if case .unavailable = AshaAudioTap.shared.state { unavailable = true }
        if unavailable, nativeSoundActive {
            nativeSoundActive = false
            for id in musicSources.keys { runMusic(AshaMusicScript.command("native", false), on: id) }
        }
        refreshMusic()
    }

    func setMusicVisible(_ visible: Bool, animated: Bool) {
        musicVisible = visible
        // The chat goes with the player it sits in.
        if !visible, chatDocked { chatWanted = false; applyChat() }
        musicEdge?.isHidden = !visible
        if visible { musicColumn.isHidden = false; refreshMusic() }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = animated ? 0.24 : 0
            context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            self.musicWidthConstraint?.animator().constant = visible ? self.shownPlayerWidth : 0
        } completionHandler: { [weak self] in
            guard let self, !self.musicVisible else { return }
            self.musicColumn.isHidden = true
        }
    }

    // MARK: Background listening

    // For music under a game: only the playing tab stays in memory, the window
    // goes away so WebKit stops drawing it, YouTube drops to its lowest video
    // quality, and nothing is muffled for being in the background.
    static var backgroundListening = false

    var listeningState: AshaMusicState? { nowPlaying.flatMap { musicSources[$0]?.state } }

    func enterBackgroundListening() {
        if let view = nowPlaying.flatMap({ musicSources[$0]?.view }), let tab = tab(for: view), tab.id != activeTabID { selectTab(tab.id) }
        hibernateBackgroundTabs(olderThan: 0, always: true)
        if nowPlaying != nil { runMusic(Self.lowestVideoQuality) }
        updateMuffling()
        window?.orderOut(nil)
    }

    func leaveBackgroundListening(show: Bool) {
        if nowPlaying != nil { runMusic(Self.usualVideoQuality) }
        updateMuffling()
        if show { window?.makeKeyAndOrderFront(nil) }
    }

    private static let lowestVideoQuality = """
    (() => { const p = document.getElementById('movie_player');
      if (!p || !p.setPlaybackQualityRange) return false;
      if (!p.__ashaQuality) p.__ashaQuality = p.getPreferredQuality?.() || p.getPlaybackQuality?.() || 'auto';
      p.setPlaybackQualityRange('tiny', 'tiny'); return true; })()
    """

    private static let usualVideoQuality = """
    (() => { const p = document.getElementById('movie_player');
      if (!p || !p.setPlaybackQualityRange || !p.__ashaQuality) return false;
      const q = p.__ashaQuality; delete p.__ashaQuality;
      if (q === 'auto') p.setPlaybackQualityRange('auto'); else p.setPlaybackQualityRange(q, q); return true; })()
    """

    func toggleMusicPanel() {
        musicDismissedSource = musicVisible ? nowPlaying : nil
        setMusicVisible(!musicVisible, animated: true)
    }
    // The song's words over the page, until Esc or ⌃⌘T again.
    func toggleLyrics() {
        if let view = lyricsView {
            if view.filming { endFilming() }
            view.stop()
            view.removeFromSuperview()
            lyricsView = nil
            musicPanel.setLyricsShown(false)
            window?.makeFirstResponder(webView)
            return
        }
        guard let host = contentContainer.superview else { return }
        let view = AshaLyricsView()
        host.addSubview(view, positioned: .above, relativeTo: nil)
        NSLayoutConstraint.activate([
            view.topAnchor.constraint(equalTo: contentContainer.topAnchor), view.bottomAnchor.constraint(equalTo: contentContainer.bottomAnchor),
            view.leadingAnchor.constraint(equalTo: contentContainer.leadingAnchor), view.trailingAnchor.constraint(equalTo: contentContainer.trailingAnchor)
        ])
        view.onSeek = { [weak self] time in self?.musicCommand(.seek(time)) }
        view.onToggle = { [weak self] in self?.musicCommand(.toggle) }
        view.onClose = { [weak self] in self?.toggleLyrics() }
        view.onFilm = { [weak self] in self?.filmLyrics() }
        view.setArtwork(musicPanel.artworkImage)
        lyricsView = view
        musicPanel.setLyricsShown(true)
        refreshMusic()
        view.start { [weak self] in
            guard let self else { return 0 }
            return AshaAudioTap.webAudioProcess(of: self.nowPlaying.flatMap { self.musicSources[$0]?.view } ?? self.webView)
        }
    }
    // The words alone on the whole screen, for a camera. Again, or Esc, puts everything back.
    private var filmedInFullScreen = false
    func filmLyrics(_ first: AshaLyricsLook = .record) {
        // The record, then night, then cinema, then the 3D world, then back.
        if let view = lyricsView, view.filming {
            switch view.look {
            case .record: view.setLook(.night)
            case .night: view.setLook(.cinema)
            case .cinema: view.setLook(.world)
            default: toggleLyrics()
            }
            return
        }
        if lyricsView == nil { toggleLyrics() }
        guard let view = lyricsView, let content = window?.contentView else { return }
        view.removeFromSuperview()
        content.addSubview(view, positioned: .above, relativeTo: nil)
        NSLayoutConstraint.activate([
            view.topAnchor.constraint(equalTo: rootMaterial.topAnchor), view.bottomAnchor.constraint(equalTo: rootMaterial.bottomAnchor),
            view.leadingAnchor.constraint(equalTo: rootMaterial.leadingAnchor), view.trailingAnchor.constraint(equalTo: rootMaterial.trailingAnchor)
        ])
        view.setLook(first)
        window?.makeFirstResponder(view)
        filmedInFullScreen = window?.styleMask.contains(.fullScreen) == false
        if filmedInFullScreen { toggleFullscreen() }
    }
    private func endFilming() {
        if filmedInFullScreen, window?.styleMask.contains(.fullScreen) == true { toggleFullscreen() }
        filmedInFullScreen = false
    }
    func musicPlayPause() { musicCommand(.toggle) }
    func musicNext() { musicCommand(.next) }
    func musicPrevious() { musicCommand(.previous) }
    func musicSkip(_ seconds: Double) { musicCommand(.skip(seconds)) }
    func musicMute() { musicCommand(.mute) }
    func musicVolume(by delta: Double) {
        guard let state = nowPlaying.flatMap({ musicSources[$0]?.state }) else { NSSound.beep(); return }
        musicCommand(.volume(max(0, min(1, (state.muted ? 0 : state.volume) + delta))))
    }
    func musicSetListening(_ listening: AshaListening) {
        musicCommand(.listening(listening))
    }

    func musicNextMode() {
        // Steps through the speeds; effects stay as they are.
        var listening = AshaListening.saved
        let speeds = AshaSpeed.allCases
        listening.speed = speeds[((speeds.firstIndex(of: listening.speed) ?? 0) + 1) % speeds.count]
        musicCommand(.listening(listening))
        if !musicVisible { setMusicVisible(true, animated: true) }
    }

    // MARK: Command palette

    // Command-K: the address bar, ready for a command.
    func showCommands() {
        if !toolbarVisible { setToolbarVisible(true) }
        window?.makeFirstResponder(addressField)
        guard let editor = addressField.currentEditor() else { return }
        editor.string = ">"
        editor.selectedRange = NSRange(location: 1, length: 0)
        controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: addressField))
    }

    private func commandSuggestion(_ match: AshaCommandMatch) -> AshaSuggestion {
        let id = match.command.id + "\u{0}" + match.argument
        commandMatches[id] = match
        let title = match.command.keyword != nil && !match.argument.isEmpty ? "\(match.title): \(match.argument)" : match.title
        let detail = match.command.keyword != nil && !match.argument.isEmpty ? (match.command.preview?(match.argument) ?? "") : match.detail
        return AshaSuggestion(kind: .command(id), title: title, detail: detail, url: URL(string: "about:blank")!,
                              symbol: match.command.symbol, trailing: match.command.shortcut.isEmpty ? nil : match.command.shortcut)
    }

    private func paletteCommands() -> [AshaCommand] {
        var commands = AshaCommandMatcher.menuCommands(NSApp.mainMenu, skipping: [
            NSSelectorFromString("openRecent:"), NSSelectorFromString("openSavedBookmark:"), NSSelectorFromString("showCommands"), NSSelectorFromString("runMod:")
        ])
        if !isPrivate {
            for mod in AshaMods.shared.commands {
                let word = mod.word.isEmpty ? nil : mod.word
                commands.append(AshaCommand(id: "mod:" + mod.id, title: mod.title, detail: ashaText("Mod"), shortcut: mod.keys?.text ?? "", symbol: mod.symbol,
                                            keyword: word, argumentHint: word.map { ashaText("Type %@ and the text", $0) } ?? "") { AshaMods.shared.run(mod.id, $0) })
            }
        }
        for tab in everyTab where tab.id != activeTabID {
            commands.append(AshaCommand(id: "tab:\(tab.id)", title: tab.title, detail: displayAddress(for: tab.url), keywords: [tab.url.absoluteString],
                                        symbol: "square.on.square") { [weak self] _ in self?.selectTab(tab.id) })
        }
        for bookmark in AshaBookmarkStore.shared.bookmarks {
            guard let url = URL(string: bookmark.url) else { continue }
            commands.append(AshaCommand(id: "bookmark:\(bookmark.id)", title: bookmark.title.isEmpty ? bookmark.url : bookmark.title,
                                        detail: ashaTypedForm(bookmark.url), keywords: [bookmark.url], symbol: "star") { [weak self] _ in self?.navigate(to: url) })
        }
        for theme in AshaTheme.allCases {
            commands.append(AshaCommand(id: "theme:\(theme.rawValue)", title: ashaText("Theme: %@", theme.title),
                                        detail: AshaThemeStore.shared.selected == theme ? ashaText("Current") : "", symbol: "paintpalette") { _ in
                AshaThemeStore.shared.select(theme)
            })
        }
        for flag in AshaFlags.shared.all where flag.group == .asha {
            let on = AshaFlags.shared.isEnabled(flag.key)
            commands.append(AshaCommand(id: "flag:\(flag.key)", title: ashaText(on ? "Turn Off: %@" : "Turn On: %@", flag.name),
                                        detail: ashaText("Flag"), keywords: [flag.key], symbol: "flag") { _ in
                AshaFlags.shared.set(flag.key, to: !on)
            })
        }
        commands += typedCommands()
        return commands
    }

    private func typedCommands() -> [AshaCommand] {
        func site(_ keyword: String, _ name: String, _ template: String) -> AshaCommand {
            AshaCommand(id: "search:\(keyword)", title: ashaText("Search %@", name), keywords: [name], symbol: "magnifyingglass",
                        keyword: keyword, argumentHint: ashaText("Type %@ and what to find", keyword)) { [weak self] terms in
                let encoded = terms.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed.subtracting(CharacterSet(charactersIn: "&+=?#"))) ?? terms
                if let url = URL(string: template.replacingOccurrences(of: "%s", with: encoded)) { self?.navigate(to: url) }
            }
        }
        func copy(_ text: String) {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
        }
        let base64 = { (text: String) in Data(text.utf8).base64EncodedString() }
        let unbase64 = { (text: String) -> String? in
            Data(base64Encoded: text.trimmingCharacters(in: .whitespaces)).flatMap { String(data: $0, encoding: .utf8) }
        }
        return [
            site("g", "Google", "https://www.google.com/search?q=%s"),
            site("yt", "YouTube", "https://www.youtube.com/results?search_query=%s"),
            site("w", "Wikipedia", "https://\(AshaLanguage.current == .russian ? "ru" : "en").wikipedia.org/w/index.php?search=%s"),
            site("gh", "GitHub", "https://github.com/search?q=%s"),
            site("ya", "Яндекс", "https://yandex.ru/search/?text=%s"),
            site("ddg", "DuckDuckGo", "https://duckduckgo.com/?q=%s"),
            AshaCommand(id: "open", title: ashaText("Open Address"), symbol: "globe", keyword: "open", argumentHint: ashaText("Type open and an address")) { [weak self] text in
                if let url = normalizedURL(text) { self?.navigate(to: url) }
            },
            AshaCommand(id: "new", title: ashaText("Open in New Tab"), symbol: "plus.square", keyword: "new", argumentHint: ashaText("Type new and an address")) { [weak self] text in
                if let url = normalizedURL(text) { self?.openInNewTab(url) }
            },
            AshaCommand(id: "zoom", title: ashaText("Zoom To"), symbol: "plus.magnifyingglass", keyword: "zoom", argumentHint: ashaText("Type zoom and a percentage, such as zoom 125"),
                        preview: { text in Double(text.replacingOccurrences(of: "%", with: "")).map { "\(Int(min(max($0, 30), 500)))%" } }) { [weak self] text in
                if let value = Double(text.replacingOccurrences(of: "%", with: "")) { self?.setPageZoom(CGFloat(value) / 100) }
            },
            AshaCommand(id: "find", title: ashaText("Find on Page"), symbol: "text.magnifyingglass", keyword: "find", argumentHint: ashaText("Type find and the text")) { [weak self] text in
                if self?.nativePage?.focusPageSearch() != true { self?.findBar.open(searching: text) }
            },
            AshaCommand(id: "calc", title: ashaText("Calculate"), symbol: "function", keyword: "calc", argumentHint: ashaText("Type calc and an expression; Return copies the result"),
                        preview: { text in AshaCommandMatcher.calculate(text).map { "= " + AshaCommandMatcher.format($0) } ?? ashaText("Not a valid expression") }) { text in
                if let value = AshaCommandMatcher.calculate(text) { copy(AshaCommandMatcher.format(value)) } else { NSSound.beep() }
            },
            AshaCommand(id: "b64", title: ashaText("Encode Base64"), symbol: "lock.doc", keyword: "b64", argumentHint: ashaText("Return copies the result"),
                        preview: { base64($0) }) { copy(base64($0)) },
            AshaCommand(id: "b64d", title: ashaText("Decode Base64"), symbol: "lock.open", keyword: "b64d", argumentHint: ashaText("Return copies the result"),
                        preview: { unbase64($0) ?? ashaText("Not valid Base64 text") }) { text in
                if let decoded = unbase64(text) { copy(decoded) } else { NSSound.beep() }
            },
            AshaCommand(id: "uuid", title: ashaText("Copy New UUID"), keywords: ["uuid"], symbol: "number") { _ in copy(UUID().uuidString) },
            AshaCommand(id: "copy-url", title: ashaText("Copy Page Address"), keywords: ["cu", "url", "link"], symbol: "link") { [weak self] _ in
                guard let self else { return }
                copy(self.currentURL.absoluteString)
            },
            AshaCommand(id: "copy-title", title: ashaText("Copy Page Title"), keywords: ["ct"], symbol: "textformat") { [weak self] _ in
                if let title = self?.activeTab?.title { copy(title) }
            },
            AshaCommand(id: "top", title: ashaText("Scroll to Top"), keywords: ["top"], symbol: "arrow.up.to.line") { [weak self] _ in
                self?.webView?.evaluateJavaScript("scrollTo({ top: 0, behavior: 'smooth' })") { _, _ in }
            },
            AshaCommand(id: "bottom", title: ashaText("Scroll to Bottom"), keywords: ["bottom"], symbol: "arrow.down.to.line") { [weak self] _ in
                self?.webView?.evaluateJavaScript("scrollTo({ top: document.documentElement.scrollHeight, behavior: 'smooth' })") { _, _ in }
            }
        ]
    }

    // MARK: Picture in Picture

    private func tab(for view: WKWebView) -> BrowserTab? {
        view === webView ? activeTab : everyTab.first { $0.parked === view }
    }

    // Runs in the main frame first, then in the frame of an embedded player.
    private func runPictureInPicture(_ script: String, in view: WKWebView, tab: BrowserTab?, done: ((Bool) -> Void)? = nil) {
        view.evaluateJavaScript(script) { [weak view, weak tab] result, _ in
            if result as? String != "none" && result != nil { done?(true); return }
            guard let view, let frame = tab?.mediaFrame else { done?(false); return }
            view.evaluateJavaScript(script, in: frame, in: .page) { outcome in
                if case .success(let value) = outcome, value as? String != "none" { done?(true) } else { done?(false) }
            }
        }
    }

    func togglePictureInPicture() {
        guard let webView, let tab = activeTab else { NSSound.beep(); return }
        tab.automaticPictureInPicture = false
        runPictureInPicture(AshaPictureInPicture.toggleScript, in: webView, tab: tab) { if !$0 { NSSound.beep() } }
    }

    private func enterPictureInPictureOnLeave(_ tab: BrowserTab, _ view: WKWebView) {
        guard AshaPictureInPicture.entersOnTabSwitch, AshaFlags.shared.isEnabled(AshaFlags.pictureInPicture), !tab.pictureInPicture else { return }
        runPictureInPicture(AshaPictureInPicture.autoEnterScript, in: view, tab: tab) { [weak tab] entered in
            if entered { tab?.automaticPictureInPicture = true }
        }
    }

    private func pictureInPictureChanged(in view: WKWebView, active: Bool, playing: Bool) {
        guard let tab = tab(for: view) else { return }
        tab.pictureInPicture = active
        if active { return }
        tab.automaticPictureInPicture = false
        // The floating window's return button leaves the video playing; closing
        // it pauses. Returning brings back the tab the video belongs to.
        if playing, tab.id != activeTabID {
            window?.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            selectTab(tab.id)
        }
    }

    @objc private func pictureInPictureSettingsChanged() {
        let script = AshaPictureInPicture.buttonScript(AshaPictureInPicture.showsVideoButton)
        for view in [webView].compactMap({ $0 }) + everyTab.compactMap(\.parked) {
            view.evaluateJavaScript(script) { _, _ in }
            installScripts(on: view.configuration.userContentController, for: view.url)
        }
    }

    // MARK: Performance counters

    func showPerformanceStats() {
        var info = mach_task_basic_info()
        var count = mach_msg_type_number_t(MemoryLayout<mach_task_basic_info_data_t>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(MACH_TASK_BASIC_INFO), $0, &count)
            }
        }
        let memory = result == KERN_SUCCESS ? Double(info.resident_size) / 1_048_576 : 0
        let background = everyTab.filter { $0.id != activeTabID && $0.parked != nil }.count
        let sleeping = everyTab.filter { $0.id != activeTabID && $0.parked == nil && $0.url.scheme != "browser" }.count
        let alert = NSAlert()
        alert.messageText = ashaText("Browser Stats")
        alert.informativeText = ashaText("Browser itself: %.0f MB. Pages run in separate WebKit processes and aren't counted here.\nTabs: %d, live in background: %d, sleeping: %d.", memory, everyTab.count, background, sleeping)
        if let window { alert.beginSheetModal(for: window) } else { alert.runModal() }
    }

    private func setTrafficLightsHidden(_ hidden: Bool) {
        for button in [closeTrafficLight, minimizeTrafficLight, zoomTrafficLight] { button.isHidden = hidden }
        placeTrafficLights(animated: false)
    }

    private func displayAddress(for url: URL) -> String {
        if url.scheme == "browser" {
            return ["history": ashaText("History"), "bookmarks": ashaText("Bookmarks"), "passwords": ashaText("Passwords"), "flags": ashaText("Flags"), "chat": ashaText("Chat"), "about": ashaText("About the Browser")][url.host ?? ""] ?? ""
        }
        if AshaMusicLibrary.isPage(url) { return ashaText("My Music") }
        if url.isFileURL { return url.path }
        guard let host = url.host?.replacingOccurrences(of: "www.", with: "") else { return url.absoluteString }
        let path = url.path == "/" ? "" : url.path
        return path.isEmpty ? host : "\(host)  ›  \(path.trimmingCharacters(in: CharacterSet(charactersIn: "/")))"
    }

    // Moving the caret inside the short form switches to the full URL. This cannot
    // happen when editing begins: that fires before the first character goes in,
    // and replacing the text then leaves the typed character over a stale range.
    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        let moves: [Selector] = [#selector(NSResponder.moveLeft(_:)), #selector(NSResponder.moveRight(_:)), #selector(NSResponder.moveToBeginningOfLine(_:)), #selector(NSResponder.moveToEndOfLine(_:))]
        if control === addressField, moves.contains(selector), textView.string.contains("  ›  ") {
            textView.string = currentURL.absoluteString
        }
        guard control === addressField else { return false }
        switch selector {
        case #selector(NSResponder.moveUp(_:)): return suggestions.move(by: -1)
        case #selector(NSResponder.moveDown(_:)): return suggestions.move(by: 1)
        case #selector(NSResponder.insertTab(_:)):
            // Tab takes the completion as typed text; with none it goes down the list.
            guard let completion = suggestionResult.completion, !completion.isEmpty else { return suggestions.isVisible && suggestions.move(by: 1) }
            textView.string = typedAddress + completion
            textView.setSelectedRange(NSRange(location: (textView.string as NSString).length, length: 0))
            suppressCompletion = true
            controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: addressField))
            return true
        case #selector(NSResponder.insertBacktab(_:)): return suggestions.isVisible && suggestions.move(by: -1)
        case #selector(NSResponder.deleteBackward(_:)), #selector(NSResponder.deleteForward(_:)), #selector(NSResponder.deleteWordBackward(_:)):
            suppressCompletion = true
        case #selector(NSResponder.cancelOperation(_:)):
            // Escape closes the list and drops the completion; a second press
            // puts back the page address.
            if suggestions.isVisible || suggestionResult.completion != nil {
                closeSuggestions()
                textView.string = typedAddress
                return true
            }
            // Otherwise Escape leaves the field as it found it and returns to the page.
            textView.string = displayAddress(for: currentURL)
            focusPage()
            return true
        default: break
        }
        return false
    }

    func controlTextDidChange(_ notification: Notification) {
        guard (notification.object as? NSTextField) === addressField,
              let editor = addressField.currentEditor() as? NSTextView else { return }
        let text = editor.string
        let deleting = suppressCompletion || text.count < typedAddress.count
        suppressCompletion = false
        typedAddress = text
        let flags = AshaFlags.shared
        if suggestionEngine == nil {
            suggestionEngine = AshaSuggestionEngine(AshaSuggestionInput(
                history: isPrivate ? [] : AshaHistoryStore.shared.entries,
                bookmarks: AshaBookmarkStore.shared.bookmarks,
                tabs: everyTab.filter { $0.id != activeTabID }.map { .init(id: $0.id, title: $0.title, url: $0.url) }))
        }
        if commandCache == nil { commandCache = paletteCommands() }
        commandMatches.removeAll()
        let commandMode = text.hasPrefix(">")
        let commands = AshaCommandMatcher.addressBarMatches(text, commandCache ?? [])
        let inline = flags.isEnabled(AshaFlags.inlineCompletion) && !deleting && !editor.hasMarkedText()
            && editor.selectedRange().location == (text as NSString).length && !commandMode && commands.first == nil
        // Without inline text, Return goes where the typed text says.
        var result = commandMode ? AshaSuggestionEngine.Result(rows: [])
            : suggestionEngine!.suggest(text, defaultURL: normalizedURL(text), searchName: ashaText("Search with DuckDuckGo"), completing: inline)
        // "yt cats" runs the command on Return; matching commands follow the sites.
        if let first = commands.first { result.rows.insert(commandSuggestion(first), at: 0) }
        result.rows += commands.more.map(commandSuggestion)
        result.rows = Array(result.rows.prefix(10))
        // On the start page what is typed shows under the pigeon, with fewer rows below it.
        let line = nativePage?.suggestionAnchor
        if line != nil { result.rows = Array(result.rows.prefix(5)) }
        nativePage?.typed(text, rest: result.completion ?? "")
        suggestionResult = result
        if let completion = result.completion {
            let start = (text as NSString).length
            editor.string = text + completion
            editor.setSelectedRange(NSRange(location: start, length: (completion as NSString).length))
        }
        suggestions.show(result.rows, below: line ?? addressCapsule)
        guard flags.isEnabled(AshaFlags.searchSuggestions), AshaPrivacyStore.shared.settings.searchSuggestions, !isPrivate, result.completion == nil, !commandMode,
              result.rows.first?.kind == .search else { searchSuggestions.cancel(); return }
        searchSuggestions.fetch(text) { [weak self] list in
            guard let self, self.typedAddress == text, self.suggestions.isVisible else { return }
            let extra = list.filter { $0.caseInsensitiveCompare(text.trimmingCharacters(in: .whitespaces)) != .orderedSame }.prefix(4).compactMap { term in
                AshaSuggestionEngine.searchURL(term).map { AshaSuggestion(kind: .searchSuggestion, title: term, detail: "", url: $0) }
            }
            guard !extra.isEmpty else { return }
            // What is already in the list stays where it is: the person has seen it and may be
            // about to press it. Search terms only fill the room below.
            let rows = self.suggestionResult.rows + extra
            let line = self.nativePage?.suggestionAnchor
            self.suggestionResult.rows = Array(rows.prefix(line == nil ? 10 : 5))
            self.suggestions.show(self.suggestionResult.rows, below: line ?? self.addressCapsule, keepSelection: true)
        }
    }

    private func closeSuggestions() {
        nativePage?.typed("")
        suggestions.hide()
        searchSuggestions.cancel()
        suggestionResult = .init(rows: [])
    }

    private func chooseSuggestion(_ suggestion: AshaSuggestion) {
        if case let .command(id) = suggestion.kind, let match = commandMatches[id],
           let keyword = match.command.keyword, match.argument.isEmpty, let editor = addressField.currentEditor() {
            // A command that needs an argument: put its keyword in the field.
            editor.string = keyword + " "
            editor.selectedRange = NSRange(location: (editor.string as NSString).length, length: 0)
            controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: addressField))
            return
        }
        closeSuggestions()
        suggestionEngine = nil
        typedAddress = ""
        if case let .command(id) = suggestion.kind, let match = commandMatches[id] {
            commandMatches.removeAll()
            commandCache = nil
            addressField.stringValue = displayAddress(for: currentURL)
            window?.makeFirstResponder(webView ?? nativePage)
            AshaCommandMatcher.remember(match.command)
            // After the field lets go, so actions reach the page they target.
            DispatchQueue.main.async { match.command.run(match.argument) }
            return
        }
        if case let .tab(id) = suggestion.kind, everyTab.contains(where: { $0.id == id }) {
            addressField.stringValue = displayAddress(for: currentURL)
            selectTab(id)
            return
        }
        navigate(to: suggestion.url)
        window?.makeFirstResponder(webView ?? nativePage)
    }

    func controlTextDidEndEditing(_ notification: Notification) {
        DispatchQueue.main.async { [weak self] in self?.refreshAddressSteps() }
        closeSuggestions()
        suggestionEngine = nil
        commandCache = nil
        typedAddress = ""
        // Return ends editing before dispatching the address action. Replacing
        // the value here would navigate the old display label instead of the
        // address the user just entered. Navigation formats the committed URL.
    }

    private func animateIn(_ view: NSView) {
        view.alphaValue = 1
    }

    // Switching back to an open tab reloads it but is not a new visit.
    func navigate(to url: URL, recordingHistory: Bool = true, countsAsVisit: Bool = true) {
        guard let kind = surfaceKind(for: url) else { return }
        if countsAsVisit { recordVisit(url) }
        if recordingHistory { activeTab?.history.record(url) }
        defer { updateNavigationButtons() }
        currentURL = url
        findBar.pageChanged()
        updateActiveTab(url: url)
        switch kind {
        case .internalPage: showNativePage(url)
        case .web: showWebPage(url)
        }
        window?.makeKeyAndOrderFront(nil)
    }

    @objc func showSettings() {
        if settingsWindow == nil {
            settingsWindow = AshaSettingsWindow(actions: AshaSettingsActions(
                sidebarVisible: { [weak self] in self?.sidebarVisible ?? true },
                setSidebarVisible: { [weak self] in self?.setSidebarVisible($0, animated: true) },
                inset: { [weak self] in self?.chromeInset ?? 6 },
                setInset: { [weak self] value in
                    self?.chromeInset = max(4, min(14, value))
                    self?.saveAndApplyChromeInset()
                },
                resetInset: { [weak self] in self?.resetChromeInset() },
                showPasswords: { [weak self] in self?.showPasswords() },
                clearSiteData: { [weak self] in self?.confirmClearSiteData() },
                setFastFullscreen: { [weak self] in self?.setFastFullscreen($0) }
            ))
        }
        settingsWindow?.showWindow(nil)
        settingsWindow?.window?.makeKeyAndOrderFront(nil)
    }

    // MARK: WebView interface

    @objc private func applyChromeMode() {
        if AshaThemeStore.shared.chromeUsesWebView { startWebChrome() } else { stopWebChrome() }
    }

    private func startWebChrome() {
        guard chrome == nil else { return }
        guard let controller = AshaChromeController() else { webChromeFailed(); return }
        chrome = controller
        controller.onCommand = { [weak self] in self?.perform($0) }
        controller.onNeedsState = { [weak self] in self?.syncChrome() }
        controller.onReady = { [weak self] in self?.showWebChrome() }
        controller.onFailure = { [weak self] in self?.webChromeFailed() }
        controller.onColors = { [weak self] text, secondary, accent in
            guard self?.chrome === controller else { return }
            AshaChatColors.override = AshaChatColors(text: text, secondary: secondary, accent: accent)
        }
        // The native controls stay on screen until the first real frame is ready.
        let view = controller.webView
        view.alphaValue = 0
        view.translatesAutoresizingMaskIntoConstraints = false
        rootMaterial.addSubview(view, positioned: .below, relativeTo: contentContainer)
        NSLayoutConstraint.activate([
            view.topAnchor.constraint(equalTo: rootMaterial.topAnchor),
            view.leadingAnchor.constraint(equalTo: rootMaterial.leadingAnchor),
            view.trailingAnchor.constraint(equalTo: rootMaterial.trailingAnchor),
            view.bottomAnchor.constraint(equalTo: rootMaterial.bottomAnchor)
        ])
        controller.start()
    }

    private func showWebChrome() {
        guard let chrome else { return }
        webChromeVisible = true
        let addressHadFocus = addressField.currentEditor() != nil && window?.firstResponder === addressField.currentEditor()
        setNativeChromeHidden(true)
        chrome.webView.alphaValue = 1
        applyChat()
        syncChrome()
        if addressHadFocus { chrome.focusAddress() }
    }

    private func stopWebChrome() {
        guard let chrome else { return }
        self.chrome = nil
        webChromeVisible = false
        AshaChatColors.override = nil
        chrome.stop()
        setNativeChromeHidden(false)
        applyChat()
        renderTabs()
        bookmarksSection.refresh()
    }

    private func webChromeFailed() {
        AshaThemeStore.shared.setChromeUsesWebView(false)
        stopWebChrome()
        guard let window else { return }
        let alert = NSAlert()
        alert.messageText = ashaText("The WebView interface didn't start")
        alert.informativeText = ashaText("The browser went back to the standard interface.")
        alert.beginSheetModal(for: window)
    }

    private func setNativeChromeHidden(_ hidden: Bool) {
        controlsView?.isHidden = hidden
        tabsTitleLabel?.isHidden = hidden
        newTabButton.isHidden = hidden
        tabsScroll.isHidden = hidden
        spaceBar.isHidden = hidden || spaceBarEmpty
        bookmarksSection.isHidden = hidden
        // The page view must lie above the sidebar glass and below the page surface.
        if hidden { rootMaterial.addSubview(sidebar, positioned: .below, relativeTo: chrome?.webView) }
        else { rootMaterial.addSubview(sidebar, positioned: .above, relativeTo: contentContainer) }
    }

    private func perform(_ command: AshaChromeCommand) {
        switch command {
        case .back: goBack()
        case .forward: goForward()
        case .reload: reload()
        case .toggleSidebar: toggleSidebar()
        case .settings: showSettings()
        case .toggleReader: toggleReader()
        case .newTab: newTab()
        case .toggleChat: toggleChat()
        case .toggleBookmark: toggleBookmark()
        case .toggleSiteBlocking: toggleSiteBlocking()
        case .toggleAddressTools: toggleAddressTools()
        case .toggleTranslation: toggleTranslation()
        case .toggleBookmarksSection: toggleBookmarksSection()
        case let .openBookmark(id):
            if let raw = AshaBookmarkStore.shared.bookmark(id: id)?.url, let url = URL(string: raw) { navigate(to: url) }
        case let .toggleFolder(id): toggleFolder(id)
        case let .tabMenu(id):
            if let view = window?.contentView { showTabMenu(id, in: view) }
        case let .folderMenu(id):
            if let view = window?.contentView { showFolderMenu(id, in: view) }
        case let .bookmarkMenu(id):
            guard let view = window?.contentView else { return }
            AshaBookmarkMenu.show(for: id, in: view) { [weak self] in self?.openInNewTab($0) }
        case let .selectTab(id): selectTab(id)
        case let .closeTab(id): closeTab(id)
        case let .typing(value): nativePage?.typed(value)
        case let .address(value):
            addressField.stringValue = value
            openAddress()
        }
    }

    private func scheduleChromeSync() {
        refreshAddressSteps()
        guard chrome != nil, !chromeSyncScheduled else { return }
        chromeSyncScheduled = true
        DispatchQueue.main.async { [weak self] in
            self?.chromeSyncScheduled = false
            self?.syncChrome()
        }
    }

    private func syncChrome() {
        guard let chrome else { return }
        let theme = AshaThemeStore.shared.selected
        let palette = theme.palette
        let reduceTransparency = NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
        chrome.push([
            "address": addressField.stringValue,
            "url": currentURL.absoluteString,
            "enabled": ["back": backButton.isEnabled, "forward": forwardButton.isEnabled, "reload": reloadButton.isEnabled],
            "reader": ["enabled": readerButton.isEnabled, "tip": readerButton.toolTip ?? "", "on": readerPage != nil] as [String: Any],
            "sidebarVisible": sidebarVisible,
            "sidebarWidth": Self.sidebarWidth,
            "tabSize": AshaTabSize.current.rawValue,
            "toolbarVisible": toolbarVisible,
            "chat": ["available": !isPrivate, "open": chatWanted && !chatTabShown && !chatDocked, "split": Self.chatSplit,
                     "height": chatWanted && Self.chatSplit && !chatDocked ? (sidebar.bounds.height * Self.chatShare).rounded() : 0] as [String: Any],
            "placeholder": addressField.placeholderString ?? "",
            "addressTools": ["expanded": Self.addressToolsExpanded, "tip": addressToolsToggle.toolTip ?? ""] as [String: Any],
            "translation": ["available": Self.translationAvailable, "enabled": translateButton.isEnabled, "on": pageIsTranslated, "tip": translateButton.toolTip ?? ashaText("Translate Page")] as [String: Any],
            "shield": ["enabled": shieldButton.isEnabled, "on": AshaContentBlocker.shared.blocks(url: currentURL), "tip": shieldButton.toolTip ?? ""] as [String: Any],
            "star": ["enabled": starButton.isEnabled, "on": AshaBookmarkStore.shared.bookmark(for: currentURL) != nil],
            "bookmarksCollapsed": AshaBookmarkStore.shared.collapsed,
            "bookmarks": AshaBookmarkStore.shared.grouped.flatMap(\.items).prefix(AshaBookmarksSection.maximumRows).map { bookmark -> [String: Any] in
                var row: [String: Any] = ["id": bookmark.id.uuidString, "title": bookmark.title, "url": bookmark.url]
                if let folder = bookmark.folder { row["folder"] = folder }
                if let icon = bookmark.icon { row["icon"] = icon }
                return row
            },
            "inset": Double(chromeInset),
            "titlebarOffset": Double(transparentTitlebarOffset),
            "theme": [
                "name": theme.rawValue,
                "light": theme.isLight,
                "tokens": [
                    "background": AshaChromeController.cssColor(palette.background),
                    "surface": AshaChromeController.cssColor(palette.surface),
                    "text": AshaChromeController.cssColor(palette.text),
                    "secondary": AshaChromeController.cssColor(palette.secondary),
                    "accent": AshaChromeController.cssColor(palette.accent),
                    "warning": AshaChromeController.cssColor(palette.warning),
                    "line": AshaChromeController.cssColor(palette.line),
                    "glass-tint": AshaChromeController.cssColor(theme.glassTint),
                    "capsule-tint": AshaChromeController.cssColor(theme.glassTint, alpha: reduceTransparency ? 1 : 0.28)
                ]
            ] as [String: Any],
            "tabs": tabLayout.compactMap { entry -> [String: Any]? in
                switch entry {
                case let .folder(folder, count):
                    return ["kind": "folder", "id": folder.id.uuidString, "name": folder.name, "count": count, "collapsed": folder.collapsed]
                case let .tab(id, nested):
                    guard let tab = tabs.first(where: { $0.id == id }) else { return nil }
                    var row: [String: Any] = [
                        "id": tab.id.uuidString,
                        "title": tab.title,
                        "detail": VerticalTabRow.detail(for: tab.url),
                        "active": tab.id == activeTabID,
                        "symbol": tab.url.scheme == "browser" ? "home" : "web",
                        "nested": nested
                    ]
                    if let icon = tab.iconDataURL { row["icon"] = icon }
                    return row
                }
            }
        ])
    }

    @objc private func applyBrowserTheme() {
        let theme = AshaThemeStore.shared.selected
        let palette = theme.palette
        window?.appearance = NSAppearance(named: theme.isLight ? .aqua : .darkAqua)
        updateWindowOpacity()
        window?.backgroundColor = .clear
        rootMaterial.applyTint(theme.glassTint, opacity: theme.isLight ? 0.34 : 0.48)
        if chatBackdrop.superview != nil { chatBackdrop.applyTint(theme.glassTint, opacity: theme.isLight ? 0.34 : 0.48) }
        toolbar.applyTint(theme.glassTint, opacity: 0.24)
        sidebar.applyTint(theme.glassTint, opacity: 0.2)
        musicColumn.applyTint(theme.glassTint, opacity: 0.2)
        musicPanel.apply(palette)
        extensionPanel.applyTint(theme.glassTint, opacity: 0.2)
        extensionPanel.apply(palette)
        controlDesk.recolor()
        lyricsView?.apply(palette)
        addressCapsule.applyTint(theme.glassTint, opacity: 0.28)
        findBar.applyTheme(theme)
        refreshSpaceBar()
        progress.color = palette.accent
        for label in sidebar.subviews.compactMap({ $0 as? NSTextField }) { label.textColor = palette.secondary }
        contentContainer.layer?.backgroundColor = NSColor.clear.cgColor
        addressField.textColor = palette.text
        (addressField.currentEditor() as? NSTextView)?.insertionPointColor = palette.accent
        addressCapsule.layer?.borderColor = palette.line.cgColor
        addressCapsule.layer?.borderWidth = theme == .gamer ? 1.5 : 0.5
        // A static neon edge: no animation, timer or extra rendering process.
        addressSlot.wantsLayer = true
        addressSlot.layer?.shadowColor = palette.accent.cgColor
        addressSlot.layer?.shadowRadius = theme == .gamer ? 9 : 0
        addressSlot.layer?.shadowOpacity = theme == .gamer ? 0.6 : 0
        addressSlot.layer?.shadowOffset = .zero
        for button in [sidebarButton, backButton, forwardButton, reloadButton, readerButton, newTabButton, settingsButton, downloadsButton, extensionsButton, controlButton, starButton, shieldButton, addressToolsToggle] { button.contentTintColor = palette.accent }
        bookmarksSection.refresh()
        renderTabs()
        readerPage?.applyBrowserTheme()
        if currentURL.scheme == "browser", nativePage != nil { showNativePage(currentURL) }
        scheduleChromeSync()
    }

    func openDocument() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.html]
        panel.title = ashaText("Open HTML File")
        if panel.runModal() == .OK, let url = panel.url { navigate(to: url) }
    }

    // Command-L: into the address with it selected, and back to the page from it.
    func toggleAddress() {
        let page: () -> Void = { [weak self] in self?.focusPage() }
        if webChromeVisible, let chrome { chrome.toggleAddress(page: page); return }
        if addressField.currentEditor() != nil, window?.firstResponder === addressField.currentEditor() { return page() }
        focusAddress()
    }

    // Back to whatever is showing: a site, the reader or Asha's own page.
    private func focusPage() {
        let page: NSView? = readerPage ?? webView ?? blinkView ?? nativePage
        if window?.makeFirstResponder(page) != true { window?.makeFirstResponder(nil) }
    }

    func focusAddress() {
        if !toolbarVisible { setToolbarVisible(true) }
        if webChromeVisible { chrome?.focusAddress(); return }
        addressCapsule.isHidden = false
        window?.makeFirstResponder(addressField)
        addressField.currentEditor()?.selectAll(nil)
        refreshAddressSteps()
    }

    func reloadCurrentPage() { reload() }

    func reloadFromOrigin() {
        if let webView { webView.reloadFromOrigin() } else { reload() }
    }

    func stopLoading() {
        webView?.stopLoading()
    }

    func goHome() { navigate(to: homeURL) }

    // After the first launch: the start page again, now with the name, and the address
    // ready to type in.
    // Tabs from another browser, in a folder of their own. Each loads when first opened, so forty cost nothing.
    func bringTabs(_ found: [AshaChromeTabs.Tab], from browser: String) {
        let known = Set(tabs.map(\.url.absoluteString))
        let new = found.prefix(300).filter { !known.contains($0.url) }.compactMap { item -> BrowserTab? in
            guard let url = URL(string: item.url), surfaceKind(for: url) != nil else { return nil }
            return BrowserTab(url: url, title: item.title.isEmpty ? url.host ?? item.url : item.title)
        }
        guard !isPrivate, !new.isEmpty else { return }
        let folder = AshaTabFolder(id: UUID(), name: browser, collapsed: new.count > 12)
        tabFolders.append(folder)
        new.forEach { $0.folder = folder.id }
        tabs.append(contentsOf: new)
        renderTabs()
    }

    // The line under the pigeon on the start page, for the first run to end exactly there.
    func startLine(in view: NSView) -> [String: Any]? {
        guard let page = nativePage, var line = page.greeting, let x = (line["x"] as? NSNumber)?.doubleValue, let y = (line["y"] as? NSNumber)?.doubleValue else { return nil }
        let corner = page.convert(NSPoint(x: 0, y: page.isFlipped ? 0 : page.bounds.height), to: view)
        line["x"] = x + corner.x
        line["y"] = y + (view.isFlipped ? corner.y : view.bounds.height - corner.y)
        return line
    }
    var startsWithPigeon: Bool { nativePage?.showsTyping == true }

    func welcomed() {
        if currentURL == homeURL { showNativePage(homeURL) }
        focusAddress()
    }
    func goBackInHistory() { goBack() }
    func goForwardInHistory() { goForward() }

    func selectTab(shortcut number: Int) {
        guard let index = ashaTabIndex(forShortcut: number, tabCount: tabs.count) else { return }
        selectTab(tabs[index].id)
    }

    func selectAdjacentTab(_ offset: Int) {
        guard tabs.count > 1, let index = tabs.firstIndex(where: { $0.id == activeTabID }) else { return }
        selectTab(tabs[(index + offset + tabs.count) % tabs.count].id)
    }

    func reopenClosedTab() {
        guard let url = closedTabURLs.popLast() else { return }
        faviconTask?.cancel()
        parkActiveSurface()
        let tab = BrowserTab(url: url)
        tabs.append(tab)
        activeTabID = tab.id
        renderTabs()
        navigate(to: url)
    }

    func toggleToolbarVisibility() { setToolbarVisible(!toolbarVisible) }

    // Nothing but the page: the sidebar goes with the toolbar and comes back with it.
    private func setToolbarVisible(_ visible: Bool) {
        settleNow()
        if peeking {
            if visible { dockPeek() } else { endPeek() }
            return
        }
        guard toolbarVisible != visible else { return }
        if visible { sidebarVisible = sidebarVisible || sidebarBeforeHidingToolbar }
        else { sidebarBeforeHidingToolbar = sidebarVisible; sidebarVisible = false }
        toolbarVisible = visible
        toolbar.isHidden = !visible
        // The bar stays laid out above the window, so the page rises to the top edge.
        toolbarTopConstraint?.constant = visible ? 0 : transparentTitlebarOffset - 64
        updateResponsiveLayout(animated: false)
        scheduleChromeSync()
    }

    func findInPage() {
        if nativePage?.focusPageSearch() == true { return }
        findBar.open()
    }

    private func confirmClearSiteData() {
        guard let window else { return }
        let alert = NSAlert()
        alert.messageText = ashaText("Delete Data for All Sites?")
        alert.informativeText = ashaText("Cookies, storage and cache will be deleted, except for sites on your exceptions list. You'll be signed out of these sites.")
        alert.addButton(withTitle: ashaText("Delete")).hasDestructiveAction = true
        alert.addButton(withTitle: ashaText("Cancel"))
        alert.beginSheetModal(for: window) { response in
            if response == .alertFirstButtonReturn { AshaPrivacyStore.shared.clearWebData {} }
        }
    }

    func showHistory() { showSystemPage(URL(string: "browser://history")!) }
    func showBookmarks() { showSystemPage(URL(string: "browser://bookmarks")!) }
    func showPasswords() { showSystemPage(URL(string: "browser://passwords")!) }
    func showFlags() { showSystemPage(URL(string: "browser://flags")!) }
    func fillPassword() {
        guard let webView else { showPasswords(); return }
        passwordAutofill.showMenu(in: webView, at: NSPoint(x: 12, y: 12))
    }
    func openBookmarkEntry(_ url: URL) { navigate(to: url) }

    // One copy of a system page per window: reuse an open one, or an empty start tab.
    private func showSystemPage(_ url: URL) {
        if let open = tabs.first(where: { $0.url == url }) {
            selectTab(open.id)
        } else if activeTab?.url == homeURL {
            navigate(to: url)
        } else {
            openInNewTab(url)
        }
        if !toolbarVisible { setToolbarVisible(true) }
    }

    func clearHistory() { AshaHistoryView.confirmClear(for: window) }
    func openHistoryEntry(_ url: URL) { navigate(to: url) }
    func findStep(forward: Bool) { findBar.step(forward: forward) }

    // In the chat, Command-plus and Command-minus size its text instead.
    private var chatTakesZoom: Bool { chatTabShown || (chatWanted && chatPanel?.isTyping == true) }
    func zoomIn() { if chatTakesZoom { chatPanel?.zoom(1.1) } else { setPageZoom(pageZoom * 1.1) } }
    func zoomOut() { if chatTakesZoom { chatPanel?.zoom(1 / 1.1) } else { setPageZoom(pageZoom / 1.1) } }
    func resetZoom() { if chatTakesZoom { chatPanel?.zoom(nil) } else { setPageZoom(1) } }

    private func setPageZoom(_ value: CGFloat) {
        pageZoom = AshaPageZoom.limited(value)
        if !isPrivate, let host = webView?.url?.host { AshaPageZoom.save(pageZoom, for: host) }
        applyPageZoom()
    }

    private func applyPageZoom() {
        if readerPage == nil, let blinkView { blinkView.zoomFactor = Double(pageZoom); return }
        if readerPage == nil, let webView { webView.pageZoom = pageZoom; return }
        func firstScrollView(in view: NSView) -> NSScrollView? {
            for child in view.subviews {
                if let scroll = child as? NSScrollView { return scroll }
                if let found = firstScrollView(in: child) { return found }
            }
            return nil
        }
        guard let root = readerPage, let scroll = firstScrollView(in: root) else { return }
        scroll.allowsMagnification = true
        scroll.maxMagnification = 3
        scroll.minMagnification = 0.5
        scroll.magnification = pageZoom
        // Magnifying keeps the centre in place; a page reads from its left edge.
        scroll.contentView.scroll(to: NSPoint(x: 0, y: scroll.contentView.bounds.origin.y))
        scroll.reflectScrolledClipView(scroll.contentView)
    }

    func printPage() {
        guard let window else { return }
        let operation: NSPrintOperation?
        if readerPage == nil, let webView { operation = webView.printOperation(with: .shared) }
        else if let page = readerPage ?? nativePage { operation = NSPrintOperation(view: page) }
        else { operation = nil }
        operation?.view?.frame = NSRect(x: 0, y: 0, width: NSPrintInfo.shared.paperSize.width, height: NSPrintInfo.shared.paperSize.height)
        operation?.runModal(for: window, delegate: nil, didRun: nil, contextInfo: nil)
    }
    func openNewTab() { newTab() }
    func closeCurrentTab() { if let activeTabID { closeTab(activeTabID) } }
    func toggleSidebarVisibility() { toggleSidebar() }
    func toggleReaderMode() { toggleReader() }
    func decreaseChromeInset() { changeChromeInset(by: -1) }
    func increaseChromeInset() { changeChromeInset(by: 1) }
    func resetChromeInset() {
        chromeInset = 6
        saveAndApplyChromeInset()
    }

    private func changeChromeInset(by delta: CGFloat) {
        let updated = max(4, min(14, chromeInset + delta))
        guard updated != chromeInset else { return }
        chromeInset = updated
        saveAndApplyChromeInset()
    }

    private func saveAndApplyChromeInset() {
        UserDefaults.standard.set(Double(chromeInset), forKey: "asha-browser-chrome-inset")
        scheduleChromeSync()
        settingsWindow?.refreshValues()
        addressTopConstraint?.constant = (peeking && peekBringsBar ? 0 : transparentTitlebarOffset) + chromeInset
        addressBottomConstraint?.constant = -chromeInset
        controlsTrailingConstraint?.constant = -(chromeInset + windowRightStrokeCompensation)
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.16
            context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            rootMaterial.layoutSubtreeIfNeeded()
        }
    }

    private func showNativePage(_ url: URL) {
        releaseWebSurface()
        clearActiveSurface()
        let page = NativeAshaPage(url: url, isPrivate: isPrivate, navigate: { [weak self] target in self?.navigate(to: target) },
                                  openInNewTab: { [weak self] target in self?.openInNewTab(target) })
        page.onFocusAddress = { [weak self] in self?.focusAddress() }
        page.onAskWatch = { [weak self] in self?.askToWatch() }
        nativePage = page
        pin(page)
        addressField.stringValue = displayAddress(for: url)
        let route = url.host?.lowercased() ?? "home"
        let pageTitle = ashaInternalPageTitle(route)
        window?.title = route == "home" ? appName : "\(pageTitle) — \(appName)"
        updateActiveTab(title: pageTitle)
        updateNavigationButtons()
        reloadButton.isEnabled = true
        updateReaderButton()
        progress.isHidden = true
    }

    // One player per window: its tab comes forward if it is open already.
    func openMyMusic() {
        if let tab = everyTab.first(where: { AshaMusicLibrary.isPage($0.url) }) { return selectTab(tab.id) }
        openInNewTab(AshaMusicLibrary.shared.page(language: AshaLanguage.saved.rawValue))
    }

    func myMusicChanged() {
        for view in [webView] + everyTab.map(\.parked) where AshaMusicLibrary.isPage(view?.url) {
            view?.evaluateJavaScript("window.ashaLibraryChanged?.()") { _, _ in }
        }
    }

    private func showWebPage(_ url: URL) {
        // Documents are edited in WebKit, which saves them as they change.
        if usesBlink, !AshaDocuments.isDocument(url), !AshaMusicLibrary.isPage(url), !AshaEngine.needsWebKit(url), showBlinkPage(url) { return }
        releaseWebSurface()
        clearActiveSurface()
        let webView = ensureWebSurface()
        addressField.stringValue = displayAddress(for: url)
        updateReaderButton()
        progress.doubleValue = 0.1
        progress.isHidden = false
        AshaContentBlocker.shared.whenReady { [weak self, weak webView] in
            guard let self, let webView, self.webView === webView, self.currentURL == url else { return }
            AshaContentBlocker.shared.apply(to: webView, for: url)
            // A document may show pictures from anywhere in Documents.
            if url.isFileURL { webView.loadFileURL(url, allowingReadAccessTo: AshaDocuments.isDocument(url) ? AshaDocuments.folder : url.deletingLastPathComponent()) }
            else { webView.load(URLRequest(url: url)) }
        }
    }

    // MARK: Blink

    // Loads the page in the tab's Blink view, starting the engine if needed.
    // Returns false when Blink can't run, and the page opens in WebKit instead.
    private func showBlinkPage(_ url: URL) -> Bool {
        guard AshaEngine.startBlink() else { return false }
        if let blinkView {
            blinkView.load(url)
        } else {
            releaseWebSurface()
            clearActiveSurface()
            let view = AshaBlinkView(url: url)
            view.zoomFactor = Double(pageZoom)
            showBlink(view)
        }
        addressField.stringValue = displayAddress(for: url)
        progress.doubleValue = 0.1
        progress.isHidden = false
        return true
    }

    private func showBlink(_ view: AshaBlinkView) {
        blinkView = view
        updateWindowOpacity()
        view.delegate = self
        pin(view)
        blinkViewDidChange(view)
        window?.makeFirstResponder(view)
        reloadButton.isEnabled = true
        updateReaderButton()
    }

    private var blinkWasLoading = false
    func blinkViewDidChange(_ view: AshaBlinkView) {
        guard view === blinkView else {
            // A background tab's page renamed itself.
            if let tab = everyTab.first(where: { $0.parkedBlink === view }) {
                if let url = view.currentURL { tab.url = url }
                if !view.title.isEmpty { tab.title = view.title }
                renderTabs()
            }
            return
        }
        if let url = view.currentURL, AshaEngine.needsWebKit(url) { moveToWebKit(from: view); return }
        if let url = view.currentURL, url != currentURL {
            currentURL = url
            activeTab?.history.replaceCurrent(url)
            recordVisit(url)
            if webChromeVisible || window?.firstResponder !== addressField.currentEditor() {
                addressField.stringValue = displayAddress(for: url)
            }
            updateActiveTab(url: url)
            controlDesk.pageChanged()
        }
        if blinkWasLoading, !view.isLoading { controlDesk.pageChanged(loaded: true) }
        blinkWasLoading = view.isLoading
        if !view.title.isEmpty, view.title != activeTab?.title { updateActiveTab(title: view.title) }
        window?.title = view.title.isEmpty ? appName : "\(view.title) — \(appName)"
        progress.doubleValue = view.progress
        progress.isHidden = !view.isLoading
        if !view.isLoading {
            view.evaluateJavaScript(AshaFocusGuard.script + AshaHints.script) { _ in }
        }
        updateNavigationButtons()
        scheduleChromeSync()
    }

    // This Chromium has no key to protected music and video, and not every codec. When a
    // site's player gives up over that, the page reopens in WebKit, signed in as before,
    // and the site opens there from then on.
    func blinkView(_ view: AshaBlinkView, pageSaid message: String) {
        guard let news = AshaEngine.mediaNews(message), let url = view.currentURL, url.host?.lowercased() == news.host, !AshaEngine.needsWebKit(url) else { return }
        AshaEngine.remember(news.host, because: news.reason, keeps: AshaPrivacyStore.shared.settings.keepHistory)
        AshaEngine.carryCookies(of: news.host) { [weak self, weak view] in
            guard let self, let view, self.blinkView === view else { return }
            self.moveToWebKit(from: view)
        }
    }

    private func moveToWebKit(from view: AshaBlinkView) {
        // Chromium may be in the middle of telling us about this page.
        DispatchQueue.main.async { [weak self, weak view] in
            guard let self, let view, self.blinkView === view, let url = view.currentURL, AshaEngine.needsWebKit(url) else { return }
            self.currentURL = url
            self.activeTab?.history.replaceCurrent(url)
            self.navigate(to: url, recordingHistory: false, countsAsVisit: false)
        }
    }

    func blinkView(_ view: AshaBlinkView, open url: URL, inBackground background: Bool) {
        openLinkInNewTab(url, inBackground: background)
    }

    // Every tab reloads on the engine just chosen.
    // On the area that holds the page, so it covers both engines, Asha's own
    // pages and Reader, and moves with nothing when tabs change.
    @objc private func applyPageFilter() {
        contentContainer.wantsLayer = true
        contentContainer.layerUsesCoreImageFilters = true
        contentContainer.contentFilters = AshaPageFilter.current.filters
        contentContainer.alphaValue = AshaThemeStore.shared.pageOpacity
    }

    @objc private func engineChanged() {
        guard !isPrivate else { return }
        for tab in everyTab where tab.id != activeTabID { releaseParked(tab) }
        let url = blinkView?.currentURL ?? webView?.url ?? currentURL
        guard surfaceKind(for: url) == .web else { return }
        releaseWebSurface()
        clearActiveSurface()
        navigate(to: url, recordingHistory: false, countsAsVisit: false)
    }

    // MARK: Reader

    private func updateReaderButton() {
        let reading = readerPage != nil
        readerButton.image = NSImage(systemSymbolName: reading ? "doc.plaintext.fill" : "doc.plaintext", accessibilityDescription: ashaText("Reader Mode"))
        readerButton.isEnabled = reading || (webView != nil && webView?.isLoading == false && !compiling)
        readerButton.toolTip = reading ? ashaText("Close Reader Mode") : ashaText("Reader Mode")
        scheduleChromeSync()
    }

    // The article Reader Mode finds becomes a document in the User Folder,
    // open in a new tab to edit, with a link back to where it came from.
    func editAsDocument() {
        guard let webView, !webView.isLoading, !AshaDocuments.isDocument(currentURL) else { return }
        if readerResources == nil { readerResources = AshaReaderResources() }
        guard let readerResources else { return }
        AshaReader.extract(from: webView, resources: readerResources) { [weak self] document in
            guard let self else { return }
            guard let document else { self.showReaderRefusal(); return }
            let file = AshaDocuments.fromReader(document)
            AshaDocuments.setDraft(file, true)
            self.openInNewTab(file)
        }
    }

    // A document the chat rewrote on disk shows its new text.
    func reloadIfShowing(_ file: URL) {
        guard currentURL.isFileURL, currentURL.resolvingSymlinksInPath().path == file.resolvingSymlinksInPath().path else { return }
        webView?.reload()
    }

    // "Ask Asha" in a document: the chat opens with the passage quoted, ready
    // for the question.
    func askChat(about text: String, in title: String) {
        guard !isPrivate else { return }
        if !sidebarVisible, !Self.chatInPlayer { setSidebarVisible(true, animated: true) }
        if !chatWanted { showChat(true) }
        let quote = text.isEmpty ? "" : "\n«\(text)»\n"
        chatPanel?.draft(ashaText("In the document “%@”:", title) + quote)
    }

    // "Make a Mod…" in the menu: the pigeon hears what to make.
    func askForMod() {
        guard !isPrivate else { NSSound.beep(); return }
        if !sidebarVisible, !Self.chatInPlayer { setSidebarVisible(true, animated: true) }
        if !chatWanted { showChat(true) }
        chatPanel?.draft(ashaText("Make a mod for Asha: "))
    }

    // A skill from the Pigeon menu: its sentence waits in the chat until the person sends it.
    func askSkill(_ words: String) {
        guard !isPrivate else { NSSound.beep(); return }
        if !sidebarVisible, !Self.chatInPlayer { setSidebarVisible(true, animated: true) }
        if !chatWanted { showChat(true) }
        chatPanel?.draft(ashaText(words))
    }

    // "What should I watch?" on the start page: the chat opens with the sentence begun.
    private func askToWatch() {
        guard !isPrivate else { return }
        if !sidebarVisible, !Self.chatInPlayer { setSidebarVisible(true, animated: true) }
        if !chatWanted { showChat(true) }
        chatPanel?.draft(ashaText("Keep an eye on "))
    }

    // The page stays loaded behind the reader, so leaving it is instant.
    private func showReader(_ document: AshaReaderDocument, note: AshaReaderPage.Note? = nil) {
        readerPage?.removeFromSuperview()
        let page = AshaReaderPage(document: document) { [weak self] target in self?.navigate(to: target) }
        page.note = note
        readerPage = page
        readerSourceURL = document.url
        webView?.isHidden = true
        pin(page)
        applyPageZoom()
        window?.makeFirstResponder(page)
        updateReaderButton()
    }

    private func hideReader() {
        guard let page = readerPage else { return }
        page.removeFromSuperview()
        readerPage = nil
        readerSourceURL = nil
        webView?.isHidden = false
        if let webView { window?.makeFirstResponder(webView) }
        updateReaderButton()
    }

    private func openReader() {
        guard !compiling, let webView, !webView.isLoading else { return }
        if readerResources == nil { readerResources = AshaReaderResources() }
        guard let readerResources else { return }
        compiling = true
        updateReaderButton()
        AshaReader.analyze(webView, resources: readerResources) { [weak self, weak webView] analysis in
            guard let self else { return }
            self.compiling = false
            guard let webView, self.webView === webView else { self.updateReaderButton(); return }
            guard let document = analysis.document else {
                self.updateReaderButton()
                self.offerCheckAfterRefusal(analysis, in: webView)
                return
            }
            self.showReader(document)
            self.readerAnalysis = analysis
            self.offerReaderCheck(document)
        }
    }

    // MARK: Reader check

    // The page's text leaves Asha only when the user asks for the check, or has turned
    // on checking by itself in browser://flags. Private windows never offer it.
    private func offerReaderCheck(_ document: AshaReaderDocument) {
        guard !isPrivate, let analysis = readerAnalysis, !analysis.pieces.isEmpty, let page = readerPage else { return }
        AshaReaderJudge.backend { [weak self, weak page] backend in
            guard let self, let backend, let page, page === self.readerPage, page.note == nil else { return }
            if analysis.isDoubtful, AshaFlags.shared.isEnabled(AshaFlags.readerCheck) {
                self.startReaderCheck(from: document, with: backend)
            } else {
                page.note = AshaReaderPage.Note(text: self.readerCheckOffer(backend), button: ashaText("Check")) { [weak self] in
                    self?.startReaderCheck(from: document, with: backend)
                }
            }
        }
    }

    private func readerCheckOffer(_ backend: AshaChatBackend) -> String {
        let offer = AshaPigeon.isOn ? ashaText("The pigeon can check that nothing is lost or extra.") : ashaText("A model can check that nothing is lost or extra.")
        return offer + " " + (AshaReaderJudge.isLocal(backend) ? ashaText("The page's text stays on this Mac.") : ashaText("The page's text will go to %@.", backend.title))
    }

    private func startReaderCheck(from document: AshaReaderDocument?, with backend: AshaChatBackend) {
        guard let analysis = readerAnalysis, let page = readerPage, let webView else { return }
        readerJudge?.stop()
        page.note = AshaReaderPage.Note(text: AshaPigeon.isOn ? ashaText("The pigeon is reading the page…") : ashaText("Checking the page…"), button: ashaText("Stop")) { [weak self] in
            guard let self else { return }
            self.readerJudge?.stop()
            self.readerJudge = nil
            if let document {
                self.readerPage?.note = nil
                self.offerReaderCheck(document)
            } else { self.hideReader() }
        }
        readerJudge = AshaReaderJudge(pieces: analysis.pieces, title: webView.title ?? "", host: currentURL.host ?? "", backend: backend) { [weak self, weak page, weak webView] outcome in
            guard let self, let page, let webView, page === self.readerPage, webView === self.webView else { return }
            self.readerJudge = nil
            switch outcome {
            case let .keep(indices):
                AshaReader.build(indices, from: webView) { [weak self, weak page] built in
                    guard let self, let page, page === self.readerPage else { return }
                    guard let built else { self.readerCheckFailed(ashaText("The page changed while it was being checked."), document); return }
                    self.readerChecked(built, indices, before: document, analysis)
                }
            case .notAnArticle:
                self.readerCheckFailed(ashaText("The check found no article on this page."), document)
            case let .failure(reason):
                self.readerCheckFailed(reason, document)
            }
        }
    }

    private func readerCheckFailed(_ reason: String, _ document: AshaReaderDocument?) {
        guard document == nil else { readerPage?.note = AshaReaderPage.Note(text: reason); return }
        hideReader()
        showReaderRefusal(reason)
    }

    private func readerChecked(_ built: AshaReaderDocument, _ indices: [Int], before: AshaReaderDocument?, _ analysis: AshaReaderAnalysis) {
        guard let before else {
            showReader(built)
            readerPage?.note = AshaReaderPage.Note(text: AshaPigeon.isOn ? ashaText("The pigeon found this text.") : ashaText("The model found this text."))
            return
        }
        let difference = AshaReaderCheck.difference(shown: before.plainText, kept: indices, pieces: analysis.pieces)
        guard !difference.isEmpty else {
            readerPage?.note = AshaReaderPage.Note(text: AshaPigeon.isOn ? ashaText("The pigeon checked. Everything is in place.") : ashaText("Checked. Everything is in place."))
            return
        }
        var checked = built
        checked.byline = before.byline
        checked.site = before.site
        let text = ashaText(AshaPigeon.isOn ? "The pigeon checked. Pieces returned: %@, removed: %@." : "Checked. Pieces returned: %@, removed: %@.", String(difference.returned), String(difference.removed))
        showCheckedReader(checked, before: before, text: text)
    }

    // Both versions stay at hand, so the check is never the last word.
    private func showCheckedReader(_ checked: AshaReaderDocument, before: AshaReaderDocument, text: String) {
        showReader(checked, note: AshaReaderPage.Note(text: text, button: ashaText("As It Was")) { [weak self] in
            self?.showReader(before, note: AshaReaderPage.Note(text: ashaText("The page without the check."), button: ashaText("With the Check")) { [weak self] in
                self?.showCheckedReader(checked, before: before, text: text)
            })
        })
    }

    // Asha found nothing to read. The user can still have the page checked.
    private func offerCheckAfterRefusal(_ analysis: AshaReaderAnalysis, in view: WKWebView) {
        guard !isPrivate, !analysis.pieces.isEmpty else { showReaderRefusal(); return }
        AshaReaderJudge.backend { [weak self, weak view] backend in
            guard let self, let view, self.webView === view, self.readerPage == nil else { return }
            guard let backend else { self.showReaderRefusal(); return }
            self.showReaderRefusal(self.readerCheckOffer(backend)) { [weak self, weak view] in
                guard let self, let view, self.webView === view, self.readerPage == nil else { return }
                self.showReader(AshaReaderDocument(waiting: view.title ?? "", url: self.currentURL))
                self.readerAnalysis = analysis
                self.startReaderCheck(from: nil, with: backend)
            }
        }
    }

    private func showReaderRefusal(_ detail: String? = nil, check: (() -> Void)? = nil) {
        guard let window else { return }
        let alert = NSAlert()
        alert.messageText = ashaText("There's no article to read on this page")
        alert.informativeText = detail ?? ashaText("Reader Mode doesn't open pages where it finds no connected text, so it never silently loses anything.")
        guard let check else { alert.beginSheetModal(for: window); return }
        alert.addButton(withTitle: ashaText("OK"))
        alert.addButton(withTitle: ashaText("Check"))
        alert.beginSheetModal(for: window) { if $0 == .alertSecondButtonReturn { check() } }
    }

    // Page scripts depend on the site's exception, so they are set again per navigation.
    // Asha's own scripts, so others (an extension's content scripts) survive the reset.
    private static let ownScripts = NSHashTable<WKUserScript>.weakObjects()

    private func installScripts(on controller: WKUserContentController, for url: URL?) {
        let others = controller.userScripts.filter { !Self.ownScripts.contains($0) }
        controller.removeAllUserScripts()
        installOwnScripts(on: controller, for: url)
        for script in controller.userScripts { Self.ownScripts.add(script) }
        for script in others { controller.addUserScript(script) }
    }

    private func installOwnScripts(on controller: WKUserContentController, for url: URL?) {
        if !isPrivate { AshaUserScripts.scripts(for: url).forEach(controller.addUserScript) }
        if !isPrivate { AshaControl.scripts(for: url, recording: controlDesk.isRecording).forEach(controller.addUserScript) }
        if !isPrivate, let care = AshaCare.userScript(for: url) { controller.addUserScript(care) }
        passwordAutofill.addScript(to: controller)
        if !AshaPasskeys.areAllowed { controller.addUserScript(AshaPasskeys.userScript) }
        controller.addUserScript(WKUserScript(source: AshaFastFullscreen.controllerScript, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        if AshaFlags.shared.isEnabled(AshaFlags.pictureInPicture) { controller.addUserScript(AshaPictureInPicture.userScript) }
        controller.addUserScript(AshaMusicScript.userScript)
        controller.addUserScript(AshaFocusGuard.userScript)
        controller.addUserScript(AshaHints.userScript)
        if !isPrivate { controller.addUserScript(AshaDocuments.userScript) }
        if let url, (AshaFlags.shared.isEnabled(AshaFlags.chromeIdentity) ? AshaSiteIdentity.userAgent(for: url) : nil) != nil { controller.addUserScript(AshaSiteIdentity.chromeUserScript) }
        // Diagnostics: pages play at volume zero, so checks make no sound.
        if ProcessInfo.processInfo.environment["ASHA_SILENT"] != nil {
            controller.addUserScript(WKUserScript(source: "document.addEventListener('playing', e => { e.target.volume = 0; }, true);", injectionTime: .atDocumentStart, forMainFrameOnly: false))
        }
        let store = AshaPrivacyStore.shared
        let exception = url?.host.map(AshaContentBlocker.shared.isAllowed(host:)) ?? false
        if store.settings.usesScript, !exception {
            controller.addUserScript(WKUserScript(source: AshaPrivacy.script(store.settings, seed: store.seed), injectionTime: .atDocumentStart, forMainFrameOnly: false))
        }
    }

    @objc private func privacyChanged() {
        let settings = AshaPrivacyStore.shared.settings
        let views = [webView].compactMap { $0 } + everyTab.compactMap(\.parked)
        for view in views {
            if #available(macOS 14.0, *) { view.configuration.websiteDataStore.proxyConfigurations = AshaPrivacy.proxyConfigurations(settings) }
            AshaPrivacy.applyTrackingPrevention(settings, to: view.configuration.websiteDataStore)
            view.configuration.preferences.isFraudulentWebsiteWarningEnabled = settings.fraudWarnings
        }
        AshaContentBlocker.shared.updatePrivacyRules(AshaPrivacy.ruleListJSON(settings)) { [weak self] in
            guard let self else { return }
            for view in views {
                AshaContentBlocker.shared.apply(to: view, for: view.url)
                self.installScripts(on: view.configuration.userContentController, for: view.url)
                if view.url?.scheme == "http" || view.url?.scheme == "https" { view.reload() }
            }
        }
    }

    private func ensureWebSurface() -> WKWebView {
        if let webView { return webView }
        let configuration = WKWebViewConfiguration()
        let dataStore = isPrivate ? privateDataStore : WKWebsiteDataStore.default()
        if #available(macOS 14.0, *) { dataStore.proxyConfigurations = AshaPrivacy.proxyConfigurations(AshaPrivacyStore.shared.settings) }
        configuration.websiteDataStore = dataStore
        configuration.preferences.isFraudulentWebsiteWarningEnabled = AshaPrivacyStore.shared.settings.fraudWarnings
        AshaPrivacy.applyTrackingPrevention(AshaPrivacyStore.shared.settings, to: dataStore)
        AshaPrivacy.applyPrefetching(AshaPrivacyStore.shared.settings, to: configuration.preferences)
        AshaPrivacy.applyProtections(AshaPrivacyStore.shared.settings, to: configuration.defaultWebpagePreferences)
        // Without this WKWebView's user agent has no Safari token, and sites
        // such as YouTube and Google treat it as an unknown, older browser.
        configuration.applicationNameForUserAgent = safariUserAgentSuffix
        passwordAutofill.install(on: configuration)
        if #available(macOS 15.4, *), !isPrivate { AshaExtensions.shared.install(on: configuration) }
        if #available(macOS 15.0, *) { pageTranslator?.install(on: configuration) }
        configuration.preferences.isElementFullscreenEnabled = !AshaFastFullscreen.isEnabled
        configuration.userContentController.add(fastFullscreenHandler, name: AshaFastFullscreen.handlerName)
        configuration.userContentController.add(pictureInPictureHandler, name: AshaPictureInPicture.handlerName)
        configuration.userContentController.add(musicHandler, name: AshaMusicScript.handlerName)
        if !isPrivate { configuration.userContentController.add(controlDesk, contentWorld: AshaControl.world, name: AshaControl.handlerName) }
        configuration.userContentController.add(AshaDocuments.shared, name: AshaDocuments.handlerName)
        configuration.userContentController.addScriptMessageHandler(AshaDocuments.shared, contentWorld: .page, name: AshaDocuments.replyHandlerName)
        if !isPrivate { configuration.userContentController.addScriptMessageHandler(AshaCare.shared, contentWorld: AshaControl.world, name: AshaCare.handlerName) }
        configuration.userContentController.addScriptMessageHandler(AshaMusicLibrary.shared, contentWorld: .page, name: AshaMusicLibrary.handlerName)
        if AshaFlags.shared.isEnabled(AshaFlags.pictureInPicture) { AshaPictureInPicture.enable(on: configuration) }
        AshaFlags.shared.apply(to: configuration.preferences)
        installScripts(on: configuration.userContentController, for: currentURL)
        configuration.defaultWebpagePreferences.allowsContentJavaScript = true
        let view = WKWebView(frame: .zero, configuration: configuration)
        if #available(macOS 13.3, *) { view.isInspectable = AshaFlags.shared.isEnabled(AshaFlags.webInspector) }
        view.allowsBackForwardNavigationGestures = AshaFlags.shared.isEnabled(AshaFlags.swipeNavigation)
        view.underPageBackgroundColor = .clear
        contentContainer.usesWebKitGestures = true
        view.navigationDelegate = self
        view.uiDelegate = self
        pin(view)
        webView = view
        pageZoom = AshaPageZoom.saved(for: view.url?.host)
        view.pageZoom = pageZoom
        observeWebView(view)
        animateIn(view)
        return view
    }

    // A page being thrown away must fall silent and stop decoding at once, not
    // whenever its process happens to exit.
    private func stopMedia(in view: WKWebView) {
        view.evaluateJavaScript(AshaPictureInPicture.exitScript) { _, _ in }
        view.evaluateJavaScript("document.querySelectorAll('audio,video').forEach(m => { try { m.pause(); m.srcObject = null; } catch (_) {} })") { _, _ in }
        view.setAllMediaPlaybackSuspended(true, completionHandler: nil)
    }

    private func releaseWebSurface() {
        if #available(macOS 15.0, *), let webView, let translator = pageTranslatorStorage as? AshaPageTranslator { translator.forget(webView) }
        observations.forEach { $0.invalidate() }
        observations.removeAll(keepingCapacity: false)
        if let webView { stopMedia(in: webView) }
        webView?.stopLoading()
        webView?.navigationDelegate = nil
        webView?.uiDelegate = nil
        webView?.removeFromSuperview()
        webView = nil
        contentContainer.usesWebKitGestures = false
        releaseBlinkSurface()
    }

    private func releaseBlinkSurface() {
        blinkView?.close()
        blinkView?.removeFromSuperview()
        blinkView = nil
        updateWindowOpacity()
    }

    // Chromium leaves a page's own background out of its frames when the window
    // says it is see-through, and Asha's glass showed through dark pages. The
    // glass is drawn by the window itself and looks the same either way.
    private func updateWindowOpacity() {
        window?.isOpaque = blinkView != nil
    }

    private func observeWebView(_ view: WKWebView) {
        observations = [
            view.observe(\.url, options: [.new]) { [weak self] view, _ in
                guard let self, let url = view.url else { return }
                self.currentURL = url
                self.activeTab?.history.replaceCurrent(url)
                self.recordVisit(url)
                if !self.isPrivate { self.passwordAutofill.pageChanged(view, window: self.window) }
                if self.webChromeVisible || self.window?.firstResponder !== self.addressField.currentEditor() {
                    self.addressField.stringValue = self.displayAddress(for: url)
                }
                self.updateActiveTab(url: url)
                self.controlDesk.pageChanged()
            },
            view.observe(\.title, options: [.new]) { [weak self] view, _ in
                guard let self else { return }
                self.window?.title = view.title.map { "\($0) — \(appName)" } ?? appName
                if let title = view.title { self.updateActiveTab(title: title) }
            },
            view.observe(\.canGoBack, options: [.new]) { [weak self] _, _ in self?.updateNavigationButtons() },
            view.observe(\.canGoForward, options: [.new]) { [weak self] _, _ in self?.updateNavigationButtons() },
            view.observe(\.estimatedProgress, options: [.new]) { [weak self] view, _ in
                self?.progress.doubleValue = view.estimatedProgress
                self?.progress.isHidden = view.estimatedProgress >= 1
            },
            view.observe(\.fullscreenState, options: [.new]) { [weak self] view, _ in
                // WebKit may finish moving the view after reporting the state.
                DispatchQueue.main.async {
                    if view.fullscreenState == .notInFullscreen { self?.restoreLayout(after: view) }
                    else { self?.prepareFullscreenLayout(of: view) }
                }
            }
        ]
    }

    // In its full screen window WebKit sizes the page with a frame and an
    // autoresizing mask. A view still laid out by constraints, with none there,
    // was shrunk to nothing by the next layout pass, which switching Spaces or
    // pressing a key triggered: a black screen until the window was closed.
    private func prepareFullscreenLayout(of view: WKWebView) {
        guard view.window != nil, view.window !== window, let container = view.superview else { return }
        view.translatesAutoresizingMaskIntoConstraints = true
        view.autoresizingMask = [.width, .height]
        view.frame = container.bounds
    }

    // Leaving element full screen, WebKit puts the page back with a fixed frame
    // and without our constraints: it then stops following the window and spills
    // past its edge. The view keeps its place among the overlays above it.
    private func restoreLayout(after view: WKWebView) {
        guard view === webView, view.superview === contentContainer else { return }
        contentContainer.removeConstraints(contentContainer.constraints.filter { $0.firstItem === view || $0.secondItem === view })
        constrainToContent(view)
        contentContainer.layoutSubtreeIfNeeded()
    }

    private func loadFavicon(from webView: WKWebView) {
        let script = """
        (() => {
          const icon = document.querySelector('link[rel~="icon"]');
          return icon?.href || new URL('/favicon.ico', location.href).href;
        })()
        """
        let tabID = activeTabID
        webView.evaluateJavaScript(script) { [weak self] value, _ in
            guard let self, let raw = value as? String, let url = URL(string: raw),
                  ["http", "https"].contains(url.scheme?.lowercased() ?? "") else { return }
            self.faviconTask?.cancel()
            let key = url.absoluteString as NSString
            if let cached = faviconCache.object(forKey: key), let tabID, let tab = self.everyTab.first(where: { $0.id == tabID }) {
                tab.icon = cached
                if let icon = tab.iconDataURL { AshaBookmarkStore.shared.setIcon(icon, for: tab.url) }
                self.renderTabs()
                return
            }
            var request = URLRequest(url: url)
            request.timeoutInterval = 5
            // A private window, or a proxy, must not be undone by a request of the browser's own.
            guard !self.isPrivate, AshaPrivacyStore.shared.settings.proxyHost.isEmpty else { return }
            self.faviconTask = faviconSession.dataTask(with: request) { [weak self] data, response, _ in
                guard let self, let data, data.count <= 1_048_576,
                      let response = response as? HTTPURLResponse, (200..<300).contains(response.statusCode),
                      let image = downsampledFavicon(data) else { return }
                faviconCache.setObject(image, forKey: key, cost: Int(image.size.width * image.size.height) * 4)
                DispatchQueue.main.async {
                    guard let tabID, let tab = self.everyTab.first(where: { $0.id == tabID }) else { return }
                    tab.icon = image
                    if let icon = tab.iconDataURL { AshaBookmarkStore.shared.setIcon(icon, for: tab.url) }
                    self.renderTabs()
                }
            }
            self.faviconTask?.resume()
        }
    }

    private func updateNavigationButtons() {
        backButton.isEnabled = (webView?.canGoBack ?? false) || (blinkView?.canGoBack ?? false) || (activeTab?.history.canGoBack ?? false)
        forwardButton.isEnabled = (webView?.canGoForward ?? false) || (blinkView?.canGoForward ?? false) || (activeTab?.history.canGoForward ?? false)
    }

    private func navigateHistory(_ offset: Int) {
        guard let url = activeTab?.history.move(offset) else { return }
        navigate(to: url, recordingHistory: false)
    }

    @objc private func goBack() {
        if let blinkView, blinkView.canGoBack { blinkView.goBack() }
        else if let webView, webView.canGoBack { webView.goBack() }
        else { navigateHistory(-1) }
    }
    @objc private func goForward() {
        if let blinkView, blinkView.canGoForward { blinkView.goForward() }
        else if let webView, webView.canGoForward { webView.goForward() }
        else { navigateHistory(1) }
    }
    @objc private func reload() {
        hideReader()
        if let blinkView {
            if blinkView.isLoading { blinkView.stopLoading() } else { blinkView.reload() }
        } else if let webView {
            if webView.isLoading { webView.stopLoading() }
            else if let failurePage { failurePage.tryAgain() }
            else { webView.reload() }
        } else {
            showNativePage(currentURL)
        }
    }
    @objc private func toggleReader() {
        if readerPage != nil { hideReader() } else { openReader() }
    }
    @objc private func openAddress() {
        if let suggestion = suggestions.isVisible ? suggestions.selectedSuggestion : nil {
            chooseSuggestion(suggestion)
            return
        }
        closeSuggestions()
        let unchanged = addressField.stringValue == displayAddress(for: currentURL)
        guard let url = unchanged ? currentURL : normalizedURL(addressField.stringValue) else { return }
        navigate(to: url)
        window?.makeFirstResponder(webView ?? nativePage)
    }

    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        // A size means a real popup; a plain target=_blank link opens a tab next to this one.
        if windowFeatures.width != nil || windowFeatures.height != nil {
            return AshaPopupWindow(configuration: configuration, features: windowFeatures, parent: window).webView
        }
        if webView === self.webView, navigationAction.targetFrame == nil, let url = navigationAction.request.url {
            openLinkInNewTab(url, inBackground: Self.opensBehind(navigationAction))
        }
        return nil
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction, preferences: WKWebpagePreferences,
                 decisionHandler: @escaping (WKNavigationActionPolicy, WKWebpagePreferences) -> Void) {
        guard let url = navigationAction.request.url else {
            decisionHandler(.cancel, preferences)
            return
        }
        // ⌘-click and the middle button open the link in a tab behind this one.
        if webView === self.webView, navigationAction.navigationType == .linkActivated, Self.opensBehind(navigationAction),
           surfaceKind(for: url) != nil {
            decisionHandler(.cancel, preferences)
            DispatchQueue.main.async { [weak self] in self?.openLinkInNewTab(url, inBackground: true) }
            return
        }
        // <a download> and Option-click save instead of opening.
        if navigationAction.shouldPerformDownload || (navigationAction.modifierFlags.contains(.option) && navigationAction.navigationType == .linkActivated) {
            decisionHandler(.download, preferences)
            return
        }
        // Frames inside a page may hold local documents: about:srcdoc, about:blank,
        // blob: and data:. They never reach the network, and sandboxed apps rely on them.
        if navigationAction.targetFrame?.isMainFrame == false, AshaNavigationPolicy.allowsInSubframe(url) {
            decisionHandler(.allow, preferences)
            return
        }
        guard let kind = surfaceKind(for: url) else {
            decisionHandler(.cancel, preferences)
            return
        }
        if kind == .internalPage {
            decisionHandler(.cancel, preferences)
            guard webView === self.webView else { return }
            DispatchQueue.main.async { [weak self] in self?.navigate(to: url) }
            return
        }
        // A name made to be misread stops here, before anything of the page is loaded.
        if navigationAction.targetFrame?.isMainFrame == true, let host = url.host?.lowercased(), !AshaLookalike.isTrusted(host), let real = AshaLookalike.imitated(by: host, known: { AshaPasswordStore.shared.sites }) {
            decisionHandler(.cancel, preferences)
            DispatchQueue.main.async { [weak self] in
                AshaLookalike.warn(host, real, over: webView.window ?? self?.window) { choice in
                    switch choice {
                    case .leave: break
                    case .real: webView.load(URLRequest(url: URL(string: "https://" + real)!))
                    case .anyway: AshaLookalike.trust(host); webView.load(URLRequest(url: url))
                    }
                }
            }
            return
        }
        let settings = AshaPrivacyStore.shared.settings
        if navigationAction.targetFrame?.isMainFrame == true {
            let exception = url.host.map(AshaContentBlocker.shared.isAllowed(host:)) ?? false
            // Safari's protections, except on sites with the shield turned off.
            var applied = settings
            if exception { applied.safariProtections = false }
            AshaPrivacy.applyProtections(applied, to: preferences)
            if !exception {
                // Rewritten addresses load as a fresh request; the original never goes out.
                var rewritten = settings.stripTrackingParameters ? AshaPrivacy.cleaned(url) : nil
                if settings.httpsOnly, !insecureAllowedHosts.contains(url.host?.lowercased() ?? ""), let secure = AshaPrivacy.httpsVersion(of: rewritten ?? url) {
                    rewritten = secure
                    upgradedToHTTPS[ObjectIdentifier(webView)] = url
                }
                if let rewritten {
                    decisionHandler(.cancel, preferences)
                    DispatchQueue.main.async { webView.load(URLRequest(url: rewritten)) }
                    return
                }
            }
            // A site that admits only Chrome must hear so from the first request.
            let agent = (AshaFlags.shared.isEnabled(AshaFlags.chromeIdentity) ? AshaSiteIdentity.userAgent(for: url) : nil)
            if (webView.customUserAgent ?? "") != (agent ?? "") {
                webView.customUserAgent = agent
                decisionHandler(.cancel, preferences)
                let request = navigationAction.request
                DispatchQueue.main.async { webView.load(request) }
                return
            }
            // Each site's exception must be in force before its page starts to load.
            AshaContentBlocker.shared.apply(to: webView, for: url)
            installScripts(on: webView.configuration.userContentController, for: url)
            preferences.allowsContentJavaScript = !settings.disableJavaScript || exception
        }
        decisionHandler(.allow, preferences)
    }

    // A response WebKit can't show, or one sent as an attachment, is a file to keep.
    func webView(_ webView: WKWebView, decidePolicyFor navigationResponse: WKNavigationResponse,
                 decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void) {
        let disposition = (navigationResponse.response as? HTTPURLResponse)?.value(forHTTPHeaderField: "Content-Disposition")?.lowercased() ?? ""
        if !navigationResponse.canShowMIMEType || (navigationResponse.isForMainFrame && disposition.hasPrefix("attachment")) {
            decisionHandler(.download)
        } else {
            decisionHandler(.allow)
        }
    }

    func webView(_ webView: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) {
        AshaDownloads.shared.adopt(download, page: webView.url)
        showDownloadsButton()
    }

    func webView(_ webView: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload) {
        AshaDownloads.shared.adopt(download, page: webView.url)
        showDownloadsButton()
    }

    // MARK: Downloads

    // MARK: Extensions

    @objc private func refreshExtensionsButton() {
        guard #available(macOS 15.4, *) else { return }
        extensionsButton.isHidden = MainActor.assumeIsolated { AshaExtensions.shared.isEmpty }
        fitBarButtons()
    }

    @objc func showExtensions() {
        guard #available(macOS 15.4, *), !isPrivate, let anchor = extensionAnchor else { return NSSound.beep() }
        MainActor.assumeIsolated { AshaExtensions.shared.showMenu(from: anchor, page: pageURL) }
    }

    private var tellingExtensions = false
    // Together, a moment later: one click changes several things about the tabs.
    private func tellExtensions() {
        guard #available(macOS 15.4, *), !isPrivate, !tellingExtensions else { return }
        tellingExtensions = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.tellingExtensions = false
            guard self.window != nil else { return }
            MainActor.assumeIsolated { AshaExtensions.shared.update(self) }
        }
    }

    private func showDownloadsButton() {
        guard downloadsButton.isHidden else { return }
        NSAnimationContext.runAnimationGroup { _ in downloadsButton.animator().isHidden = false }
        fitBarButtons()
    }

    @objc private func downloadsChanged() {
        let downloads = AshaDownloads.shared
        downloadsButton.isHidden = downloads.items.isEmpty
        fitBarButtons()
        let running = downloads.active.count
        let symbol = running > 0 ? "arrow.down.circle.dotted" : "arrow.down.circle"
        downloadsButton.image = NSImage(systemSymbolName: symbol, accessibilityDescription: ashaText("Downloads"))
        downloadsButton.toolTip = running == 0 ? ashaText("Downloads")
            : downloads.progress.map { ashaText("Downloading: %d%%", Int($0 * 100)) } ?? ashaText("Downloading…")
    }

    @objc func toggleDownloads() {
        if let popover = downloadsPopover, popover.isShown { popover.close(); return }
        let popover = NSPopover()
        popover.behavior = .transient
        let controller = NSViewController()
        controller.view = AshaDownloadsView()
        popover.contentViewController = controller
        downloadsPopover = popover
        downloadsButton.isHidden = false
        fitBarButtons()
        popover.show(relativeTo: downloadsButton.bounds, of: downloadsButton, preferredEdge: .maxY)
    }

    // What a page asks the person for: a file, a yes, a word.
    func webView(_ webView: WKWebView, runOpenPanelWith parameters: WKOpenPanelParameters, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping ([URL]?) -> Void) {
        AshaPageDialogs.files(parameters, in: webView, done: completionHandler)
    }

    func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping () -> Void) {
        AshaPageDialogs.ask(message, from: frame, in: webView, kind: .alert) { _, _ in completionHandler() }
    }

    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (Bool) -> Void) {
        AshaPageDialogs.ask(message, from: frame, in: webView, kind: .confirm) { yes, _ in completionHandler(yes) }
    }

    func webView(_ webView: WKWebView, runJavaScriptTextInputPanelWithPrompt prompt: String, defaultText: String?, initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (String?) -> Void) {
        AshaPageDialogs.ask(prompt, from: frame, in: webView, kind: .prompt(defaultText ?? "")) { yes, text in completionHandler(yes ? text : nil) }
    }

    func webView(_ webView: WKWebView, requestMediaCapturePermissionFor origin: WKSecurityOrigin, initiatedByFrame frame: WKFrameInfo, type: WKMediaCaptureType, decisionHandler: @escaping (WKPermissionDecision) -> Void) {
        decisionHandler(AshaPrivacyStore.shared.settings.denyCameraAndMicrophone && !AshaContentBlocker.shared.isAllowed(host: origin.host) ? .deny : .prompt)
    }

    // In HTTPS-only mode a site that has no secure version asks before it opens.
    private func offerInsecure(_ original: URL, in view: WKWebView) {
        guard let window, let host = original.host?.lowercased() else { return }
        let alert = NSAlert()
        alert.messageText = ashaText("%@ can't be opened over a secure connection", host)
        alert.informativeText = ashaText("Without encryption, anyone on the network can read or change this page and what you type into it.")
        alert.addButton(withTitle: ashaText("Don't Open"))
        alert.addButton(withTitle: ashaText("Open Without Encryption"))
        alert.beginSheetModal(for: window) { [weak self, weak view] response in
            guard response == .alertSecondButtonReturn else { return }
            self?.insecureAllowedHosts.insert(host)
            view?.load(URLRequest(url: original))
        }
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        if webView === self.webView { showFailure(error) }
    }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        if let original = upgradedToHTTPS.removeValue(forKey: ObjectIdentifier(webView)), (error as NSError).code != NSURLErrorCancelled {
            offerInsecure(original, in: webView)
        }
        if webView === self.webView { showFailure(error, neverOpened: true) }
    }
    // A background page whose process died is loaded again when its tab is selected.
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        if webView === self.webView { webView.reload(); return }
        for tab in everyTab {
            if tab.parked === webView { releaseParked(tab) }
        }
    }
    // Each site opens at its own zoom.
    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        tellExtensions()
        if webView === self.webView { hideFailure() }
        guard webView === self.webView, readerPage == nil else { return }
        let zoom = AshaPageZoom.saved(for: webView.url?.host)
        if zoom != pageZoom { pageZoom = zoom; applyPageZoom() }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        tellExtensions()
        upgradedToHTTPS[ObjectIdentifier(webView)] = nil
        AshaFastFullscreen.apply(to: webView)
        guard webView === self.webView else { return }
        if !isPrivate {
            passwordAutofill.pageChanged(webView, window: window)
            controlDesk.pageChanged(loaded: true)
            AshaMods.shared.fire("page", ["url": webView.url?.absoluteString ?? "", "title": webView.title ?? ""])
        }
        updateReaderButton()
        loadFavicon(from: webView)
    }

    private func showFailure(_ error: Error, neverOpened: Bool = false) {
        progress.isHidden = true
        updateReaderButton()
        let failure = error as NSError
        let url = failure.userInfo[NSURLErrorFailingURLErrorKey] as? URL ?? currentURL
        guard neverOpened, let webView, AshaPageFailureView.covers(failure, url) else { return }
        hideFailure()
        let page = AshaPageFailureView(error: failure, url: url, canLeave: webView.backForwardList.currentItem != nil,
                                       retry: { [weak webView] in webView?.load(URLRequest(url: url)) },
                                       leave: { [weak self] in self?.hideFailure() })
        failurePage = page
        pin(page)
    }

    private func hideFailure() {
        failurePage?.removeFromSuperview()
        failurePage = nil
    }
}

// MARK: Code agents

struct AshaAgentTabInfo {
    let id: UUID
    let title: String
    let url: URL
    let active: Bool
    let folder: String?
    var lastActive = Date()
}

extension BrowserWindowController {
    var agentTabs: [AshaAgentTabInfo] {
        tabs.map { tab in
            AshaAgentTabInfo(id: tab.id, title: tab.title, url: tab.url, active: tab.id == activeTabID,
                             folder: tabFolders.first { $0.id == tab.folder }?.name, lastActive: tab.lastActive)
        }
    }
    var agentActiveTab: UUID? { activeTabID }
    func agentHas(_ id: UUID) -> Bool { everyTab.contains { $0.id == id } }

    func agentOpen(_ url: URL) -> UUID? {
        openInNewTab(url)
        return activeTabID
    }

    func agentSelect(_ id: UUID) { selectTab(id) }

    // The chat's tabs tool. Folders go by name, as list_tabs shows them.
    func agentArrange(_ action: String, _ id: UUID?, _ arguments: [String: Any]) -> (ok: Bool, text: String) {
        func folder(_ name: String) -> AshaTabFolder? {
            tabFolders.first { $0.name.compare(name.trimmingCharacters(in: .whitespaces), options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame }
        }
        func resolve(_ given: String) -> UUID? {
            let prefix = given.lowercased().trimmingCharacters(in: .whitespaces)
            guard !prefix.isEmpty else { return nil }
            return tabs.first { $0.id.uuidString.lowercased().hasPrefix(prefix) }?.id
        }
        let folderName = arguments["folder"] as? String ?? ""
        let name = String((arguments["name"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines).prefix(100))
        let noFolder = (false, "No folder named \(folderName). list_tabs shows the folders.")
        switch action {
        case "move":
            guard let id, let index = tabs.firstIndex(where: { $0.id == id }) else { return (false, "No tab with that id.") }
            guard let position = (arguments["position"] as? NSNumber)?.intValue else { return (false, "position is missing.") }
            let tab = tabs.remove(at: index)
            let place = max(0, min(tabs.count, position - 1))
            tabs.insert(tab, at: place)
            // Landing between two tabs of a folder joins it; leaving its own folder's tabs leaves it.
            let before = place > 0 ? tabs[place - 1].folder : nil
            let after = place + 1 < tabs.count ? tabs[place + 1].folder : nil
            if before == after { tab.folder = before } else if tab.folder != before && tab.folder != after { tab.folder = nil }
            pruneFolders()
            renderTabs()
            return (true, "The tab is at place \(place + 1) of \(tabs.count).")
        case "next", "previous":
            guard let current = tabs.firstIndex(where: { $0.id == activeTabID }), tabs.count > 1 else { return (false, "There is no other tab.") }
            let target = tabs[(current + (action == "next" ? 1 : tabs.count - 1)) % tabs.count]
            selectTab(target.id)
            return (true, "In front: \(target.title.isEmpty ? target.url.absoluteString : target.title).")
        case "new":
            newTab()
            if let made = activeTabID, let wanted = arguments["folder"] as? String, !wanted.trimmingCharacters(in: .whitespaces).isEmpty {
                if let existing = folder(wanted) { moveTab(made, toFolder: existing.id) } else {
                    let folder = AshaTabFolder(id: UUID(), name: String(wanted.trimmingCharacters(in: .whitespaces).prefix(100)), collapsed: false)
                    tabFolders.append(folder)
                    moveTab(made, toFolder: folder.id)
                }
            }
            return (true, "Opened a new tab \(activeTabID.map { String($0.uuidString.prefix(8)).lowercased() } ?? "") on the start page.")
        case "close_old":
            // Tabs not looked at for a while; the one in front and any that play sound stay.
            let hours = max(1, (arguments["hours"] as? NSNumber)?.doubleValue ?? 24)
            let playing = Set(musicSources.values.filter { Self.audible($0.state) }.compactMap { $0.view.map(ObjectIdentifier.init) })
            let old = tabs.filter { tab in
                guard tab.id != activeTabID, Date().timeIntervalSince(tab.lastActive) >= hours * 3600 else { return false }
                if let view = tab.parked, playing.contains(ObjectIdentifier(view)) { return false }
                return true
            }
            guard !old.isEmpty else { return (true, "No tab has gone unseen for \(Int(hours)) hours.") }
            let names = old.map { $0.title.isEmpty ? $0.url.absoluteString : $0.title }
            old.map(\.id).forEach(removeTab)
            return (true, "Closed \(old.count): " + names.joined(separator: "; ") + ". reopen brings the last one back.")
        case "reopen":
            guard !closedTabURLs.isEmpty else { return (false, "No tab was closed in this window.") }
            reopenClosedTab()
            return (true, "Reopened \(currentURL.absoluteString).")
        case "new_folder":
            guard !name.isEmpty else { return (false, "name is missing.") }
            var ids = (arguments["tabs"] as? [String] ?? []).compactMap(resolve)
            if ids.isEmpty, let id { ids = [id] }
            guard !ids.isEmpty else { return (false, "No tab with those ids.") }
            let made = AshaTabFolder(id: UUID(), name: name, collapsed: false)
            tabFolders.append(made)
            ids.forEach { moveTab($0, toFolder: made.id) }
            pruneFolders()
            renderTabs()
            return (true, "Made the folder \(name) with \(ids.count) tab\(ids.count == 1 ? "" : "s").")
        case "add_to_folder":
            guard let id else { return (false, "No tab with that id.") }
            let wanted = folderName.trimmingCharacters(in: .whitespacesAndNewlines)
            if wanted.isEmpty || wanted.lowercased() == "none" { moveTab(id, toFolder: nil); return (true, "The tab is out of its folder.") }
            if let existing = folder(wanted) { moveTab(id, toFolder: existing.id); return (true, "The tab is in \(existing.name).") }
            let made = AshaTabFolder(id: UUID(), name: String(wanted.prefix(100)), collapsed: false)
            tabFolders.append(made)
            moveTab(id, toFolder: made.id)
            return (true, "Made the folder \(made.name) and put the tab in it.")
        case "rename_folder":
            guard let existing = folder(folderName), let index = tabFolders.firstIndex(where: { $0.id == existing.id }) else { return noFolder }
            guard !name.isEmpty else { return (false, "name is missing.") }
            tabFolders[index].name = name
            renderTabs()
            return (true, "Renamed to \(name).")
        case "collapse_folder", "expand_folder":
            guard let existing = folder(folderName), let index = tabFolders.firstIndex(where: { $0.id == existing.id }) else { return noFolder }
            tabFolders[index].collapsed = action == "collapse_folder"
            renderTabs()
            return (true, action == "collapse_folder" ? "Folded." : "Unfolded.")
        case "remove_folder":
            guard let existing = folder(folderName) else { return noFolder }
            tabs.filter { $0.folder == existing.id }.forEach { $0.folder = nil }
            pruneFolders()
            renderTabs()
            return (true, "Removed the folder; its tabs stay.")
        case "close_folder":
            guard let existing = folder(folderName) else { return noFolder }
            let ids = tabs.filter { $0.folder == existing.id }.map(\.id)
            ids.forEach(removeTab)
            return (true, "Closed \(ids.count) tab\(ids.count == 1 ? "" : "s").")
        default:
            return (false, "Unknown action \(action).")
        }
    }
    func agentClose(_ id: UUID) { removeTab(id) }

    func agentNavigate(_ id: UUID, _ command: String) -> String? {
        selectTab(id)
        switch command.lowercased() {
        case "back": goBack()
        case "forward": goForward()
        case "reload":
            if let blinkView { blinkView.reload() } else if let webView { webView.reload() } else { navigate(to: currentURL, recordingHistory: false) }
        default:
            guard let url = normalizedURL(command) else { return "That isn't an address." }
            navigate(to: url)
        }
        return nil
    }

    func agentIsLoading(_ id: UUID) -> Bool {
        if id == activeTabID { return webView?.isLoading ?? blinkView?.isLoading ?? false }
        guard let tab = everyTab.first(where: { $0.id == id }) else { return false }
        return tab.parked?.isLoading ?? tab.parkedBlink?.isLoading ?? false
    }

    // The script's value, or the reason there is none.
    // The Command-K list, for agents with Full Control.
    var agentCommands: [AshaCommand] { paletteCommands() }

    func agentEvaluate(_ id: UUID, _ script: String, completion: @escaping (Any?, String?) -> Void) {
        guard let tab = everyTab.first(where: { $0.id == id }) else { completion(nil, "No such tab."); return }
        let web = id == activeTabID ? webView : tab.parked
        let blink = id == activeTabID ? blinkView : tab.parkedBlink
        if let web {
            web.callAsyncJavaScript("return " + script, arguments: [:], in: nil, in: .page) { result in
                switch result {
                case let .success(value): completion(value, nil)
                case let .failure(error): completion(nil, "The page didn't run the script: \(error.localizedDescription)")
                }
            }
        } else if let blink {
            blink.evaluateJavaScript(script) { json in
                guard let json, let object = try? JSONSerialization.jsonObject(with: Data(json.utf8), options: [.fragmentsAllowed]) as? [String: Any] else {
                    completion(nil, "The page didn't answer.")
                    return
                }
                if let error = object["error"] as? String { completion(nil, "The page didn't run the script: \(error)") }
                else { completion(object["ok"], nil) }
            }
        } else if surfaceKind(for: tab.url) == .internalPage {
            completion(nil, "This tab shows one of Asha's own pages (\(tab.url.absoluteString)), not a website.")
        } else {
            completion(nil, "This tab is asleep. select_tab wakes it.")
        }
    }

    func agentSnapshot(completion: @escaping (Data?, String?) -> Void) {
        guard let webView else {
            completion(nil, blinkView != nil ? "Screenshots work with the WebKit engine only for now." : "The tab in front isn't showing a website.")
            return
        }
        let configuration = WKSnapshotConfiguration()
        configuration.snapshotWidth = NSNumber(value: Double(min(webView.bounds.width, 1_280)))
        webView.takeSnapshot(with: configuration) { image, error in
            guard let image, let tiff = image.tiffRepresentation, let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) else {
                completion(nil, "No picture: \(error?.localizedDescription ?? "unknown error")")
                return
            }
            completion(png, nil)
        }
    }
}

extension AppDelegate: AshaAgentHost {
    private var agentWindows: [BrowserWindowController] { windows.filter { !$0.isPrivate } }

    private static func shortID(_ id: UUID) -> String { String(id.uuidString.lowercased().prefix(8)) }

    // A tab id from list_tabs, or the tab in front of the frontmost window.
    private func agentTab(_ arguments: [String: Any]) -> (BrowserWindowController, UUID)? {
        if let given = (arguments["tab"] as? String)?.lowercased().trimmingCharacters(in: .whitespaces), !given.isEmpty {
            for window in agentWindows {
                if let tab = window.agentTabs.first(where: { $0.id.uuidString.lowercased().hasPrefix(given) }) { return (window, tab.id) }
            }
            return nil
        }
        let front = (active.flatMap { $0.isPrivate ? nil : $0 }) ?? agentWindows.last
        guard let front, let id = front.agentActiveTab else { return nil }
        return (front, id)
    }

    // The chat's selection tool: the text the user selected, read or replaced
    // where they could type it themselves, so Command-Z undoes it.
    private func agentSelection(_ arguments: [String: Any], reply: @escaping (AshaAgentReply) -> Void) {
        guard let (window, id) = agentTab(arguments) else { reply(.error("No such tab. list_tabs shows the ids.")); return }
        let editable = "(a => !!a && (a.isContentEditable || a.tagName === 'TEXTAREA' || a.tagName === 'INPUT'))(document.activeElement)"
        let script: String
        if (arguments["action"] as? String) == "replace" {
            var text = arguments["text"] as? String ?? ""
            let html = arguments["html"] as? Bool ?? false
            if html {
                text = text.replacingOccurrences(of: "<script[\\s\\S]*?</script>", with: "", options: [.regularExpression, .caseInsensitive])
                    .replacingOccurrences(of: "\\son[a-z]+\\s*=\\s*(\"[^\"]*\"|'[^']*'|[^\\s>]+)", with: "", options: [.regularExpression, .caseInsensitive])
            }
            let literal = String(decoding: (try? JSONSerialization.data(withJSONObject: [text])) ?? Data("[\"\"]".utf8), as: UTF8.self) + "[0]"
            script = "(() => { if (!\(editable)) return { error: 'The selection is not where the user can type, so it cannot be replaced.' }; const html = \(html) && document.activeElement.isContentEditable; return { ok: document.execCommand(html ? 'insertHTML' : 'insertText', false, \(literal)) }; })()"
        } else {
            script = "(() => { const s = getSelection(); const a = document.activeElement; let text = s.toString(); if (!text && a && (a.tagName === 'TEXTAREA' || a.tagName === 'INPUT')) text = (a.value || '').slice(a.selectionStart || 0, a.selectionEnd || 0); let html = ''; if (s.rangeCount && !s.isCollapsed) { const d = document.createElement('div'); d.appendChild(s.getRangeAt(0).cloneContents()); html = d.innerHTML; } return { text: text.slice(0, 50000), html: html.slice(0, 50000), editable: \(editable) }; })()"
        }
        window.agentEvaluate(id, script) { value, error in
            if let error { reply(.error(error)); return }
            guard let object = value as? [String: Any] else { reply(.error("The page didn't answer.")); return }
            if let problem = object["error"] as? String { reply(.error(problem)); return }
            if object["ok"] != nil {
                reply((object["ok"] as? Bool) == false ? .error("The page didn't take the text.") : .text("Replaced the selection."))
                return
            }
            let text = object["text"] as? String ?? ""
            guard !text.isEmpty else { reply(.text("Nothing is selected in that tab.")); return }
            var answer = "Selected text:\n\(text)"
            if let html = object["html"] as? String, !html.isEmpty, html != text { answer += "\n\nAs HTML:\n\(html)" }
            answer += (object["editable"] as? Bool) == true ? "\n\nThe user can edit it here, so replace works." : "\n\nIt is on a page the user can't edit, so replace won't work."
            reply(.text(answer))
        }
    }

    // The chat's document tool: the open document through its editor, so a
    // change shows at once and Command-Z takes it back.
    private func agentDocument(_ arguments: [String: Any], reply: @escaping (AshaAgentReply) -> Void) {
        func literal(_ value: String) -> String {
            String(decoding: (try? JSONSerialization.data(withJSONObject: [value])) ?? Data("[\"\"]".utf8), as: UTF8.self) + "[0]"
        }
        let action = arguments["action"] as? String ?? "read"
        let html = arguments["html"] as? String ?? ""
        switch action {
        case "list":
            let entries = AshaDocuments.list()
            reply(.text(entries.isEmpty ? "No documents yet." : entries.map { "\($0.title) — \($0.url.absoluteString)" }.joined(separator: "\n")))
            return
        case "create":
            let title = (arguments["title"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let clean = html.replacingOccurrences(of: "<script[\\s\\S]*?</script>", with: "", options: [.regularExpression, .caseInsensitive])
                .replacingOccurrences(of: "\\son[a-z]+\\s*=\\s*(\"[^\"]*\"|'[^']*'|[^\\s>]+)", with: "", options: [.regularExpression, .caseInsensitive])
            let file = AshaDocuments.create(title: title.isEmpty ? ashaText("Untitled") : title, body: clean.isEmpty ? nil : clean)
            (active ?? browser)?.openInNewTab(file)
            reply(.text("Created and opened \(file.absoluteString)."))
            return
        default: break
        }
        guard let (window, id) = agentTab(arguments) else { reply(.error("No tab with that id.")); return }
        let call: String
        switch action {
        case "replace": call = "e.replaceAll(\(literal(html)))"
        case "append": call = "e.append(\(literal(html)))"
        case "replace_text": call = "({ replaced: e.replaceText(\(literal(arguments["find"] as? String ?? "")), \(literal(arguments["replace_with"] as? String ?? ""))) })"
        default: call = "e.read()"
        }
        let script = "(async () => { const e = window.__ashaEditor; if (!e) return { error: \"The tab isn't a document. Open one from the User Folder's Documents, or create one.\" }; return \(call); })()"
        window.agentEvaluate(id, script) { value, problem in
            if let problem { reply(.error(problem)); return }
            if let result = value as? [String: Any], let error = result["error"] as? String { reply(.error(error)); return }
            if let result = value as? [String: Any], JSONSerialization.isValidJSONObject(result), let data = try? JSONSerialization.data(withJSONObject: result) {
                reply(.text(String(decoding: data.prefix(200_000), as: UTF8.self)))
            } else {
                reply(.text(action == "read" ? "Nothing came back." : "Done. The user can undo it with Command-Z."))
            }
        }
    }

    // After an action: a moment for a navigation to start, then until it ends.
    private func agentSettle(_ window: BrowserWindowController, _ id: UUID, then: @escaping () -> Void) {
        let deadline = Date().addingTimeInterval(20)
        func check() {
            if !window.agentIsLoading(id) || Date() > deadline { DispatchQueue.main.asyncAfter(deadline: .now() + 0.2, execute: then); return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2, execute: check)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: check)
    }

    private func agentInt(_ value: Any?) -> Int? {
        if let number = value as? Int { return number }
        if let number = value as? Double { return Int(number) }
        if let text = value as? String { return Int(text.trimmingCharacters(in: CharacterSet(charactersIn: "[] "))) }
        return nil
    }

    func agentCall(_ tool: String, _ arguments: [String: Any], reply: @escaping (AshaAgentReply) -> Void) {
        let noTab = AshaAgentReply.error(arguments["tab"] == nil ? "No Asha window is open." : "No tab with that id. list_tabs shows the ids.")
        switch tool {
        case "remember":
            guard let note = arguments["note"] as? String, !note.trimmingCharacters(in: .whitespaces).isEmpty else { reply(.error("note is empty")); return }
            AshaChatNotes.remember(note)
            reply(.text("Kept."))
        case "list_tabs":
            let windows = agentWindows
            guard !windows.isEmpty else { reply(.text("No Asha window is open.")); return }
            var lines: [String] = []
            for (index, window) in windows.enumerated() {
                if windows.count > 1 { lines.append("Window \(index + 1)\(window === active ? " (front)" : ""):") }
                for tab in window.agentTabs {
                    var line = "\(Self.shortID(tab.id))  \(tab.title.isEmpty ? "Untitled" : tab.title) — \(tab.url.absoluteString)"
                    if let folder = tab.folder { line += "  [folder: \(folder)]" }
                    if tab.active { line += "  (active)" } else {
                        let hours = Int(Date().timeIntervalSince(tab.lastActive) / 3600)
                        if hours >= 1 { line += hours < 48 ? "  (last seen \(hours) h ago)" : "  (last seen \(hours / 24) days ago)" }
                    }
                    lines.append(line)
                }
            }
            reply(.text(lines.joined(separator: "\n")))

        case "open_tab":
            guard let text = arguments["url"] as? String, let url = normalizedURL(text) else { reply(.error("That isn't an address.")); return }
            let window = (active.flatMap { $0.isPrivate ? nil : $0 }) ?? agentWindows.last
            guard let window, let id = window.agentOpen(url) else { reply(.error("No Asha window is open.")); return }
            agentSettle(window, id) { reply(.text("Opened tab \(Self.shortID(id)). read_page shows what it says.")) }

        case "select_tab":
            guard let (window, id) = agentTab(arguments) else { reply(noTab); return }
            window.agentSelect(id)
            reply(.text("Tab \(Self.shortID(id)) is in front."))

        case "close_tab":
            guard let (window, id) = agentTab(arguments) else { reply(noTab); return }
            window.agentClose(id)
            reply(.text("Closed tab \(Self.shortID(id))."))

        case "navigate":
            guard let (window, id) = agentTab(arguments) else { reply(noTab); return }
            if let problem = window.agentNavigate(id, arguments["url"] as? String ?? "") { reply(.error(problem)); return }
            agentSettle(window, id) { reply(.text("Done. read_page shows the page.")) }

        case "read_page":
            guard let (window, id) = agentTab(arguments) else { reply(noTab); return }
            let limit = agentInt(arguments["max_text"]) ?? 20_000
            window.agentEvaluate(id, AshaAgentScripts.read(maxText: limit)) { value, problem in
                guard let page = value as? [String: Any] else { reply(.error(problem ?? "The page gave nothing back.")); return }
                reply(.text(ashaAgentPageText(page, tab: Self.shortID(id))))
            }

        case "click", "type", "scroll":
            guard let (window, id) = agentTab(arguments) else { reply(noTab); return }
            let element = agentInt(arguments["element"])
            let script: String
            switch tool {
            case "click":
                guard let element else { reply(.error("click needs an element number from read_page.")); return }
                script = AshaAgentScripts.click(element)
            case "type":
                guard let element else { reply(.error("type needs an element number from read_page.")); return }
                script = AshaAgentScripts.type(element, text: arguments["text"] as? String ?? "", submit: arguments["submit"] as? Bool ?? false)
            default:
                script = AshaAgentScripts.scroll(direction: arguments["direction"] as? String, element: element)
            }
            window.agentEvaluate(id, script) { [weak self] value, problem in
                let result = value as? [String: Any]
                if let error = result?["error"] as? String { reply(.error(error)); return }
                guard result != nil else { reply(.error(problem ?? "The page gave nothing back.")); return }
                guard tool != "scroll", let self else { reply(.text("Done.")); return }
                self.agentSettle(window, id) { reply(.text("Done. Read the page again to see what changed.")) }
            }

        case "user_folder", "document", "watcher", "report":
            agentControl(tool, arguments, reply: reply)

        case "list_commands", "run_command", "player", "mac", "user_script", "mods", "chrome_css", "run_javascript", "site_control", "site_view":
            guard AshaAgentServer.fullControl || tool == "site_view" else {
                reply(.error("Full Control is off. The user can turn it on in Asha's Settings › General."))
                return
            }
            agentControl(tool, arguments, reply: reply)

        case "screenshot":
            guard let (window, _) = agentTab([:]) else { reply(noTab); return }
            window.agentSnapshot { png, problem in
                guard let png else { reply(.error(problem ?? "No picture.")); return }
                reply(AshaAgentReply(content: [.png(png)]))
            }

        case "tabs":
            let action = arguments["action"] as? String ?? ""
            if arguments["tab"] != nil || ["move", "add_to_folder"].contains(action) {
                guard let (window, id) = agentTab(arguments) else { reply(.error("No tab with that id. list_tabs shows the ids.")); return }
                let result = window.agentArrange(action, id, arguments)
                reply(result.ok ? .text(result.text) : .error(result.text))
            } else {
                guard let window = (active.flatMap { $0.isPrivate ? nil : $0 }) ?? agentWindows.last else { reply(.error("No Asha window is open.")); return }
                let result = window.agentArrange(action, window.agentActiveTab, arguments)
                reply(result.ok ? .text(result.text) : .error(result.text))
            }
        case "selection":
            agentSelection(arguments, reply: reply)

        default:
            reply(.error("Unknown tool."))
        }
    }

    private func agentControl(_ tool: String, _ arguments: [String: Any], reply: @escaping (AshaAgentReply) -> Void) {
        switch tool {
        case "list_commands":
            guard let window = (active.flatMap { $0.isPrivate ? nil : $0 }) ?? agentWindows.last else { reply(.text("No Asha window is open.")); return }
            let words = (arguments["query"] as? String ?? "").lowercased().split(separator: " ").map(String.init)
            let lines = window.agentCommands
                .filter { !$0.id.hasPrefix("tab:") && !$0.id.hasPrefix("bookmark:") }
                .filter { command in
                    let text = ([command.id, command.title, command.detail] + command.keywords).joined(separator: " ").lowercased()
                    return words.allSatisfy { text.contains($0) }
                }
                .map { command -> String in
                    var line = "\(command.id) — \(command.title)"
                    if !command.detail.isEmpty { line += " (\(command.detail))" }
                    if command.keyword != nil { line += " [argument: \(command.argumentHint)]" }
                    return line
                }
            reply(.text(lines.isEmpty ? "No command matches." : lines.prefix(150).joined(separator: "\n")))
        case "run_command":
            guard let window = (active.flatMap { $0.isPrivate ? nil : $0 }) ?? agentWindows.last else { reply(.text("No Asha window is open.")); return }
            let id = (arguments["command"] as? String ?? "").trimmingCharacters(in: .whitespaces)
            let commands = window.agentCommands
            guard let command = commands.first(where: { $0.id == id }) ?? commands.first(where: { $0.title.caseInsensitiveCompare(id) == .orderedSame }) else {
                reply(.error("No command \(id). list_commands shows the ids."))
                return
            }
            // Quitting would end the chat that asked for it.
            func quitTitles(_ menu: NSMenu?) -> [String] {
                (menu?.items ?? []).flatMap { item in
                    (item.action == #selector(NSApplication.terminate(_:)) ? [item.title] : []) + quitTitles(item.submenu)
                }
            }
            guard command.id.hasPrefix("menu:") ? !quitTitles(NSApp.mainMenu).contains(command.title) : true else {
                reply(.error("Asha can't be quit from the chat."))
                return
            }
            let argument = (arguments["argument"] as? String ?? "").trimmingCharacters(in: .whitespaces)
            if command.keyword != nil, argument.isEmpty { reply(.error("\(command.title) needs an argument: \(command.argumentHint)")); return }
            command.run(argument)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { reply(.text("Ran \(command.title).")) }
        case "player":
            let player = listeningWindow ?? browser
            switch arguments["action"] as? String ?? "status" {
            case "play_pause": player?.musicPlayPause()
            case "next": player?.musicNext()
            case "previous": player?.musicPrevious()
            case "forward": player?.musicSkip(10)
            case "back": player?.musicSkip(-10)
            case "louder": player?.musicVolume(by: 0.1)
            case "quieter": player?.musicVolume(by: -0.1)
            case "mute": player?.musicMute()
            case "effects":
                var listening = AshaListening.saved
                if let speed = (arguments["speed"] as? String).flatMap(AshaSpeed.init(rawValue:)) { listening.speed = speed }
                if let names = arguments["effects"] as? [String] { listening.effects = Set(names.compactMap(AshaEffect.init(rawValue:))) }
                player?.musicSetListening(listening)
            default: break
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
                guard let state = self?.listeningWindow?.listeningState ?? self?.browser?.listeningState else { reply(.text("Nothing is playing.")); return }
                var lines = ["\(state.playing ? "Playing" : "Paused"): \(state.title)\(state.artist.isEmpty ? "" : " — " + state.artist)"]
                if !state.host.isEmpty { lines.append("On: \(state.host)") }
                if state.duration > 0 { lines.append("At \(Int(state.time)) of \(Int(state.duration)) seconds") }
                lines.append("Volume \(Int((state.volume * 100).rounded()))%\(state.muted ? ", muted" : "")")
                let listening = AshaListening.saved
                lines.append("Sound: \(listening.speed.rawValue)\(listening.effects.isEmpty ? "" : ", " + AshaEffect.allCases.filter(listening.effects.contains).map(\.rawValue).joined(separator: ", "))")
                reply(.text(lines.joined(separator: "\n")))
            }
        case "user_folder":
            let result = AshaUserFolder.handle(arguments)
            reply(result.ok ? .text(result.text) : .error(result.text))
        case "document":
            agentDocument(arguments, reply: reply)
        case "watcher":
            let result = AshaWatchers.shared.handle(arguments)
            reply(result.ok ? .text(result.text) : .error(result.text))
        case "report":
            AshaReport.shared.handle(arguments) { ok, text in reply(ok ? .text(text) : .error(text)) }
        case "mac":
            AshaMacHands.handle(arguments) { ok, text in reply(ok ? .text(text) : .error(text)) }
        case "user_script":
            let folder = AshaUserScripts.folder
            let name = ((arguments["name"] as? String) ?? "").replacingOccurrences(of: "/", with: "-")
            let file = folder.appendingPathComponent(name.hasSuffix(".js") ? name : name + ".js")
            switch arguments["action"] as? String ?? "list" {
            case "write":
                guard !name.isEmpty, let code = arguments["code"] as? String else { reply(.error("name and code are needed.")); return }
                do { try code.write(to: file, atomically: true, encoding: .utf8); reply(.text("Saved \(file.path). It runs on matching pages from their next load.")) }
                catch { reply(.error(error.localizedDescription)) }
            case "read":
                reply((try? String(contentsOf: file, encoding: .utf8)).map { .text($0) } ?? .error("No script \(file.lastPathComponent)."))
            case "delete":
                reply((try? FileManager.default.trashItem(at: file, resultingItemURL: nil)) != nil ? .text("Moved to the Trash.") : .error("No script \(file.lastPathComponent)."))
            default:
                let names = AshaUserScripts.files.map(\.lastPathComponent)
                reply(.text("Folder: \(folder.path)\n" + (names.isEmpty ? "No scripts yet." : names.joined(separator: "\n"))))
            }
        case "site_view":
            guard let (window, _) = agentTab([:]) else { reply(.error("No website is open.")); return }
            MainActor.assumeIsolated { window.controlDesk.agentView(arguments) { ok, text in reply(ok ? .text(text) : .error(text)) } }
        case "site_control":
            guard let (window, _) = agentTab([:]) else { reply(.error("No website is open.")); return }
            MainActor.assumeIsolated { window.controlDesk.agent(arguments) { ok, text in reply(ok ? .text(text) : .error(text)) } }
        case "mods":
            let result = AshaMods.shared.handle(arguments)
            reply(result.ok ? .text(result.text) : .error(result.text))
        case "chrome_css":
            let styles = AshaChromeStyles.shared
            switch arguments["action"] as? String ?? "read" {
            case "write":
                guard let css = arguments["css"] as? String, !css.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { reply(.error("css is empty.")); return }
                reply(styles.replace(with: css) ? .text("chrome.css changed; the interface shows it now. undo goes back.") : .error("chrome.css couldn't be written."))
            case "undo":
                reply(styles.undo() ? .text("chrome.css is back to the version before.") : .error("There is no earlier version."))
            default:
                reply(.text(styles.current ?? styles.defaultStylesheet))
            }
        case "run_javascript":
            guard let (window, id) = agentTab(arguments) else { reply(.error("No tab with that id.")); return }
            let code = arguments["code"] as? String ?? ""
            window.agentEvaluate(id, "(async () => {\n\(code)\n})()") { value, problem in
                if let problem { reply(.error(problem)); return }
                guard let value, !(value is NSNull) else { reply(.text("Done, nothing returned.")); return }
                if JSONSerialization.isValidJSONObject(value), let data = try? JSONSerialization.data(withJSONObject: value) {
                    reply(.text(String(decoding: data.prefix(20_000), as: UTF8.self)))
                } else {
                    reply(.text(String(describing: value).prefix(20_000).description))
                }
            }
        default:
            reply(.error("Unknown tool."))
        }
    }
}

extension AppDelegate: AshaModHost {
    private var modBrowser: BrowserWindowController? { active.flatMap { $0.isPrivate ? nil : $0 } ?? agentWindows.last }
    var modWindow: NSWindow? { modBrowser?.window }

    func modOpen(_ address: String, background: Bool) -> Bool {
        guard let browser = modBrowser, let url = normalizedURL(address) else { return false }
        let before = browser.agentActiveTab
        browser.openInNewTab(url)
        if background, let before { browser.agentSelect(before) }
        return true
    }
    func modTabs() -> [[String: Any]] {
        (modBrowser?.agentTabs ?? []).map { ["id": $0.id.uuidString, "title": $0.title, "url": $0.url.absoluteString, "active": $0.active] }
    }
    func modSelect(_ id: String) -> Bool {
        guard let browser = modBrowser, let id = UUID(uuidString: id), browser.agentHas(id) else { return false }
        browser.agentSelect(id)
        return true
    }
    func modClose(_ id: String) -> Bool {
        guard let browser = modBrowser, let id = UUID(uuidString: id), browser.agentHas(id) else { return false }
        browser.agentClose(id)
        return true
    }
    // Mods don't run mods: two calling each other would never end.
    func modRun(_ id: String, _ argument: String) -> Bool {
        guard !id.hasPrefix("mod:"), let command = modBrowser?.agentCommands.first(where: { $0.id == id || $0.title == id }), !command.id.hasPrefix("mod:") else { return false }
        DispatchQueue.main.async { command.run(argument) }
        return true
    }
    func modPage(_ code: String, _ reply: @escaping (Any?, String?) -> Void) {
        guard let browser = modBrowser, let tab = browser.agentActiveTab else { reply(nil, "No page is open."); return }
        browser.agentEvaluate(tab, "(async () => {\n\(code)\n})()", completion: reply)
    }
    func modPlayer(_ action: String) {
        let player = listeningWindow ?? modBrowser
        switch action {
        case "play_pause": player?.musicPlayPause()
        case "next": player?.musicNext()
        case "previous": player?.musicPrevious()
        case "louder": player?.musicVolume(by: 0.1)
        case "quieter": player?.musicVolume(by: -0.1)
        case "mute": player?.musicMute()
        default: break
        }
    }
}

private final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private static let recentHistoryTag = 7_001
    private static let recentHistoryCount = 15
    private lazy var resourcePressure = AshaResourcePressure(
        hibernate: { [weak self] age in self?.windows.forEach { $0.hibernateBackgroundTabs(olderThan: age) } },
        purge: { faviconCache.removeAllObjects() }
    )
    private var sessionSaveScheduled = false
    private var historyMenu: NSMenu?
    private var pageFilterMenu: NSMenu?
    private var bookmarksMenu: NSMenu?
    private var modsMenu: NSMenu?
    private var windows: [BrowserWindowController] = []
    private var active: BrowserWindowController?
    // Links that arrive before a window is open.
    private var pendingURLs: [URL] = []
    private var browser: BrowserWindowController? { active ?? windows.last }

    func applicationDidFinishLaunching(_ notification: Notification) {
        AshaSettingsFile.start()
        AshaImportWindow.openTabs = { [weak self] in self?.browser?.bringTabs($0, from: $1) }
        // Which sites play protected music tells where the person has been.
        NotificationCenter.default.addObserver(forName: AshaHistoryStore.forgotten, object: nil, queue: .main) { note in
            if note.userInfo == nil { AshaEngine.forgetFoundSites() }
        }
        AshaThemeStore.shared.watchSystem()
        AshaGlobalKeys.shared.register(keyCode: kVK_ANSI_J, modifiers: cmdKey | optionKey) { [weak self] in
            NSApp.activate(ignoringOtherApps: true)
            self?.browser?.window?.makeKeyAndOrderFront(nil)
            self?.browser?.toggleVoice()
        }
        AshaUserFolder.tidy()
        AshaPairMac.shared.start()
        // A music tab from last time shows this version's page.
        _ = AshaMusicLibrary.shared.page(language: AshaLanguage.saved.rawValue)
        AshaMusicLibrary.shared.delete = { try FileManager.default.trashItem(at: $0, resultingItemURL: nil) }
        AshaMusicLibrary.shared.reveal = { NSWorkspace.shared.activateFileViewerSelecting([$0]) }
        NotificationCenter.default.addObserver(forName: AshaMusicLibrary.changed, object: nil, queue: .main) { [weak self] _ in
            self?.windows.forEach { $0.myMusicChanged() }
        }
        NotificationCenter.default.addObserver(forName: AshaDocuments.changedOnDisk, object: nil, queue: .main) { [weak self] note in
            guard let file = note.object as? URL else { return }
            self?.windows.forEach { $0.reloadIfShowing(file) }
        }
        NotificationCenter.default.addObserver(forName: AshaDocuments.askChat, object: nil, queue: .main) { [weak self] note in
            guard let self else { return }
            let window = (note.object as? WKWebView)?.window
            let target = self.windows.first { $0.window === window } ?? self.browser
            target?.askChat(about: note.userInfo?["text"] as? String ?? "", in: note.userInfo?["title"] as? String ?? "")
        }
        AshaWakeWord.shared.onWake = { [weak self] in
            NSApp.activate(ignoringOtherApps: true)
            self?.browser?.window?.makeKeyAndOrderFront(nil)
            self?.browser?.toggleVoice()
        }
        AshaWakeWord.shared.start()
        AshaPhoneChat.shared.start()
        AshaWatchers.shared.start()
        AshaReport.shared.start()
        AshaUpdate.shared.start()
        NotificationCenter.default.addObserver(forName: AshaUpdate.changed, object: nil, queue: .main) { [weak self] _ in self?.updateItem?.title = AshaUpdate.shared.menuTitle }
        AshaGlobalKeys.shared.register(keyCode: kVK_ANSI_E, modifiers: cmdKey | optionKey) { AshaQuickNote.shared.toggle() }
        AshaGlobalKeys.shared.register(keyCode: kVK_ANSI_O, modifiers: cmdKey | optionKey) { [weak self] in
            let fromFinder = NSWorkspace.shared.frontmostApplication?.bundleIdentifier == "com.apple.finder"
            let files = fromFinder ? AshaGlobalKeys.finderSelection() : []
            NSApp.activate(ignoringOtherApps: true)
            self?.browser?.window?.makeKeyAndOrderFront(nil)
            self?.browser?.attachFiles(files)
        }
        NSApp.setActivationPolicy(.regular)
        let argumentURL = CommandLine.arguments.dropFirst().filter { !$0.hasPrefix("-") }.compactMap { normalizedURL($0) }.first
        let requested = pendingURLs.first ?? argumentURL
        let more = pendingURLs.dropFirst()
        // WebKit has its own cache for pages. This one bounds the browser's own
        // requests, such as favicons, so they are not fetched twice.
        URLCache.shared = URLCache(memoryCapacity: 64 * 1_024 * 1_024, diskCapacity: 512 * 1_024 * 1_024)
        AshaContentBlocker.shared.updatePrivacyRules(AshaPrivacy.ruleListJSON(AshaPrivacyStore.shared.settings)) {
            NotificationCenter.default.post(name: AshaContentBlocker.changed, object: nil)
        }
        AshaContentBlocker.shared.start()
        AshaChromeStyles.shared.startWatching()
        AshaShortcuts.shared.startWatching()
        AshaKeyboardSounds.shared.start()
        restoreSessionCookies()
        let savedWindows = AshaSessionStore.shared.load()
        if savedWindows.isEmpty {
            openWindow(requested ?? homeURL)
        } else {
            savedWindows.forEach { openWindow(homeURL, restoring: $0) }
            if let requested { browser?.openInNewTab(requested) }
        }
        for url in more { browser?.openInNewTab(url) }
        pendingURLs.removeAll()
        NSApp.activate(ignoringOtherApps: true)
        buildMenu()
        NotificationCenter.default.addObserver(forName: AshaMods.changed, object: nil, queue: .main) { [weak self] _ in self?.fillModsMenu() }
        AshaMods.shared.start(host: self)
        resourcePressure.start()
        AshaAgentServer.shared.host = self
        AshaAgentServer.shared.startIfEnabled()
        // The pigeon says hello, once, on a first launch (not for checks with their own
        // folder). The tour with the shortcuts stays in Help.
        if ProcessInfo.processInfo.environment["ASHA_SUPPORT_DIR"] == nil {
            if AshaPigeon.isOn, !AshaWelcome.shared.wasSeen {
                if !showWelcome(), !AshaTutorial.shared.wasSeen { showTutorial() }
            } else if !AshaWelcome.shared.wasSeen, !AshaTutorial.shared.wasSeen {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in self?.showTutorial() }
            }
        }
        // Diagnostics: more addresses to open in tabs, comma separated.
        if let extra = ProcessInfo.processInfo.environment["ASHA_EXTRA_TABS"] {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
                for address in extra.split(separator: ",") { if let url = URL(string: String(address)) { self?.browser?.openInNewTab(url) } }
            }
        }
        // Diagnostics: background listening this many seconds after launch.
        if let delay = ProcessInfo.processInfo.environment["ASHA_BACKGROUND_AFTER"].flatMap(Double.init) {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                self?.enterBackgroundListening()
                Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { _ in
                    let state = self?.listeningWindow?.listeningState
                    print("asha-background playing=\(state?.playing ?? false) time=\(Int(state?.time ?? 0)) title=\(state?.title.prefix(30) ?? "")")
                    fflush(stdout)
                }
            }
        }
        // Diagnostics: a listening mode to start with, and the audio tap's state
        // written once a second to a file.
        if let listening = ProcessInfo.processInfo.environment["ASHA_MODE"].flatMap(AshaListening.init(key:)) { AshaListening.saved = listening }
        if let path = ProcessInfo.processInfo.environment["ASHA_TAP_LOG"] {
            Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { _ in
                let tap = AshaAudioTap.shared
                let line = "state=\(tap.state) permission=\(AshaAudioTap.permission) pid=\(tap.processID) blocks=\(tap.blocks) level=\(String(format: "%.4f", tap.inputLevel))\n"
                if let handle = FileHandle(forWritingAtPath: path) { handle.seekToEndOfFile(); handle.write(Data(line.utf8)); try? handle.close() }
                else { try? line.write(toFile: path, atomically: true, encoding: .utf8) }
            }
        }
        // Diagnostics: enter and leave window full screen a few times on a timer.
        if let cycles = CommandLine.arguments.firstIndex(of: "--fullscreen-cycle").flatMap({ Int(CommandLine.arguments.dropFirst($0 + 1).first ?? "") }) {
            for step in 0..<(cycles * 2) {
                DispatchQueue.main.asyncAfter(deadline: .now() + 4 + Double(step) * 4) { [weak self] in self?.browser?.toggleFullscreen() }
            }
        }
        // WebKit keeps Control-Tab for its own focus handling before the menu
        // sees it, so whatever shortcuts.txt gives Control-Tab runs from here.
        NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            let modifiers = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            guard event.keyCode == 48, modifiers.contains(.control), !modifiers.contains(.command),
                  let item = AshaShortcuts.shared.item(for: event), let action = item.action else { return event }
            NSApp.sendAction(action, to: item.target, from: item)
            return nil
        }
    }

    private func openWindow(_ url: URL, restoring saved: AshaSavedWindow? = nil, isPrivate: Bool = false) {
        let controller = BrowserWindowController(initialURL: url, cascadingFrom: browser?.window?.frame, restoring: saved, isPrivate: isPrivate)
        controller.onBecameActive = { [weak self] in self?.active = $0 }
        controller.onSessionChange = { [weak self] in self?.saveSession() }
        controller.onClosed = { [weak self] closed in
            guard let self else { return }
            // The last window closing quits the app and is what the next launch restores.
            guard self.windows.count > 1 else { return }
            self.windows.removeAll { $0 === closed }
            if self.active === closed { self.active = self.windows.last }
            self.saveSession()
        }
        windows.append(controller)
        saveSession()
        active = controller
        controller.showWindow(nil)
        controller.window?.makeKeyAndOrderFront(nil)
    }

    // Links from other apps open in new tabs, all of them, and leave the
    // page you were on alone.
    func application(_ application: NSApplication, open urls: [URL]) {
        let pages = urls.filter { surfaceKind(for: $0) != nil }
        guard !pages.isEmpty else { return }
        guard let browser else { pendingURLs += pages; return }
        for url in pages { browser.openInNewTab(url) }
        browser.window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    // In background listening the windows are only hidden, and the music must go on.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { !BrowserWindowController.backgroundListening }
    private func saveSession() {
        guard !sessionSaveScheduled else { return }
        sessionSaveScheduled = true
        // Tab changes arrive in bursts; the snapshot is taken once, after them.
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.sessionSaveScheduled = false
            AshaSessionStore.shared.save(self.windows.filter { !$0.isPrivate }.map(\.savedState))
        }
    }

    // The first pages wait for the saved cookies, but never for long.
    private func restoreSessionCookies() {
        let store = WKWebsiteDataStore.default()
        AshaPrivacy.applyTrackingPrevention(AshaPrivacyStore.shared.settings, to: store)
        var ready = false
        AshaSessionCookies.shared.start(in: store.httpCookieStore) { ready = true }
        let limit = Date().addingTimeInterval(3)
        while !ready, Date() < limit { RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.02)) }
    }

    // Clearing and saving are asynchronous, so quitting waits for them, but never for long.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        var answered = false
        guard AshaPrivacyStore.shared.settings.clearDataOnQuit else {
            let quit = {
                guard !answered else { return }
                answered = true
                NSApp.reply(toApplicationShouldTerminate: true)
            }
            AshaSessionCookies.shared.save(done: quit)
            DispatchQueue.main.asyncAfter(deadline: .now() + 1, execute: quit)
            return .terminateLater
        }
        let answer = {
            guard !answered else { return }
            answered = true
            AshaHistoryStore.shared.clear()
            AshaSessionStore.shared.restoresTabs = false
            AshaSessionStore.shared.restoresTabs = true
            NSApp.reply(toApplicationShouldTerminate: true)
        }
        let cleared = DispatchGroup()
        cleared.enter()
        AshaPrivacyStore.shared.clearWebData { cleared.leave() }
        cleared.enter()
        let settings = AshaPrivacyStore.shared.settings
        AshaBlinkEngine.deleteCookiesKeeping({ settings.keepsData(for: $0) }) { cleared.leave() }
        cleared.notify(queue: .main, execute: answer)
        DispatchQueue.main.asyncAfter(deadline: .now() + 3, execute: answer)
        return .terminateLater
    }

    func applicationWillTerminate(_ notification: Notification) {
        if !AshaPrivacyStore.shared.settings.clearDataOnQuit {
            AshaSessionStore.shared.save(windows.filter { !$0.isPrivate }.map(\.savedState))
        }
        AshaSessionStore.shared.saveNow()
        AshaHistoryStore.shared.saveNow()
        AshaBookmarkStore.shared.saveNow()
        AshaBlinkEngine.shutdown()
        if AshaPrivacyStore.shared.settings.clearDataOnQuit { AshaEngine.clearBlinkFiles(keepingSites: !AshaPrivacyStore.shared.settings.keepDataSites.isEmpty) }
    }

    // Recent pages are read when the menu opens, so visits cost the menu nothing.
    func menuNeedsUpdate(_ menu: NSMenu) {
        if menu === listeningMenu { fillListeningMenu(menu); return }
        if menu === pageFilterMenu {
            for item in menu.items { item.state = item.representedObject as? String == AshaPageFilter.current.rawValue ? .on : .off }
            return
        }
        if menu === bookmarksMenu {
            menu.items.filter { $0.tag == Self.recentHistoryTag }.forEach(menu.removeItem)
            let saved = AshaBookmarkStore.shared.bookmarks.prefix(25)
            if !saved.isEmpty {
                let separator = NSMenuItem.separator()
                separator.tag = Self.recentHistoryTag
                menu.addItem(separator)
            }
            for bookmark in saved {
                guard let url = URL(string: bookmark.url) else { continue }
                let title = bookmark.title.count > 60 ? String(bookmark.title.prefix(59)) + "…" : bookmark.title
                let item = NSMenuItem(title: title, action: #selector(openSavedBookmark(_:)), keyEquivalent: "")
                item.representedObject = url
                item.tag = Self.recentHistoryTag
                item.toolTip = bookmark.url
                menu.addItem(item)
            }
            return
        }
        guard menu === historyMenu else { return }
        menu.items.filter { $0.tag == Self.recentHistoryTag }.forEach(menu.removeItem)
        guard var index = menu.items.firstIndex(where: { $0.action == #selector(clearHistory) }) else { return }
        for entry in AshaHistoryStore.shared.entries.prefix(Self.recentHistoryCount) {
            guard let url = URL(string: entry.url) else { continue }
            let title = entry.title.isEmpty ? (url.host ?? entry.url) : entry.title
            let item = NSMenuItem(title: title.count > 60 ? String(title.prefix(59)) + "…" : title, action: #selector(openRecent(_:)), keyEquivalent: "")
            item.representedObject = url
            item.tag = Self.recentHistoryTag
            item.toolTip = entry.url
            menu.insertItem(item, at: index)
            index += 1
        }
        if menu.items.contains(where: { $0.tag == Self.recentHistoryTag }) {
            let separator = NSMenuItem.separator()
            separator.tag = Self.recentHistoryTag
            menu.insertItem(separator, at: index)
        }
    }

    private weak var updateItem: NSMenuItem?
    @objc private func checkForUpdates() { AshaUpdate.shared.act() }

    private func buildMenu() {
        let main = NSMenu()
        func submenu(_ title: String) -> NSMenu {
            let item = NSMenuItem()
            main.addItem(item)
            let menu = NSMenu(title: ashaText(title))
            item.submenu = menu
            return menu
        }
        @discardableResult
        func add(_ menu: NSMenu, _ title: String, _ action: Selector, _ key: String = "", _ modifiers: NSEvent.ModifierFlags = .command, tag: Int = 0, id: String? = nil) -> NSMenuItem {
            let item = menu.addItem(withTitle: ashaText(title), action: action, keyEquivalent: key)
            item.keyEquivalentModifierMask = modifiers
            item.tag = tag
            // Named in English in shortcuts.txt too, so the file survives a language change.
            AshaShortcuts.mark(item, id: id ?? title)
            return item
        }
        // Second spellings of a shortcut work without taking a line in the menu.
        func addHidden(_ menu: NSMenu, _ title: String, _ action: Selector, _ key: String, _ modifiers: NSEvent.ModifierFlags) {
            let item = add(menu, title, action, key, modifiers)
            item.isHidden = true
            item.allowsKeyEquivalentWhenHidden = true
        }
        func arrow(_ code: Int) -> String { String(UnicodeScalar(code)!) }

        let app = submenu(appName)
        updateItem = add(app, "Check for Updates…", #selector(checkForUpdates))
        updateItem?.title = AshaUpdate.shared.menuTitle
        app.addItem(.separator())
        add(app, "Settings…", #selector(showSettings), ",")
        add(app, "Make Asha the Default Browser", #selector(makeDefault))
        add(app, "Flags", #selector(showFlags))
        app.addItem(.separator())
        add(app, ashaText("Hide %@", appName), #selector(NSApplication.hide(_:)), "h", id: "Hide Asha")
        add(app, "Hide Others", #selector(NSApplication.hideOtherApplications(_:)), "h", [.command, .option])
        add(app, "Show All", #selector(NSApplication.unhideAllApplications(_:)))
        app.addItem(.separator())
        add(app, ashaText("Quit %@", appName), #selector(NSApplication.terminate(_:)), "q", id: "Quit Asha")

        let file = submenu("File")
        add(file, "New Window", #selector(newWindow), "n")
        add(file, "New Private Window", #selector(newPrivateWindow), "n", [.command, .shift])
        add(file, "New Tab", #selector(newTab), "t")
        add(file, "Reopen Closed Tab", #selector(reopenTab), "t", [.command, .shift])
        add(file, "Open File…", #selector(openDocument), "o")
        add(file, "Extensions", #selector(showExtensionsMenu))
        add(file, "Add Extension…", #selector(addExtension))
        add(file, "Install Extension from This Page", #selector(installExtension))
        add(file, "Remove All Extensions", #selector(removeExtensions))
        add(file, "Open User Folder", #selector(openUserFolder), "u", [.command, .option])
        add(file, "Quick Note", #selector(quickNote))
        add(file, "New Document", #selector(newDocument), "n", [.command, .control])
        add(file, "Documents", #selector(showDocuments), "o", [.command, .control])
        add(file, "Show Scripts Folder", #selector(showScripts))
        add(file, "Import from Another Browser…", #selector(importFromBrowser))
        add(file, "Open Location", #selector(toggleAddressFocus), "l")
        file.addItem(.separator())
        add(file, "Close Tab", #selector(closeTab), "w")
        add(file, "Close Window", #selector(closeWindow), "w", [.command, .shift])
        file.addItem(.separator())
        add(file, "Print…", #selector(printPage), "p")
        file.addItem(.separator())
        add(file, "Fill Password…", #selector(fillPassword), "l", [.command, .shift])
        add(file, "Show Passwords", #selector(showPasswords), "p", [.command, .option])

        let edit = submenu("Edit")
        add(edit, "Undo", Selector(("undo:")), "z")
        add(edit, "Redo", Selector(("redo:")), "z", [.command, .shift])
        edit.addItem(.separator())
        add(edit, "Cut", #selector(NSText.cut(_:)), "x")
        add(edit, "Copy", #selector(NSText.copy(_:)), "c")
        add(edit, "Paste", #selector(NSText.paste(_:)), "v")
        add(edit, "Select All", #selector(NSText.selectAll(_:)), "a")
        edit.addItem(.separator())
        add(edit, "Find on Page…", #selector(findInPage), "f")
        add(edit, "Find Next", #selector(findNext), "g")
        add(edit, "Find Previous", #selector(findPrevious), "g", [.command, .shift])

        let view = submenu("View")
        add(view, "Commands in Address Bar", #selector(showCommands), "k")
        add(view, "Show or Hide Tabs", #selector(toggleSidebar), "e")
        add(view, "Show or Hide Chat", #selector(toggleChat))
        add(view, "Type in Chat", #selector(focusChat), "j")
        add(view, "Talk to Chat", #selector(toggleVoice), "j", [.command, .shift])
        add(view, "Chats", #selector(showChats), "j", [.command, .control])
        add(view, "Asha Control", #selector(toggleControl), "c", [.command, .control])
        add(view, "Big Chat", #selector(toggleLargeChat), "j", [.command, .option])
        add(view, "Keyboard Mouse", #selector(keyboardMouse), "m", [.command, .option])
        add(view, "Smaller Tabs", #selector(smallerTabs), "-", [.command, .control])
        add(view, "Larger Tabs", #selector(largerTabs), "=", [.command, .control])
        add(view, "Show or Hide Toolbar", #selector(toggleToolbar), "m", [.command, .shift])
        add(view, "Enter Full Screen", #selector(toggleFullscreen), "f", [.command, .control])
        add(view, "Browser Stats", #selector(showPerformanceStats))
        add(view, "Developer Tools", #selector(showDeveloperTools), "i", [.command, .option])
        view.addItem(.separator())
        add(view, "Reload", #selector(reloadPage), "r")
        add(view, "Reload Without Cache", #selector(reloadFromOrigin), "r", [.command, .option])
        add(view, "Stop", #selector(stopLoading), ".")
        add(view, "Reader Mode", #selector(toggleReader), "r", [.command, .shift])
        add(view, "Edit as Document", #selector(editAsDocument), "e", [.command, .shift])
        add(view, "Show Downloads", #selector(toggleDownloads), "l", [.command, .option])
        add(view, "Picture in Picture", #selector(togglePictureInPicture), "p", [.command, .shift])
        add(view, "Translate Page or Show Original", #selector(toggleTranslation), "t", [.command, .option])
        add(view, "Ad Blocking on This Site", #selector(toggleSiteBlocking), "a", [.command, .option])
        view.addItem(.separator())
        let filters = NSMenu(title: ashaText("Page Filter"))
        for filter in AshaPageFilter.allCases {
            if filter == .protanopia { filters.addItem(.separator()) }
            let item = NSMenuItem(title: filter.title, action: #selector(choosePageFilter(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = filter.rawValue
            filters.addItem(item)
        }
        filters.delegate = self
        pageFilterMenu = filters
        let filterItem = NSMenuItem(title: ashaText("Page Filter"), action: nil, keyEquivalent: "")
        filterItem.submenu = filters
        view.addItem(filterItem)
        view.addItem(.separator())
        add(view, "Zoom In", #selector(zoomIn), "=")
        addHidden(view, "Zoom In", #selector(zoomIn), "+", .command)
        add(view, "Zoom Out", #selector(zoomOut), "-")
        add(view, "Actual Size", #selector(resetZoom), "0")
        view.addItem(.separator())
        add(view, "Decrease URL Bar Inset", #selector(decreaseChromeInset), "[", [.command, .option])
        add(view, "Increase URL Bar Inset", #selector(increaseChromeInset), "]", [.command, .option])
        add(view, "Reset URL Bar Inset", #selector(resetChromeInset))

        let history = submenu("History")
        add(history, "Back", #selector(goBack), "[")
        add(history, "Forward", #selector(goForward), "]")
        add(history, "Home", #selector(goHome), "h", [.command, .shift])
        history.addItem(.separator())
        add(history, "Show All History", #selector(showHistory), "y")
        history.addItem(.separator())
        add(history, "Clear History…", #selector(clearHistory))
        history.delegate = self
        historyMenu = history

        let bookmarks = submenu("Bookmarks")
        add(bookmarks, "Add or Remove Bookmark", #selector(toggleBookmark), "d")
        add(bookmarks, "Save All Tabs to Bookmarks…", #selector(saveAllTabs), "d", [.command, .shift])
        add(bookmarks, "Show All Bookmarks", #selector(showBookmarks), "b", [.command, .option])
        add(bookmarks, "Collapse or Expand Bookmarks", #selector(toggleBookmarksSection), "b", [.command, .shift])
        bookmarks.delegate = self
        bookmarksMenu = bookmarks

        let tabs = submenu("Tabs")
        add(tabs, "Next Tab", #selector(nextTab), "\t", .control)
        add(tabs, "Previous Tab", #selector(previousTab), "\t", [.control, .shift])
        addHidden(tabs, "Next Tab", #selector(nextTab), "]", [.command, .shift])
        addHidden(tabs, "Previous Tab", #selector(previousTab), "[", [.command, .shift])
        addHidden(tabs, "Next Tab", #selector(nextTab), arrow(NSRightArrowFunctionKey), [.command, .option])
        addHidden(tabs, "Previous Tab", #selector(previousTab), arrow(NSLeftArrowFunctionKey), [.command, .option])
        tabs.addItem(.separator())
        add(tabs, "New Folder with This Tab…", #selector(newTabFolder), "n", [.command, .option])
        tabs.addItem(.separator())
        for number in 1...8 { add(tabs, ashaText("Tab %d", number), #selector(selectNumberedTab(_:)), String(number), tag: number, id: "Tab \(number)") }
        add(tabs, "Last Tab", #selector(selectNumberedTab(_:)), "9", tag: 9)
        tabs.addItem(.separator())
        add(tabs, "New Space…", #selector(newSpace), "s", [.control, .option])
        add(tabs, "Next Space", #selector(nextSpace), arrow(NSRightArrowFunctionKey), [.control, .option])
        add(tabs, "Previous Space", #selector(previousSpace), arrow(NSLeftArrowFunctionKey), [.control, .option])
        for number in 1...9 {
            let item = add(tabs, ashaText("Space %d", number), #selector(selectNumberedSpace(_:)), String(number), .control, tag: number, id: "Space \(number)")
            item.isHidden = true
            item.allowsKeyEquivalentWhenHidden = true
        }

        let music = submenu("Music")
        add(music, "My Music", #selector(showMyMusic), "y", [.command, .control])
        music.addItem(.separator())
        add(music, "Play or Pause", #selector(musicPlayPause), "p", [.command, .control])
        add(music, "Next Track", #selector(musicNext), arrow(NSRightArrowFunctionKey), [.command, .control])
        add(music, "Previous Track", #selector(musicPrevious), arrow(NSLeftArrowFunctionKey), [.command, .control])
        add(music, "Forward 10 Seconds", #selector(musicForward), "]", [.command, .control])
        add(music, "Back 10 Seconds", #selector(musicBack), "[", [.command, .control])
        music.addItem(.separator())
        add(music, "Volume Up", #selector(musicLouder), arrow(NSUpArrowFunctionKey), [.command, .control])
        add(music, "Volume Down", #selector(musicQuieter), arrow(NSDownArrowFunctionKey), [.command, .control])
        add(music, "Mute", #selector(musicMute), "0", [.command, .control])
        music.addItem(.separator())
        add(music, "Next Speed", #selector(musicNextMode), "l", [.command, .control])
        add(music, "Show or Hide Player", #selector(toggleMusicPanel), "m", [.command, .control])
        add(music, "Show or Hide Lyrics", #selector(toggleLyrics), "t", [.command, .control])
        add(music, "Lyrics for Filming", #selector(filmLyrics), "t", [.command, .control, .option])
        add(music, "Pictures for the Beat", #selector(openVibes))
        add(music, "Move Chat to Player or Sidebar", #selector(moveChat))
        music.addItem(.separator())
        add(music, "Background Listening", #selector(toggleBackgroundListening), "b", [.command, .control])

        let pigeon = submenu("Pigeon")
        for (index, skill) in AshaPigeonSkill.all.enumerated() { add(pigeon, skill.title, #selector(askSkill(_:)), tag: index) }
        pigeon.addItem(.separator())
        add(pigeon, "Free Trials", #selector(showTrials))

        let mods = submenu("Mods")
        add(mods, "Make a Mod…", #selector(makeMod))
        add(mods, "Open Mods Folder", #selector(openModsFolder))
        modsMenu = mods

        let help = submenu("Help")
        add(help, "Call the Pigeon…", #selector(callPigeon))
        help.addItem(.separator())
        add(help, "Meet the Pigeon", #selector(meetPigeon))
        add(help, "Asha Tour", #selector(showTutorial))
        NSApp.helpMenu = help

        let window = submenu("Window")
        add(window, "Minimize", #selector(NSWindow.performMiniaturize(_:)), "m")
        add(window, "Zoom", #selector(NSWindow.performZoom(_:)))
        NSApp.windowsMenu = window
        NSApp.mainMenu = main
        AshaShortcuts.shared.attach(to: main)
    }

    // The mods' commands come first, then Asha's own two lines.
    private func fillModsMenu() {
        guard let menu = modsMenu else { return }
        while menu.items.count > 2 { menu.removeItem(at: 0) }
        let commands = AshaMods.shared.commands
        for (index, command) in commands.enumerated() {
            let item = NSMenuItem(title: command.title, action: #selector(runMod(_:)), keyEquivalent: command.keys?.key ?? "")
            item.keyEquivalentModifierMask = command.keys?.modifiers ?? []
            item.image = NSImage(systemSymbolName: command.symbol, accessibilityDescription: nil)
            item.representedObject = command.id
            menu.insertItem(item, at: index)
        }
        if !commands.isEmpty { menu.insertItem(.separator(), at: commands.count) }
    }

    @objc private func runMod(_ sender: NSMenuItem) { if let id = sender.representedObject as? String { AshaMods.shared.run(id) } }
    @objc private func makeMod() { browser?.askForMod() }
    @objc private func askSkill(_ sender: NSMenuItem) { if AshaPigeonSkill.all.indices.contains(sender.tag) { browser?.askSkill(AshaPigeonSkill.all[sender.tag].words) } }
    @objc private func showTrials() { MainActor.assumeIsolated { AshaCare.shared.showTrials(over: browser?.window) } }
    @objc private func callPigeon() { browser?.callPigeon() }
    @objc private func openVibes() { NSWorkspace.shared.open(AshaUserFolder.vibes) }
    @objc private func openModsFolder() { NSWorkspace.shared.open(AshaMods.folder) }
    @objc private func showSettings() { browser?.showSettings() }
    @objc private func makeDefault() {
        guard AshaSettingsWindow.isDefaultBrowser else { return AshaSettingsWindow.becomeDefaultBrowser() }
        let alert = NSAlert()
        alert.messageText = ashaText("Asha is your default browser.")
        alert.runModal()
    }
    @objc private func meetPigeon() { showWelcome() }
    @discardableResult
    private func showWelcome() -> Bool {
        AshaWelcome.shared.show(over: browser?.window, line: { [weak self] in self?.browser?.startsWithPigeon == true ? self?.browser?.startLine(in: $0) ?? [:] : nil },
                                done: { [weak self] in self?.browser?.welcomed() })
    }
    @objc private func showTutorial() { AshaTutorial.shared.show(over: browser?.window) }
    @objc private func newWindow() { openWindow(homeURL) }
    @objc private func newPrivateWindow() { openWindow(homeURL, isPrivate: true) }
    @objc private func openDocument() { browser?.openDocument() }
    @objc private func showExtensionsMenu() { browser?.showExtensions() }
    @objc private func addExtension() {
        if #available(macOS 15.4, *) { MainActor.assumeIsolated { AshaExtensions.shared.chooseAndAdd(in: NSApp.keyWindow) } }
    }
    @objc private func installExtension() {
        guard let browser, let page = browser.pageURL else { return }
        if #available(macOS 15.4, *) { MainActor.assumeIsolated { AshaExtensions.shared.installFromStore(page: page, in: browser.window) } }
    }
    @objc private func showScripts() { NSWorkspace.shared.open(AshaUserScripts.folder) }
    @objc private func openUserFolder() { AshaUserFolder.open() }
    @objc private func quickNote() { AshaQuickNote.shared.toggle() }
    @objc private func newDocument() {
        let file = AshaDocuments.create()
        AshaDocuments.setDraft(file, true)
        browser?.openInNewTab(file)
    }
    @objc private func showMyMusic() { browser?.openMyMusic() }
    @objc private func showDocuments() { browser?.openInNewTab(AshaDocuments.index()) }
    @objc private func editAsDocument() { browser?.editAsDocument() }
    @objc private func removeExtensions() {
        if #available(macOS 15.4, *) { MainActor.assumeIsolated { AshaExtensions.shared.removeAll() } }
    }
    @objc private func newTab() { browser?.openNewTab() }
    @objc private func reopenTab() { browser?.reopenClosedTab() }
    // Command-W belongs to whatever window is in front, including Settings.
    @objc private func closeTab() {
        if let key = NSApp.keyWindow, key.windowController !== browser { key.performClose(nil); return }
        browser?.closeCurrentTab()
    }
    @objc private func closeWindow() { NSApp.keyWindow?.performClose(nil) }
    @objc private func printPage() { browser?.printPage() }
    @objc private func toggleAddressFocus() { browser?.toggleAddress() }
    @objc private func reloadPage() { browser?.reloadCurrentPage() }
    @objc private func reloadFromOrigin() { browser?.reloadFromOrigin() }
    @objc private func stopLoading() { browser?.stopLoading() }
    @objc private func goBack() { browser?.goBackInHistory() }
    @objc private func goForward() { browser?.goForwardInHistory() }
    @objc private func goHome() { browser?.goHome() }
    @objc private func showHistory() { browser?.showHistory() }
    @objc private func toggleBookmark() { browser?.toggleBookmark() }
    @objc private func toggleFullscreen() { browser?.toggleFullscreen() }
    @objc private func showPerformanceStats() { browser?.showPerformanceStats() }
    @objc private func toggleSiteBlocking() { browser?.toggleSiteBlocking() }
    @objc private func toggleTranslation() { browser?.toggleTranslation() }
    @objc private func saveAllTabs() { browser?.saveAllTabsToBookmarks() }
    @objc private func newTabFolder() { browser?.createFolderForActiveTab() }
    @objc private func newSpace() { browser?.newSpace() }
    @objc private func nextSpace() { browser?.selectAdjacentSpace(1) }
    @objc private func previousSpace() { browser?.selectAdjacentSpace(-1) }
    @objc private func selectNumberedSpace(_ sender: NSMenuItem) { browser?.selectSpace(shortcut: sender.tag) }
    @objc private func showBookmarks() { browser?.showBookmarks() }
    @objc private func showPasswords() { browser?.showPasswords() }
    @objc private func fillPassword() { browser?.fillPassword() }
    @objc private func toggleBookmarksSection() { browser?.toggleBookmarksSection() }
    @objc private func openSavedBookmark(_ sender: NSMenuItem) {
        if let url = sender.representedObject as? URL { browser?.openBookmarkEntry(url) }
    }
    @objc private func clearHistory() { browser?.clearHistory() }
    @objc private func openRecent(_ sender: NSMenuItem) {
        if let url = sender.representedObject as? URL { browser?.openHistoryEntry(url) }
    }
    @objc private func toggleSidebar() { browser?.toggleSidebarVisibility() }
    @objc private func toggleToolbar() { browser?.toggleToolbarVisibility() }
    @objc private func toggleReader() { browser?.toggleReaderMode() }
    @objc private func toggleDownloads() { browser?.toggleDownloads() }
    @objc private func togglePictureInPicture() { browser?.togglePictureInPicture() }
    @objc private func showFlags() { browser?.showFlags() }
    @objc private func importFromBrowser() { AshaImportWindow.run(for: NSApp.keyWindow ?? browser?.window) }
    @objc private func showCommands() { browser?.showCommands() }
    @objc private func musicPlayPause() { (listeningWindow ?? browser)?.musicPlayPause() }

    // MARK: Background listening

    private var listeningItem: NSStatusItem?
    private var listeningMenu: NSMenu?
    private var listeningWindow: BrowserWindowController? { windows.first { $0.listeningState != nil } }

    @objc private func toggleBackgroundListening() {
        BrowserWindowController.backgroundListening ? leaveBackgroundListening() : enterBackgroundListening()
    }

    private func enterBackgroundListening() {
        guard !BrowserWindowController.backgroundListening else { return }
        BrowserWindowController.backgroundListening = true
        windows.forEach { $0.enterBackgroundListening() }
        faviconCache.removeAllObjects()
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = NSImage(systemSymbolName: "music.note", accessibilityDescription: ashaText("Background Listening"))
        let menu = NSMenu()
        menu.delegate = self
        item.menu = menu
        listeningItem = item
        listeningMenu = menu
        // Back to the game, or whatever was in front before.
        NSApp.hide(nil)
    }

    private func leaveBackgroundListening() {
        guard BrowserWindowController.backgroundListening else { return }
        BrowserWindowController.backgroundListening = false
        windows.forEach { $0.leaveBackgroundListening(show: true) }
        if let listeningItem { NSStatusBar.system.removeStatusItem(listeningItem) }
        listeningItem = nil
        listeningMenu = nil
        NSApp.unhide(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func fillListeningMenu(_ menu: NSMenu) {
        menu.removeAllItems()
        let state = listeningWindow?.listeningState
        let title = state.map { $0.artist.isEmpty ? $0.title : "\($0.title) — \($0.artist)" } ?? ashaText("Nothing is playing")
        let now = NSMenuItem(title: String(title.prefix(60)), action: nil, keyEquivalent: "")
        now.isEnabled = false
        menu.addItem(now)
        menu.addItem(.separator())
        if state != nil {
            let play = NSMenuItem(title: ashaText(state?.playing == true ? "Pause" : "Play"), action: #selector(musicPlayPause), keyEquivalent: "")
            play.target = self
            menu.addItem(play)
            if state?.hasNext == true {
                let next = NSMenuItem(title: ashaText("Next Track"), action: #selector(musicNext), keyEquivalent: "")
                next.target = self
                menu.addItem(next)
            }
            menu.addItem(.separator())
        }
        let show = NSMenuItem(title: ashaText("Show Asha"), action: #selector(toggleBackgroundListening), keyEquivalent: "")
        show.target = self
        menu.addItem(show)
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        guard BrowserWindowController.backgroundListening else { return true }
        leaveBackgroundListening()
        return false
    }
    @objc private func musicNext() { (listeningWindow ?? browser)?.musicNext() }
    @objc private func musicPrevious() { browser?.musicPrevious() }
    @objc private func musicForward() { browser?.musicSkip(10) }
    @objc private func musicBack() { browser?.musicSkip(-10) }
    @objc private func musicLouder() { browser?.musicVolume(by: 0.1) }
    @objc private func musicQuieter() { browser?.musicVolume(by: -0.1) }
    @objc private func musicMute() { browser?.musicMute() }
    @objc private func musicNextMode() { browser?.musicNextMode() }
    @objc private func toggleMusicPanel() { browser?.toggleMusicPanel() }
    @objc private func toggleLyrics() { browser?.toggleLyrics() }
    @objc private func toggleControl() { browser?.toggleControl() }
    @objc private func filmLyrics() { browser?.filmLyrics() }
    @objc private func moveChat() { browser?.moveChat() }
    @objc private func findInPage() { browser?.findInPage() }
    @objc private func findNext() { browser?.findStep(forward: true) }
    @objc private func findPrevious() { browser?.findStep(forward: false) }
    @objc private func zoomIn() { browser?.zoomIn() }
    @objc private func zoomOut() { browser?.zoomOut() }
    @objc private func resetZoom() { browser?.resetZoom() }
    @objc private func toggleChat() { browser?.toggleChat() }
    @objc private func toggleVoice() { browser?.toggleVoice() }
    @objc private func showChats() { browser?.showChats() }
    @objc private func toggleLargeChat() { browser?.toggleLargeChat() }
    @objc private func smallerTabs() { AshaTabSize.step(1) }
    @objc private func largerTabs() { AshaTabSize.step(-1) }
    @objc private func keyboardMouse() { AshaKeyboardMouse.shared.toggle(in: NSApp.keyWindow ?? browser?.window) }
    @objc private func showDeveloperTools() { browser?.showDeveloperTools() }
    @objc private func focusChat() { browser?.focusChat() }
    @objc private func choosePageFilter(_ sender: NSMenuItem) {
        if let raw = sender.representedObject as? String, let filter = AshaPageFilter(rawValue: raw) { AshaPageFilter.current = filter }
    }
    @objc private func nextTab() { browser?.selectAdjacentTab(1) }
    @objc private func previousTab() { browser?.selectAdjacentTab(-1) }
    @objc private func selectNumberedTab(_ sender: NSMenuItem) { browser?.selectTab(shortcut: sender.tag) }
    @objc private func decreaseChromeInset() { browser?.decreaseChromeInset() }
    @objc private func increaseChromeInset() { browser?.increaseChromeInset() }
    @objc private func resetChromeInset() { browser?.resetChromeInset() }
}

@main
struct AshaBrowserMain {
    static func main() {
        // A code agent's MCP connection: a bridge to the running Asha, no window.
        if CommandLine.arguments.dropFirst().first == "--mcp" { AshaAgentBridge.run() }
        // Asha Clean, the one for filming, has a folder of its own, empty at each launch.
        AshaClean.prepare()
        // Before any store opens its files: erase the profile if the user asked to start over.
        if !CommandLine.arguments.contains("--self-test") { AshaReset.runIfAsked() }
        // Then bring over what Apsa saved.
        if !CommandLine.arguments.contains("--self-test") { AshaMigration.run() }
        // And make ~/Asha the folder itself.
        if !CommandLine.arguments.contains("--self-test") { AshaUserFolder.settleInHome() }
        if CommandLine.arguments.contains("--self-test") {
            let sel = NSSelectorFromString("showCorrectionIndicatorOfType:primaryString:alternativeStrings:forStringInRect:view:completionHandler:")
            let before = class_getInstanceMethod(NSSpellChecker.self, sel).map(method_getImplementation)
            AshaSystemGuards.install()
            let after = class_getInstanceMethod(NSSpellChecker.self, sel).map(method_getImplementation)
            guard before == nil || before != after else {
                fputs("self-test failed: correction panel guard not installed\n", stderr)
                exit(1)
            }
            let checks: [(String, String, SurfaceKind)] = [
                ("browser://about", "browser://about", .internalPage),
                ("example.com", "https://example.com", .web),
                ("hello world", "https://duckduckgo.com/?q=hello%20world", .web),
                ("/tmp/page.html", "file:///tmp/page.html", .web)
            ]
            for (input, expected, kind) in checks {
                guard let url = normalizedURL(input), url.absoluteString == expected, surfaceKind(for: url) == kind else {
                    fputs("self-test failed for \(input)\n", stderr)
                    exit(1)
                }
            }
            print("Asha Browser self-test: native/web routing OK")
            exit(0)
        }
        
        AshaSystemGuards.install()
        AshaLanguage.applyToSystemStrings()
        // Chromium, when Blink runs, needs to see AppKit's event dispatch.
        let application = AshaApplication.shared
        let delegate = AppDelegate()
        application.delegate = delegate
        withExtendedLifetime(delegate) { application.run() }
    }
}

// The sidebar's right edge: drag to change its width, double-click for the standard one.
// The window's left edge, which the pointer touches to call the hidden sidebar. Clicks go through it.
final class AshaPeekEdge: NSView {
    var onEnter: (() -> Void)?
    private var tracking: NSTrackingArea?
    override init(frame: NSRect) { super.init(frame: frame); translatesAutoresizingMaskIntoConstraints = false }
    required init?(coder: NSCoder) { fatalError() }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func updateTrackingAreas() {
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: .zero, options: [.activeInActiveApp, .mouseEnteredAndExited, .inVisibleRect], owner: self)
        addTrackingArea(area)
        tracking = area
        super.updateTrackingAreas()
    }
    // Leaving matters too: that is how a throw past the edge looks from here.
    override func mouseEntered(with event: NSEvent) { onEnter?() }
    override func mouseExited(with event: NSEvent) { onEnter?() }
}

// An order for sibling views, changed by moving one of them; sorting keeps their constraints.
final class AshaViewOrder {
    private(set) var ranks: [ObjectIdentifier: Int] = [:]
    init(_ views: [NSView], lift: NSView?, lower: NSView?, over: NSView, under: NSView) {
        var list = views
        if let view = lift ?? lower, let from = list.firstIndex(where: { $0 === view }) {
            list.remove(at: from)
            let anchor = list.firstIndex { $0 === (lift == nil ? under : over) } ?? list.count - 1
            list.insert(view, at: lift == nil ? anchor : anchor + 1)
        }
        for (index, view) in list.enumerated() { ranks[ObjectIdentifier(view)] = index }
    }
}

final class AshaSidebarEdge: NSView {
    var onDrag: ((CGFloat) -> Void)?
    override init(frame: NSRect) { super.init(frame: frame); translatesAutoresizingMaskIntoConstraints = false }
    required init?(coder: NSCoder) { fatalError() }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .resizeLeftRight) }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) { if event.clickCount == 2 { onDrag?(.nan) } }
    override func mouseDragged(with event: NSEvent) {
        guard let superview else { return }
        onDrag?(superview.convert(event.locationInWindow, from: nil).x)
    }
}

// Asha Control sees the page in front, on either engine.
extension BrowserWindowController: AshaControlHost {
    var controlURL: URL? {
        guard !isPrivate, activeTab != nil, webView != nil || blinkView != nil, let url = webView?.url ?? blinkView?.currentURL, ["http", "https"].contains(url.scheme ?? "") else { return nil }
        return url
    }
    var controlView: WKWebView? { webView }
    var controlIsBlink: Bool { webView == nil && blinkView != nil }
    func controlFocusPage() { focusPage() }
    func controlOpen(_ url: URL) { navigate(to: url) }
    func controlAskPigeon(_ words: String) {
        if !sidebarVisible, !Self.chatInPlayer { setSidebarVisible(true, animated: true) }
        if !chatWanted { showChat(true) }
        chatPanel?.draft(words)
    }
    func controlRun(_ body: String, inPage: Bool, completion: @escaping (Any?, String?) -> Void) {
        if let webView {
            webView.callAsyncJavaScript(body, arguments: [:], in: nil, in: inPage ? .page : AshaControl.world) { result in
                switch result {
                case let .success(value): completion(value, nil)
                case let .failure(error):
                    let words = (error as NSError).userInfo["WKJavaScriptExceptionMessage"] as? String
                    completion(nil, words ?? error.localizedDescription)
                }
            }
        } else if let blinkView {
            blinkView.evaluateJavaScript("(async () => {\n" + body + "\n})()") { json in
                let object = json.flatMap { try? JSONSerialization.jsonObject(with: Data($0.utf8), options: [.fragmentsAllowed]) } as? [String: Any]
                if let error = object?["error"] as? String { completion(nil, error) } else { completion(object?["ok"], object == nil ? "" : nil) }
            }
        } else { completion(nil, "") }
    }
    @objc func toggleControl() {
        guard !isPrivate else { return NSSound.beep() }
        controlDesk.toggle()
    }
}

// What extensions may see and do in a window.
extension BrowserWindowController: AshaExtensionHost {
    var extensionWindow: NSWindow? { window }
    // The puzzle button, or the top of the page while the bar is away.
    var extensionAnchor: NSView? { extensionsButton.isHiddenOrHasHiddenAncestor || extensionsButton.window == nil ? window?.contentView : extensionsButton }
    func extensionShowPanel(_ show: Bool) {
        if show { extensionPanel.isHidden = false } else {
            if extensionPanel.owner == AshaControl.owner { controlDesk.closed() }
            extensionPanel.clear()
        }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.24
            context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            extensionWidth.animator().constant = show ? AshaExtensionPanel.width : 0
        } completionHandler: { [weak self] in
            guard let self else { return }
            if self.extensionPanel.owner == nil { self.extensionPanel.isHidden = true }
            self.fitPlayer()
        }
        if !show { focusPage() }
    }
    var extensionTabs: [AshaExtensionTabInfo] {
        tabs.map { AshaExtensionTabInfo(id: $0.id, url: $0.url, title: $0.title, loading: extensionView(of: $0.id)?.isLoading ?? false) }
    }
    var extensionActiveTab: UUID? { activeTabID }
    func extensionView(of tab: UUID) -> WKWebView? { tab == activeTabID ? webView : tabs.first { $0.id == tab }?.parked }
    func extensionOpen(_ url: URL?, active: Bool) -> UUID? {
        let known = Set(tabs.map(\.id))
        if let url { active ? openInNewTab(url) : openLinkInNewTab(url, inBackground: true) } else { openNewTab() }
        return tabs.first { !known.contains($0.id) }?.id
    }
    func extensionLoad(_ url: URL, in tab: UUID) {
        if tab == activeTabID { navigate(to: url) } else { extensionView(of: tab)?.load(URLRequest(url: url)) }
    }
    func extensionSelect(_ tab: UUID) { selectTab(tab) }
    func extensionClose(_ tab: UUID) { closeTab(tab) }
}
