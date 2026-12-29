import AppKit

// A space holds its own tabs, folders and theme; one shows at a time. The tabs of
// the others stay as they were left, as tabs in the background do.
struct AshaSpace: Equatable {
    let id: UUID
    var name: String
    var icon: String
    var theme: String?

    static let icons = ["house", "briefcase", "graduationcap", "gamecontroller", "music.note", "bolt", "moon.stars", "leaf", "heart", "terminal", "airplane", "flame"]

    static func iconName(_ icon: String) -> String {
        switch icon {
        case "house": return ashaText("House")
        case "briefcase": return ashaText("Briefcase")
        case "graduationcap": return ashaText("Graduation Cap")
        case "gamecontroller": return ashaText("Game Controller")
        case "music.note": return ashaText("Music Note")
        case "bolt": return ashaText("Lightning")
        case "moon.stars": return ashaText("Moon")
        case "leaf": return ashaText("Leaf")
        case "heart": return ashaText("Heart")
        case "terminal": return ashaText("Terminal")
        case "airplane": return ashaText("Airplane")
        case "flame": return ashaText("Flame")
        default: return icon
        }
    }

    // The first icon no other space has.
    static func freshIcon(besides spaces: [AshaSpace]) -> String {
        icons.first { icon in !spaces.contains { $0.icon == icon } } ?? icons[spaces.count % icons.count]
    }
}

// The row of spaces under the tabs. A two-finger swipe over the sidebar turns to the
// next one. It appears with the second space.
final class AshaSpaceBar: NSView {
    var onSelect: ((UUID) -> Void)?
    var onMenu: ((UUID, NSView) -> Void)?
    var onAdd: (() -> Void)?
    var onSwipe: ((Int) -> Void)?
    var onMod: ((String) -> Void)?

    private let row = NSStackView()
    private var ids: [UUID] = []
    private var monitor: Any?
    private var travel = CGPoint.zero
    private var turned = false

    override init(frame: NSRect) {
        super.init(frame: frame)
        translatesAutoresizingMaskIntoConstraints = false
        row.orientation = .horizontal
        row.alignment = .centerY
        row.spacing = 2
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        NSLayoutConstraint.activate([
            row.centerXAnchor.constraint(equalTo: centerXAnchor),
            row.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
    }

    required init?(coder: NSCoder) { fatalError() }
    deinit { stopWatching() }

    func show(_ spaces: [AshaSpace], current: UUID?, mods: [AshaModCommand] = [], palette: AshaPalette, width: CGFloat) {
        ids = spaces.map(\.id)
        for view in row.arrangedSubviews {
            row.removeArrangedSubview(view)
            view.removeFromSuperview()
        }
        // Many spaces share the width; past that the menu and the swipe still reach them.
        let side = max(14, min(26, (width - 20) / CGFloat(spaces.count + mods.count + 1) - 2))
        for space in spaces {
            let button = AshaSpaceButton(symbol: space.icon, title: space.name, side: side)
            let on = space.id == current
            button.contentTintColor = on ? palette.accent : palette.secondary
            button.alphaValue = on ? 1 : 0.6
            button.layer?.backgroundColor = on ? palette.accent.withAlphaComponent(0.14).cgColor : nil
            button.onPress = { [weak self] in self?.onSelect?(space.id) }
            button.onMenu = { [weak self] in self?.onMenu?(space.id, $0) }
            button.setAccessibilityValue(on ? 1 : 0)
            row.addArrangedSubview(button)
        }
        // Buttons the mods added sit in the same row, before the spaces.
        for (index, mod) in mods.enumerated() {
            let button = AshaSpaceButton(symbol: mod.symbol, title: mod.title, side: side)
            button.contentTintColor = palette.text
            button.alphaValue = 0.8
            button.onPress = { [weak self] in self?.onMod?(mod.id) }
            row.insertArrangedSubview(button, at: index)
            if index == mods.count - 1, !spaces.isEmpty { row.setCustomSpacing(12, after: button) }
        }
        guard !spaces.isEmpty else { return }
        let add = AshaSpaceButton(symbol: "plus", title: ashaText("New Space…"), side: side)
        add.contentTintColor = palette.secondary
        add.alphaValue = 0.6
        add.onPress = { [weak self] in self?.onAdd?() }
        row.addArrangedSubview(add)
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        stopWatching()
        guard window != nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
            self?.follow(event)
            return event
        }
    }

    private func stopWatching() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }

    private func follow(_ event: NSEvent) {
        guard event.phase != [], !isHiddenOrHasHiddenAncestor, ids.count > 1, let sidebar = superview, event.window === window else { return }
        if event.phase.contains(.began) { travel = .zero; turned = false }
        guard !turned, sidebar.bounds.contains(sidebar.convert(event.locationInWindow, from: nil)) else { return }
        let sign: CGFloat = event.isDirectionInvertedFromDevice ? 1 : -1
        travel.x += event.scrollingDeltaX * sign
        travel.y += event.scrollingDeltaY
        guard abs(travel.x) > 50, abs(travel.x) > abs(travel.y) * 1.5 else { return }
        turned = true
        onSwipe?(travel.x < 0 ? 1 : -1)
    }
}

private final class AshaSpaceButton: NSButton {
    var onPress: (() -> Void)?
    var onMenu: ((NSView) -> Void)?

    init(symbol: String, title: String, side: CGFloat) {
        super.init(frame: .zero)
        self.title = ""
        image = NSImage(systemSymbolName: symbol, accessibilityDescription: title) ?? NSImage(systemSymbolName: "circle", accessibilityDescription: title)
        symbolConfiguration = NSImage.SymbolConfiguration(pointSize: side < 20 ? 10 : 12, weight: .semibold)
        isBordered = false
        imagePosition = .imageOnly
        imageScaling = .scaleNone
        toolTip = title
        setAccessibilityLabel(title)
        wantsLayer = true
        layer?.cornerRadius = 7
        layer?.cornerCurve = .continuous
        translatesAutoresizingMaskIntoConstraints = false
        target = self
        action = #selector(pressed)
        NSLayoutConstraint.activate([widthAnchor.constraint(equalToConstant: side), heightAnchor.constraint(equalToConstant: side)])
    }

    required init?(coder: NSCoder) { fatalError() }
    // A button's frame is larger than the size it is given, by margins of its own that
    // differ by side, and the highlight fills the frame. Here the two are the same.
    override func alignmentRect(forFrame frame: NSRect) -> NSRect { frame }
    override func frame(forAlignmentRect alignmentRect: NSRect) -> NSRect { alignmentRect }
    @objc private func pressed() { onPress?() }
    override func rightMouseDown(with event: NSEvent) { onMenu?(self) }
}
