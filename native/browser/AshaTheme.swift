import UniformTypeIdentifiers
import AppKit

struct AshaPalette {
    let background: NSColor
    let surface: NSColor
    let text: NSColor
    let secondary: NSColor
    let accent: NSColor
    let warning: NSColor
    let line: NSColor
}

// Tint only the material, not its content. A normal translucent color layer
// keeps the system blur live without lowering text/control opacity.
private final class AshaTintLayer: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

class AshaGlassView: NSVisualEffectView {
    private let tint = AshaTintLayer()
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        tint.frame = bounds
        tint.autoresizingMask = [.width, .height]
        tint.wantsLayer = true
        tint.setAccessibilityElement(false)
        addSubview(tint)
    }
    required init?(coder: NSCoder) { fatalError() }
    func applyTint(_ color: NSColor, opacity: CGFloat) {
        state = .active
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor
        // Respect the user's system accessibility setting without changing it.
        let alpha: CGFloat = NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency ? 1 : opacity
        tint.layer?.backgroundColor = color.withAlphaComponent(alpha).cgColor
    }
}

extension NSColor {
    convenience init(ashaHex: UInt32) {
        self.init(srgbRed: CGFloat((ashaHex >> 16) & 255) / 255, green: CGFloat((ashaHex >> 8) & 255) / 255, blue: CGFloat(ashaHex & 255) / 255, alpha: 1)
    }
    var ashaRGB: UInt32? {
        guard let rgb = usingColorSpace(.sRGB) else { return nil }
        let r = UInt32((max(0, min(1, rgb.redComponent)) * 255).rounded())
        let g = UInt32((max(0, min(1, rgb.greenComponent)) * 255).rounded())
        let b = UInt32((max(0, min(1, rgb.blueComponent)) * 255).rounded())
        return (r << 16) | (g << 8) | b
    }
}

enum AshaTheme: String, CaseIterable {
    case nature, minimalist, fisherman, hacker, midnight, ocean, rose, graphite, sunset, riviera, gamer
    var title: String {
        switch self {
        case .nature: return "Nature 🌿"
        case .minimalist: return "Minimalist 🤍"
        case .fisherman: return "Fisherman 💎"
        case .hacker: return "Hacker 🔥"
        case .midnight: return "Midnight 🌙"
        case .ocean: return "Ocean 🌊"
        case .rose: return "Rose 🌸"
        case .graphite: return "Graphite 🪨"
        case .sunset: return "Sunset 🌅"
        case .riviera: return "Côte d’Azur 🛥️"
        case .gamer: return "Gamer 🎮"
        }
    }
    var caption: String {
        switch self {
        case .nature: return "Breathe."
        case .minimalist: return "Less is more."
        case .fisherman: return "Signature."
        case .hacker: return "Take control."
        case .midnight: return "Stay focused."
        case .ocean: return "Find your flow."
        case .rose: return "Feel inspired."
        case .graphite: return "Pure precision."
        case .sunset: return "Create freely."
        case .riviera: return "Old money. New house."
        case .gamer: return "Your neon. Your game."
        }
    }
    var isLight: Bool { [.nature, .minimalist, .ocean, .rose, .sunset, .riviera].contains(self) }
    var isDark: Bool { !isLight }
    var glassTint: NSColor {
        let p = palette
        return p.background.blended(withFraction: self == .gamer ? 0.2 : 0.12, of: p.accent) ?? p.background
    }
    var palette: AshaPalette { palette(neon: AshaThemeStore.shared.neonRGB) }
    func palette(neon: UInt32) -> AshaPalette {
        let colors: (UInt32, UInt32, UInt32, UInt32, UInt32)
        switch self {
        case .nature: colors = (0xE8F0E5, 0xD8E5D3, 0x355840, 0x527759, 0x73986D)
        case .minimalist: colors = (0xF5F5F2, 0xE7E7E2, 0x353738, 0x686C6E, 0x696F72)
        case .fisherman: colors = (0x0F1726, 0x172740, 0xE2EDFF, 0x9EC5FF, 0x337BE7)
        case .hacker: colors = (0x09120F, 0x102D21, 0xA5F2C9, 0x6ADFA4, 0x36D989)
        case .midnight: colors = (0x171727, 0x24243D, 0xE2DFFA, 0xB8B5E9, 0x8179D2)
        case .ocean: colors = (0xDCEFF3, 0xC5E4ED, 0x245D71, 0x366F84, 0x438DA5)
        case .rose: colors = (0xF9E8EE, 0xF0D3DF, 0x82415C, 0x9F5470, 0xB9688A)
        case .graphite: colors = (0x26292D, 0x34383E, 0xE2E3E5, 0xB3BAC3, 0x98A2AF)
        case .sunset: colors = (0xFFF0DF, 0xFFE0BF, 0x8D4826, 0xA45A32, 0xD3763E)
        // Côte d'Azur: linen, champagne sand, navy blazer, Riviera sea, yacht-brass gold.
        case .riviera: colors = (0xF7F1E3, 0xEADFC8, 0x0E2A47, 0x2F6E8E, 0xA67C2E)
        case .gamer: colors = (0x070A12, 0x111827, 0xE4EEFF, 0xA8B7D1, neon)
        }
        let accent = NSColor(ashaHex: colors.4)
        return AshaPalette(background: NSColor(ashaHex: colors.0), surface: NSColor(ashaHex: colors.1), text: NSColor(ashaHex: colors.2), secondary: NSColor(ashaHex: colors.3), accent: accent, warning: NSColor(ashaHex: isLight ? 0xA5511B : 0xFFB76B), line: accent.withAlphaComponent(self == .gamer ? 0.7 : 0.24))
    }
}

final class AshaThemeStore {
    static let shared = AshaThemeStore()
    static let changed = Notification.Name("AshaThemeChanged")
    static let chromeModeChanged = Notification.Name("AshaChromeModeChanged")
    static let pageOpacityChanged = Notification.Name("AshaPageOpacityChanged")
    static let pageOpacityRange = 0.6...1.0
    private let defaults: UserDefaults
    private(set) var selected: AshaTheme
    private(set) var neonRGB: UInt32
    private(set) var chromeUsesWebView: Bool
    // Below 1 the theme's glass shows through every page, text included.
    private(set) var pageOpacity: Double
    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let saved = defaults.string(forKey: "asha-browser-theme").flatMap(AshaTheme.init(rawValue:))
        if saved == nil, defaults.object(forKey: Self.followKey) == nil, defaults.object(forKey: Self.unchosenKey) == nil {
            // Someone already using Asha without ever picking a theme keeps the one they see.
            let isNew = !defaults.bool(forKey: "asha-letters-welcome-seen") && !defaults.bool(forKey: "asha-mac-tutorial-seen")
            defaults.set(isNew, forKey: Self.unchosenKey)
        }
        selected = defaults.bool(forKey: Self.unchosenKey) ? Self.standard : saved ?? .fisherman
        let value = defaults.object(forKey: "asha-gamer-neon") as? NSNumber
        neonRGB = value.flatMap { $0.int64Value >= 0 && $0.int64Value <= 0xFFFFFF ? $0.uint32Value : nil } ?? 0x00E5FF
        chromeUsesWebView = defaults.bool(forKey: "asha-browser-chrome-webview")
        let opacity = defaults.object(forKey: "asha-page-opacity") as? Double ?? 1
        pageOpacity = min(max(opacity, Self.pageOpacityRange.lowerBound), Self.pageOpacityRange.upperBound)
    }
    func setPageOpacity(_ value: Double) {
        let clamped = (min(max(value, Self.pageOpacityRange.lowerBound), Self.pageOpacityRange.upperBound) * 100).rounded() / 100
        guard clamped != pageOpacity else { return }
        pageOpacity = clamped; defaults.set(clamped, forKey: "asha-page-opacity")
        NotificationCenter.default.post(name: Self.pageOpacityChanged, object: self)
    }
    func select(_ theme: AshaTheme) {
        defaults.set(false, forKey: Self.unchosenKey)
        // The chosen theme is also the one for its kind when Asha follows macOS.
        defaults.set(theme.rawValue, forKey: theme.isDark ? Self.darkKey : Self.lightKey)
        show(theme)
    }

    private func show(_ theme: AshaTheme) {
        guard selected != theme else { return }
        selected = theme; defaults.set(theme.rawValue, forKey: "asha-browser-theme")
        NotificationCenter.default.post(name: Self.changed, object: self)
    }

    // Following macOS: a light theme in Light mode, a dark one in Dark mode,
    // each the last of its kind the user chose.
    private static let followKey = "asha-theme-follows-macos", lightKey = "asha-theme-light", darkKey = "asha-theme-dark"
    // Until the user picks a theme: Minimalist, or Fisherman while macOS is dark.
    private static let unchosenKey = "asha-theme-unchosen"
    private static var standard: AshaTheme { systemIsDark ? .fisherman : .minimalist }
    var followsSystem: Bool { defaults.bool(forKey: Self.followKey) || defaults.bool(forKey: Self.unchosenKey) }
    func setFollowsSystem(_ on: Bool) {
        defaults.set(false, forKey: Self.unchosenKey)
        defaults.set(on, forKey: Self.followKey)
        if on { defaults.set(selected.rawValue, forKey: selected.isDark ? Self.darkKey : Self.lightKey); matchSystem() }
    }
    static var systemIsDark: Bool { UserDefaults.standard.string(forKey: "AppleInterfaceStyle") == "Dark" }
    func matchSystem() {
        guard followsSystem else { return }
        if defaults.bool(forKey: Self.unchosenKey) { show(Self.standard); return }
        let dark = Self.systemIsDark
        let saved = defaults.string(forKey: dark ? Self.darkKey : Self.lightKey).flatMap(AshaTheme.init(rawValue:))
        show(saved.flatMap { $0.isDark == dark ? $0 : nil } ?? Self.standard)
    }
    func watchSystem() {
        matchSystem()
        DistributedNotificationCenter.default().addObserver(forName: Notification.Name("AppleInterfaceThemeChangedNotification"), object: nil, queue: .main) { [weak self] _ in
            // The new value is in place a moment after the notice.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { self?.matchSystem() }
        }
    }
    func setChromeUsesWebView(_ enabled: Bool) {
        guard chromeUsesWebView != enabled else { return }
        chromeUsesWebView = enabled; defaults.set(enabled, forKey: "asha-browser-chrome-webview")
        NotificationCenter.default.post(name: Self.chromeModeChanged, object: self)
    }
    func setNeon(_ color: NSColor) {
        guard let value = color.ashaRGB, value != neonRGB else { return }
        neonRGB = value; defaults.set(value, forKey: "asha-gamer-neon")
        NotificationCenter.default.post(name: Self.changed, object: self)
    }
}

private final class ThemeCard: NSButton {
    let theme: AshaTheme
    init(_ theme: AshaTheme, target: AnyObject, action: Selector) {
        self.theme = theme
        super.init(frame: .zero)
        self.target = target; self.action = action
        title = theme.title; isBordered = false
        translatesAutoresizingMaskIntoConstraints = false
        setAccessibilityLabel(theme.title + " · " + theme.caption)
        heightAnchor.constraint(equalToConstant: 114).isActive = true
        widthAnchor.constraint(equalToConstant: 222).isActive = true
    }
    required init?(coder: NSCoder) { fatalError() }
    override func draw(_ dirtyRect: NSRect) {
        let p = theme.palette
        p.background.setFill(); NSBezierPath(roundedRect: bounds.insetBy(dx: 2, dy: 2), xRadius: 14, yRadius: 14).fill()
        p.accent.withAlphaComponent(0.7).setFill()
        NSBezierPath(roundedRect: NSRect(x: 17, y: 73, width: bounds.width - 34, height: 22), xRadius: 6, yRadius: 6).fill()
        p.text.withAlphaComponent(0.85).setFill()
        NSBezierPath(roundedRect: NSRect(x: 26, y: 82, width: 112, height: 4), xRadius: 2, yRadius: 2).fill()
        (theme.title as NSString).draw(at: NSPoint(x: 17, y: 43), withAttributes: [.font: NSFont.systemFont(ofSize: 16, weight: .semibold), .foregroundColor: p.text])
        (theme.caption as NSString).draw(at: NSPoint(x: 17, y: 20), withAttributes: [.font: NSFont.systemFont(ofSize: 12), .foregroundColor: p.secondary])
        if AshaThemeStore.shared.selected == theme {
            p.accent.setStroke(); let border = NSBezierPath(roundedRect: bounds.insetBy(dx: 2, dy: 2), xRadius: 14, yRadius: 14)
            border.lineWidth = 2; border.stroke()
        }
    }
}

struct AshaSettingsActions {
    let sidebarVisible: () -> Bool
    let setSidebarVisible: (Bool) -> Void
    let inset: () -> CGFloat
    let setInset: (CGFloat) -> Void
    let resetInset: () -> Void
    let showPasswords: () -> Void
    let clearSiteData: () -> Void
    let setFastFullscreen: (Bool) -> Void
}

private final class SettingsDocumentView: NSView {
    override var isFlipped: Bool { true }
}

private final class SettingsCategoryRow: NSButton {
    init(title: String, symbol: String, target: AnyObject, action: Selector) {
        super.init(frame: .zero)
        self.title = title
        self.target = target; self.action = action
        isBordered = false; alignment = .left
        // Every symbol in a box of the same width, so the titles line up. The box starts
        // with the row's own left margin: the highlight begins where the button does.
        let margin: CGFloat = 9
        let configured = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 13, weight: .medium))
        if let configured {
            let box = NSImage(size: NSSize(width: margin + 20, height: max(configured.size.height, 16)), flipped: false) { rect in
                configured.draw(in: NSRect(x: margin + (rect.width - margin - configured.size.width) / 2, y: (rect.height - configured.size.height) / 2,
                                           width: configured.size.width, height: configured.size.height))
                return true
            }
            box.isTemplate = true
            image = box
        }
        imagePosition = .imageLeading; imageHugsTitle = true
        font = .systemFont(ofSize: 13, weight: .medium)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true; layer?.cornerRadius = 9; layer?.cornerCurve = .continuous
        heightAnchor.constraint(equalToConstant: 34).isActive = true
        widthAnchor.constraint(equalToConstant: 196).isActive = true
    }
    required init?(coder: NSCoder) { fatalError() }
    // A button's frame is larger than the size it is given, by margins of its own that
    // differ by side, and the highlight fills the frame. Here the two are the same.
    override func alignmentRect(forFrame frame: NSRect) -> NSRect { frame }
    override func frame(forAlignmentRect alignmentRect: NSRect) -> NSRect { alignmentRect }
    func apply(selected: Bool, palette: AshaPalette) {
        layer?.backgroundColor = selected ? palette.accent.withAlphaComponent(0.14).cgColor : NSColor.clear.cgColor
        contentTintColor = selected ? palette.accent : palette.secondary
        setAccessibilityValue(selected ? ashaText("Selected") : "")
    }
}

final class AshaSettingsWindow: NSWindowController {
    private enum Category { case general, privacy, themes }
    private var category = Category.general
    private let actions: AshaSettingsActions
    private var cards: [ThemeCard] = []
    private let neon = NSColorWell()
    private let neonLabel = NSTextField(labelWithString: "")
    private let sidebarSwitch = NSSwitch()
    private let addressSidebarSwitch = NSSwitch()
    private let windowButtonsSwitch = NSSwitch()
    private let insetStepper = NSStepper()
    private let insetLabel = NSTextField(labelWithString: "")
    private let restoreSwitch = NSSwitch()
    private let blockingSwitch = NSSwitch()
    private let translateTarget = NSPopUpButton()
    private let languagePicker = NSPopUpButton()
    private let fastFullscreenSwitch = NSSwitch()
    private let pipButtonSwitch = NSSwitch()
    private let keySoundSwitch = NSSwitch()
    private let defaultBrowserButton = NSButton(title: ashaText("Make Default"), target: nil, action: nil)
    private let defaultBrowserLabel = NSTextField(labelWithString: "")
    private let playerSwitch = NSSwitch()
    private let oneTrackSwitch = NSSwitch()
    private let keySoundPicker = NSPopUpButton(frame: .zero, pullsDown: false)
    private let keySoundVolume = NSSlider(value: 0.6, minValue: 0, maxValue: 1, target: nil, action: nil)
    private let pipTabSwitch = NSSwitch()
    private let webViewSwitch = NSSwitch()
    private let followSwitch = NSSwitch()
    private let downloadsSwitch = NSSwitch()
    private let wakeSwitch = NSSwitch()
    private let phoneSwitch = NSSwitch()
    private let agentSwitch = NSSwitch()
    private let enginePicker = NSPopUpButton(frame: .zero, pullsDown: false)
    private let opacitySlider = NSSlider(value: 1, minValue: AshaThemeStore.pageOpacityRange.lowerBound, maxValue: AshaThemeStore.pageOpacityRange.upperBound, target: nil, action: nil)
    private let opacityLabel = NSTextField(labelWithString: "")
    private let agentStatus = NSTextField(wrappingLabelWithString: "")
    private let undoStyleButton = NSButton(title: "", target: nil, action: nil)
    private let undoShortcutsButton = NSButton(title: "", target: nil, action: nil)
    private let shortcutsStatus = NSTextField(wrappingLabelWithString: "")
    private let designPicker = NSPopUpButton(frame: .zero, pullsDown: false)
    private let deleteDesignButton = NSButton(title: "", target: nil, action: nil)
    private let imageStatus = NSTextField(wrappingLabelWithString: "")
    private var imageStatusShowsDownload = false
    private let scroll = NSScrollView()
    private let paneHost = SettingsDocumentView()
    private var generalPane: NSView?
    private var privacyPane: NSView?
    private var privacyRow: SettingsCategoryRow?
    private let levelPicker = NSSegmentedControl(labels: [ashaText("Standard"), ashaText("Strict"), ashaText("Maximum")], trackingMode: .selectOne, target: nil, action: nil)
    private let levelNote = NSTextField(wrappingLabelWithString: "")
    private let detailsButton = NSButton(title: ashaText("Detailed Settings"), target: nil, action: nil)
    private let details = NSStackView()
    private var switches: [(NSSwitch, WritableKeyPath<AshaPrivacySettings, Bool>)] = []
    private let proxyHostField = NSTextField()
    private let proxyPortField = NSTextField()
    private let keepSitesField = NSTextField()
    private var themesPane: NSView?
    private var generalRow: SettingsCategoryRow?
    private var themesRow: SettingsCategoryRow?

    init(actions: AshaSettingsActions) {
        self.actions = actions
        // Tall enough to show every setting without scrolling where the screen allows it.
        let height = min(860, (NSScreen.main?.visibleFrame.height ?? 860) - 24)
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 954, height: height), styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false)
        panel.title = ashaText("Settings"); panel.isReleasedWhenClosed = false
        panel.titlebarAppearsTransparent = true
        let glass = AshaGlassView()
        glass.material = .popover; glass.blendingMode = .behindWindow
        panel.contentView = glass; panel.isOpaque = false
        super.init(window: panel)

        let general = SettingsCategoryRow(title: ashaText("General"), symbol: "slider.horizontal.3", target: self, action: #selector(showGeneral))
        let privacy = SettingsCategoryRow(title: ashaText("Privacy"), symbol: "hand.raised", target: self, action: #selector(showPrivacy))
        let themes = SettingsCategoryRow(title: ashaText("Themes"), symbol: "paintpalette", target: self, action: #selector(showThemes))
        generalRow = general; themesRow = themes; privacyRow = privacy
        let categories = NSStackView(views: [general, privacy, themes])
        categories.orientation = .vertical; categories.alignment = .leading; categories.spacing = 4
        categories.translatesAutoresizingMaskIntoConstraints = false

        scroll.drawsBackground = false; scroll.hasVerticalScroller = true; scroll.autohidesScrollers = true
        scroll.translatesAutoresizingMaskIntoConstraints = false
        paneHost.translatesAutoresizingMaskIntoConstraints = false
        scroll.documentView = paneHost
        let content = panel.contentView!
        content.addSubview(categories); content.addSubview(scroll)
        NSLayoutConstraint.activate([
            categories.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 12),
            categories.topAnchor.constraint(equalTo: content.topAnchor, constant: 46),
            scroll.leadingAnchor.constraint(equalTo: categories.trailingAnchor, constant: 8),
            scroll.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            scroll.topAnchor.constraint(equalTo: content.topAnchor),
            scroll.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            paneHost.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor)
        ])
        generalPane = makeGeneralPane()
        themesPane = makeThemesPane()
        privacyPane = makePrivacyPane()
        show(.general)
        NotificationCenter.default.addObserver(self, selector: #selector(refresh), name: AshaThemeStore.changed, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(refresh), name: AshaPrivacyStore.changed, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(refresh), name: AshaThemeStore.chromeModeChanged, object: nil)
        refresh(); panel.center()
    }
    required init?(coder: NSCoder) { fatalError() }

    private func pane(_ title: String) -> NSStackView {
        let stack = NSStackView(); stack.orientation = .vertical; stack.alignment = .leading; stack.spacing = 12
        stack.translatesAutoresizingMaskIntoConstraints = false
        let heading = NSTextField(labelWithString: title)
        heading.font = .systemFont(ofSize: 23, weight: .bold); stack.addArrangedSubview(heading)
        return stack
    }

    private func settingRow(_ title: String, detail: String? = nil, controls: [NSView]) -> NSView {
        let labels = NSStackView(); labels.orientation = .vertical; labels.alignment = .leading; labels.spacing = 3
        labels.addArrangedSubview(NSTextField(labelWithString: title))
        // Controls keep their full size; the explanation wraps in what is left.
        for control in controls { control.setContentCompressionResistancePriority(.required, for: .horizontal) }
        let controlsWidth = controls.reduce(CGFloat(0)) { $0 + $1.fittingSize.width + 10 }
        if let detail {
            let note = NSTextField(wrappingLabelWithString: detail)
            note.font = .systemFont(ofSize: 12); note.textColor = .secondaryLabelColor
            let width = min(500, 686 - controlsWidth - 30)
            note.preferredMaxLayoutWidth = width
            note.widthAnchor.constraint(equalToConstant: width).isActive = true
            labels.addArrangedSubview(note)
        }
        let spacer = NSView(); spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let row = NSStackView(views: [labels, spacer] + controls); row.orientation = .horizontal; row.spacing = 10
        row.alignment = detail == nil ? .centerY : .top
        row.widthAnchor.constraint(equalToConstant: 686).isActive = true
        return row
    }

    private func makeGeneralPane() -> NSView {
        let stack = pane(ashaText("General"))
        languagePicker.addItems(withTitles: AshaLanguage.allCases.map(\.name))
        languagePicker.target = self; languagePicker.action = #selector(changeLanguage(_:))
        languagePicker.setAccessibilityLabel(ashaText("Language"))
        stack.addArrangedSubview(settingRow(ashaText("Language"), controls: [languagePicker]))
        if AshaBlinkEngine.isAvailable {
            enginePicker.addItems(withTitles: AshaEngine.allCases.map(\.title))
            enginePicker.target = self; enginePicker.action = #selector(changeEngine(_:))
            enginePicker.setAccessibilityLabel(ashaText("Engine"))
            stack.addArrangedSubview(settingRow(ashaText("Engine"), detail: ashaText("WebKit is made for the Mac and uses the least memory. Blink is Chromium, like Google Chrome, for sites that work only there. Switching carries your cookies across, so sites stay signed in; open tabs reload in the new engine. Sites with protected music or video, such as SoundCloud and Netflix, and private windows always use WebKit."), controls: [enginePicker]))
        }
        sidebarSwitch.target = self; sidebarSwitch.action = #selector(changeSidebar(_:))
        sidebarSwitch.setAccessibilityLabel(ashaText("Show Tab Sidebar"))
        stack.addArrangedSubview(settingRow(ashaText("Show Tab Sidebar"), controls: [sidebarSwitch]))
        addressSidebarSwitch.target = self; addressSidebarSwitch.action = #selector(changeAddressSidebar(_:))
        addressSidebarSwitch.setAccessibilityLabel(ashaText("Address in the Sidebar"))
        stack.addArrangedSubview(settingRow(ashaText("Address in the Sidebar"), detail: ashaText("The address shows at the top of the sidebar as steps, one per line, and each step opens its level. Command-L or a click beside the steps opens the field for typing, and Command-E hides the sidebar together with the bar."), controls: [addressSidebarSwitch]))
        windowButtonsSwitch.target = self; windowButtonsSwitch.action = #selector(changeWindowButtons(_:))
        windowButtonsSwitch.setAccessibilityLabel(ashaText("Window Buttons on Hover"))
        stack.addArrangedSubview(settingRow(ashaText("Window Buttons on Hover"), detail: ashaText("Close, minimize and full screen stay hidden until the pointer is over their corner."), controls: [windowButtonsSwitch]))
        NotificationCenter.default.addObserver(self, selector: #selector(interfaceFlagsChanged), name: AshaFlags.changed, object: nil)
        downloadsSwitch.target = self; downloadsSwitch.action = #selector(changeDownloads(_:))
        downloadsSwitch.setAccessibilityLabel(ashaText("Save Downloads to the User Folder"))
        wakeSwitch.target = self; wakeSwitch.action = #selector(changeWake(_:))
        wakeSwitch.setAccessibilityLabel(ashaText("Listen for “Asha”"))
        stack.addArrangedSubview(settingRow(ashaText("Listen for “Asha”"), detail: ashaText("Say “Asha” to start voice mode without a key. The microphone stays on while Asha is open; recognition runs on this Mac and nothing is sent anywhere until you speak to the chat."), controls: [wakeSwitch]))
        phoneSwitch.target = self; phoneSwitch.action = #selector(changePhone(_:))
        phoneSwitch.setAccessibilityLabel(ashaText("Sync with iPhone"))
        stack.addArrangedSubview(settingRow(ashaText("Sync with iPhone"), detail: ashaText("Chats, notes, documents and memory move to iCloud Drive › Asha, and Asha for iPhone opens that folder. Messages you write on the iPhone are answered by the chat on this Mac while Asha is open. Nothing goes through other servers."), controls: [phoneSwitch]))
        stack.addArrangedSubview(settingRow(ashaText("Bookmarks, History and Passwords"), detail: ashaText("Your iPhone and this Mac pass them straight to each other over your Wi-Fi, encrypted, with no account and no server. Passwords go only when you ask on the iPhone, after Face ID."), controls: [AshaPairButton()]))
        let userFolder = NSButton(title: ashaText("Open User Folder"), target: self, action: #selector(openUserFolder))
        stack.addArrangedSubview(settingRow(ashaText("Save Downloads to the User Folder"), detail: ashaText("Files land in ~/Asha/Downloads, where the chat can read them at once. Move them anywhere from there, or ask the chat to."), controls: [userFolder, downloadsSwitch]))
        insetStepper.minValue = 4; insetStepper.maxValue = 14; insetStepper.increment = 1
        insetStepper.target = self; insetStepper.action = #selector(changeInset(_:))
        insetStepper.setAccessibilityLabel(ashaText("Address Bar Inset"))
        let reset = NSButton(title: ashaText("Reset"), target: self, action: #selector(resetInset))
        stack.addArrangedSubview(settingRow(ashaText("Address Bar Inset"), controls: [insetLabel, insetStepper, reset]))
        blockingSwitch.target = self; blockingSwitch.action = #selector(changeBlocking(_:))
        blockingSwitch.setAccessibilityLabel(ashaText("Block Ads and Trackers"))
        stack.addArrangedSubview(settingRow(ashaText("Block Ads and Trackers"), detail: ashaText("EasyList and EasyPrivacy rules run inside WebKit. To turn blocking off for one site, use the shield in the address bar."), controls: [blockingSwitch]))
        translateTarget.addItems(withTitles: AshaTranslationText.targets.map(\.name))
        translateTarget.target = self; translateTarget.action = #selector(changeTranslateTarget(_:))
        translateTarget.setAccessibilityLabel(ashaText("Page Translation Language"))
        stack.addArrangedSubview(settingRow(ashaText("Page Translation Language"), detail: ashaText("Translation runs on this Mac. Page text isn't sent anywhere."), controls: [translateTarget]))
        fastFullscreenSwitch.target = self; fastFullscreenSwitch.action = #selector(changeFastFullscreen(_:))
        fastFullscreenSwitch.setAccessibilityLabel(ashaText("Fast Full Screen for Video"))
        stack.addArrangedSubview(settingRow(ashaText("Fast Full Screen for Video"), detail: ashaText("YouTube videos fill the window at once, without a separate macOS space."), controls: [fastFullscreenSwitch]))
        pipButtonSwitch.target = self; pipButtonSwitch.action = #selector(changePipButton(_:))
        pipButtonSwitch.setAccessibilityLabel(ashaText("Picture in Picture Button on Videos"))
        stack.addArrangedSubview(settingRow(ashaText("Picture in Picture Button on Videos"), detail: ashaText("Point at a video to show the button at its right edge. Shift-Command-P opens or closes Picture in Picture for the current tab."), controls: [pipButtonSwitch]))
        pipTabSwitch.target = self; pipTabSwitch.action = #selector(changePipTabSwitch(_:))
        pipTabSwitch.setAccessibilityLabel(ashaText("Picture in Picture When Switching Tabs"))
        stack.addArrangedSubview(settingRow(ashaText("Picture in Picture When Switching Tabs"), detail: ashaText("A video playing with sound moves to a floating window when you leave its tab and goes back when you return."), controls: [pipTabSwitch]))
        playerSwitch.target = self; playerSwitch.action = #selector(changePlayerOnPlay(_:))
        playerSwitch.setAccessibilityLabel(ashaText("Show the Player When Music Starts"))
        stack.addArrangedSubview(settingRow(ashaText("Show the Player When Music Starts"), detail: ashaText("Music, Spotify, YouTube and any page that plays sound show up in the player on the right. Control-Command-P plays or pauses, Control-Command-arrows change tracks and volume, Control-Command-M shows or hides the player."), controls: [playerSwitch]))
        oneTrackSwitch.target = self; oneTrackSwitch.action = #selector(changeOneTrack(_:))
        oneTrackSwitch.setAccessibilityLabel(ashaText("One Track at a Time"))
        stack.addArrangedSubview(settingRow(ashaText("One Track at a Time"), detail: ashaText("When music starts in one tab, music in other tabs and windows pauses. Muted videos and silent previews don't count."), controls: [oneTrackSwitch]))
        keySoundSwitch.target = self; keySoundSwitch.action = #selector(changeKeySounds(_:))
        keySoundSwitch.setAccessibilityLabel(ashaText("Keyboard Sounds"))
        stack.addArrangedSubview(settingRow(ashaText("Keyboard Sounds"), detail: ashaText("A sound for every key you type in Asha. To add your own, drop a folder of sound files or a Mechvibes pack into the Sound Packs folder, or use Add Sound Pack. Files named space, enter, backspace or tab play for those keys."), controls: [keySoundSwitch]))
        keySoundPicker.target = self; keySoundPicker.action = #selector(changeKeySoundPack)
        keySoundPicker.setAccessibilityLabel(ashaText("Sound Pack"))
        keySoundPicker.widthAnchor.constraint(greaterThanOrEqualToConstant: 170).isActive = true
        keySoundVolume.target = self; keySoundVolume.action = #selector(changeKeySoundVolume)
        keySoundVolume.setAccessibilityLabel(ashaText("Volume"))
        keySoundVolume.widthAnchor.constraint(equalToConstant: 110).isActive = true
        let addPack = NSButton(title: ashaText("Add Sound Pack…"), target: self, action: #selector(addKeySoundPack))
        let packFolder = NSButton(title: ashaText("Show Folder"), target: self, action: #selector(showKeySoundFolder))
        let soundRow = NSStackView(views: [keySoundPicker, keySoundVolume, addPack, packFolder]); soundRow.orientation = .horizontal; soundRow.spacing = 8
        stack.addArrangedSubview(soundRow)
        NotificationCenter.default.addObserver(self, selector: #selector(keySoundsChanged), name: AshaKeyboardSounds.changed, object: nil)
        stack.addArrangedSubview(settingRow(ashaText("Shortcuts"), detail: ashaText("Every menu shortcut is a line in shortcuts.txt, such as New Tab: cmd t. Save the file and the change applies at once. Russian letters work too: cmd ы is cmd s. Every saved version is kept, so Undo goes back one at a time."), controls: []))
        let showShortcuts = NSButton(title: ashaText("Show shortcuts.txt"), target: self, action: #selector(showShortcutsFile))
        undoShortcutsButton.title = ashaText("Undo Last Change"); undoShortcutsButton.target = self; undoShortcutsButton.action = #selector(undoShortcuts)
        let resetShortcuts = NSButton(title: ashaText("Reset to Standard"), target: self, action: #selector(resetShortcuts))
        let shortcutsRow = NSStackView(views: [showShortcuts, undoShortcutsButton, resetShortcuts]); shortcutsRow.orientation = .horizontal; shortcutsRow.spacing = 8
        stack.addArrangedSubview(shortcutsRow)
        shortcutsStatus.font = .systemFont(ofSize: 12)
        shortcutsStatus.widthAnchor.constraint(lessThanOrEqualToConstant: 686).isActive = true
        stack.addArrangedSubview(shortcutsStatus)
        NotificationCenter.default.addObserver(self, selector: #selector(shortcutsChanged), name: AshaShortcuts.changed, object: nil)
        shortcutsChanged()
        defaultBrowserButton.target = self; defaultBrowserButton.action = #selector(makeDefaultBrowser)
        stack.addArrangedSubview(settingRow(ashaText("Default Browser"), detail: ashaText("Links from other apps, such as Messages, Mail and Telegram, open in Asha, each in a new tab."), controls: [defaultBrowserLabel, defaultBrowserButton]))
        restoreSwitch.target = self; restoreSwitch.action = #selector(changeRestore(_:))
        restoreSwitch.setAccessibilityLabel(ashaText("Restore Tabs on Launch"))
        stack.addArrangedSubview(settingRow(ashaText("Restore Tabs on Launch"), detail: ashaText("Open tab addresses and folders are kept on this Mac. Turning this off deletes the saved list."), controls: [restoreSwitch]))
        let importButton = NSButton(title: ashaText("Import from Another Browser…"), target: self, action: #selector(importFromBrowser))
        stack.addArrangedSubview(settingRow(ashaText("Import"), detail: ashaText("Bookmarks and history from Chrome, Helium, Brave, Edge, Arc, Firefox, Safari and others, and passwords from an exported CSV file."), controls: [importButton]))
        let passwords = NSButton(title: ashaText("Open Passwords"), target: self, action: #selector(openPasswords))
        stack.addArrangedSubview(settingRow(ashaText("Passwords"), detail: ashaText("Kept in the macOS keychain on this Mac."), controls: [passwords]))
        agentSwitch.target = self; agentSwitch.action = #selector(changeAgentAccess(_:))
        agentSwitch.setAccessibilityLabel(ashaText("Code Agents"))
        stack.addArrangedSubview(settingRow(ashaText("Code Agents"), detail: ashaText("Claude Code, Codex and other agents can open, read and use pages in Asha through MCP, with no API key. They act in your signed-in sites, so turn this on only for agents you trust. Private windows are never shared."), controls: [agentSwitch]))
        let control = NSSwitch()
        control.state = AshaAgentServer.fullControl ? .on : .off
        control.target = self; control.action = #selector(changeFullControl(_:))
        control.setAccessibilityLabel(ashaText("Full Control"))
        stack.addArrangedSubview(settingRow(ashaText("Full Control"), detail: ashaText("The chat and connected agents can also run any Command-K command, change chrome.css, run JavaScript in pages and control the player. They still ask before buying, sending, posting or deleting."), controls: [control]))
        stack.addArrangedSubview(settingRow(ashaText("Folders for the Agent"), detail: ashaText("With Full Control the chat's agent works in ~/Asha and in the folders you open here. macOS closes the rest of your home folder to it and to everything it starts."), controls: [AshaAgentFoldersButton()]))
        let copyClaude = NSButton(title: ashaText("Copy Claude Code Command"), target: self, action: #selector(copyClaudeCommand))
        let copyCodex = NSButton(title: ashaText("Copy Codex Command"), target: self, action: #selector(copyCodexCommand))
        let copyJSON = NSButton(title: ashaText("Copy MCP Settings"), target: self, action: #selector(copyAgentJSON))
        let agentButtons = NSStackView(views: [copyClaude, copyCodex, copyJSON]); agentButtons.orientation = .horizontal; agentButtons.spacing = 8
        stack.addArrangedSubview(agentButtons)
        agentStatus.font = .systemFont(ofSize: 12)
        agentStatus.textColor = .secondaryLabelColor
        agentStatus.widthAnchor.constraint(lessThanOrEqualToConstant: 686).isActive = true
        stack.addArrangedSubview(agentStatus)
        NotificationCenter.default.addObserver(self, selector: #selector(agentAccessChanged), name: AshaAgentServer.changed, object: nil)
        addChatModelRows(to: stack)
        let again = NSButton(title: ashaText("Show First Launch"), target: self, action: #selector(showFirstLaunch))
        let erase = NSButton(title: ashaText("Erase Everything…"), target: self, action: #selector(eraseProfile))
        erase.hasDestructiveAction = true
        stack.addArrangedSubview(settingRow(ashaText("Start Over"), detail: ashaText("First launch shows the pigeon's welcome again and changes none of your data. Erasing deletes sign-ins, passwords, history, bookmarks, tabs, chats and settings, and moves the User Folder to the Trash."), controls: [again, erase]))
        return stack
    }

    // The chat's models reached over HTTP. A field saves when editing ends.
    private func chatField(_ value: String, placeholder: String, secure: Bool = false, width: CGFloat, tag: Int) -> NSTextField {
        let field = secure ? NSSecureTextField() : NSTextField()
        field.stringValue = value
        field.placeholderString = placeholder
        field.setAccessibilityLabel(placeholder)
        field.cell?.sendsActionOnEndEditing = true
        field.target = self; field.action = #selector(chatFieldChanged(_:))
        field.tag = tag
        field.widthAnchor.constraint(equalToConstant: width).isActive = true
        return field
    }

    private func addChatModelRows(to stack: NSStackView) {
        let anthropic = AshaAPIProvider.anthropic, openai = AshaAPIProvider.openai, ollama = AshaAPIProvider.ollama
        stack.addArrangedSubview(settingRow("Claude API",
            detail: ashaText("For the chat in the sidebar, with a key from platform.claude.com. Each message is paid from that account. The key is kept in the macOS keychain."),
            controls: [chatField(anthropic.key, placeholder: ashaText("API key"), secure: true, width: 150, tag: 1),
                       chatField(anthropic.savedModel, placeholder: anthropic.defaultModel, width: 130, tag: 2)]))
        stack.addArrangedSubview(settingRow(ashaText("OpenAI-Compatible API"),
            detail: ashaText("OpenAI, OpenRouter, LM Studio and other services that speak the same API. The model must be able to use tools."),
            controls: [chatField(openai.address == openai.defaultAddress ? "" : openai.address, placeholder: openai.defaultAddress, width: 150, tag: 3),
                       chatField(openai.key, placeholder: ashaText("API key"), secure: true, width: 100, tag: 4),
                       chatField(openai.savedModel, placeholder: ashaText("Model"), width: 90, tag: 5)]))
        stack.addArrangedSubview(settingRow("Ollama",
            detail: ashaText("Models run on this Mac, free and offline. Install Ollama from ollama.com and download a model that can use tools, such as qwen3; the chat finds it while Ollama is open. Leave the name empty to use the first one."),
            controls: [chatField(ollama.savedModel, placeholder: ashaText("Model"), width: 130, tag: 6)]))
        let notes = NSButton(title: ashaText("Show Notes"), target: self, action: #selector(showChatNotes))
        let forget = NSButton(title: ashaText("Forget Everything…"), target: self, action: #selector(forgetChat))
        stack.addArrangedSubview(settingRow(ashaText("Chat Memory"),
            detail: ashaText("The chat keeps your past conversations to continue them, and short notes about you, such as how you write and what you work on, so it understands you better. Both stay on this Mac; the notes are a text file you can change."),
            controls: [notes, forget]))
    }

    @objc private func showChatNotes() {
        if !FileManager.default.fileExists(atPath: AshaChatNotes.file.path) { AshaChatNotes.write("") }
        NSWorkspace.shared.open(AshaChatNotes.file)
    }

    @objc private func forgetChat() {
        let alert = NSAlert()
        alert.messageText = ashaText("Forget all chats and notes?")
        alert.informativeText = ashaText("Past conversations and everything the chat has noted about you are deleted from this Mac. This can't be undone.")
        alert.addButton(withTitle: ashaText("Forget"))
        alert.addButton(withTitle: ashaText("Cancel"))
        alert.buttons.first?.hasDestructiveAction = true
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        AshaChatHistory.forget()
        AshaChatNotes.forget()
        NotificationCenter.default.post(name: AshaAPIProvider.changed, object: nil)
    }

    @objc private func chatFieldChanged(_ sender: NSTextField) {
        let value = sender.stringValue
        switch sender.tag {
        case 1: if value != AshaAPIProvider.anthropic.key { AshaAPIProvider.anthropic.key = value }
        case 2: if value != AshaAPIProvider.anthropic.savedModel { AshaAPIProvider.anthropic.model = value }
        case 3: if value != UserDefaults.standard.string(forKey: "asha-chat-openai-address") ?? "" { AshaAPIProvider.openai.address = value }
        case 4: if value != AshaAPIProvider.openai.key { AshaAPIProvider.openai.key = value }
        case 5: if value != AshaAPIProvider.openai.savedModel { AshaAPIProvider.openai.model = value }
        case 6: if value != AshaAPIProvider.ollama.savedModel { AshaAPIProvider.ollama.model = value }
        default: break
        }
    }

    private func makeThemesPane() -> NSView {
        let stack = pane(ashaText("Themes"))
        for start in stride(from: 0, to: AshaTheme.allCases.count, by: 3) {
            let row = NSStackView(); row.orientation = .horizontal; row.spacing = 10
            for theme in AshaTheme.allCases.dropFirst(start).prefix(3) {
                let card = ThemeCard(theme, target: self, action: #selector(choose(_:)))
                cards.append(card); row.addArrangedSubview(card)
            }
            stack.addArrangedSubview(row)
        }
        let row = NSStackView(); row.orientation = .horizontal; row.spacing = 12
        let label = NSTextField(labelWithString: ashaText("Gamer Neon"))
        neon.target = self; neon.action = #selector(changeNeon(_:))
        neon.setAccessibilityLabel(ashaText("Gamer Neon Color"))
        neon.widthAnchor.constraint(equalToConstant: 52).isActive = true
        row.addArrangedSubview(label); row.addArrangedSubview(neon); row.addArrangedSubview(neonLabel)
        stack.addArrangedSubview(row)
        let note = NSTextField(labelWithString: ashaText("The color is saved. Neon applies only to the Gamer theme."))
        note.font = .systemFont(ofSize: 12); stack.addArrangedSubview(note)
        followSwitch.target = self; followSwitch.action = #selector(changeFollow(_:))
        followSwitch.setAccessibilityLabel(ashaText("Match macOS Light and Dark"))
        stack.setCustomSpacing(22, after: note)
        stack.addArrangedSubview(settingRow(ashaText("Match macOS Light and Dark"), detail: ashaText("Uses the last light theme you chose in Light mode and the last dark one in Dark mode."), controls: [followSwitch]))
        opacitySlider.target = self; opacitySlider.action = #selector(changePageOpacity(_:))
        opacitySlider.setAccessibilityLabel(ashaText("Page Opacity"))
        opacitySlider.widthAnchor.constraint(equalToConstant: 150).isActive = true
        opacityLabel.alignment = .right
        opacityLabel.widthAnchor.constraint(equalToConstant: 42).isActive = true
        stack.setCustomSpacing(22, after: note)
        stack.addArrangedSubview(settingRow(ashaText("Page Opacity"), detail: ashaText("Below 100%, the theme's glass shows through every page, text and pictures included. Sites themselves don't change."), controls: [opacitySlider, opacityLabel]))

        let heading = NSTextField(labelWithString: ashaText("Interface Settings"))
        heading.font = .systemFont(ofSize: 17, weight: .semibold)
        stack.addArrangedSubview(heading)
        stack.setCustomSpacing(26, after: note)
        webViewSwitch.target = self; webViewSwitch.action = #selector(changeWebView(_:))
        webViewSwitch.setAccessibilityLabel(ashaText("WebView Interface"))
        stack.addArrangedSubview(settingRow(ashaText("WebView Interface"), detail: ashaText("The toolbar and tabs are drawn with HTML and CSS, so you can change them in chrome.css. Uses more memory than the standard interface."), controls: [webViewSwitch]))
        let open = NSButton(title: ashaText("Show chrome.css"), target: self, action: #selector(showStylesheet))
        undoStyleButton.title = ashaText("Undo Last Change"); undoStyleButton.target = self; undoStyleButton.action = #selector(undoStylesheet)
        let reset = NSButton(title: ashaText("Reset to Standard"), target: self, action: #selector(resetStylesheet))
        func buttonRow(_ views: [NSView]) -> NSStackView {
            let row = NSStackView(views: views); row.orientation = .horizontal; row.spacing = 8
            return row
        }
        stack.addArrangedSubview(settingRow("chrome.css", detail: ashaText("Every saved version of chrome.css is kept. Undo goes back one version at a time; Reset puts back the standard design and can be undone too."), controls: []))
        stack.addArrangedSubview(buttonRow([open, undoStyleButton, reset]))
        designPicker.target = self; designPicker.action = #selector(designPicked)
        designPicker.setAccessibilityLabel(ashaText("Design"))
        designPicker.widthAnchor.constraint(greaterThanOrEqualToConstant: 160).isActive = true
        let apply = NSButton(title: ashaText("Apply"), target: self, action: #selector(applyDesign))
        let save = NSButton(title: ashaText("Save Current…"), target: self, action: #selector(saveDesign))
        deleteDesignButton.title = ashaText("Delete"); deleteDesignButton.target = self; deleteDesignButton.action = #selector(deleteDesign)
        stack.addArrangedSubview(settingRow(ashaText("Designs"), detail: ashaText("Save the current chrome.css under a name and switch between designs. Applying a design replaces chrome.css; Undo brings back what was there."), controls: []))
        stack.addArrangedSubview(buttonRow([designPicker, apply, save, deleteDesignButton]))
        stack.addArrangedSubview(settingRow(ashaText("Pictures"), detail: ashaText("Use pictures and GIFs in chrome.css as url(\"images/name.gif\"). A link to a picture on the web is downloaded once and replaced with the local copy, so the interface never goes online. Saved designs keep their pictures."), controls: []))
        let addImage = NSButton(title: ashaText("Add Picture…"), target: self, action: #selector(addChromeImage))
        let showImages = NSButton(title: ashaText("Show Pictures"), target: self, action: #selector(showChromeImages))
        stack.addArrangedSubview(buttonRow([addImage, showImages]))
        imageStatus.font = .systemFont(ofSize: 12)
        imageStatus.widthAnchor.constraint(lessThanOrEqualToConstant: 680).isActive = true
        stack.addArrangedSubview(imageStatus)
        NotificationCenter.default.addObserver(self, selector: #selector(stylesChanged), name: AshaChromeStyles.changed, object: nil)
        return stack
    }

    private func show(_ next: Category) {
        category = next
        paneHost.subviews.forEach { $0.removeFromSuperview() }
        guard let pane = next == .general ? generalPane : next == .privacy ? privacyPane : themesPane else { return }
        paneHost.addSubview(pane)
        NSLayoutConstraint.activate([
            pane.leadingAnchor.constraint(equalTo: paneHost.leadingAnchor, constant: 20),
            pane.topAnchor.constraint(equalTo: paneHost.topAnchor, constant: 42),
            pane.bottomAnchor.constraint(equalTo: paneHost.bottomAnchor, constant: -24)
        ])
        refresh()
        scroll.contentView.scroll(to: .zero)
    }

    func refreshValues() { refresh() }
    @objc private func changeFollow(_ sender: NSSwitch) { AshaThemeStore.shared.setFollowsSystem(sender.state == .on) }
    @objc private func changeDownloads(_ sender: NSSwitch) { AshaUserFolder.keepsDownloads = sender.state == .on }
    @objc private func openUserFolder() { AshaUserFolder.open() }
    @objc private func changeWake(_ sender: NSSwitch) { AshaWakeWord.isEnabled = sender.state == .on }
    @objc private func changePhone(_ sender: NSSwitch) {
        let problem = sender.state == .on ? AshaPhoneSync.turnOn() : AshaPhoneSync.turnOff()
        sender.state = AshaPhoneSync.isOn ? .on : .off
        guard let problem else { return }
        let alert = NSAlert()
        alert.messageText = ashaText("Sync with iPhone")
        alert.informativeText = problem
        if let window { alert.beginSheetModal(for: window) } else { alert.runModal() }
    }

    @objc private func showGeneral() { show(.general) }
    @objc private func showThemes() { show(.themes) }
    @objc private func showPrivacy() { show(.privacy) }
    @objc private func chooseLevel(_ sender: NSSegmentedControl) {
        AshaPrivacyStore.shared.choose([AshaPrivacyLevel.standard, .strict, .maximum][sender.selectedSegment])
    }
    @objc private func toggleDetails() {
        details.isHidden.toggle()
        detailsButton.title = details.isHidden ? ashaText("Detailed Settings") : ashaText("Hide Detailed Settings")
    }
    @objc private func changePrivacySwitch(_ sender: NSSwitch) {
        guard let entry = switches.first(where: { $0.0 === sender }) else { return }
        AshaPrivacyStore.shared.set(entry.1, sender.state == .on)
    }
    @objc private func changeProxy() {
        AshaPrivacyStore.shared.update {
            $0.proxyHost = proxyHostField.stringValue.trimmingCharacters(in: .whitespaces)
            $0.proxyPort = proxyPortField.integerValue
        }
    }
    @objc private func changeKeepSites() {
        AshaPrivacyStore.shared.update {
            $0.keepDataSites = keepSitesField.stringValue.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces).lowercased() }.filter { !$0.isEmpty }
        }
    }
    @objc private func clearData() { actions.clearSiteData() }

    private func makePrivacyPane() -> NSView {
        let stack = pane(ashaText("Privacy"))
        levelPicker.target = self
        levelPicker.action = #selector(chooseLevel(_:))
        levelPicker.setAccessibilityLabel(ashaText("Privacy Level"))
        stack.addArrangedSubview(levelPicker)
        levelNote.font = .systemFont(ofSize: 13)
        levelNote.textColor = .secondaryLabelColor
        levelNote.widthAnchor.constraint(equalToConstant: 686).isActive = true
        stack.addArrangedSubview(levelNote)
        let clear = NSButton(title: ashaText("Delete Site Data…"), target: self, action: #selector(clearData))
        detailsButton.target = self
        detailsButton.action = #selector(toggleDetails)
        let buttons = NSStackView(views: [detailsButton, clear])
        buttons.orientation = .horizontal
        stack.addArrangedSubview(buttons)

        details.orientation = .vertical
        details.alignment = .leading
        details.spacing = 10
        details.isHidden = true
        func section(_ title: String) {
            let label = NSTextField(labelWithString: title)
            label.font = .systemFont(ofSize: 15, weight: .semibold)
            details.addArrangedSubview(label)
            if details.arrangedSubviews.count > 1 { details.setCustomSpacing(18, after: details.arrangedSubviews[details.arrangedSubviews.count - 2]) }
        }
        func toggle(_ title: String, _ detail: String, _ path: WritableKeyPath<AshaPrivacySettings, Bool>) {
            let control = NSSwitch()
            control.target = self
            control.action = #selector(changePrivacySwitch(_:))
            control.setAccessibilityLabel(title)
            switches.append((control, path))
            details.addArrangedSubview(settingRow(title, detail: detail, controls: [control]))
        }
        section(ashaText("Tracking"))
        toggle(ashaText("Safari Tracking Protection"), ashaText("Safari's own fingerprinting protection."), \.safariProtections)
        toggle(ashaText("Intelligent Tracking Prevention"), ashaText("Also limits how long sites remember you: many sign you out after 7 days."), \.trackingPrevention)
        toggle(ashaText("Block Third-Party Cookies"), ashaText("Sites in ads and widgets don't get their cookies on other sites' pages."), \.blockThirdPartyCookies)
        toggle(ashaText("Remove Tracking Parameters from Addresses"), ashaText("Removes utm, fbclid, gclid and similar parameters before a page opens."), \.stripTrackingParameters)
        toggle(ashaText("Send Do-Not-Track Signal"), ashaText("Tells sites about Global Privacy Control. Through the page only: WebKit doesn't allow adding the request header."), \.sendGlobalPrivacyControl)
        toggle(ashaText("Extra Fingerprinting Protection"), ashaText("On top of Safari's: common processor, touch and plugin values, rounded clocks and a per-site canvas. Sites keep working."), \.resistFingerprinting)
        toggle(ashaText("Disable WebRTC"), ashaText("Stops your real IP from leaking through WebRTC. Calls in the browser will stop working."), \.blockWebRTC)
        toggle(ashaText("Search Suggestions"), ashaText("What you type in the address bar is sent to DuckDuckGo to suggest searches."), \.searchSuggestions)
        toggle(ashaText("Preload Addresses of Links"), ashaText("Looks up the servers of links on a page in advance. Faster, but reveals what you might open."), \.dnsPrefetching)
        section(ashaText("Connection"))
        toggle(ashaText("HTTPS First"), ashaText("Addresses try a secure connection first and quietly fall back when a site has none."), \.httpsFirst)
        toggle(ashaText("HTTPS Only"), ashaText("Regular addresses open securely. If a site can't do that, the browser will ask."), \.httpsOnly)
        toggle(ashaText("Warn About Fraudulent Sites"), ashaText("The system checks addresses against Safe Browsing lists. Turning this off removes those requests and this protection."), \.fraudWarnings)
        proxyHostField.placeholderString = "127.0.0.1"
        proxyHostField.target = self
        proxyHostField.action = #selector(changeProxy)
        proxyHostField.widthAnchor.constraint(equalToConstant: 150).isActive = true
        proxyHostField.setAccessibilityLabel(ashaText("Proxy Address"))
        proxyPortField.placeholderString = "9050"
        proxyPortField.target = self
        proxyPortField.action = #selector(changeProxy)
        proxyPortField.widthAnchor.constraint(equalToConstant: 70).isActive = true
        proxyPortField.setAccessibilityLabel(ashaText("Proxy Port"))
        details.addArrangedSubview(settingRow(ashaText("SOCKS5 Proxy"), detail: ashaText("For example, Tor on 127.0.0.1, port 9050. Requires Tor to be running and macOS 14 or later. The browser fingerprint will still differ from Tor Browser's."), controls: [proxyHostField, proxyPortField]))
        section(ashaText("Third-Party Content"))
        toggle(ashaText("Block Third-Party Scripts"), ashaText("The strongest protection, but many sites will break."), \.blockThirdPartyScripts)
        toggle(ashaText("Block Third-Party Frames"), ashaText("Embedded videos, comments and sign-in buttons will stop loading."), \.blockThirdPartyFrames)
        toggle(ashaText("Block Third-Party Fonts"), ashaText("Fonts from other servers won't load, so text may look different."), \.blockThirdPartyFonts)
        section(ashaText("Page Features"))
        toggle(ashaText("Disable JavaScript"), ashaText("Most modern sites will stop working. You can turn it back on for a site with the shield in the address bar."), \.disableJavaScript)
        toggle(ashaText("Disable WebGL"), ashaText("Removes one source of fingerprinting. 3D, maps and some games won't work."), \.disableWebGL)
        toggle(ashaText("Disable WebAssembly"), ashaText("Heavy web apps and some video players won't work."), \.disableWebAssembly)
        toggle(ashaText("Disable Service Workers"), ashaText("Sites won't be able to work in the background or offline."), \.disableServiceWorkers)
        toggle(ashaText("Deny Camera and Microphone"), ashaText("Sites won't even be able to ask for permission."), \.denyCameraAndMicrophone)
        section(ashaText("Data"))
        toggle(ashaText("Keep History"), ashaText("Turning this off doesn't affect history already saved."), \.keepHistory)
        toggle(ashaText("Delete Data on Quit"), ashaText("Cookies, cache, history and open tabs are removed when you quit. You'll be signed out of your accounts."), \.clearDataOnQuit)
        keepSitesField.placeholderString = "google.com, github.com"
        keepSitesField.target = self
        keepSitesField.action = #selector(changeKeepSites)
        keepSitesField.widthAnchor.constraint(equalToConstant: 240).isActive = true
        keepSitesField.setAccessibilityLabel(ashaText("Sites Whose Data to Keep"))
        details.addArrangedSubview(settingRow(ashaText("Keep Data for These Sites"), detail: ashaText("Separate with commas. This keeps you signed in when data is deleted."), controls: [keepSitesField]))
        stack.addArrangedSubview(details)
        return stack
    }
    @objc private func choose(_ sender: ThemeCard) { AshaThemeStore.shared.select(sender.theme) }
    @objc private func changeNeon(_ sender: NSColorWell) { AshaThemeStore.shared.setNeon(sender.color) }
    @objc private func changeAddressSidebar(_ sender: NSSwitch) { AshaFlags.shared.set(AshaFlags.addressInSidebar, to: sender.state == .on) }
    @objc private func changeWindowButtons(_ sender: NSSwitch) { AshaFlags.shared.set(AshaFlags.hideWindowButtons, to: sender.state == .on) }
    @objc private func interfaceFlagsChanged() { refresh() }
    @objc private func changeSidebar(_ sender: NSSwitch) { actions.setSidebarVisible(sender.state == .on) }
    @objc private func changeInset(_ sender: NSStepper) { actions.setInset(CGFloat(sender.integerValue)); refresh() }
    @objc private func resetInset() { actions.resetInset(); refresh() }
    @objc private func openPasswords() { actions.showPasswords() }
    // The same as Help › Meet the Pigeon, whose action the app delegate has.
    @objc private func showFirstLaunch() {
        window?.close()
        NSApp.sendAction(NSSelectorFromString("meetPigeon"), to: NSApp.delegate, from: nil)
    }
    @objc private func eraseProfile() { AshaReset.ask() }
    @objc private func changeLanguage(_ sender: NSPopUpButton) {
        guard AshaLanguage.allCases.indices.contains(sender.indexOfSelectedItem) else { return }
        let chosen = AshaLanguage.allCases[sender.indexOfSelectedItem]
        AshaLanguage.saved = chosen
        guard chosen != AshaLanguage.current else { return }
        // Written in the language being chosen: that is the one this person reads.
        let alert = NSAlert()
        alert.messageText = ashaText("Restart Asha Browser to change the language?", in: chosen)
        alert.informativeText = ashaText("The browser will close and open again. Tabs come back if restoring tabs is on.", in: chosen)
        alert.addButton(withTitle: ashaText("Restart Now", in: chosen))
        alert.addButton(withTitle: ashaText("Later", in: chosen))
        if alert.runModal() == .alertFirstButtonReturn { AshaLanguage.relaunch() }
    }
    @objc private func changeTranslateTarget(_ sender: NSPopUpButton) {
        guard AshaTranslationText.targets.indices.contains(sender.indexOfSelectedItem) else { return }
        AshaTranslationText.target = AshaTranslationText.targets[sender.indexOfSelectedItem].code
    }
    @objc private func changeFastFullscreen(_ sender: NSSwitch) { actions.setFastFullscreen(sender.state == .on) }
    @objc private func changeOneTrack(_ sender: NSSwitch) { UserDefaults.standard.set(sender.state == .on, forKey: "asha-browser-one-track") }
    @objc private func changePlayerOnPlay(_ sender: NSSwitch) { UserDefaults.standard.set(sender.state == .on, forKey: "asha-browser-player-on-play") }
    // Whether web links open in this copy of Asha.
    static var isDefaultBrowser: Bool {
        guard let handler = NSWorkspace.shared.urlForApplication(toOpen: URL(string: "https://asha.app")!) else { return false }
        return handler.standardizedFileURL.path == Bundle.main.bundleURL.standardizedFileURL.path
    }

    // macOS asks to confirm, then both kinds of web address and saved pages open here.
    @objc private func makeDefaultBrowser() { Self.becomeDefaultBrowser { [weak self] in self?.refreshDefaultBrowser() } }

    static func becomeDefaultBrowser(_ done: @escaping () -> Void = {}) {
        let app = Bundle.main.bundleURL
        let workspace = NSWorkspace.shared
        workspace.setDefaultApplication(at: app, toOpenURLsWithScheme: "http") { error in
            guard error == nil else { DispatchQueue.main.async(execute: done); return }
            workspace.setDefaultApplication(at: app, toOpenURLsWithScheme: "https") { _ in
                workspace.setDefaultApplication(at: app, toOpen: .html) { _ in DispatchQueue.main.async(execute: done) }
            }
        }
    }

    private func refreshDefaultBrowser() {
        let isDefault = Self.isDefaultBrowser
        defaultBrowserLabel.stringValue = isDefault ? ashaText("Asha is your default browser.") : ""
        defaultBrowserLabel.textColor = .secondaryLabelColor
        defaultBrowserButton.isHidden = isDefault
    }

    @objc private func changeKeySounds(_ sender: NSSwitch) {
        AshaKeyboardSounds.shared.isEnabled = sender.state == .on
        if sender.state == .on { AshaKeyboardSounds.shared.play(keyCode: 0) }
    }
    @objc private func changeKeySoundPack() {
        let packs = AshaKeyboardSounds.shared.packs
        guard packs.indices.contains(keySoundPicker.indexOfSelectedItem) else { return }
        AshaKeyboardSounds.shared.selectedPackID = packs[keySoundPicker.indexOfSelectedItem].id
        // A few keys so the pack can be heard at once.
        for (offset, key) in ([0, 49, 1, 36] as [UInt16]).enumerated() {
            DispatchQueue.main.asyncAfter(deadline: .now() + Double(offset) * 0.13) { AshaKeyboardSounds.shared.play(keyCode: key) }
        }
    }
    @objc private func changeKeySoundVolume() {
        AshaKeyboardSounds.shared.volume = keySoundVolume.floatValue
        AshaKeyboardSounds.shared.play(keyCode: 0)
    }
    @objc private func keySoundsChanged() { refreshKeySounds() }
    @objc private func showKeySoundFolder() {
        let folder = AshaKeyboardSounds.shared.folder
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        NSWorkspace.shared.open(folder)
    }
    @objc private func addKeySoundPack() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = [.folder, .zip, .audio]
        panel.message = ashaText("Choose a folder, a .zip or sound files.")
        let finish: (NSApplication.ModalResponse) -> Void = { [weak self] response in
            guard response == .OK, !panel.urls.isEmpty else { return }
            do {
                let pack = try AshaKeyboardSounds.shared.install(panel.urls)
                AshaKeyboardSounds.shared.selectedPackID = pack.id
                if !AshaKeyboardSounds.shared.isEnabled { AshaKeyboardSounds.shared.isEnabled = true }
                self?.refreshKeySounds()
                AshaKeyboardSounds.shared.play(keyCode: 0)
            } catch {
                let alert = NSAlert()
                alert.messageText = ashaText("No sounds found")
                alert.informativeText = ashaText("Use audio files (wav, mp3, m4a, ogg, flac, aiff) or a Mechvibes pack with config.json.")
                if let window = self?.window { alert.beginSheetModal(for: window) } else { alert.runModal() }
            }
        }
        if let window { panel.beginSheetModal(for: window, completionHandler: finish) } else { finish(panel.runModal()) }
    }
    private func refreshKeySounds() {
        let sounds = AshaKeyboardSounds.shared
        keySoundSwitch.state = sounds.isEnabled ? .on : .off
        keySoundPicker.removeAllItems()
        let packs = sounds.packs
        keySoundPicker.addItems(withTitles: packs.map(\.name))
        if let index = packs.firstIndex(where: { $0.id == sounds.selectedPackID }) { keySoundPicker.selectItem(at: index) }
        keySoundVolume.floatValue = sounds.volume
    }
    @objc private func changePipButton(_ sender: NSSwitch) { AshaPictureInPicture.showsVideoButton = sender.state == .on }
    @objc private func changePipTabSwitch(_ sender: NSSwitch) { AshaPictureInPicture.entersOnTabSwitch = sender.state == .on }
    @objc private func changeBlocking(_ sender: NSSwitch) { AshaContentBlocker.shared.isEnabled = sender.state == .on }
    @objc private func changePageOpacity(_ sender: NSSlider) {
        AshaThemeStore.shared.setPageOpacity(sender.doubleValue)
        opacityLabel.stringValue = "\(Int((AshaThemeStore.shared.pageOpacity * 100).rounded()))%"
    }
    @objc private func changeEngine(_ sender: NSPopUpButton) {
        guard AshaEngine.allCases.indices.contains(sender.indexOfSelectedItem) else { return }
        AshaEngine.current = AshaEngine.allCases[sender.indexOfSelectedItem]
    }
    @objc private func changeFullControl(_ sender: NSSwitch) { AshaAgentServer.fullControl = sender.state == .on }
    @objc private func changeAgentAccess(_ sender: NSSwitch) { AshaAgentServer.shared.isEnabled = sender.state == .on }
    @objc private func agentAccessChanged() { refreshAgentAccess() }
    private func copyForAgent(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        agentStatus.stringValue = ashaText("Copied. Run it in Terminal, or paste the settings into your agent's MCP configuration.")
    }
    @objc private func copyClaudeCommand() { copyForAgent(AshaAgentServer.claudeCodeCommand) }
    @objc private func copyCodexCommand() { copyForAgent(AshaAgentServer.codexCommand) }
    @objc private func copyAgentJSON() { copyForAgent(AshaAgentServer.configJSON) }
    private func refreshAgentAccess() {
        let server = AshaAgentServer.shared
        agentSwitch.state = server.isEnabled ? .on : .off
        if let failure = server.failure, server.isEnabled, !server.isRunning {
            agentStatus.stringValue = ashaText("Asha couldn't listen for agents: %@", failure)
        } else {
            agentStatus.stringValue = server.isRunning ? ashaText("Agents can connect now.") : ""
        }
    }
    @objc private func changeRestore(_ sender: NSSwitch) { AshaSessionStore.shared.restoresTabs = sender.state == .on }
    @objc private func changeWebView(_ sender: NSSwitch) { AshaThemeStore.shared.setChromeUsesWebView(sender.state == .on) }
    @objc private func importFromBrowser() { AshaImportWindow.run(for: window) }
    @objc private func showStylesheet() { AshaChromeController.revealUserStylesheet() }
    @objc private func stylesChanged() { refreshDesigns() }

    @objc private func showChromeImages() {
        let folder = AshaChromeStyles.shared.imagesFolder
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        NSWorkspace.shared.open(folder)
    }

    @objc private func addChromeImage() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = AshaChromeImages.allowedTypes
        panel.message = ashaText("Choose pictures or GIFs for chrome.css.")
        let finish: (NSApplication.ModalResponse) -> Void = { [weak self] response in
            guard response == .OK else { return }
            let names = AshaChromeStyles.shared.addImages(panel.urls)
            guard !names.isEmpty else { NSSound.beep(); return }
            // The CSS to paste, ready on the clipboard.
            let snippet = names.map { "url(\"images/\($0)\")" }.joined(separator: "\n")
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(snippet, forType: .string)
            self?.imageStatus.stringValue = ashaText("Copied to the clipboard: %@", snippet)
        }
        if let window { panel.beginSheetModal(for: window, completionHandler: finish) } else { finish(panel.runModal()) }
    }
    @objc private func showShortcutsFile() {
        let shortcuts = AshaShortcuts.shared
        if !FileManager.default.fileExists(atPath: shortcuts.file.path) { shortcuts.resetToStandard() }
        NSWorkspace.shared.open(shortcuts.file)
    }
    @objc private func undoShortcuts() { if !AshaShortcuts.shared.undo() { NSSound.beep() } }
    @objc private func resetShortcuts() { if !AshaShortcuts.shared.resetToStandard() { NSSound.beep() } }
    // Lines the browser skipped, so a typo never goes unnoticed.
    @objc private func shortcutsChanged() {
        let shortcuts = AshaShortcuts.shared
        undoShortcutsButton.isEnabled = shortcuts.canUndo
        let problems = shortcuts.problems.prefix(8).map { ashaText("Line %d: %@", $0.line, $0.message) }
        shortcutsStatus.stringValue = problems.joined(separator: "\n") + (shortcuts.problems.count > 8 ? "\n" + ashaText("And %d more", shortcuts.problems.count - 8) : "")
        shortcutsStatus.textColor = .systemRed
        shortcutsStatus.isHidden = problems.isEmpty
    }
    @objc private func undoStylesheet() { if !AshaChromeStyles.shared.undo() { NSSound.beep() } }
    @objc private func resetStylesheet() { if !AshaChromeStyles.shared.resetToDefault() { NSSound.beep() } }
    @objc private func designPicked() { refreshDesigns() }

    private var selectedDesign: AshaChromeStyles.Design? {
        let designs = AshaChromeStyles.shared.designs
        return designs.indices.contains(designPicker.indexOfSelectedItem) ? designs[designPicker.indexOfSelectedItem] : nil
    }

    private func refreshDesigns(select name: String? = nil) {
        let styles = AshaChromeStyles.shared
        let keep = name ?? designPicker.titleOfSelectedItem
        designPicker.removeAllItems()
        let designs = styles.designs
        designPicker.addItems(withTitles: designs.map(\.name))
        if let keep, designPicker.itemTitles.contains(keep) { designPicker.selectItem(withTitle: keep) }
        // A design whose text is active now is marked.
        let current = styles.current
        for (index, design) in designs.enumerated() {
            let active = current != nil && (try? String(contentsOf: design.url, encoding: .utf8)) == current
            designPicker.item(at: index)?.state = active ? .on : .off
        }
        deleteDesignButton.isEnabled = selectedDesign.map { !$0.builtIn } ?? false
        if styles.downloading > 0 {
            imageStatus.stringValue = ashaText("Downloading %d pictures…", styles.downloading)
            imageStatusShowsDownload = true
        } else if !styles.downloadFailures.isEmpty {
            imageStatus.stringValue = ashaText("Couldn't download: %@", styles.downloadFailures.map { "\($0.url.absoluteString) (\($0.reason))" }.joined(separator: "; "))
            imageStatusShowsDownload = true
        } else if imageStatusShowsDownload {
            imageStatus.stringValue = ""
            imageStatusShowsDownload = false
        }
        undoStyleButton.isEnabled = styles.canUndo
    }

    @objc private func applyDesign() {
        guard let design = selectedDesign, AshaChromeStyles.shared.apply(design) else { NSSound.beep(); return }
    }

    @objc private func saveDesign() {
        let alert = NSAlert()
        alert.messageText = ashaText("Save Design")
        alert.informativeText = ashaText("The current chrome.css is saved under this name.")
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        field.placeholderString = ashaText("Design name")
        alert.accessoryView = field
        alert.addButton(withTitle: ashaText("Save"))
        alert.addButton(withTitle: ashaText("Cancel"))
        alert.window.initialFirstResponder = field
        let finish: (NSApplication.ModalResponse) -> Void = { [weak self] response in
            guard response == .alertFirstButtonReturn, let self else { return }
            let styles = AshaChromeStyles.shared
            guard let url = styles.designURL(named: field.stringValue) else { NSSound.beep(); return }
            if styles.designExists(named: field.stringValue) {
                let confirm = NSAlert()
                confirm.messageText = ashaText("Replace “%@”?", url.deletingPathExtension().lastPathComponent)
                confirm.informativeText = ashaText("A design with this name already exists.")
                confirm.addButton(withTitle: ashaText("Replace")).hasDestructiveAction = true
                confirm.addButton(withTitle: ashaText("Cancel"))
                guard confirm.runModal() == .alertFirstButtonReturn else { return }
            }
            if let design = styles.saveDesign(named: field.stringValue) { self.refreshDesigns(select: design.name) }
        }
        if let window { alert.beginSheetModal(for: window, completionHandler: finish) } else { finish(alert.runModal()) }
    }

    @objc private func deleteDesign() {
        guard let design = selectedDesign, !design.builtIn else { return }
        let alert = NSAlert()
        alert.messageText = ashaText("Delete “%@”?", design.name)
        alert.informativeText = ashaText("The design file is moved to the Trash.")
        alert.addButton(withTitle: ashaText("Delete")).hasDestructiveAction = true
        alert.addButton(withTitle: ashaText("Cancel"))
        let finish: (NSApplication.ModalResponse) -> Void = { response in
            guard response == .alertFirstButtonReturn else { return }
            NSWorkspace.shared.recycle([AshaChromeStyles.shared.location(of: design)]) { _, _ in
                NotificationCenter.default.post(name: AshaChromeStyles.changed, object: nil)
            }
        }
        if let window { alert.beginSheetModal(for: window, completionHandler: finish) } else { finish(alert.runModal()) }
    }
    @objc private func refresh() {
        let store = AshaThemeStore.shared
        let palette = store.selected.palette
        window?.appearance = NSAppearance(named: store.selected.isLight ? .aqua : .darkAqua)
        window?.backgroundColor = .clear
        (window?.contentView as? AshaGlassView)?.applyTint(store.selected.glassTint, opacity: 0.48)
        privacyRow?.apply(selected: category == .privacy, palette: palette)
        let privacy = AshaPrivacyStore.shared.settings
        levelPicker.selectedSegment = [AshaPrivacyLevel.standard, .strict, .maximum].firstIndex(of: privacy.level) ?? -1
        levelNote.stringValue = {
            switch privacy.level {
            case .standard: return ashaText("Safari-level protection out of the box: ads and trackers blocked, third-party cookies off, fingerprinting protection, clean links and HTTPS first. Sites work as usual and you stay signed in.")
            case .strict: return ashaText("LibreWolf-level: everything in Standard, plus Intelligent Tracking Prevention, extra fingerprinting protection, HTTPS only (it asks before an insecure site), no search suggestions or link preloading, and cookies and site data deleted when you quit. Sites keep working; you sign in again after quitting.")
            case .maximum: return ashaText("Everything in Strict, no history, and calls are off: WebRTC is gone and sites can't ask for the camera or microphone. Pages keep working; video calls in the browser don't.")
            case .custom: return ashaText("Custom settings. Choose a level to go back to a preset.")
            }
        }()
        for (control, path) in switches { control.state = privacy[keyPath: path] ? .on : .off }
        if proxyHostField.currentEditor() == nil { proxyHostField.stringValue = privacy.proxyHost }
        if proxyPortField.currentEditor() == nil { proxyPortField.stringValue = privacy.proxyPort > 0 ? String(privacy.proxyPort) : "" }
        if keepSitesField.currentEditor() == nil { keepSitesField.stringValue = privacy.keepDataSites.joined(separator: ", ") }
        generalRow?.apply(selected: category == .general, palette: palette)
        themesRow?.apply(selected: category == .themes, palette: palette)
        for card in cards { card.needsDisplay = true; card.setAccessibilityValue(store.selected == card.theme ? ashaText("Selected") : "") }
        neon.color = NSColor(ashaHex: store.neonRGB)
        neonLabel.stringValue = String(format: "#%06X", store.neonRGB)
        sidebarSwitch.state = actions.sidebarVisible() ? .on : .off
        addressSidebarSwitch.state = AshaFlags.shared.isEnabled(AshaFlags.addressInSidebar) ? .on : .off
        windowButtonsSwitch.state = AshaFlags.shared.isEnabled(AshaFlags.hideWindowButtons) ? .on : .off
        followSwitch.state = AshaThemeStore.shared.followsSystem ? .on : .off
        downloadsSwitch.state = AshaUserFolder.keepsDownloads ? .on : .off
        wakeSwitch.state = AshaWakeWord.isEnabled ? .on : .off
        phoneSwitch.state = AshaPhoneSync.isOn ? .on : .off
        languagePicker.selectItem(at: AshaLanguage.allCases.firstIndex(of: AshaLanguage.saved) ?? 0)
        translateTarget.selectItem(at: AshaTranslationText.targets.firstIndex { $0.code == AshaTranslationText.target } ?? 0)
        fastFullscreenSwitch.state = AshaFastFullscreen.isEnabled ? .on : .off
        blockingSwitch.state = AshaContentBlocker.shared.isEnabled ? .on : .off
        pipButtonSwitch.state = AshaPictureInPicture.showsVideoButton ? .on : .off
        refreshKeySounds()
        refreshDefaultBrowser()
        playerSwitch.state = UserDefaults.standard.object(forKey: "asha-browser-player-on-play") as? Bool ?? true ? .on : .off
        oneTrackSwitch.state = UserDefaults.standard.object(forKey: "asha-browser-one-track") as? Bool ?? true ? .on : .off
        pipTabSwitch.state = AshaPictureInPicture.entersOnTabSwitch ? .on : .off
        restoreSwitch.state = AshaSessionStore.shared.restoresTabs ? .on : .off
        refreshAgentAccess()
        enginePicker.selectItem(at: AshaEngine.allCases.firstIndex(of: AshaEngine.current) ?? 0)
        insetStepper.integerValue = Int(actions.inset())
        insetLabel.stringValue = "\(Int(actions.inset())) pt"
        webViewSwitch.state = store.chromeUsesWebView ? .on : .off
        opacitySlider.doubleValue = store.pageOpacity
        opacityLabel.stringValue = "\(Int((store.pageOpacity * 100).rounded()))%"
        refreshDesigns()
    }
}
