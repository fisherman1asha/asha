import AppKit
import WebKit

// browser://flags: switches for Asha's own behavior and for WebKit's feature
// flags, the same list Safari shows under Develop > Feature Flags. A flag left
// at Default follows Asha or WebKit; On and Off are kept on this Mac.
struct AshaFlag {
    enum Group: Int, CaseIterable {
        case asha, stable, preview, testable, developer
        var title: String {
            switch self {
            case .asha: return ashaText("Asha")
            case .stable: return ashaText("WebKit: Stable")
            case .preview: return ashaText("WebKit: Preview")
            case .testable: return ashaText("WebKit: Testable")
            case .developer: return ashaText("WebKit: Developer")
            }
        }
    }

    let key: String
    let name: String
    let details: String
    let category: String
    let group: Group
    let defaultValue: Bool
    fileprivate let feature: NSObject?
}

final class AshaFlags {
    static let shared = AshaFlags()
    static let changed = Notification.Name("AshaFlagsChanged")
    private let defaultsKey = "asha-browser-flags"

    // Asha's own flags. Their keys are read through `isEnabled(_:)`.
    static let autocorrection = "asha.autocorrection"
    static let tabHibernation = "asha.tab-hibernation"
    static let swipeNavigation = "asha.swipe-navigation"
    static let webInspector = "asha.web-inspector"
    static let pictureInPicture = "asha.picture-in-picture"
    static let inlineCompletion = "asha.inline-completion"
    static let searchSuggestions = "asha.search-suggestions"
    static let instantFullScreen = "asha.instant-full-screen"
    static let chromeIdentity = "asha.chrome-identity"
    static let hideWindowButtons = "asha.hide-window-buttons"
    static let addressInSidebar = "asha.address-in-sidebar"
    static let pigeon = "asha.pigeon"
    static let bedtime = "asha.bedtime"
    static let readerCheck = "asha.reader-check"
    static let honestPages = "asha.honest-pages"
    static let savedText = "asha.saved-text"
    static let noNagging = "asha.no-nagging"
    static let updates = "asha.updates"
    // Everyday choices kept in Settings › General rather than on this page.
    static let inSettings: Set<String> = [hideWindowButtons, addressInSidebar]

    private(set) lazy var all: [AshaFlag] = ashaFlags + webKitFlags
    private lazy var byKey: [String: AshaFlag] = Dictionary(all.map { ($0.key, $0) }, uniquingKeysWith: { first, _ in first })
    private var overrides: [String: Bool]
    // Values the running app started with, to tell which changes need a restart.
    private let launchOverrides: [String: Bool]

    private init() {
        overrides = UserDefaults.standard.dictionary(forKey: defaultsKey) as? [String: Bool] ?? [:]
        launchOverrides = overrides
    }

    private var ashaFlags: [AshaFlag] {
        [
            AshaFlag(key: Self.inlineCompletion, name: ashaText("Complete Addresses While Typing"),
                     details: ashaText("The address bar finishes the name of a site you visit often. Press Right Arrow to keep it or keep typing to replace it."),
                     category: ashaText("Address Bar"), group: .asha, defaultValue: true, feature: nil),
            AshaFlag(key: Self.searchSuggestions, name: ashaText("Search Suggestions"),
                     details: ashaText("Typed search terms are sent to DuckDuckGo to suggest searches. Addresses and private windows are never sent."),
                     category: ashaText("Address Bar"), group: .asha, defaultValue: true, feature: nil),
            AshaFlag(key: Self.instantFullScreen, name: ashaText("Instant Full Screen"),
                     details: ashaText("The window fills the screen without the macOS slide animation. On macOS 27 beta this can leave a black screen after leaving and entering full screen again."),
                     category: ashaText("Window"), group: .asha, defaultValue: false, feature: nil),
            AshaFlag(key: Self.autocorrection, name: ashaText("Autocorrection While Typing"),
                     details: ashaText("Shows the macOS correction bubble in page text fields. On macOS 27 beta the bubble can close the browser, so it is off by default. Takes effect after a restart."),
                     category: ashaText("Typing"), group: .asha, defaultValue: false, feature: nil),
            AshaFlag(key: Self.tabHibernation, name: ashaText("Unload Background Tabs"),
                     details: ashaText("A tab unused for 15 minutes gives back its memory and reloads when you return. Tabs playing sound or holding typed text are kept."),
                     category: ashaText("Memory"), group: .asha, defaultValue: true, feature: nil),
            AshaFlag(key: Self.swipeNavigation, name: ashaText("Swipe Between Pages"),
                     details: ashaText("Two-finger swipes on the trackpad go back and forward."),
                     category: ashaText("Navigation"), group: .asha, defaultValue: true, feature: nil),
            AshaFlag(key: Self.webInspector, name: ashaText("Web Inspector"),
                     details: ashaText("Pages can be inspected from Safari's Develop menu."),
                     category: ashaText("Developer"), group: .asha, defaultValue: true, feature: nil),
            AshaFlag(key: Self.pictureInPicture, name: ashaText("Picture in Picture"),
                     details: ashaText("Videos can float in a separate window. Turning this off also hides the video button and the tab switch behavior."),
                     category: ashaText("Media"), group: .asha, defaultValue: true, feature: nil),
            AshaFlag(key: Self.chromeIdentity, name: ashaText("Introduce Asha as Chrome on Roblox"),
                     details: ashaText("Roblox shows Web Play to Chrome alone, so Asha tells it it is Chrome. Turn this off if the site keeps asking for your password."),
                     category: ashaText("Compatibility"), group: .asha, defaultValue: true, feature: nil),
            AshaFlag(key: Self.hideWindowButtons, name: ashaText("Window Buttons on Hover"),
                     details: ashaText("Close, minimize and full screen stay hidden until the pointer is over their corner."),
                     category: ashaText("Interface"), group: .asha, defaultValue: false, feature: nil),
            AshaFlag(key: Self.addressInSidebar, name: ashaText("Address in the Sidebar"),
                     details: ashaText("The address shows at the top of the sidebar as steps, one per line, and each step opens its level. Command-L brings back the address field for typing."),
                     category: ashaText("Interface"), group: .asha, defaultValue: true, feature: nil),
            AshaFlag(key: Self.honestPages, name: ashaText("Honest Pages"),
                     details: ashaText("Unticks “send me ads” boxes ticked for you, quiets “14 people are looking”, makes a pale “No” readable, and offers a reminder when you start a free trial. Takes effect on the next page."),
                     category: ashaText("Interface"), group: .asha, defaultValue: true, feature: nil),
            AshaFlag(key: Self.noNagging, name: ashaText("No Windows Nobody Asked For"),
                     details: ashaText("Cookie banners get a “no”, and newsletters, “open in the app”, “sign in with Google” and “allow notifications” go away by themselves. What you open yourself stays. If a site needs one of them, turn protection off for it with the shield."),
                     category: ashaText("Interface"), group: .asha, defaultValue: true, feature: nil),
            AshaFlag(key: Self.savedText, name: ashaText("Keep Text a Page Loses"),
                     details: ashaText("A long text you typed is kept on this Mac for two days, so it can come back after a reload. Passwords, cards and private windows are never kept. Takes effect on the next page."),
                     category: ashaText("Typing"), group: .asha, defaultValue: true, feature: nil),
            AshaFlag(key: Self.updates, name: ashaText("Look for New Versions"),
                     details: ashaText("Once a day Asha looks at its own site for a newer Asha. Nothing about you is sent, and nothing is installed until you say so."),
                     category: ashaText("Updates"), group: .asha, defaultValue: true, feature: nil),
            AshaFlag(key: Self.pigeon, name: ashaText("Pigeon AI"),
                     details: ashaText("A pigeon answers in the chat and shows up when a page doesn't open. Off brings back the plain chat."),
                     category: ashaText("Interface"), group: .asha, defaultValue: true, feature: nil),
            AshaFlag(key: Self.bedtime, name: ashaText("Sleepy Pigeon at Night"),
                     details: ashaText("From 11 pm to 6 am the pigeon on the new tab gets sleepy and suggests you go to bed. Typing wakes him."),
                     category: ashaText("Interface"), group: .asha, defaultValue: true, feature: nil),
            AshaFlag(key: Self.readerCheck, name: ashaText("Check Doubtful Pages in Reader Mode"),
                     details: ashaText("When Reader Mode isn't sure it found the whole article, the chat's model checks it without asking. The page's text goes to that model, so this is off by default."),
                     category: ashaText("Interface"), group: .asha, defaultValue: false, feature: nil)
        ]
    }

    private var webKitFlags: [AshaFlag] {
        let selector = NSSelectorFromString("_experimentalFeatures")
        guard (WKPreferences.self as AnyObject).responds(to: selector),
              let features = (WKPreferences.self as AnyObject).perform(selector)?.takeUnretainedValue() as? [NSObject] else { return [] }
        let categories = [1: "Animation", 2: "CSS", 3: "DOM", 4: "JavaScript", 5: "Media", 6: "Networking", 7: "Privacy", 8: "Security", 9: "HTML"]
        return features.compactMap { feature in
            guard let key = feature.value(forKey: "key") as? String,
                  let status = feature.value(forKey: "status") as? Int else { return nil }
            let group: AshaFlag.Group
            switch status {
            case 6, 7: group = .stable
            case 5: group = .preview
            case 4: group = .testable
            case 3: group = .developer
            default: return nil
            }
            let name = (feature.value(forKey: "name") as? String).flatMap { $0.isEmpty ? nil : $0 } ?? key
            let category = categories[feature.value(forKey: "category") as? Int ?? 0] ?? "Other"
            return AshaFlag(key: "webkit." + key, name: name, details: feature.value(forKey: "details") as? String ?? "",
                            category: category, group: group, defaultValue: feature.value(forKey: "defaultValue") as? Bool ?? false, feature: feature)
        }
        .sorted { $0.group.rawValue != $1.group.rawValue ? $0.group.rawValue < $1.group.rawValue : $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    func override(_ key: String) -> Bool? { overrides[key] }

    func isEnabled(_ key: String) -> Bool {
        if let value = overrides[key] { return value }
        return byKey[key]?.defaultValue ?? false
    }

    // Read once at launch, before the flag list is built.
    static func launchValue(_ key: String, default value: Bool) -> Bool {
        (UserDefaults.standard.dictionary(forKey: "asha-browser-flags") as? [String: Bool])?[key] ?? value
    }

    func set(_ key: String, to value: Bool?) {
        guard byKey[key] != nil else { return }
        if let value, value != byKey[key]?.defaultValue { overrides[key] = value } else { overrides[key] = nil }
        save()
    }

    func resetAll() {
        overrides.removeAll()
        save()
    }

    var changedCount: Int { overrides.keys.filter { !Self.inSettings.contains($0) }.count }
    var needsRestart: Bool { overrides.filter { !Self.inSettings.contains($0.key) } != launchOverrides.filter { !Self.inSettings.contains($0.key) } }

    private func save() {
        if overrides.isEmpty { UserDefaults.standard.removeObject(forKey: defaultsKey) }
        else { UserDefaults.standard.set(overrides, forKey: defaultsKey) }
        NotificationCenter.default.post(name: Self.changed, object: nil)
    }

    // WebKit flags are fixed when a web view is made, so they reach new tabs,
    // tabs reopened after unloading, and every tab after a restart.
    func apply(to preferences: WKPreferences) {
        let selector = NSSelectorFromString("_setEnabled:forFeature:")
        guard preferences.responds(to: selector) else { return }
        typealias Setter = @convention(c) (AnyObject, Selector, Bool, AnyObject) -> Void
        let setter = unsafeBitCast(preferences.method(for: selector), to: Setter.self)
        for (key, value) in overrides where key.hasPrefix("webkit.") {
            guard let feature = byKey[key]?.feature else { continue }
            setter(preferences, selector, value, feature)
        }
    }

    static func relaunch() {
        let path = Bundle.main.bundlePath
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/bin/sh")
        task.arguments = ["-c", "while kill -0 \(ProcessInfo.processInfo.processIdentifier) 2>/dev/null; do sleep 0.2; done; /usr/bin/open \"$0\"", path]
        try? task.run()
        NSApp.terminate(nil)
    }
}

private final class FlagsDocumentView: NSView {
    override var isFlipped: Bool { true }
}

private final class FlagRow: NSView {
    private let flag: AshaFlag
    private let picker = NSPopUpButton(frame: .zero, pullsDown: false)
    private let title: NSTextField
    private let palette: AshaPalette

    init(flag: AshaFlag, palette: AshaPalette) {
        self.flag = flag
        self.palette = palette
        title = NSTextField(labelWithString: flag.name)
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        title.font = .systemFont(ofSize: 14, weight: .medium)
        title.lineBreakMode = .byTruncatingTail
        let details = NSTextField(wrappingLabelWithString: flag.details)
        details.isHidden = flag.details.isEmpty
        details.font = .systemFont(ofSize: 12)
        details.textColor = palette.secondary
        details.isSelectable = false
        let key = NSTextField(labelWithString: "\(flag.category) · \(flag.key)")
        key.font = .monospacedSystemFont(ofSize: 10.5, weight: .regular)
        key.textColor = palette.secondary
        key.lineBreakMode = .byTruncatingMiddle
        key.isSelectable = true
        picker.addItems(withTitles: [
            ashaText("Default (%@)", flag.defaultValue ? ashaText("On") : ashaText("Off")),
            ashaText("On"),
            ashaText("Off")
        ])
        picker.target = self
        picker.action = #selector(changed)
        picker.setAccessibilityLabel(flag.name)
        let labels = NSStackView(views: [title, details, key])
        labels.orientation = .vertical
        labels.alignment = .leading
        labels.spacing = 2
        for view in [labels, picker] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        NSLayoutConstraint.activate([
            labels.topAnchor.constraint(equalTo: topAnchor, constant: 8),
            labels.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -8),
            labels.leadingAnchor.constraint(equalTo: leadingAnchor),
            labels.trailingAnchor.constraint(equalTo: picker.leadingAnchor, constant: -16),
            details.widthAnchor.constraint(equalTo: labels.widthAnchor),
            picker.trailingAnchor.constraint(equalTo: trailingAnchor),
            picker.topAnchor.constraint(equalTo: topAnchor, constant: 8),
            picker.widthAnchor.constraint(equalToConstant: 130)
        ])
        refresh()
    }
    required init?(coder: NSCoder) { fatalError() }

    private func refresh() {
        let override = AshaFlags.shared.override(flag.key)
        picker.selectItem(at: override == nil ? 0 : override == true ? 1 : 2)
        title.textColor = override == nil ? palette.text : palette.accent
    }

    @objc private func changed() {
        let value: Bool? = picker.indexOfSelectedItem == 0 ? nil : picker.indexOfSelectedItem == 1
        AshaFlags.shared.set(flag.key, to: value)
        refresh()
    }
}

final class AshaFlagsView: NSView, NSSearchFieldDelegate {
    private let search = NSSearchField()
    private let scope = NSPopUpButton(frame: .zero, pullsDown: false)
    private let list = NSStackView()
    private let scroll = NSScrollView()
    private let status = NSTextField(labelWithString: "")
    private let restart = NSButton(title: ashaText("Restart Asha"), target: nil, action: nil)

    override init(frame: NSRect) {
        super.init(frame: frame)
        translatesAutoresizingMaskIntoConstraints = false
        let palette = AshaThemeStore.shared.selected.palette
        let heading = NSTextField(labelWithString: ashaText("Flags"))
        heading.font = .systemFont(ofSize: 28, weight: .bold)
        heading.textColor = palette.text
        search.placeholderString = ashaText("Search Flags")
        search.delegate = self
        search.target = self
        search.action = #selector(rebuild)
        search.sendsSearchStringImmediately = true
        search.widthAnchor.constraint(equalToConstant: 240).isActive = true
        scope.addItems(withTitles: [ashaText("All Flags"), ashaText("Changed")] + AshaFlag.Group.allCases.map(\.title))
        scope.target = self
        scope.action = #selector(rebuild)
        scope.setAccessibilityLabel(ashaText("Show"))
        let reset = NSButton(title: ashaText("Reset All"), target: self, action: #selector(resetAll))
        let spacer = NSView()
        spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let header = NSStackView(views: [heading, spacer, search, scope, reset])
        header.orientation = .horizontal
        header.spacing = 10

        status.font = .systemFont(ofSize: 12)
        status.textColor = palette.secondary
        status.lineBreakMode = .byWordWrapping
        status.maximumNumberOfLines = 2
        status.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        restart.target = self
        restart.action = #selector(relaunch)
        let statusRow = NSStackView(views: [status, restart])
        statusRow.orientation = .horizontal
        statusRow.spacing = 10

        list.orientation = .vertical
        list.alignment = .leading
        list.spacing = 0
        let document = FlagsDocumentView()
        document.addSubview(list)
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.documentView = document
        for view in [header, statusRow, scroll, document, list] as [NSView] { view.translatesAutoresizingMaskIntoConstraints = false }
        addSubview(header)
        addSubview(statusRow)
        addSubview(scroll)
        let wide = header.widthAnchor.constraint(equalTo: widthAnchor, constant: -56)
        // Below the window's own size, so the page never resizes the window.
        wide.priority = NSLayoutConstraint.Priority(490)
        NSLayoutConstraint.activate([
            header.topAnchor.constraint(equalTo: topAnchor, constant: 24),
            header.centerXAnchor.constraint(equalTo: centerXAnchor),
            header.widthAnchor.constraint(lessThanOrEqualToConstant: 860),
            wide,
            statusRow.topAnchor.constraint(equalTo: header.bottomAnchor, constant: 8),
            statusRow.leadingAnchor.constraint(equalTo: header.leadingAnchor),
            statusRow.trailingAnchor.constraint(lessThanOrEqualTo: header.trailingAnchor),
            scroll.topAnchor.constraint(equalTo: statusRow.bottomAnchor, constant: 10),
            scroll.leadingAnchor.constraint(equalTo: leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: bottomAnchor),
            document.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor),
            list.topAnchor.constraint(equalTo: document.topAnchor),
            list.bottomAnchor.constraint(equalTo: document.bottomAnchor, constant: -28),
            list.leadingAnchor.constraint(equalTo: header.leadingAnchor),
            list.trailingAnchor.constraint(equalTo: header.trailingAnchor)
        ])
        NotificationCenter.default.addObserver(self, selector: #selector(flagSettingsChanged), name: AshaFlags.changed, object: nil)
        rebuild()
    }
    required init?(coder: NSCoder) { fatalError() }

    func focusSearch() {
        window?.makeFirstResponder(search)
        search.currentEditor()?.selectAll(nil)
    }

    func controlTextDidChange(_ obj: Notification) { rebuild() }

    @objc private func flagSettingsChanged() { updateStatus() }

    @objc private func resetAll() {
        AshaFlags.shared.resetAll()
        rebuild()
    }

    @objc private func relaunch() { AshaFlags.relaunch() }

    private func updateStatus() {
        let flags = AshaFlags.shared
        var text = ashaText("WebKit flags apply to new tabs and after a restart. Flags in testing can break sites.")
        if flags.changedCount > 0 { text = ashaText("%d changed.", flags.changedCount) + " " + text }
        status.stringValue = text
        restart.isHidden = !flags.needsRestart
    }

    @objc private func rebuild() {
        updateStatus()
        let palette = AshaThemeStore.shared.selected.palette
        list.arrangedSubviews.forEach { $0.removeFromSuperview() }
        let query = search.stringValue.trimmingCharacters(in: .whitespaces).lowercased()
        let selected = scope.indexOfSelectedItem
        let flags = AshaFlags.shared.all.filter { flag in
            if AshaFlags.inSettings.contains(flag.key) { return false }
            if selected == 1, AshaFlags.shared.override(flag.key) == nil { return false }
            if selected >= 2, flag.group.rawValue != selected - 2 { return false }
            guard !query.isEmpty else { return true }
            return [flag.name, flag.details, flag.key, flag.category].contains { $0.lowercased().contains(query) }
        }
        guard !flags.isEmpty else {
            let empty = NSTextField(labelWithString: ashaText("Nothing found."))
            empty.textColor = palette.secondary
            empty.font = .systemFont(ofSize: 14)
            list.addArrangedSubview(empty)
            return
        }
        var group: AshaFlag.Group?
        for flag in flags {
            if flag.group != group {
                group = flag.group
                let label = NSTextField(labelWithString: flag.group.title)
                label.font = .systemFont(ofSize: 13, weight: .semibold)
                label.textColor = palette.accent
                if !list.arrangedSubviews.isEmpty { list.setCustomSpacing(18, after: list.arrangedSubviews.last!) }
                list.addArrangedSubview(label)
                list.setCustomSpacing(2, after: label)
            }
            let row = FlagRow(flag: flag, palette: palette)
            list.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: list.widthAnchor).isActive = true
        }
    }
}
