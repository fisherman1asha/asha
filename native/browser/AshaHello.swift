import AppKit

// "Hello?" The pigeon picks up. The person writes in their own words and sees everything that goes
// with them. Nothing leaves from here: a ready page opens on GitHub, and the person presses Send there.
@MainActor
final class AshaHello: NSObject, NSTextViewDelegate {
    static let shared = AshaHello()
    private static let limit = 3000
    private var sheet: NSWindow?, parent: NSWindow?, open: ((URL) -> Void)?
    private let text = NSTextView(), about = NSTextField(wrappingLabelWithString: ""), site = NSButton(checkboxWithTitle: "", target: nil, action: nil)
    private var go = NSButton(), copyButton = NSButton(), host: String?

    func show(over window: NSWindow?, host: String?, open: @escaping (URL) -> Void) {
        guard sheet == nil, let window else { return }
        self.host = host; self.open = open; parent = window
        let panel = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 520, height: 400), styleMask: [.titled], backing: .buffered, defer: true)
        panel.isReleasedWhenClosed = false
        let bird = NSImageView()
        bird.image = AshaPigeonPicture.calm
        bird.imageScaling = .scaleProportionallyUpOrDown
        bird.setAccessibilityElement(false)
        let title = NSTextField(labelWithString: ashaText("Hello? Pigeon speaking."))
        title.font = .systemFont(ofSize: 20, weight: .bold)
        let ask = NSTextField(wrappingLabelWithString: ashaText("What went wrong, or what is missing? Say it as you would to a friend."))
        ask.textColor = .secondaryLabelColor
        let heads = NSStackView(views: [title, ask])
        heads.orientation = .vertical; heads.alignment = .leading; heads.spacing = 4
        let top = NSStackView(views: [bird, heads])
        top.spacing = 14; top.alignment = .centerY

        text.delegate = self
        text.string = ""
        text.font = .systemFont(ofSize: 14)
        text.isRichText = false
        text.allowsUndo = true
        text.textContainerInset = NSSize(width: 6, height: 8)
        text.frame = NSRect(x: 0, y: 0, width: 460, height: 130)
        text.minSize = NSSize(width: 0, height: 130)
        text.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude)
        text.autoresizingMask = [.width]
        text.isVerticallyResizable = true
        text.textContainer?.widthTracksTextView = true
        text.setAccessibilityLabel(ashaText("What went wrong, or what is missing? Say it as you would to a friend."))
        let scroll = NSScrollView()
        scroll.documentView = text
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder

        site.title = host.map { ashaText("Say which site it was: %@", $0) } ?? ""
        site.isHidden = host == nil
        site.state = .on
        site.target = self; site.action = #selector(changed)
        about.font = .systemFont(ofSize: 12)
        about.textColor = .secondaryLabelColor

        go = NSButton(title: ashaText("Continue on GitHub"), target: self, action: #selector(send))
        go.keyEquivalent = "\r"; go.keyEquivalentModifierMask = .command
        copyButton = NSButton(title: ashaText("Copy"), target: self, action: #selector(copyAll))
        let cancel = NSButton(title: ashaText("Cancel"), target: self, action: #selector(close))
        cancel.keyEquivalent = "\u{1b}"
        let gap = NSView()
        gap.setContentHuggingPriority(.init(1), for: .horizontal)
        let row = NSStackView(views: [copyButton, gap, cancel, go])

        let stack = NSStackView(views: [top, scroll, site, about, row])
        stack.orientation = .vertical; stack.alignment = .leading; stack.spacing = 12
        stack.edgeInsets = NSEdgeInsets(top: 20, left: 22, bottom: 18, right: 22)
        stack.translatesAutoresizingMaskIntoConstraints = false
        let content = NSView()
        content.addSubview(stack)
        panel.contentView = content
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: content.topAnchor), stack.bottomAnchor.constraint(equalTo: content.bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor), stack.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            content.widthAnchor.constraint(equalToConstant: 520),
            bird.widthAnchor.constraint(equalToConstant: 84), bird.heightAnchor.constraint(equalToConstant: 80),
            scroll.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -44), scroll.heightAnchor.constraint(equalToConstant: 130),
            row.widthAnchor.constraint(equalTo: scroll.widthAnchor), about.widthAnchor.constraint(equalTo: scroll.widthAnchor), top.widthAnchor.constraint(equalTo: scroll.widthAnchor)
        ])
        sheet = panel
        changed()
        window.beginSheet(panel) { [weak self] _ in self?.sheet = nil }
        panel.makeFirstResponder(text)
    }

    func textDidChange(_ notification: Notification) { changed() }
    private var words: String { String(text.string.trimmingCharacters(in: .whitespacesAndNewlines).prefix(Self.limit)) }

    // What goes along with the words, in the very letters it goes in.
    private var facts: String {
        var out = [Self.version, Self.system, Self.chip].filter { !$0.isEmpty }
        if let host, site.state == .on { out.append(host) }
        return out.joined(separator: " · ")
    }
    @objc private func changed() {
        go.isEnabled = !words.isEmpty
        copyButton.isEnabled = !words.isEmpty
        about.stringValue = ashaText("Goes along: %@", facts) + "\n" + ashaText("GitHub needs an account there, and everyone can read what is sent, so no passwords. No account? Copy it and send it to whoever gave you Asha.")
    }

    static func address(_ words: String, facts: String) -> URL? {
        let line = words.split(whereSeparator: \.isNewline).first.map(String.init) ?? words
        var parts = URLComponents(string: "https://github.com/fisherman1asha/asha/issues/new")
        parts?.queryItems = [URLQueryItem(name: "title", value: line.count > 80 ? String(line.prefix(79)) + "…" : line), URLQueryItem(name: "body", value: words + "\n\n---\n" + facts)]
        // A plus sign would be read as a space there.
        let query = parts?.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        parts?.percentEncodedQuery = query
        return parts?.url
    }
    @objc private func send() {
        guard !words.isEmpty, let url = Self.address(words, facts: facts) else { return }
        let open = self.open
        close()
        open?(url)
    }
    @objc private func copyAll() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(words + "\n\n" + facts, forType: .string)
        copyButton.title = ashaText("Copied")
    }
    @objc private func close() { if let sheet { parent?.endSheet(sheet) }; open = nil }

    static var version: String { "Asha " + (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?") }
    static var system: String { let v = ProcessInfo.processInfo.operatingSystemVersion; return "macOS \(v.majorVersion).\(v.minorVersion)" + (v.patchVersion > 0 ? ".\(v.patchVersion)" : "") }
    static var chip: String {
        var size = 0
        guard sysctlbyname("machdep.cpu.brand_string", nil, &size, nil, 0) == 0, size > 1 else { return "" }
        var bytes = [CChar](repeating: 0, count: size)
        return sysctlbyname("machdep.cpu.brand_string", &bytes, &size, nil, 0) == 0 ? String(cString: bytes) : ""
    }
}
