import AppKit

// MARK: Panel

final class AshaChatPanel: NSView, NSTextFieldDelegate {
    var onClose: (() -> Void)?
    // Sharing the sidebar with the tabs, and where the line between them is dragged to (window y).
    var onSplit: (() -> Void)?
    var onExpand: (() -> Void)?
    private let expandButton = NSButton()
    private var largeColumn: [NSLayoutConstraint] = []
    private(set) var isLarge = false
    var onDivider: ((CGFloat) -> Void)?
    private let splitButton = NSButton()
    private let closeButton = NSButton()
    private let divider = AshaSplitHandle()
    private var headerTop: NSLayoutConstraint!
    private var tintedButtons: [NSButton] = []
    private var recolorAfterRun = false
    // The tab in front, described for the agent.
    var currentTab: (() -> String?)?

    private let bird = AshaPigeonView(height: 22)
    private let titleLabel = NSTextField(labelWithString: "")
    // The model is picked from the pigeon's own menu; its name takes no room here.
    private let backendButton = NSButton()
    private let transcript = NSStackView()
    private lazy var headerLeading: NSLayoutConstraint = NSLayoutConstraint()
    private let scroll = NSScrollView()
    private weak var transcriptView: AshaTranscriptView?
    private let input = AshaChatInput()
    private let sendButton = NSButton()
    private let attachButton = NSButton()
    private let voiceButton = NSButton()
    // Voice: the orb takes the message field's place while it is on.
    private var voice: AshaVoice?
    private let voiceStrip = NSView()
    private let orb = AshaVoiceOrb(frame: .zero)
    private let voiceStatus = NSTextField(labelWithString: "")
    private let voiceHeard = NSTextField(wrappingLabelWithString: "")
    private let voiceLanguage = NSButton()
    private var field: NSView!
    // The text beside the buttons, or above them once it is longer.
    private lazy var besideButtons = [input.trailingAnchor.constraint(equalTo: voiceButton.leadingAnchor, constant: -2),
                                      input.bottomAnchor.constraint(equalTo: field.bottomAnchor, constant: -10)]
    private lazy var aboveButtons = [input.trailingAnchor.constraint(equalTo: field.trailingAnchor, constant: -11),
                                     input.bottomAnchor.constraint(equalTo: sendButton.topAnchor, constant: -6)]
    private var inputBeside: [NSLayoutConstraint] = []
    private var editedWidth: CGFloat = 0
    private var fitPending = false
    private var aboveField: NSLayoutConstraint!
    private var aboveVoice: NSLayoutConstraint!
    // Files waiting to go with the next message, listed above the text.
    private let pendingList = NSStackView()
    private var pending: [AshaChatAttachment] = []
    private var inputTop: NSLayoutConstraint!
    // The message field grows with its text, up to eight lines.
    private var inputHeight: NSLayoutConstraint!
    private let notice = NSStackView()
    private let noticeText = NSTextField(wrappingLabelWithString: "")
    private var backends: [AshaChatBackend] = []
    private var session: String?
    private var sessionBackend: AshaChatBackend?
    private var run: AshaChatTask?
    private var conversation = AshaAPIConversation()
    private var answer: AshaMessageText?
    private var answerText = ""
    private var lastStep: NSTextField?
    // This answer's steps; their "…" goes once the step is over.
    private var openSteps: [NSTextField] = []
    // The chat as it is kept in the history, and where its current answer is.
    private var record: AshaChatRecord?
    private var answerTurn: Int?
    private var showingRecent = false
    // The transcript starts under the notice when there is one, else under the header.
    private var belowNotice: NSLayoutConstraint!
    private var belowHeader: NSLayoutConstraint!
    // After an edit, Claude Code and Codex are told the earlier version is void.
    private var edited = false

    override init(frame: NSRect) {
        super.init(frame: frame)
        translatesAutoresizingMaskIntoConstraints = false
        let palette = AshaChatColors.current

        let title = titleLabel
        title.stringValue = AshaPigeon.title
        bird.isHidden = !AshaPigeon.isOn
        title.font = .systemFont(ofSize: 12, weight: .semibold)
        title.textColor = .secondaryLabelColor
        // In a narrow sidebar the name gives way, never the buttons.
        title.lineBreakMode = .byTruncatingTail
        title.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        backendButton.title = ""
        backendButton.isBordered = false
        backendButton.image = NSImage(systemSymbolName: "chevron.down", accessibilityDescription: ashaText("Agent"))
        backendButton.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 8, weight: .bold)
        backendButton.contentTintColor = palette.secondary
        backendButton.imagePosition = .imageTrailing
        backendButton.lineBreakMode = .byTruncatingTail
        backendButton.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        backendButton.target = self
        backendButton.action = #selector(showBackends)
        backendButton.setAccessibilityLabel(ashaText("Agent"))
        backendButton.isHidden = true
        let newChat = Self.button("square.and.pencil", ashaText("New Chat"), self, #selector(newChat))
        let close = Self.button("sidebar.squares.left", ashaText("Show Tabs"), self, #selector(closePanel))
        for (button, from) in [(expandButton, Self.button("arrow.up.left.and.arrow.down.right", ashaText("Big Chat"), self, #selector(toggleLarge))),
                               (splitButton, Self.button("rectangle.split.1x2", ashaText("Share Sidebar with Tabs"), self, #selector(toggleSplit))), (closeButton, close)] {
            button.isBordered = false
            button.image = from.image
            button.symbolConfiguration = from.symbolConfiguration
            button.contentTintColor = from.contentTintColor
            button.target = from.target
            button.action = from.action
            button.toolTip = from.toolTip
            button.setAccessibilityLabel(from.toolTip)
        }
        divider.onDrag = { [weak self] y in self?.onDivider?(y) }
        divider.isHidden = true
        divider.translatesAutoresizingMaskIntoConstraints = false
        addSubview(divider)
        tintedButtons = [newChat, expandButton, splitButton, closeButton]
        let buttons = NSStackView(views: [newChat, expandButton, splitButton, closeButton])
        buttons.spacing = 2
        let header = NSStackView(views: [bird, title, backendButton, NSView(), buttons])
        headerLeading = header.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 15)
        header.orientation = .horizontal
        header.spacing = 4
        header.alignment = .centerY

        transcript.orientation = .vertical
        transcript.alignment = .leading
        transcript.spacing = 10
        transcript.edgeInsets = NSEdgeInsets(top: 4, left: 0, bottom: 8, right: 0)
        transcript.translatesAutoresizingMaskIntoConstraints = false
        let document = AshaTranscriptView()
        document.onLeave = { [weak self] in self?.focusInput() }
        document.onType = { [weak self] text in (self?.input.currentEditor() as? NSTextView)?.insertText(text, replacementRange: NSRange(location: NSNotFound, length: 0)) }
        transcriptView = document
        document.translatesAutoresizingMaskIntoConstraints = false
        document.addSubview(transcript)
        scroll.documentView = document
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true

        noticeText.font = .systemFont(ofSize: 12)
        noticeText.textColor = palette.secondary
        let allow = NSButton(title: ashaText("Allow Agents"), target: self, action: #selector(allowAgents))
        allow.controlSize = .small
        notice.orientation = .vertical
        notice.alignment = .leading
        notice.spacing = 6
        notice.addArrangedSubview(noticeText)
        notice.addArrangedSubview(allow)

        input.placeholderString = AshaPigeon.placeholder
        input.font = .systemFont(ofSize: 13)
        input.isBezeled = false
        input.drawsBackground = false
        input.focusRingType = .none
        input.lineBreakMode = .byWordWrapping
        input.usesSingleLineMode = false
        input.cell?.wraps = true
        input.cell?.isScrollable = false
        input.maximumNumberOfLines = 0
        input.delegate = self
        input.setAccessibilityLabel(ashaText("Message"))
        sendButton.isBordered = false
        sendButton.target = self
        sendButton.action = #selector(sendOrStop)
        sendButton.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 17, weight: .regular)
        sendButton.contentTintColor = palette.accent
        attachButton.isBordered = false
        attachButton.image = NSImage(systemSymbolName: "paperclip", accessibilityDescription: nil)
        attachButton.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 13, weight: .regular)
        attachButton.contentTintColor = palette.secondary
        attachButton.target = self
        attachButton.action = #selector(chooseFiles)
        attachButton.toolTip = ashaText("Attach Files")
        attachButton.setAccessibilityLabel(attachButton.toolTip)
        voiceButton.isBordered = false
        voiceButton.image = NSImage(systemSymbolName: "waveform", accessibilityDescription: nil)
        voiceButton.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 13, weight: .regular)
        voiceButton.contentTintColor = palette.secondary
        voiceButton.target = self
        voiceButton.action = #selector(startVoice)
        voiceButton.toolTip = ashaText("Talk")
        voiceButton.setAccessibilityLabel(voiceButton.toolTip)
        pendingList.orientation = .vertical
        pendingList.alignment = .leading
        pendingList.spacing = 2
        let field = NSView()
        field.wantsLayer = true
        field.layer?.cornerRadius = 11
        field.layer?.backgroundColor = palette.text.withAlphaComponent(0.07).cgColor
        self.field = field
        for view in [pendingList, input, voiceButton, attachButton, sendButton] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            field.addSubview(view)
        }

        voiceStatus.font = .systemFont(ofSize: 12, weight: .semibold)
        voiceStatus.textColor = palette.secondary
        voiceStatus.alignment = .center
        voiceHeard.font = .systemFont(ofSize: 13)
        voiceHeard.textColor = palette.text
        voiceHeard.alignment = .center
        voiceHeard.maximumNumberOfLines = 3
        voiceHeard.lineBreakMode = .byTruncatingHead
        orb.onPress = { [weak self] in self?.pressOrb() }
        let endVoice = Self.button("xmark", ashaText("End Voice"), self, #selector(endVoice))
        tintedButtons.append(endVoice)
        voiceLanguage.isBordered = false
        voiceLanguage.font = .systemFont(ofSize: 11, weight: .semibold)
        voiceLanguage.contentTintColor = palette.secondary
        voiceLanguage.target = self
        voiceLanguage.action = #selector(switchVoiceLanguage)
        voiceLanguage.toolTip = ashaText("Language You Speak")
        voiceStrip.isHidden = true
        for view in [orb, voiceStatus, voiceHeard, endVoice, voiceLanguage] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            voiceStrip.addSubview(view)
        }
        NSLayoutConstraint.activate([
            orb.topAnchor.constraint(equalTo: voiceStrip.topAnchor),
            orb.centerXAnchor.constraint(equalTo: voiceStrip.centerXAnchor),
            orb.widthAnchor.constraint(equalToConstant: 120),
            orb.heightAnchor.constraint(equalToConstant: 120),
            voiceStatus.topAnchor.constraint(equalTo: orb.bottomAnchor, constant: 2),
            voiceStatus.leadingAnchor.constraint(equalTo: voiceStrip.leadingAnchor, constant: 15),
            voiceStatus.trailingAnchor.constraint(equalTo: voiceStrip.trailingAnchor, constant: -15),
            voiceHeard.topAnchor.constraint(equalTo: voiceStatus.bottomAnchor, constant: 4),
            voiceHeard.leadingAnchor.constraint(equalTo: voiceStrip.leadingAnchor, constant: 15),
            voiceHeard.trailingAnchor.constraint(equalTo: voiceStrip.trailingAnchor, constant: -15),
            voiceHeard.heightAnchor.constraint(greaterThanOrEqualToConstant: 34),
            voiceHeard.bottomAnchor.constraint(equalTo: voiceStrip.bottomAnchor, constant: -6),
            endVoice.topAnchor.constraint(equalTo: voiceStrip.topAnchor, constant: 4),
            endVoice.trailingAnchor.constraint(equalTo: voiceStrip.trailingAnchor, constant: -10),
            voiceLanguage.centerYAnchor.constraint(equalTo: endVoice.centerYAnchor),
            voiceLanguage.leadingAnchor.constraint(equalTo: voiceStrip.leadingAnchor, constant: 15)
        ])

        for view in [header, notice, scroll, field, voiceStrip] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        NSLayoutConstraint.activate([
            divider.topAnchor.constraint(equalTo: topAnchor),
            divider.leadingAnchor.constraint(equalTo: leadingAnchor),
            divider.trailingAnchor.constraint(equalTo: trailingAnchor),
            divider.heightAnchor.constraint(equalToConstant: 12),
            headerLeading,
            header.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            header.heightAnchor.constraint(equalToConstant: 22),
            notice.topAnchor.constraint(equalTo: header.bottomAnchor, constant: 9),
            notice.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 19),
            notice.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -19),
            scroll.leadingAnchor.constraint(equalTo: leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: trailingAnchor),
            document.leadingAnchor.constraint(equalTo: scroll.contentView.leadingAnchor),
            document.trailingAnchor.constraint(equalTo: scroll.contentView.trailingAnchor),
            document.topAnchor.constraint(equalTo: scroll.contentView.topAnchor),
            transcript.topAnchor.constraint(equalTo: document.topAnchor),
            // The content fills the chat's height at least, so a click under the
            // last message reaches it and clears the selection.
            transcript.bottomAnchor.constraint(lessThanOrEqualTo: document.bottomAnchor),
            {
                let hug = transcript.bottomAnchor.constraint(equalTo: document.bottomAnchor)
                hug.priority = .defaultLow
                return hug
            }(),
            document.heightAnchor.constraint(greaterThanOrEqualTo: scroll.contentView.heightAnchor),
            Self.yielding(transcript.leadingAnchor.constraint(equalTo: document.leadingAnchor, constant: 8)),
            Self.yielding(transcript.trailingAnchor.constraint(equalTo: document.trailingAnchor, constant: -8)),
            transcript.leadingAnchor.constraint(greaterThanOrEqualTo: document.leadingAnchor, constant: 8),
            transcript.trailingAnchor.constraint(lessThanOrEqualTo: document.trailingAnchor, constant: -8),
            Self.yielding(field.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8)),
            Self.yielding(field.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -8)),
            field.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: 8),
            field.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -8),
            field.bottomAnchor.constraint(equalTo: bottomAnchor),
            input.leadingAnchor.constraint(equalTo: field.leadingAnchor, constant: 11),
            voiceButton.trailingAnchor.constraint(equalTo: attachButton.leadingAnchor),
            voiceButton.centerYAnchor.constraint(equalTo: sendButton.centerYAnchor),
            voiceButton.widthAnchor.constraint(equalToConstant: 22),
            voiceButton.heightAnchor.constraint(equalToConstant: 24),
            voiceStrip.leadingAnchor.constraint(equalTo: leadingAnchor),
            voiceStrip.trailingAnchor.constraint(equalTo: trailingAnchor),
            voiceStrip.bottomAnchor.constraint(equalTo: bottomAnchor),
            pendingList.topAnchor.constraint(equalTo: field.topAnchor, constant: 9),
            pendingList.leadingAnchor.constraint(equalTo: field.leadingAnchor, constant: 9),
            pendingList.trailingAnchor.constraint(lessThanOrEqualTo: field.trailingAnchor, constant: -9),
            attachButton.trailingAnchor.constraint(equalTo: sendButton.leadingAnchor, constant: -1),
            attachButton.centerYAnchor.constraint(equalTo: sendButton.centerYAnchor),
            attachButton.widthAnchor.constraint(equalToConstant: 22),
            attachButton.heightAnchor.constraint(equalToConstant: 24),
            sendButton.trailingAnchor.constraint(equalTo: field.trailingAnchor, constant: -7),
            sendButton.bottomAnchor.constraint(equalTo: field.bottomAnchor, constant: -7),
            sendButton.widthAnchor.constraint(equalToConstant: 24),
            sendButton.heightAnchor.constraint(equalToConstant: 24)
        ])
        inputBeside = besideButtons
        NSLayoutConstraint.activate(besideButtons)
        aboveField = scroll.bottomAnchor.constraint(equalTo: field.topAnchor, constant: -8)
        aboveVoice = scroll.bottomAnchor.constraint(equalTo: voiceStrip.topAnchor, constant: -4)
        aboveField.isActive = true
        inputHeight = input.heightAnchor.constraint(equalToConstant: 17)
        inputHeight.isActive = true
        inputTop = input.topAnchor.constraint(equalTo: field.topAnchor, constant: 10)
        inputTop.isActive = true
        input.topAnchor.constraint(greaterThanOrEqualTo: pendingList.bottomAnchor, constant: 6).isActive = true
        registerForDraggedTypes([.fileURL, .png, .tiff])
        headerTop = header.topAnchor.constraint(equalTo: topAnchor, constant: 10)
        headerTop.isActive = true
        belowNotice = scroll.topAnchor.constraint(equalTo: notice.bottomAnchor, constant: 9)
        belowHeader = scroll.topAnchor.constraint(equalTo: header.bottomAnchor, constant: 6)
        belowHeader.isActive = true
        updateSendButton()
        NotificationCenter.default.addObserver(self, selector: #selector(recolor), name: AshaChatColors.changed, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(recolor), name: AshaThemeStore.changed, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(refreshNotice), name: AshaAgentServer.changed, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(findBackends), name: AshaAPIProvider.changed, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(pigeonChanged), name: AshaFlags.changed, object: nil)
        findBackends()
        showRecent()
    }

    // MARK: History

    // An empty chat lists the recent ones, in the same rows as the tabs.
    private func showRecent() {
        transcript.arrangedSubviews.forEach { $0.removeFromSuperview() }
        let records = AshaChatHistory.load().prefix(8)
        let greets = AshaPigeon.isOn
        showingRecent = greets || !records.isEmpty
        if greets { addRow(AshaPigeonGreeting()) }
        guard !records.isEmpty else { return }
        let heading = NSTextField(labelWithString: ashaText("Recent"))
        heading.font = .systemFont(ofSize: 12, weight: .semibold)
        heading.textColor = AshaChatColors.current.secondary
        addRow(Self.row(heading, tint: nil, vertical: 2))
        let formatter = RelativeDateTimeFormatter()
        formatter.locale = AshaLanguage.saved.locale
        formatter.unitsStyle = .short
        for record in records {
            let backend = AshaChatBackend(rawValue: record.backend)?.title ?? record.backend
            let detail = backend + " · " + formatter.localizedString(for: record.updated, relativeTo: Date())
            addRow(AshaChatRecentRow(title: record.title, detail: detail) { [weak self] in self?.reopen(record) })
        }
    }

    private func reopen(_ saved: AshaChatRecord) {
        endVoice()
        run?.stop()
        run = nil
        transcript.arrangedSubviews.forEach { $0.removeFromSuperview() }
        showingRecent = false
        answer = nil
        lastStep = nil
        openSteps.removeAll()
        record = saved
        answerTurn = nil
        if let backend = AshaChatBackend(rawValue: saved.backend), backends.contains(backend) {
            AshaChatBackend.saved = backend
            nameBackend()
        }
        sessionBackend = AshaChatBackend(rawValue: saved.backend)
        session = saved.session
        conversation = AshaAPIConversation()
        if let data = saved.messages, let messages = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] {
            conversation.messages = messages
        }
        renderTurns(saved.turns)
        closeSteps()
        refreshNotice()
        focusInput()
    }

    private func keepTurn(_ kind: AshaChatTurn.Kind, _ text: String) {
        record?.turns.append(AshaChatTurn(kind: kind, text: text))
    }

    private func saveRecord() {
        guard var saved = record else { return }
        saved.updated = Date()
        saved.session = session
        saved.backend = sessionBackend?.rawValue ?? saved.backend
        saved.messages = conversation.messages.isEmpty ? nil : try? JSONSerialization.data(withJSONObject: conversation.messages)
        record = saved
        AshaChatHistory.save(saved)
    }

    // Asked again whenever the panel opens, so a newly started Ollama shows up.
    @objc func findBackends() {
        AshaChatBackend.installed { [weak self] found in
            self?.backends = found
            self?.fillBackends()
            AshaChatModels.refresh(found) { self?.nameBackend() }
        }
    }

    required init?(coder: NSCoder) { fatalError() }

    private static func button(_ symbol: String, _ help: String, _ target: AnyObject, _ action: Selector) -> NSButton {
        let button = NSButton(image: NSImage(systemSymbolName: symbol, accessibilityDescription: help) ?? NSImage(), target: target, action: action)
        button.isBordered = false
        button.toolTip = help
        button.contentTintColor = AshaChatColors.current.accent
        button.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 12, weight: .semibold)
        return button
    }

    // Text put in the field for the user to finish, such as a quoted passage.
    func draft(_ text: String) {
        let written = input.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        input.stringValue = written.isEmpty ? text : written + "\n" + text
        focusInput()
        fitInput()
    }

    // The caret goes after what is already written, instead of selecting it all.
    func focusInput() {
        guard window?.makeFirstResponder(input) == true else { return }
        let end = (input.stringValue as NSString).length
        input.currentEditor()?.selectedRange = NSRange(location: end, length: 0)
    }
    var isTyping: Bool {
        guard let editor = window?.firstResponder as? NSTextView else { return false }
        return editor.delegate === input
    }

    private func fillBackends() {
        backendButton.isHidden = backends.isEmpty
        bird.onPress = backends.isEmpty ? nil : { [weak self] in self?.showBackends() }
        nameBackend()
        refreshNotice()
    }

    private var backend: AshaChatBackend? {
        backends.contains(AshaChatBackend.saved) ? AshaChatBackend.saved : backends.first
    }

    private func nameBackend() {
        let summary = backend.flatMap(AshaChatModels.summary)
        backendButton.toolTip = [backend?.title, summary].compactMap { $0 }.joined(separator: " · ")
        backendButton.attributedTitle = NSAttributedString(string: summary.map { $0 + " " } ?? "", attributes: [
            .font: NSFont.systemFont(ofSize: 11), .foregroundColor: NSColor.secondaryLabelColor])
    }

    @objc private func showBackends() {
        let menu = NSMenu()
        menu.autoenablesItems = false
        for (index, found) in backends.enumerated() {
            let item = NSMenuItem(title: found.title, action: #selector(backendChosen(_:)), keyEquivalent: "")
            item.target = self
            item.tag = index
            item.state = found == backend ? .on : .off
            menu.addItem(item)
        }
        if let backend { addModels(backend, to: menu) }
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: backendButton.isFlipped ? backendButton.bounds.maxY + 4 : -4), in: backendButton)
    }

    // The models this agent or service has now, then how hard the chosen one thinks.
    private func addModels(_ backend: AshaChatBackend, to menu: NSMenu) {
        func add(_ title: String, _ action: Selector?, _ value: String? = nil, on: Bool = false, to menu: NSMenu) {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
            item.target = self
            item.representedObject = value
            item.state = on ? .on : .off
            item.isEnabled = action != nil
            menu.addItem(item)
        }
        let chosen = AshaChatModels.chosen(backend), models = AshaChatModels.list(backend)
        menu.addItem(.separator())
        add(ashaText("Model"), nil, to: menu)
        add(ashaText("Default Model"), #selector(modelChosen(_:)), nil, on: chosen == nil, to: menu)
        for model in models.prefix(14) { add(model.name, #selector(modelChosen(_:)), model.id, on: model.id == chosen, to: menu) }
        if let chosen, !models.prefix(14).contains(where: { $0.id == chosen }) {
            add(AshaChatModels.readable(chosen), #selector(modelChosen(_:)), chosen, on: true, to: menu)
        }
        add(ashaText("Another Model…"), #selector(anotherModel), to: menu)
        let efforts = AshaChatModels.efforts(backend)
        guard !efforts.isEmpty else { return }
        let effort = AshaChatModels.usableEffort(backend)
        menu.addItem(.separator())
        add(ashaText("Thinking Effort"), nil, to: menu)
        add(ashaText("As the Model Decides"), #selector(effortChosen(_:)), nil, on: effort == nil, to: menu)
        for level in efforts { add(AshaChatModels.title(ofEffort: level), #selector(effortChosen(_:)), level, on: level == effort, to: menu) }
    }

    @objc private func modelChosen(_ sender: NSMenuItem) {
        guard let backend else { return }
        AshaChatModels.choose(sender.representedObject as? String, for: backend)
        nameBackend()
    }

    @objc private func effortChosen(_ sender: NSMenuItem) {
        guard let backend else { return }
        AshaChatModels.setEffort(sender.representedObject as? String, for: backend)
        nameBackend()
    }

    // A model that isn't in the list yet, by its exact name.
    @objc private func anotherModel() {
        guard let backend else { return }
        let alert = NSAlert()
        alert.messageText = ashaText("Another Model…")
        alert.informativeText = ashaText("Its exact name, such as claude-opus-5-6.")
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        field.stringValue = AshaChatModels.chosen(backend) ?? ""
        alert.accessoryView = field
        alert.addButton(withTitle: ashaText("Use"))
        alert.addButton(withTitle: ashaText("Cancel"))
        alert.window.initialFirstResponder = field
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let name = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        AshaChatModels.choose(name.isEmpty ? nil : name, for: backend)
        nameBackend()
    }

    @objc private func backendChosen(_ sender: NSMenuItem) {
        guard backends.indices.contains(sender.tag) else { return }
        AshaChatBackend.saved = backends[sender.tag]
        nameBackend()
        refreshNotice()
    }

    @objc private func refreshNotice() {
        if backends.isEmpty {
            noticeText.stringValue = ashaText("The chat runs Claude Code or Codex, paid by your subscription to it, a model from Ollama on this Mac, free, or an API with your own key, set in Settings › General. Set one up, then open the chat again.")
            notice.arrangedSubviews.last?.isHidden = true
            notice.isHidden = false
        } else if backend?.provider == nil, !AshaAgentServer.shared.isRunning {
            noticeText.stringValue = ashaText("The agent needs Code Agents on to see and use your tabs. Private windows stay hidden from it.")
            notice.arrangedSubviews.last?.isHidden = false
            notice.isHidden = false
        } else {
            notice.isHidden = true
        }
        belowHeader.isActive = notice.isHidden
        belowNotice.isActive = !notice.isHidden
        updateSendButton()
    }

    @objc private func allowAgents() { AshaAgentServer.shared.isEnabled = true }

    @objc private func closePanel() { onClose?() }

    // A new chat with the recent ones listed and the first picked: the arrows
    // move between them, Return opens one, typing starts the new chat.
    func showChats() {
        newChat()
        if showingRecent { _ = transcriptView?.pickEdge(first: true) }
    }

    @objc private func newChat() {
        endVoice()
        run?.stop()
        run = nil
        session = nil
        conversation = AshaAPIConversation()
        record = nil
        answerTurn = nil
        answer = nil
        lastStep = nil
        openSteps.removeAll()
        showRecent()
        updateSendButton()
        focusInput()
    }

    func controlTextDidChange(_ notification: Notification) { fitInput() }

    private func fitInput() {
        let font = input.font ?? .systemFont(ofSize: 13)
        let line = NSLayoutManager().defaultLineHeight(for: font)
        let text = (input.currentEditor() as? NSTextView)?.string ?? input.stringValue
        // A short text shares the line with the buttons; a longer one goes above
        // them and has the whole width.
        let beside = voiceButton.frame.minX - input.frame.minX - 8
        let single = (text as NSString).size(withAttributes: [.font: font]).width
        let across = beside > 0 && (text.contains("\n") || single > beside)
        if across != inputBeside.isEmpty {
            inputBeside = across ? [] : besideButtons
            NSLayoutConstraint.deactivate(across ? besideButtons : aboveButtons)
            NSLayoutConstraint.activate(across ? aboveButtons : besideButtons)
            layoutSubtreeIfNeeded()
        }
        let width = max(input.bounds.width - 4, 40)
        let measured = (text.isEmpty ? " " : text + (text.hasSuffix("\n") ? " " : ""))
            .boundingRect(with: NSSize(width: width, height: .greatestFiniteMagnitude),
                          options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: [.font: font]).height
        let height = min(max(line, ceil(measured)), line * 8)
        // Never isScrollable, not even for a long text: turning it on turns wrapping
        // off for good, and every later message ran on in one cut line.
        input.cell?.wraps = true
        let resized = abs(inputHeight.constant - height) > 0.5 || abs(editedWidth - input.bounds.width) > 0.5
        if resized {
            inputHeight.constant = height
            layoutSubtreeIfNeeded()
            editedWidth = input.bounds.width
        }
        guard let window, let editor = input.currentEditor() as? NSTextView, !editor.hasMarkedText() else { return }
        // The field editor keeps the frame it had when typing began, so new lines
        // stayed out of sight. Typing starts again in the new frame, with the
        // text and the caret where they were.
        if resized {
            let range = editor.selectedRange()
            input.validateEditing()
            window.makeFirstResponder(nil)
            window.makeFirstResponder(input)
            input.currentEditor()?.selectedRange = range
        }
        // The window's fields share one editor, and the address bar leaves it set
        // for a single endless line.
        guard let live = input.currentEditor() as? NSTextView, let container = live.textContainer, let clip = live.superview else { return }
        live.isHorizontallyResizable = false
        live.isVerticallyResizable = true
        live.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude)
        container.widthTracksTextView = true
        if abs(live.frame.width - clip.bounds.width) > 0.5 { live.setFrameSize(NSSize(width: clip.bounds.width, height: live.frame.height)) }
        live.scrollRangeToVisible(live.selectedRange())
    }

    // A narrower or wider chat wraps the text being written again too.
    override func layout() {
        super.layout()
        guard !fitPending, abs(editedWidth - input.bounds.width) > 0.5 else { return }
        fitPending = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.fitPending = false
            self.fitInput()
        }
    }

    // Whether the caret sits on the field's first (or last) visual line.
    private static func caretOnEdge(_ textView: NSTextView, top: Bool) -> Bool {
        guard let layout = textView.layoutManager, let container = textView.textContainer else { return true }
        let length = (textView.string as NSString).length
        guard length > 0 else { return true }
        layout.ensureLayout(for: container)
        let caret = textView.selectedRange()
        let index = top ? caret.location : min(caret.location + caret.length, length)
        func line(_ char: Int) -> NSRect {
            let glyph = layout.glyphIndexForCharacter(at: min(char, length - 1))
            var rect = layout.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
            // A caret after a final line break sits on an empty line below.
            if char == length, (textView.string as NSString).character(at: length - 1) == 10 { rect.origin.y += rect.height }
            return rect
        }
        let here = line(index).minY
        return top ? here <= line(0).minY : here >= line(length).minY
    }

    func scrollConversation(by delta: CGFloat) {
        guard let document = scroll.documentView else { return }
        let clip = scroll.contentView
        let maxY = max(0, document.frame.height - clip.bounds.height)
        var origin = clip.bounds.origin
        origin.y = min(max(origin.y + delta, 0), maxY)
        clip.scroll(to: origin)
        scroll.reflectScrolledClipView(clip)
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        // Option-Up leaves the field for the last message.
        if let event = NSApp.currentEvent, event.type == .keyDown, event.modifierFlags.contains(.option), event.keyCode == 126 || event.keyCode == 125 {
            if event.keyCode == 126 { _ = transcriptView?.pickLast() }
            return true
        }
        // Up and Down scroll the conversation unless the caret still has a line
        // to move to in the field; Page Up and Page Down always scroll it.
        switch selector {
        case #selector(NSResponder.moveUp(_:)) where Self.caretOnEdge(textView, top: true):
            scrollConversation(by: -48); return true
        case #selector(NSResponder.moveDown(_:)) where Self.caretOnEdge(textView, top: false):
            scrollConversation(by: 48); return true
        case #selector(NSResponder.scrollPageUp(_:)), #selector(NSResponder.pageUp(_:)):
            scrollConversation(by: -scroll.contentView.bounds.height * 0.85); return true
        case #selector(NSResponder.scrollPageDown(_:)), #selector(NSResponder.pageDown(_:)):
            scrollConversation(by: scroll.contentView.bounds.height * 0.85); return true
        default: break
        }
        // Return sends; Option-Return or Shift-Return starts a new line.
        guard selector == #selector(NSResponder.insertNewline(_:)) else { return false }
        if let flags = NSApp.currentEvent?.modifierFlags, flags.contains(.option) || flags.contains(.shift) {
            textView.insertNewlineIgnoringFieldEditor(nil)
            fitInput()
            return true
        }
        sendOrStop()
        return true
    }

    // The flag was switched: the name, the bird and an empty chat follow at once.
    @objc private func pigeonChanged() {
        let on = AshaPigeon.isOn
        guard bird.isHidden == on else { return }
        bird.isHidden = !on
        titleLabel.stringValue = AshaPigeon.title
        input.placeholderString = AshaPigeon.placeholder
        if run == nil, showingRecent || record == nil { showRecent() }
    }

    private func updateSendButton() {
        let running = run != nil
        if !running { bird.mood = .idle } else if bird.mood == .idle || bird.mood == .sulking { bird.mood = .thinking }
        sendButton.image = NSImage(systemSymbolName: running ? "stop.circle.fill" : "arrow.up.circle.fill", accessibilityDescription: nil)
        sendButton.toolTip = running ? ashaText("Stop") : ashaText("Send")
        sendButton.setAccessibilityLabel(sendButton.toolTip)
        sendButton.isEnabled = running || canSend
        attachButton.isEnabled = !running
        voiceButton.isEnabled = canSend
    }

    private var canSend: Bool {
        guard let backend else { return false }
        return backend.provider != nil || AshaAgentServer.shared.isRunning
    }

    @objc private func sendOrStop() {
        if let run { run.stop(); return }
        var text = input.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.isEmpty, !pending.isEmpty { text = ashaText("Look at what I attached.") }
        guard !text.isEmpty, let backend, canSend else { return }
        input.stringValue = ""
        fitInput()
        if sessionBackend != backend { session = nil; conversation = AshaAPIConversation() }
        sessionBackend = backend
        if showingRecent {
            transcript.arrangedSubviews.forEach { $0.removeFromSuperview() }
            showingRecent = false
        }
        let files = pending
        pending = []
        showPending()
        if record == nil { record = AshaChatRecord(backend: backend.rawValue, title: AshaChatRecord.title(for: text)) }
        // Under a report the agent starts anew and is told what the report said.
        let before = session == nil && conversation.messages.isEmpty ? AshaReport.context(record) : ""
        keepTurn(.user, text)
        let userTurn = (record?.turns.count ?? 1) - 1
        record?.turns[userTurn].mark = conversation.messages.count
        answerTurn = nil
        add(text, user: true, turn: userTurn)
        if !files.isEmpty {
            let stored = files.map(\.url.lastPathComponent).joined(separator: "\n")
            keepTurn(.files, stored)
            addFilesLine(stored)
        }
        answerText = ""
        answer = nil
        lastStep = nil
        var prompt = voice == nil ? before + text : before + text + "\n\n(" + AshaVoice.hint + ")"
        if edited, backend.provider == nil {
            prompt = "(I edited my previous message: forget it and your answer to it, and answer this one instead.)\n\n" + prompt
        }
        edited = false
        if let provider = backend.provider {
            guard let model = backend.model, !model.isEmpty else {
                add(ashaText("Choose a model for %@ in Settings › General.", backend.title), user: false, failed: true)
                return
            }
            run = AshaChatAPIRun(provider: provider, model: model, prompt: prompt, files: files, tab: currentTab?(), conversation: conversation,
                                 host: AshaAgentServer.shared.host) { [weak self] event in self?.handle(event) }
            updateSendButton()
            return
        }
        do {
            run = try AshaChatRun(backend: backend, prompt: prompt, files: files, session: session, tab: currentTab?()) { [weak self] event in
                self?.handle(event)
            }
        } catch {
            add(ashaText("The agent didn't start: %@", error.localizedDescription), user: false, failed: true)
        }
        updateSendButton()
    }

    private func handle(_ event: AshaChatEvent) {
        switch event {
        case let .session(id):
            session = id
            record?.session = id
        case let .text(chunk):
            answerText += chunk
            let shown = AshaChatParser.plain(answerText).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !shown.isEmpty else { return }
            bird.mood = .talking
            closeSteps()
            if let answer { answer.stringValue = shown } else { answer = add(shown, user: false) }
            voice?.answer(shown)
            if let answerTurn, record?.turns.indices.contains(answerTurn) == true {
                record?.turns[answerTurn].text = shown
            } else {
                keepTurn(.answer, shown)
                answerTurn = (record?.turns.count ?? 1) - 1
            }
            lastStep = nil
        case let .step(tool):
            // A new step ends the text before it; what follows is a new answer.
            if let answer { voice?.answerBreak(answer.stringValue); self.answer = nil; answerTurn = nil; answerText = "" }
            bird.mood = .reading
            let title = AshaPigeon.stepTitle(tool)
            if let lastStep, lastStep.stringValue.hasPrefix(title) { return }
            lastStep = addStep(title)
            keepTurn(.step, title)
        case .done:
            finish()
        case let .failure(message):
            add(message, user: false, failed: true)
            keepTurn(.failure, message)
            finish()
            if message != ashaText("Stopped.") { bird.mood = .sulking }
        }
    }

    private func finish() {
        voice?.runFinished(answer?.stringValue ?? "")
        closeSteps()
        saveRecord()
        answerTurn = nil
        run = nil
        answer = nil
        lastStep = nil
        updateSendButton()
        if recolorAfterRun { recolor() }
    }

    @discardableResult
    private func add(_ text: String, user: Bool, failed: Bool = false, turn: Int? = nil) -> AshaMessageText {
        let palette = AshaChatColors.current
        let label = AshaMessageText(text, color: failed ? .systemRed : palette.text)
        let bubble = Self.row(label, tint: user ? palette.accent.withAlphaComponent(0.14) : nil, vertical: user ? 9 : 0)
        if failed {
            addRow(bubble)
        } else {
            // Copy under every message, and Edit under the user's own, shown on hover.
            var actions: [NSButton] = []
            if user, let turn {
                let editButton = AshaMessageRow.action("pencil", ashaText("Edit")) { [weak self, weak label] row in
                    guard let self, let label else { return }
                    self.editMessage(label.stringValue, turn: turn, row: row)
                }
                actions.append(editButton)
            }
            actions.append(AshaMessageRow.copyAction { [weak label] in label?.stringValue ?? "" })
            addRow(AshaMessageRow(bubble: bubble, actions: actions, trailing: user))
        }
        scrollToEnd()
        return label
    }

    // The message goes back into the field; it and everything after it leave the chat.
    private func editMessage(_ text: String, turn: Int, row: NSView) {
        endVoice()
        run?.stop()
        run = nil
        guard let index = transcript.arrangedSubviews.firstIndex(of: row) else { return }
        for view in transcript.arrangedSubviews[index...] { view.removeFromSuperview() }
        if let mark = record?.turns[safe: turn]?.mark, mark <= conversation.messages.count {
            conversation.messages.removeSubrange(mark...)
        } else {
            edited = true
        }
        if let count = record?.turns.count, turn < count { record?.turns.removeSubrange(turn...) }
        answer = nil
        answerTurn = nil
        lastStep = nil
        openSteps.removeAll()
        input.stringValue = text
        fitInput()
        updateSendButton()
        focusInput()
        input.currentEditor()?.selectedRange = NSRange(location: (text as NSString).length, length: 0)
    }

    private func addRow(_ row: NSView) {
        transcript.addArrangedSubview(row)
        row.widthAnchor.constraint(equalTo: transcript.widthAnchor).isActive = true
    }

    // The tab list's geometry: rows 8 in from the sidebar, 11 inside, corners of 11.
    private static func row(_ content: NSView, tint: NSColor?, vertical: CGFloat) -> NSView {
        let row = NSView()
        row.translatesAutoresizingMaskIntoConstraints = false
        if let tint {
            row.wantsLayer = true
            row.layer?.cornerRadius = 11
            row.layer?.backgroundColor = tint.cgColor
        }
        content.translatesAutoresizingMaskIntoConstraints = false
        row.addSubview(content)
        NSLayoutConstraint.activate([
            content.topAnchor.constraint(equalTo: row.topAnchor, constant: vertical),
            content.bottomAnchor.constraint(equalTo: row.bottomAnchor, constant: -vertical),
            content.leadingAnchor.constraint(equalTo: row.leadingAnchor, constant: 11),
            content.trailingAnchor.constraint(lessThanOrEqualTo: row.trailingAnchor, constant: -11)
        ])
        return row
    }


    private func closeSteps() {
        for step in openSteps where step.stringValue.hasSuffix("…") { step.stringValue = String(step.stringValue.dropLast()) }
        openSteps.removeAll()
    }

    private func renderTurns(_ turns: [AshaChatTurn]) {
        for (index, turn) in turns.enumerated() {
            switch turn.kind {
            case .user: add(turn.text, user: true, turn: index)
            case .answer: add(turn.text, user: false)
            case .failure: add(turn.text, user: false, failed: true)
            case .step: _ = addStep(turn.text)
            case .files: addFilesLine(turn.text)
            }
        }
        closeSteps()
        if isLarge {
            // A saved chat opened in the big chat takes its full width.
            DispatchQueue.main.async { [weak self] in self?.refreshWrapping() }
        }
    }

    // The theme's colours, or chrome.css's when it draws the interface.
    @objc private func recolor() {
        let colors = AshaChatColors.current
        backendButton.contentTintColor = colors.secondary
        noticeText.textColor = colors.secondary
        sendButton.contentTintColor = colors.accent
        attachButton.contentTintColor = colors.secondary
        voiceButton.contentTintColor = colors.secondary
        for button in tintedButtons { button.contentTintColor = colors.accent }
        field.layer?.backgroundColor = colors.text.withAlphaComponent(0.07).cgColor
        voiceStatus.textColor = colors.secondary
        voiceHeard.textColor = colors.text
        voiceLanguage.contentTintColor = colors.secondary
        orb.updateColors()
        showPending()
        // Messages are drawn again in the new colours, once nothing is being written.
        guard run == nil else { recolorAfterRun = true; return }
        recolorAfterRun = false
        if showingRecent || record == nil { showRecent(); return }
        if let record {
            transcript.arrangedSubviews.forEach { $0.removeFromSuperview() }
            answer = nil
            lastStep = nil
            openSteps.removeAll()
            renderTurns(record.turns)
        }
    }

    // MARK: Sharing the sidebar

    @objc private func toggleSplit() { onSplit?() }
    @objc private func toggleLarge() { onExpand?() }

    // Gives way to the big chat's centred column. Below the window's own size
    // (500), or the column's limit would shrink the window to fit it.
    private static func yielding(_ constraint: NSLayoutConstraint) -> NSLayoutConstraint {
        constraint.priority = NSLayoutConstraint.Priority(490)
        return constraint
    }

    // Command-plus and Command-minus while in the chat, kept for every chat.
    private static var textZoom: CGFloat {
        get { let value = UserDefaults.standard.double(forKey: "asha-chat-zoom"); return value == 0 ? 1 : CGFloat(value) }
        set { UserDefaults.standard.set(Double(newValue), forKey: "asha-chat-zoom") }
    }
    private var textSize: CGFloat { ((isLarge ? 16 : 13) * Self.textZoom).rounded() }

    // A factor makes the text larger or smaller; nil puts back the usual size.
    func zoom(_ factor: CGFloat?) {
        Self.textZoom = factor.map { min(max(Self.textZoom * $0, 0.7), 2.5) } ?? 1
        AshaMessageText.fontSize = textSize
        input.font = .systemFont(ofSize: textSize)
        layoutSubtreeIfNeeded()
        refreshWrapping()
        fitInput()
    }

    // The big chat fills the page's place: a centred column, larger text.
    func setLarge(_ on: Bool) {
        guard on != isLarge else { return }
        isLarge = on
        if largeColumn.isEmpty, let document = scroll.documentView {
            largeColumn = [
                transcript.centerXAnchor.constraint(equalTo: document.centerXAnchor),
                transcript.widthAnchor.constraint(lessThanOrEqualToConstant: 760),
                field.centerXAnchor.constraint(equalTo: centerXAnchor),
                field.widthAnchor.constraint(lessThanOrEqualToConstant: 820)
            ]
        }
        if on { NSLayoutConstraint.activate(largeColumn) } else { NSLayoutConstraint.deactivate(largeColumn) }
        let size = textSize
        AshaMessageText.fontSize = size
        input.font = .systemFont(ofSize: size)
        expandButton.image = NSImage(systemSymbolName: on ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right", accessibilityDescription: nil)
        expandButton.toolTip = on ? ashaText("Small Chat") : ashaText("Big Chat")
        expandButton.setAccessibilityLabel(expandButton.toolTip)
        splitButton.isHidden = on
        if on {
            closeButton.toolTip = ashaText("Close Chat")
            closeButton.image = NSImage(systemSymbolName: "xmark", accessibilityDescription: nil)
            closeButton.setAccessibilityLabel(closeButton.toolTip)
        }
        layoutSubtreeIfNeeded()
        refreshWrapping()
        fitInput()
    }

    // Every message wraps to the width it has now.
    func refreshWrapping() {
        func walk(_ view: NSView) {
            if let text = view as? AshaMessageText { text.refreshWrap() }
            view.subviews.forEach(walk)
        }
        walk(transcript)
        layoutSubtreeIfNeeded()
    }

    func setSplit(_ on: Bool) {
        divider.isHidden = !on
        headerTop.constant = on ? 14 : 10
        splitButton.image = NSImage(systemSymbolName: on ? "rectangle" : "rectangle.split.1x2", accessibilityDescription: nil)
        splitButton.toolTip = on ? ashaText("Chat Only") : ashaText("Share Sidebar with Tabs")
        splitButton.setAccessibilityLabel(splitButton.toolTip)
        // The big chat keeps its own close button.
        guard !isLarge else { return }
        closeButton.toolTip = on ? ashaText("Close Chat") : ashaText("Show Tabs")
        closeButton.image = NSImage(systemSymbolName: on ? "xmark" : "sidebar.squares.left", accessibilityDescription: nil)
        closeButton.setAccessibilityLabel(closeButton.toolTip)
    }

    // Under the player: the button that shares the sidebar brings the chat back to it.
    func setDocked(_ on: Bool) {
        guard on, !isLarge else { return }
        splitButton.image = NSImage(systemSymbolName: "sidebar.left", accessibilityDescription: nil)
        splitButton.toolTip = ashaText("Move Chat to the Sidebar")
        splitButton.setAccessibilityLabel(splitButton.toolTip)
        closeButton.toolTip = ashaText("Close Chat")
        closeButton.image = NSImage(systemSymbolName: "xmark", accessibilityDescription: nil)
        closeButton.setAccessibilityLabel(closeButton.toolTip)
    }

    // MARK: Voice

    // Command-Shift-J: talk to the chat, or stop talking.
    func toggleVoice() {
        if voice != nil { endVoice() } else { startVoice() }
    }

    @objc private func startVoice() {
        guard voice == nil, canSend else { return }
        NotificationCenter.default.post(name: Notification.Name("AshaVoiceStarted"), object: nil)
        let written = record?.turns.filter { $0.kind == .user }.map(\.text) ?? []
        let typed = AshaChatHistory.load().prefix(10).flatMap { $0.turns.filter { $0.kind == .user }.map(\.text) }
        let voice = AshaVoice(locale: AshaVoice.guessLocale(from: typed + written))
        self.voice = voice
        voice.onState = { [weak self] state in self?.showVoiceState(state) }
        voice.onLevel = { [weak self] level in self?.orb.setLevel(level) }
        voice.onHeard = { [weak self] text in self?.voiceHeard.stringValue = text }
        voice.onSend = { [weak self] text in
            guard let self else { return }
            self.voiceHeard.stringValue = ""
            self.input.stringValue = text
            self.sendOrStop()
        }
        voice.onInterrupted = { [weak self] in self?.run?.stop() }
        voice.onWarning = { [weak self] message in self?.add(message, user: false, failed: true) }
        voice.onProblem = { [weak self] message in
            self?.endVoice()
            self?.add(message, user: false, failed: true)
        }
        field.isHidden = true
        voiceStrip.isHidden = false
        aboveField.isActive = false
        aboveVoice.isActive = true
        orb.updateColors()
        showVoiceLanguage(voice.locale)
        showVoiceState(.thinking)
        window?.makeFirstResponder(self)
        voice.start()
    }

    @objc private func endVoice() {
        guard let voice else { return }
        self.voice = nil
        voice.stop()
        NotificationCenter.default.post(name: Notification.Name("AshaVoiceEnded"), object: nil)
        voiceStrip.isHidden = true
        field.isHidden = false
        aboveVoice.isActive = false
        aboveField.isActive = true
        orb.setLevel(0)
        focusInput()
    }

    @objc private func switchVoiceLanguage() {
        guard let voice else { return }
        let choices = AshaVoice.choices(around: voice.locale)
        guard choices.count > 1 else { return }
        let code = voice.locale.language.languageCode?.identifier
        let index = choices.firstIndex { $0.language.languageCode?.identifier == code } ?? 0
        let next = choices[(index + 1) % choices.count]
        UserDefaults.standard.set(next.identifier, forKey: AshaVoice.savedKey)
        voice.setLocale(next)
        showVoiceLanguage(next)
    }

    private func showVoiceLanguage(_ locale: Locale) {
        let code = locale.language.languageCode?.identifier ?? "en"
        // Each language by its own name: Русский, English.
        let name = Locale(identifier: code).localizedString(forLanguageCode: code)?.capitalized(with: Locale(identifier: code)) ?? code
        voiceLanguage.title = name
        voiceLanguage.setAccessibilityLabel(ashaText("Language You Speak") + ": " + name)
    }

    private func showVoiceState(_ state: AshaVoice.State) {
        orb.state = state
        switch state {
        case .listening: voiceStatus.stringValue = ashaText("Listening")
        case .thinking: voiceStatus.stringValue = run == nil ? "" : ashaText("Thinking")
        case .speaking: voiceStatus.stringValue = ashaText("Speaking")
        case .idle: voiceStatus.stringValue = ""
        }
        orb.toolTip = state == .speaking ? ashaText("Interrupt") : state == .listening ? ashaText("Send Now") : ashaText("Stop")
        orb.setAccessibilityLabel(orb.toolTip)
    }

    // The orb answers to what is happening: send now, interrupt, or stop the answer.
    private func pressOrb() {
        guard let voice else { return }
        switch voice.state {
        case .listening: voice.sendNow()
        case .speaking:
            run?.stop()
            voice.interrupt()
        case .thinking: run?.stop()
        case .idle: break
        }
    }

    override var acceptsFirstResponder: Bool { voice != nil }
    override func cancelOperation(_ sender: Any?) {
        if voice != nil { endVoice() } else { super.cancelOperation(sender) }
    }
    override func keyDown(with event: NSEvent) {
        // Space works the orb, like a play button.
        if voice != nil, event.charactersIgnoringModifiers == " " { pressOrb(); return }
        super.keyDown(with: event)
    }
    override func viewDidHide() {
        super.viewDidHide()
        endVoice()
    }
    override func viewWillMove(toWindow newWindow: NSWindow?) {
        super.viewWillMove(toWindow: newWindow)
        if newWindow == nil { endVoice() }
    }

    // MARK: Files

    @objc private func chooseFiles() {
        guard let window else { return }
        let open = NSOpenPanel()
        open.allowsMultipleSelection = true
        open.canChooseDirectories = false
        open.message = ashaText("Pictures, PDFs and text files go to the chat with your next message.")
        open.beginSheetModal(for: window) { [weak self] response in
            guard response == .OK else { return }
            self?.attach(open.urls)
        }
    }

    func attachFiles(_ urls: [URL]) { urls.isEmpty ? chooseFiles() : attach(urls) }

    private func attach(_ urls: [URL]) {
        var skipped: [String] = []
        for url in urls {
            if let file = AshaChatAttachment.importing(url) { pending.append(file) } else { skipped.append(url.lastPathComponent) }
        }
        showPending()
        if !skipped.isEmpty {
            add(ashaText("Not attached, larger than 20 MB or unreadable: %@", skipped.joined(separator: ", ")), user: false, failed: true)
        }
        focusInput()
    }

    private func attach(image data: Data) {
        guard let file = AshaChatAttachment.importing(png: data) else { return }
        pending.append(file)
        showPending()
        focusInput()
    }

    private func showPending() {
        pendingList.arrangedSubviews.forEach { $0.removeFromSuperview() }
        let palette = AshaChatColors.current
        for (index, file) in pending.enumerated() {
            let item = NSButton(title: file.name, target: self, action: #selector(removePending(_:)))
            item.tag = index
            item.isBordered = false
            item.font = .systemFont(ofSize: 10.5)
            item.contentTintColor = palette.secondary
            item.image = NSImage(systemSymbolName: "xmark", accessibilityDescription: nil)
            item.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 8, weight: .semibold)
            item.imagePosition = .imageTrailing
            item.lineBreakMode = .byTruncatingMiddle
            item.toolTip = ashaText("Remove")
            item.setAccessibilityLabel(ashaText("Remove %@", file.name))
            pendingList.addArrangedSubview(item)
        }
        pendingList.isHidden = pending.isEmpty
        inputTop.isActive = pending.isEmpty
        updateSendButton()
    }

    @objc private func removePending(_ sender: NSButton) {
        guard pending.indices.contains(sender.tag) else { return }
        try? FileManager.default.removeItem(at: pending.remove(at: sender.tag).url)
        showPending()
    }

    // Pictures as previews that open in their app; other files by name.
    private func addFilesLine(_ stored: String) {
        let folder = AshaChatAttachment.folder
        let files = stored.split(separator: "\n").map(String.init).map { folder.appendingPathComponent($0) }
        guard files.allSatisfy({ FileManager.default.fileExists(atPath: $0.path) }) else { return addFilesNames(stored) }
        let stack = NSStackView()
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 6
        var names: [String] = []
        for url in files {
            let file = AshaChatAttachment(url: url, kind: AshaChatAttachment.kind(for: url))
            if case .image = file.kind, let image = NSImage(contentsOf: url), image.size.width > 0 {
                stack.addArrangedSubview(AshaChatPreview(image: image, url: url, name: file.name))
            } else {
                names.append(file.name)
            }
        }
        if !stack.arrangedSubviews.isEmpty { addRow(Self.row(stack, tint: nil, vertical: 0)) }
        if !names.isEmpty {
            let others = files.filter { url in names.contains(AshaChatAttachment(url: url, kind: .other).name) }
            let line = NSStackView()
            line.orientation = .vertical
            line.alignment = .leading
            line.spacing = 2
            for url in others {
                let name = AshaChatAttachment(url: url, kind: .other).name
                let button = NSButton(title: name, target: nil, action: nil)
                button.isBordered = false
                button.font = .systemFont(ofSize: 10.5)
                button.contentTintColor = AshaChatColors.current.secondary
                button.image = NSImage(systemSymbolName: "paperclip", accessibilityDescription: nil)
                button.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 9, weight: .regular)
                button.imagePosition = .imageLeading
                button.lineBreakMode = .byTruncatingMiddle
                button.toolTip = ashaText("Open")
                button.onPress { NSWorkspace.shared.open(url) }
                line.addArrangedSubview(button)
            }
            addRow(Self.row(line, tint: nil, vertical: 0))
        }
        scrollToEnd()
    }

    private func addFilesNames(_ names: String) {
        let label = NSTextField(labelWithString: names)
        label.font = .systemFont(ofSize: 10.5)
        label.textColor = AshaChatColors.current.secondary
        label.lineBreakMode = .byTruncatingMiddle
        let symbol = NSImageView(image: NSImage(systemSymbolName: "paperclip", accessibilityDescription: nil) ?? NSImage())
        symbol.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 9, weight: .regular)
        symbol.contentTintColor = label.textColor
        let line = NSStackView(views: [symbol, label])
        line.spacing = 3
        addRow(Self.row(line, tint: nil, vertical: 0))
    }

    // Files and pictures dropped on the chat, or a picture pasted into it.
    private static func files(on pasteboard: NSPasteboard) -> [URL] {
        (pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]) ?? []
    }
    private static func picture(on pasteboard: NSPasteboard) -> Data? {
        guard pasteboard.availableType(from: [.png, .tiff]) != nil, let image = NSImage(pasteboard: pasteboard),
              let tiff = image.tiffRepresentation, let bitmap = NSBitmapImageRep(data: tiff) else { return nil }
        return bitmap.representation(using: .png, properties: [:])
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        Self.files(on: sender.draggingPasteboard).isEmpty && Self.picture(on: sender.draggingPasteboard) == nil ? [] : .copy
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        let urls = Self.files(on: sender.draggingPasteboard)
        if !urls.isEmpty { attach(urls); return true }
        if let data = Self.picture(on: sender.draggingPasteboard) { attach(image: data); return true }
        return false
    }

    // Command-V in the message field takes a copied picture or file; text pastes as usual.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command, event.charactersIgnoringModifiers == "v",
              let editor = window?.firstResponder as? NSTextView, editor.delegate === input else {
            return super.performKeyEquivalent(with: event)
        }
        let board = NSPasteboard.general
        let urls = Self.files(on: board)
        if !urls.isEmpty { attach(urls); return true }
        if board.string(forType: .string) == nil, let data = Self.picture(on: board) { attach(image: data); return true }
        return super.performKeyEquivalent(with: event)
    }

    private func addStep(_ title: String) -> NSTextField {
        closeSteps()
        let label = NSTextField(labelWithString: title + "…")
        label.font = .systemFont(ofSize: 10.5)
        label.textColor = AshaChatColors.current.secondary
        addRow(Self.row(label, tint: nil, vertical: 0))
        openSteps.append(label)
        scrollToEnd()
        return label
    }

    private func scrollToEnd() {
        DispatchQueue.main.async { [weak self] in
            guard let self, let document = self.scroll.documentView else { return }
            document.layoutSubtreeIfNeeded()
            document.scroll(NSPoint(x: 0, y: max(0, document.bounds.height - self.scroll.contentView.bounds.height)))
        }
    }
}

// A past chat in the list an empty chat shows, laid out like a tab row.
private final class AshaChatRecentRow: NSView, AshaPickable {
    private let open: () -> Void

    init(title: String, detail: String, open: @escaping () -> Void) {
        self.open = open
        super.init(frame: .zero)
        let palette = AshaChatColors.current
        wantsLayer = true
        layer?.cornerRadius = 11
        let name = NSTextField(labelWithString: title)
        name.font = .systemFont(ofSize: 13, weight: .medium)
        name.textColor = palette.text
        name.lineBreakMode = .byTruncatingTail
        let info = NSTextField(labelWithString: detail)
        info.font = .systemFont(ofSize: 10.5)
        info.textColor = palette.secondary
        info.lineBreakMode = .byTruncatingTail
        for label in [name, info] {
            label.translatesAutoresizingMaskIntoConstraints = false
            label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            addSubview(label)
        }
        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 44),
            name.topAnchor.constraint(equalTo: topAnchor, constant: 7),
            name.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 11),
            name.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -11),
            info.topAnchor.constraint(equalTo: name.bottomAnchor, constant: 1),
            info.leadingAnchor.constraint(equalTo: name.leadingAnchor),
            info.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -11)
        ])
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel(title)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect], owner: self))
    }

    required init?(coder: NSCoder) { fatalError() }

    override func mouseEntered(with event: NSEvent) {
        layer?.backgroundColor = AshaChatColors.current.accent.withAlphaComponent(0.08).cgColor
    }
    private var isPicked = false
    override func mouseExited(with event: NSEvent) { if !isPicked { layer?.backgroundColor = nil } }
    override func mouseUp(with event: NSEvent) {
        if bounds.contains(convert(event.locationInWindow, from: nil)) { open() }
    }
    func setPicked(_ on: Bool) {
        isPicked = on
        layer?.backgroundColor = on ? AshaChatColors.current.accent.withAlphaComponent(0.08).cgColor : nil
    }
    func performPrimary() { open() }
    override func accessibilityPerformPress() -> Bool { open(); return true }
}

// A message's text. It wraps at the width the message row offers, 11 in from
// each side, and leaves the mouse to the transcript, which selects across messages.
final class AshaMessageText: NSTextView {
    // Larger in the big chat.
    static var fontSize: CGFloat = 13
    private let color: NSColor
    private var wrapWidth: CGFloat = 240
    // As the model wrote it, with its Markdown.
    private var written = ""

    static let link = NSAttributedString.Key("asha-link")
    private static let marks = try! NSRegularExpression(pattern: "\\[([^\\[\\]\\n]+)\\]\\((https?://[^\\s()]*(?:\\([^\\s()]*\\)[^\\s()]*)*)\\)|\\*\\*([^*\\n]+)\\*\\*|https?://[^\\s<>()\\[\\]«»\"]+")

    // Links and bold come out as such; anything else stays as written.
    static func styled(_ text: String, color: NSColor) -> NSAttributedString {
        let plain: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: fontSize), .foregroundColor: color]
        let source = text as NSString
        let out = NSMutableAttributedString()
        var position = 0
        func add(_ part: String, _ more: [NSAttributedString.Key: Any] = [:]) {
            out.append(NSAttributedString(string: part, attributes: plain.merging(more) { $1 }))
        }
        func linked(_ address: String) -> [NSAttributedString.Key: Any] {
            guard let url = URL(string: address) else { return [:] }
            return [link: url, .underlineStyle: NSUnderlineStyle.single.rawValue, .toolTip: address]
        }
        for match in marks.matches(in: text, range: NSRange(location: 0, length: source.length)) {
            add(source.substring(with: NSRange(location: position, length: match.range.location - position)))
            position = match.range.location + match.range.length
            if match.range(at: 1).location != NSNotFound {
                add(source.substring(with: match.range(at: 1)), linked(source.substring(with: match.range(at: 2))))
            } else if match.range(at: 3).location != NSNotFound {
                add(source.substring(with: match.range(at: 3)), [.font: NSFont.systemFont(ofSize: fontSize, weight: .semibold)])
            } else {
                // A full stop after an address isn't part of it.
                var address = source.substring(with: match.range)
                while let last = address.last, ".,;:!?".contains(last) { address.removeLast(); position -= 1 }
                add(address, linked(address))
            }
        }
        add(source.substring(from: position))
        return out
    }

    func link(at point: NSPoint) -> URL? {
        guard bounds.contains(point), length > 0, let layout = layoutManager, let container = textContainer else { return nil }
        let glyph = layout.glyphIndex(for: point, in: container)
        guard layout.boundingRect(forGlyphRange: NSRange(location: glyph, length: 1), in: container).insetBy(dx: -2, dy: -2).contains(point) else { return nil }
        return textStorage?.attribute(Self.link, at: min(layout.characterIndexForGlyph(at: glyph), length - 1), effectiveRange: nil) as? URL
    }

    init(_ text: String, color: NSColor) {
        self.color = color
        let storage = NSTextStorage()
        let layout = NSLayoutManager()
        let container = NSTextContainer(size: NSSize(width: 240, height: CGFloat.greatestFiniteMagnitude))
        container.lineFragmentPadding = 0
        storage.addLayoutManager(layout)
        layout.addTextContainer(container)
        super.init(frame: .zero, textContainer: container)
        isEditable = false
        isSelectable = false
        drawsBackground = false
        isRichText = false
        textContainerInset = .zero
        isVerticallyResizable = false
        isHorizontallyResizable = false
        translatesAutoresizingMaskIntoConstraints = false
        setContentHuggingPriority(.defaultHigh, for: .horizontal)
        stringValue = text
    }

    required init?(coder: NSCoder) { fatalError() }

    var stringValue: String {
        get { string }
        set {
            written = newValue
            textStorage?.setAttributedString(Self.styled(newValue, color: color))
            invalidateIntrinsicContentSize()
        }
    }

    var length: Int { (string as NSString).length }

    override var intrinsicContentSize: NSSize {
        guard let layout = layoutManager, let container = textContainer else { return .zero }
        layout.ensureLayout(for: container)
        let used = layout.usedRect(for: container)
        return NSSize(width: ceil(used.width), height: ceil(max(used.height, 16)))
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .iBeam) }
    override func viewDidMoveToSuperview() {
        super.viewDidMoveToSuperview()
        superview?.postsFrameChangedNotifications = true
        NotificationCenter.default.removeObserver(self)
        if let superview {
            NotificationCenter.default.addObserver(self, selector: #selector(updateWrapWidth), name: NSView.frameDidChangeNotification, object: superview)
        }
    }
    override func layout() {
        super.layout()
        updateWrapWidth()
    }
    func refreshWrap() {
        if length > 0, (textStorage?.attribute(.font, at: 0, effectiveRange: nil) as? NSFont)?.pointSize != Self.fontSize {
            textStorage?.setAttributedString(Self.styled(written, color: color))
        }
        wrapWidth = 0
        updateWrapWidth()
    }
    @objc private func updateWrapWidth() {
        guard let width = superview?.bounds.width, width > 22, wrapWidth != width - 22 else { return }
        wrapWidth = width - 22
        textContainer?.size = NSSize(width: wrapWidth, height: .greatestFiniteMagnitude)
        invalidateIntrinsicContentSize()
    }

    // The character nearest a point in this view.
    func index(at point: NSPoint) -> Int {
        guard let layout = layoutManager, let container = textContainer, length > 0 else { return 0 }
        if point.y < 0 { return 0 }
        if point.y > bounds.height { return length }
        var fraction: CGFloat = 0
        let glyph = layout.glyphIndex(for: point, in: container, fractionOfDistanceThroughGlyph: &fraction)
        let character = layout.characterIndexForGlyph(at: glyph)
        return min(length, fraction > 0.5 ? character + 1 : character)
    }

    func word(at point: NSPoint, granularity: NSSelectionGranularity) -> NSRange {
        selectionRange(forProposedRange: NSRange(location: min(index(at: point), max(0, length - 1)), length: 0), granularity: granularity)
    }

    func highlight(_ range: NSRange, color: NSColor) {
        guard let layout = layoutManager else { return }
        layout.removeTemporaryAttribute(.backgroundColor, forCharacterRange: NSRange(location: 0, length: length))
        if range.length > 0 { layout.addTemporaryAttribute(.backgroundColor, value: color, forCharacterRange: range) }
    }
}

// The scrolling content of the chat. A drag selects text from one message to
// another, as on a web page; Command-C copies it, with a blank line between messages.
final class AshaTranscriptView: NSView, NSMenuItemValidation {
    private var pressed: NSPoint?
    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    // Option-Up and Option-Down pick a message; then the arrows move between
    // messages, Return edits the user's own, Command-C copies, Escape or typing
    // goes back to the field.
    var onLeave: (() -> Void)?
    var onType: ((String) -> Void)?
    private weak var picked: AshaPickable?
    private var rows: [AshaPickable] {
        var found: [AshaPickable] = []
        func walk(_ view: NSView) {
            for child in view.subviews where !child.isHidden {
                if let row = child as? AshaPickable { found.append(row) } else { walk(child) }
            }
        }
        walk(self)
        return found.sorted { convert($0.bounds, from: $0).minY < convert($1.bounds, from: $1).minY }
    }
    // Picks the last message, as Option-Up does from the field.
    func pickLast() -> Bool { pickEdge(first: false) }
    func pickEdge(first: Bool) -> Bool {
        guard let row = first ? rows.first : rows.last, window?.makeFirstResponder(self) == true else { return false }
        pick(row)
        return true
    }
    private func pick(_ row: AshaPickable?) {
        picked?.setPicked(false)
        picked = row
        guard let row else { return }
        row.setPicked(true)
        row.scrollToVisible(row.bounds.insetBy(dx: 0, dy: -12))
    }
    private func step(_ by: Int) {
        let all = rows
        guard let current = picked, let index = all.firstIndex(where: { $0 === current }) else { pick(by < 0 ? all.last : all.first); return }
        let next = index + by
        if next >= all.count { leave(); return }
        pick(all[safe: max(next, 0)])
    }
    private func leave() { pick(nil); onLeave?() }

    // Arrows, Page Up/Down, Home and End scroll the conversation when it has focus.
    override func keyDown(with event: NSEvent) {
        let arrow = event.keyCode == 126 ? -1 : event.keyCode == 125 ? 1 : 0
        if arrow != 0, picked != nil || event.modifierFlags.contains(.option) { return step(arrow) }
        if let row = picked {
            switch event.keyCode {
            case 36, 76: row.performPrimary(); return
            case 53: return leave()
            default:
                let flags = event.modifierFlags.intersection([.command, .control])
                if flags.isEmpty, let text = event.characters, !text.isEmpty, text.unicodeScalars.allSatisfy({ $0.value >= 32 && $0.value < 0xF700 }) {
                    pick(nil); onLeave?(); onType?(text); return
                }
            }
        }
        guard let scroll = enclosingScrollView else { return super.keyDown(with: event) }
        let page = scroll.contentView.bounds.height * 0.85
        let delta: CGFloat?
        switch Int(event.keyCode) {
        case 126: delta = -48
        case 125: delta = 48
        case 116: delta = -page
        case 121, 49: delta = event.keyCode == 49 && event.modifierFlags.contains(.shift) ? -page : page
        case 115: delta = -.greatestFiniteMagnitude
        case 119: delta = .greatestFiniteMagnitude
        default: delta = nil
        }
        guard let delta else { return super.keyDown(with: event) }
        let clip = scroll.contentView
        var origin = clip.bounds.origin
        origin.y = min(max(origin.y + delta, 0), max(0, frame.height - clip.bounds.height))
        clip.scroll(to: origin)
        scroll.reflectScrolledClipView(clip)
    }
    private var anchor: (text: AshaMessageText, index: Int)?
    private var selection: [(text: AshaMessageText, range: NSRange)] = []

    // The messages from top to bottom.
    private var texts: [AshaMessageText] {
        var found: [AshaMessageText] = []
        func walk(_ view: NSView) {
            for child in view.subviews where !child.isHidden {
                if let text = child as? AshaMessageText { found.append(text) } else { walk(child) }
            }
        }
        walk(self)
        return found.sorted { convert($0.bounds, from: $0).minY < convert($1.bounds, from: $1).minY }
    }

    private func spot(_ event: NSEvent, in texts: [AshaMessageText]) -> (text: AshaMessageText, index: Int)? {
        let point = convert(event.locationInWindow, from: nil)
        for text in texts {
            let frame = convert(text.bounds, from: text)
            if point.y < frame.minY { return (text, 0) }
            if point.y <= frame.maxY { return (text, text.index(at: convert(point, to: text))) }
        }
        return texts.last.map { ($0, $0.length) }
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        pick(nil)
        pressed = event.locationInWindow
        let texts = self.texts
        anchor = spot(event, in: texts)
        guard let anchor else { return select([]) }
        if event.clickCount > 1, convert(anchor.text.bounds, from: anchor.text).contains(convert(event.locationInWindow, from: nil)) {
            let point = anchor.text.convert(event.locationInWindow, from: nil)
            select([(anchor.text, anchor.text.word(at: point, granularity: event.clickCount == 2 ? .selectByWord : .selectByParagraph))])
            self.anchor = nil
        } else {
            select([])
        }
    }

    // A click on a link opens it in a tab; a drag over one selects it.
    override func mouseUp(with event: NSEvent) {
        guard event.clickCount == 1, let pressed, hypot(event.locationInWindow.x - pressed.x, event.locationInWindow.y - pressed.y) < 4 else { return }
        for text in texts {
            if let url = text.link(at: text.convert(event.locationInWindow, from: nil)) {
                NSApp.delegate?.application?(NSApp, open: [url])
                return
            }
        }
    }

    override func mouseDragged(with event: NSEvent) {
        guard let anchor else { return }
        autoscroll(with: event)
        let texts = self.texts
        guard let end = spot(event, in: texts), let a = texts.firstIndex(of: anchor.text), let b = texts.firstIndex(of: end.text) else { return }
        var first = (index: a, at: anchor.index), last = (index: b, at: end.index)
        if b < a || (a == b && end.index < anchor.index) { swap(&first, &last) }
        var ranges: [(text: AshaMessageText, range: NSRange)] = []
        for index in first.index...last.index {
            let text = texts[index]
            let start = index == first.index ? first.at : 0
            let stop = index == last.index ? last.at : text.length
            if stop > start { ranges.append((text, NSRange(location: start, length: stop - start))) }
        }
        select(ranges)
    }

    private func select(_ ranges: [(text: AshaMessageText, range: NSRange)]) {
        for old in selection where !ranges.contains(where: { $0.text === old.text }) { old.text.highlight(NSRange(), color: .clear) }
        selection = ranges
        let color = AshaChatColors.current.text.withAlphaComponent(0.22)
        for item in ranges { item.text.highlight(item.range, color: color) }
    }

    private var selectedText: String {
        selection.filter { $0.text.window != nil }
            .map { ($0.text.string as NSString).substring(with: $0.range) }
            .joined(separator: "\n\n")
    }

    @objc func copy(_ sender: Any?) {
        let text = selectedText
        if text.isEmpty, let picked = picked as? AshaMessageRow { return picked.performCopy() }
        guard !text.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    override func selectAll(_ sender: Any?) {
        select(texts.filter { $0.length > 0 }.map { ($0, NSRange(location: 0, length: $0.length)) })
    }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        if item.action == #selector(copy(_:)) { return !selectedText.isEmpty || picked is AshaMessageRow }
        return item.action == #selector(selectAll(_:))
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        guard !selectedText.isEmpty else { return nil }
        let menu = NSMenu()
        menu.addItem(withTitle: ashaText("Copy"), action: #selector(copy(_:)), keyEquivalent: "")
        return menu
    }

    override func resignFirstResponder() -> Bool {
        select([])
        pick(nil)
        return true
    }
}

extension Array {
    subscript(safe index: Int) -> Element? { indices.contains(index) ? self[index] : nil }
}


extension NSButton {
    func onPress(_ body: @escaping () -> Void) {
        let target = AshaClosureTarget(body)
        objc_setAssociatedObject(self, "asha-press", target, .OBJC_ASSOCIATION_RETAIN)
        self.target = target
        action = #selector(AshaClosureTarget.run)
    }
}

// A message with small Copy and Edit buttons under it. They have their own line,
// so nothing moves when they appear, and they show while the pointer is over the
// message, as they do for VoiceOver all the time.
// A row the keyboard can pick in the conversation: a message or a recent chat.
protocol AshaPickable: NSView {
    func setPicked(_ on: Bool)
    func performPrimary()
}

final class AshaMessageRow: NSView, AshaPickable {
    private let actions: NSStackView

    init(bubble: NSView, actions buttons: [NSButton], trailing: Bool) {
        actions = NSStackView(views: buttons)
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        actions.spacing = 2
        actions.alphaValue = 0
        for view in [bubble, actions] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        NSLayoutConstraint.activate([
            bubble.topAnchor.constraint(equalTo: topAnchor),
            bubble.leadingAnchor.constraint(equalTo: leadingAnchor),
            bubble.trailingAnchor.constraint(equalTo: trailingAnchor),
            actions.topAnchor.constraint(equalTo: bubble.bottomAnchor, constant: 2),
            actions.heightAnchor.constraint(equalToConstant: 18),
            actions.bottomAnchor.constraint(equalTo: bottomAnchor),
            trailing ? actions.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4)
                     : actions.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 7)
        ])
    }

    required init?(coder: NSCoder) { fatalError() }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
    }

    private var isPicked = false
    override func mouseEntered(with event: NSEvent) { actions.alphaValue = 1 }
    override func mouseExited(with event: NSEvent) { if !isPicked { actions.alphaValue = 0 } }

    // Picked from the keyboard: a faint backdrop and the buttons showing.
    func setPicked(_ on: Bool) {
        isPicked = on
        wantsLayer = true
        layer?.cornerRadius = 10
        layer?.backgroundColor = on ? AshaChatColors.current.text.withAlphaComponent(0.07).cgColor : nil
        actions.alphaValue = on ? 1 : 0
    }
    private func button(_ title: String) -> NSButton? {
        actions.arrangedSubviews.compactMap { $0 as? NSButton }.first { $0.toolTip == title }
    }
    func performCopy() { button(ashaText("Copy"))?.performClick(nil) }
    func performEdit() { button(ashaText("Edit"))?.performClick(nil) }
    func performPrimary() { performEdit() }

    static func action(_ symbol: String, _ title: String, _ body: @escaping (NSView) -> Void) -> NSButton {
        let button = NSButton()
        button.isBordered = false
        button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: title)
        button.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 11, weight: .regular)
        button.contentTintColor = AshaChatColors.current.secondary
        button.toolTip = title
        button.setAccessibilityLabel(title)
        button.translatesAutoresizingMaskIntoConstraints = false
        button.widthAnchor.constraint(equalToConstant: 20).isActive = true
        button.onPress { [weak button] in
            var view: NSView? = button
            while let current = view, !(current is AshaMessageRow) { view = current.superview }
            if let row = view { body(row) }
        }
        return button
    }

    static func copyAction(_ text: @escaping () -> String) -> NSButton {
        var button: NSButton!
        button = action("doc.on.doc", ashaText("Copy")) { _ in
            let board = NSPasteboard.general
            board.clearContents()
            board.setString(text(), forType: .string)
            button.image = NSImage(systemSymbolName: "checkmark", accessibilityDescription: ashaText("Copied"))
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak button] in
                button?.image = NSImage(systemSymbolName: "doc.on.doc", accessibilityDescription: ashaText("Copy"))
            }
        }
        return button
    }
}

// An attached picture, as large as the chat allows; a click opens it in its app.
final class AshaChatPreview: NSButton {
    private let url: URL

    init(image: NSImage, url: URL, name: String) {
        self.url = url
        super.init(frame: .zero)
        isBordered = false
        self.image = image
        imageScaling = .scaleProportionallyUpOrDown
        title = ""
        wantsLayer = true
        layer?.cornerRadius = 8
        layer?.masksToBounds = true
        toolTip = name
        setAccessibilityLabel(ashaText("Open %@", name))
        translatesAutoresizingMaskIntoConstraints = false
        let width = min(image.size.width, 200)
        let height = min(width * image.size.height / image.size.width, 160)
        let fitted = height * image.size.width / image.size.height
        widthAnchor.constraint(equalToConstant: min(width, fitted)).isActive = true
        heightAnchor.constraint(equalToConstant: height).isActive = true
        target = self
        action = #selector(openFile)
    }

    required init?(coder: NSCoder) { fatalError() }

    @objc private func openFile() { NSWorkspace.shared.open(url) }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }
}

// The orb: one circle that grows with the voice and a faint halo behind it.
// It moves only with sound, and only breathes while waiting for the answer.
final class AshaVoiceOrb: NSView {
    private let core = CAShapeLayer()
    private let halo = CAShapeLayer()
    private var target: CGFloat = 0
    private var shown: CGFloat = 0
    private var timer: Timer?
    private var phase: CGFloat = 0
    var state = AshaVoice.State.idle {
        didSet { updateColors() }
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.addSublayer(halo)
        layer?.addSublayer(core)
        updateColors()
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
    }

    required init?(coder: NSCoder) { fatalError() }

    func setLevel(_ level: CGFloat) { target = level }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        timer?.invalidate()
        timer = nil
        guard window != nil else { return }
        let timer = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    override func layout() {
        super.layout()
        updatePaths()
    }

    func updateColors() {
        let color = AshaChatColors.current.text
        core.fillColor = color.withAlphaComponent(state == .thinking ? 0.55 : 0.92).cgColor
        halo.fillColor = color.withAlphaComponent(0.12).cgColor
    }

    private func tick() {
        let still = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        // Rises fast with the voice and falls back slowly, like a level meter.
        shown += (target - shown) * (target > shown ? 0.45 : 0.12)
        if state == .speaking { target *= 0.9 }
        phase += 1.0 / 60
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        var scale = 1 + (still ? 0 : shown * 0.28)
        if state == .thinking, !still { scale = 0.94 + 0.05 * sin(phase * 2.2) }
        core.setAffineTransform(CGAffineTransform(scaleX: scale, y: scale))
        let haloScale = 1 + (still ? 0.1 : 0.1 + shown * 0.55)
        halo.setAffineTransform(CGAffineTransform(scaleX: haloScale, y: haloScale))
        halo.opacity = Float(state == .thinking ? 0.5 : 0.5 + shown * 0.5)
        CATransaction.commit()
    }

    private func updatePaths() {
        let side = min(bounds.width, bounds.height) / 1.7
        let rect = CGRect(x: bounds.midX - side / 2, y: bounds.midY - side / 2, width: side, height: side)
        for shape in [core, halo] {
            shape.frame = bounds
            shape.path = CGPath(ellipseIn: rect, transform: nil)
            // Scale around the middle of the orb.
            shape.bounds = bounds
            shape.position = CGPoint(x: bounds.midX, y: bounds.midY)
        }
    }

    override func mouseDown(with event: NSEvent) {}
    override func mouseUp(with event: NSEvent) {
        if bounds.contains(convert(event.locationInWindow, from: nil)) { onPress?() }
    }
    var onPress: (() -> Void)?
    override func accessibilityPerformPress() -> Bool { onPress?(); return true }
}

// The line between the tabs and the chat. It shows only under the pointer and
// moves with a drag; a double click shares the sidebar evenly again.
final class AshaSplitHandle: NSView {
    var onDrag: ((CGFloat) -> Void)?
    private let grip = NSView()

    override init(frame: NSRect) {
        super.init(frame: frame)
        grip.wantsLayer = true
        grip.layer?.cornerRadius = 1.5
        grip.alphaValue = 0
        grip.translatesAutoresizingMaskIntoConstraints = false
        addSubview(grip)
        NSLayoutConstraint.activate([
            grip.centerXAnchor.constraint(equalTo: centerXAnchor),
            grip.centerYAnchor.constraint(equalTo: centerYAnchor),
            grip.widthAnchor.constraint(equalToConstant: 36),
            grip.heightAnchor.constraint(equalToConstant: 3)
        ])
        setAccessibilityElement(true)
        setAccessibilityRole(.splitter)
        setAccessibilityLabel(ashaText("Divide Tabs and Chat"))
    }

    required init?(coder: NSCoder) { fatalError() }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect, .cursorUpdate], owner: self))
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func cursorUpdate(with event: NSEvent) { NSCursor.resizeUpDown.set() }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .resizeUpDown) }
    override func mouseEntered(with event: NSEvent) {
        grip.layer?.backgroundColor = AshaChatColors.current.secondary.withAlphaComponent(0.6).cgColor
        grip.alphaValue = 1
    }
    override func mouseExited(with event: NSEvent) { grip.alphaValue = 0 }
    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2 { onDrag?(.nan) }
    }
    override func mouseDragged(with event: NSEvent) { onDrag?(event.locationInWindow.y) }
}

// The chat's colours: the theme's, or with chrome.css, its --text, --secondary and --accent.
struct AshaChatColors {
    var text: NSColor
    var secondary: NSColor
    var accent: NSColor

    static let changed = Notification.Name("AshaChatColorsChanged")
    static var override: AshaChatColors? {
        didSet { NotificationCenter.default.post(name: changed, object: nil) }
    }
    static var current: AshaChatColors {
        if let override { return override }
        let palette = AshaThemeStore.shared.selected.palette
        return AshaChatColors(text: palette.text, secondary: palette.secondary, accent: palette.accent)
    }
}

// The message field. Past eight lines its text scrolls inside it; the wheel and
// trackpad move through the text the way they do in any text view.
final class AshaChatInput: NSTextField {
    override func scrollWheel(with event: NSEvent) {
        guard let editor = currentEditor() as? NSTextView, let clip = editor.superview as? NSClipView else {
            return super.scrollWheel(with: event)
        }
        editor.layoutManager?.ensureLayout(for: editor.textContainer!)
        let content = editor.layoutManager?.usedRect(for: editor.textContainer!).height ?? 0
        let room = max(0, content + editor.textContainerInset.height * 2 - clip.bounds.height)
        guard room > 0 else { return super.scrollWheel(with: event) }
        let delta = event.hasPreciseScrollingDeltas ? event.scrollingDeltaY : event.scrollingDeltaY * 10
        var origin = clip.bounds.origin
        origin.y = min(max(0, origin.y - delta), room)
        if editor.frame.height < content { editor.frame.size.height = content + editor.textContainerInset.height * 2 }
        clip.scroll(to: origin)
    }
}
