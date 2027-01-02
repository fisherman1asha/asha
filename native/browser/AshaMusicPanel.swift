import AppKit
import WebKit

// The music panel on the right of the window: the cover with a record that
// slides out and turns while the track plays, the scrubber, transport,
// volume and listening modes.

struct AshaMusicState: Equatable {
    var title = ""
    var artist = ""
    var album = ""
    var artwork = ""
    var playing = false
    var time = 0.0
    var duration = 0.0
    var volume = 1.0
    var muted = false
    var hasNext = false
    var hasPrevious = false
    var video = false
    var effects = false
    var host = ""

    init() {}

    init?(_ body: [String: Any], host: String) {
        guard body["type"] as? String == "state" else { return nil }
        title = body["title"] as? String ?? ""
        artist = body["artist"] as? String ?? ""
        album = body["album"] as? String ?? ""
        artwork = body["artwork"] as? String ?? ""
        playing = body["playing"] as? Bool ?? false
        time = (body["time"] as? NSNumber)?.doubleValue ?? 0
        duration = (body["duration"] as? NSNumber)?.doubleValue ?? 0
        volume = (body["volume"] as? NSNumber)?.doubleValue ?? 1
        muted = body["muted"] as? Bool ?? false
        hasNext = body["hasNext"] as? Bool ?? false
        hasPrevious = body["hasPrevious"] as? Bool ?? false
        video = body["video"] as? Bool ?? false
        effects = body["effects"] as? Bool ?? false
        self.host = host
    }
}

// What you hear: one speed, and any number of effects on top of each other.
enum AshaSpeed: String, CaseIterable {
    case original, slowed, spedUp

    var title: String {
        switch self {
        case .original: return ashaText("Original")
        case .slowed: return ashaText("Slowed")
        case .spedUp: return ashaText("Sped Up")
        }
    }
    var rate: Double { [.slowed: 0.85, .spedUp: 1.22][self] ?? 1 }
}

enum AshaEffect: String, CaseIterable {
    case reverb, bass, vocal, muffled, spatial, lofi, night

    var title: String {
        switch self {
        case .reverb: return ashaText("Reverb")
        case .bass: return ashaText("Bass Boost")
        case .vocal: return ashaText("Clear Vocals")
        case .muffled: return ashaText("Muffled")
        case .spatial: return ashaText("Around the Head")
        case .lofi: return ashaText("Lo-fi")
        case .night: return ashaText("Even Volume")
        }
    }
}

struct AshaListening: Equatable {
    var speed: AshaSpeed = .original
    var effects: Set<AshaEffect> = []

    static let original = AshaListening()

    // Sent to pages as "speed|effect,effect".
    var key: String { speed.rawValue + "|" + AshaEffect.allCases.filter(effects.contains).map(\.rawValue).joined(separator: ",") }

    init(speed: AshaSpeed = .original, effects: Set<AshaEffect> = []) {
        self.speed = speed
        self.effects = effects
    }

    init?(key: String) {
        let parts = key.split(separator: "|", omittingEmptySubsequences: false)
        guard let first = parts.first, let speed = AshaSpeed(rawValue: String(first)) else { return nil }
        self.speed = speed
        effects = Set((parts.count > 1 ? parts[1] : "").split(separator: ",").compactMap { AshaEffect(rawValue: String($0)) })
    }

    // Speed changes on every site; effects need audio Asha can filter.
    var needsProcessing: Bool { !effects.isEmpty || speed == .slowed }

    private static let key = "asha-browser-listening"
    static var saved: AshaListening {
        get {
            let defaults = UserDefaults.standard
            if let stored = defaults.string(forKey: key).flatMap(AshaListening.init(key:)) { return stored }
            // The single mode of earlier versions.
            switch defaults.string(forKey: "asha-browser-listening-mode") {
            case "slowed": return AshaListening(speed: .slowed)
            case "nightcore": return AshaListening(speed: .spedUp)
            case let old?: return AshaEffect(rawValue: old).map { AshaListening(effects: [$0]) } ?? .original
            default: return .original
            }
        }
        set { UserDefaults.standard.set(newValue.key, forKey: key) }
    }
}

enum AshaMusicCommand: Equatable {
    case toggle, next, previous, skip(Double), seek(Double), volume(Double), mute, listening(AshaListening), autoMuffle(Bool), showSource, lyrics, scene, chat, close
    // Another track playing at the same time: show it here, or play/pause it.
    case focus(String), toggleOther(String)
}

func ashaTimeText(_ seconds: Double) -> String {
    guard seconds.isFinite, seconds >= 0 else { return "–:––" }
    let total = Int(seconds.rounded(.down))
    let h = total / 3600, m = (total % 3600) / 60, s = total % 60
    return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
}

// MARK: Record

final class AshaVinylView: NSView {
    private let disc = CALayer()
    private let grooves = CAShapeLayer()
    private let shine = CAGradientLayer()
    private let label = CALayer()
    private let hole = CALayer()
    private var spinning = false

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.addSublayer(disc)
        disc.addSublayer(grooves)
        disc.addSublayer(shine)
        disc.addSublayer(label)
        disc.addSublayer(hole)
        disc.backgroundColor = NSColor(white: 0.06, alpha: 1).cgColor
        disc.shadowColor = NSColor.black.cgColor
        disc.shadowOpacity = 0.45
        disc.shadowRadius = 8
        disc.shadowOffset = CGSize(width: 0, height: -2)
        grooves.fillColor = nil
        grooves.strokeColor = NSColor(white: 1, alpha: 0.07).cgColor
        grooves.lineWidth = 0.6
        shine.type = .conic
        shine.colors = [NSColor(white: 1, alpha: 0).cgColor, NSColor(white: 1, alpha: 0.13).cgColor, NSColor(white: 1, alpha: 0).cgColor,
                        NSColor(white: 1, alpha: 0).cgColor, NSColor(white: 1, alpha: 0.1).cgColor, NSColor(white: 1, alpha: 0).cgColor]
        shine.locations = [0, 0.12, 0.25, 0.5, 0.62, 0.75]
        shine.startPoint = CGPoint(x: 0.5, y: 0.5)
        shine.endPoint = CGPoint(x: 0.5, y: 0)
        label.contentsGravity = .resizeAspectFill
        label.masksToBounds = true
        label.backgroundColor = NSColor(white: 0.25, alpha: 1).cgColor
        hole.backgroundColor = NSColor(white: 0.02, alpha: 1).cgColor
        setAccessibilityElement(false)
    }
    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        let size = min(bounds.width, bounds.height)
        CATransaction.begin(); CATransaction.setDisableActions(true)
        let speed = disc.speed, offset = disc.timeOffset
        disc.bounds = CGRect(x: 0, y: 0, width: size, height: size)
        disc.position = CGPoint(x: bounds.midX, y: bounds.midY)
        disc.cornerRadius = size / 2
        disc.shadowPath = CGPath(ellipseIn: disc.bounds, transform: nil)
        let path = CGMutablePath()
        var radius = size * 0.2
        while radius < size * 0.48 { path.addEllipse(in: CGRect(x: size / 2 - radius, y: size / 2 - radius, width: radius * 2, height: radius * 2)); radius += 2.2 }
        grooves.frame = disc.bounds
        grooves.path = path
        shine.frame = disc.bounds
        shine.cornerRadius = size / 2
        shine.masksToBounds = true
        let labelSize = size * 0.36
        label.frame = CGRect(x: (size - labelSize) / 2, y: (size - labelSize) / 2, width: labelSize, height: labelSize)
        label.cornerRadius = labelSize / 2
        let holeSize = max(4, size * 0.035)
        hole.frame = CGRect(x: (size - holeSize) / 2, y: (size - holeSize) / 2, width: holeSize, height: holeSize)
        hole.cornerRadius = holeSize / 2
        disc.speed = speed; disc.timeOffset = offset
        CATransaction.commit()
    }

    func setLabel(_ image: NSImage?, tint: NSColor) {
        label.contents = image?.cgImage(forProposedRect: nil, context: nil, hints: nil)
        label.backgroundColor = tint.cgColor
    }

    // 33⅓ turns a minute; pausing freezes the record where it is.
    func setSpinning(_ on: Bool) {
        guard on != spinning else { return }
        spinning = on
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion { return }
        if disc.animation(forKey: "spin") == nil {
            let spin = CABasicAnimation(keyPath: "transform.rotation.z")
            spin.fromValue = 0
            spin.toValue = -2 * Double.pi
            spin.duration = 1.8
            spin.repeatCount = .infinity
            disc.add(spin, forKey: "spin")
            disc.speed = 0
        }
        if on {
            let paused = disc.timeOffset
            disc.speed = 1
            disc.timeOffset = 0
            disc.beginTime = 0
            disc.beginTime = disc.convertTime(CACurrentMediaTime(), from: nil) - paused
        } else {
            let paused = disc.convertTime(CACurrentMediaTime(), from: nil)
            disc.speed = 0
            disc.timeOffset = paused
        }
    }
    var isSpinning: Bool { spinning }
}

// MARK: Panel

private final class PanelButton: NSButton {
    init(_ symbol: String, size: CGFloat, label: String) {
        super.init(frame: .zero)
        isBordered = false
        bezelStyle = .regularSquare
        imagePosition = .imageOnly
        image = NSImage(systemSymbolName: symbol, accessibilityDescription: label)
        symbolConfiguration = NSImage.SymbolConfiguration(pointSize: size, weight: .semibold)
        toolTip = label
        setAccessibilityLabel(label)
        translatesAutoresizingMaskIntoConstraints = false
        widthAnchor.constraint(equalToConstant: size * 2.1).isActive = true
        heightAnchor.constraint(equalToConstant: size * 2.1).isActive = true
    }
    required init?(coder: NSCoder) { fatalError() }
    func setSymbol(_ symbol: String, label: String) {
        image = NSImage(systemSymbolName: symbol, accessibilityDescription: label)
        toolTip = label
        setAccessibilityLabel(label)
    }
}

final class AshaMusicPanel: NSView {
    static let defaultWidth: CGFloat = 300
    // Dragged by its edge, like the sidebar's.
    static var width: CGFloat {
        get { let saved = UserDefaults.standard.double(forKey: "asha-player-width"); return saved > 0 ? CGFloat(saved) : defaultWidth }
        set { UserDefaults.standard.set(Double(min(max(newValue, 240), 560)).rounded(), forKey: "asha-player-width") }
    }
    var onCommand: ((AshaMusicCommand) -> Void)?
    private(set) var state = AshaMusicState()

    private let heading = NSTextField(labelWithString: ashaText("Now Playing"))
    private let sourceButton = NSButton(title: "", target: nil, action: nil)
    private let lyricsButton: PanelButton
    private let scenesButton: PanelButton
    private let chatButton: PanelButton
    private let closeButton: PanelButton
    private var lyricsShown = false
    // The chat's place is under the controls.
    var controlsBottom: NSLayoutYAxisAnchor { content.bottomAnchor }
    private var compact = false, coverHidden = false
    // How tall the record stands over the chat; nil until the person drags the line between them.
    static var chatStage: CGFloat? {
        get { (UserDefaults.standard.object(forKey: "asha-chat-stage") as? NSNumber).map { CGFloat($0.doubleValue) } }
        set { if let newValue { UserDefaults.standard.set(Double(newValue), forKey: "asha-chat-stage") } else { UserDefaults.standard.removeObject(forKey: "asha-chat-stage") } }
    }
    // The record's height that would bring the line to this place in the window.
    func recordHeight(endingAt y: CGFloat) -> CGFloat {
        let end = content.convert(content.bounds, to: nil).minY
        return max(0, (stage.isHidden ? 0 : stage.frame.height) + end - 14 - y)
    }
    private var stageHeight, coverWidth, coverHeight, vinylWidth, vinylHeight: NSLayoutConstraint!
    private var stageScale: CGFloat = 1
    private let stage = NSView()
    private let cover = CALayer()
    private let vinyl = AshaVinylView()
    private var vinylOffset: NSLayoutConstraint!
    private let titleLabel = NSTextField(labelWithString: "")
    private let artistLabel = NSTextField(labelWithString: "")
    private let scrubber = AshaScrubber(value: 0, minValue: 0, maxValue: 1, target: nil, action: nil)
    // Where a seek went, shown until the page reports a time near it.
    private var pendingSeek: (time: Double, until: Date)?
    private let elapsed = NSTextField(labelWithString: "0:00")
    private let remaining = NSTextField(labelWithString: "–:––")
    private let previous: PanelButton
    private let back: PanelButton
    private let playPause: PanelButton
    private let forward: PanelButton
    private let next: PanelButton
    private let speaker: PanelButton
    private let volume = NSSlider(value: 1, minValue: 0, maxValue: 1, target: nil, action: nil)
    private let soundMenu = NSPopUpButton(frame: .zero, pullsDown: true)
    private var effectsAvailable = true
    private let modeNote = NSTextField(wrappingLabelWithString: "")
    private let muffleSwitch = NSSwitch()
    private var muffleRow: NSView?
    private let othersTitle = NSTextField(labelWithString: ashaText("Also Playing"))
    private let othersList = NSStackView()
    private let empty = NSTextField(wrappingLabelWithString: ashaText("Play music or a video in any tab and it shows up here."))
    private var content: NSStackView!
    private(set) var artworkImage: NSImage?

    override init(frame: NSRect) {
        lyricsButton = PanelButton("captions.bubble", size: 11, label: ashaText("Lyrics"))
        scenesButton = PanelButton("sparkles", size: 11, label: ashaText("3D Scene"))
        chatButton = PanelButton("bubble.left.and.text.bubble.right", size: 11, label: ashaText("Chat in the Player"))
        closeButton = PanelButton("xmark", size: 10, label: ashaText("Hide Player"))
        previous = PanelButton("backward.end.fill", size: 14, label: ashaText("Previous Track"))
        back = PanelButton("gobackward.10", size: 15, label: ashaText("Back 10 Seconds"))
        playPause = PanelButton("play.fill", size: 24, label: ashaText("Play"))
        forward = PanelButton("goforward.10", size: 15, label: ashaText("Forward 10 Seconds"))
        next = PanelButton("forward.end.fill", size: 14, label: ashaText("Next Track"))
        speaker = PanelButton("speaker.wave.2.fill", size: 11, label: ashaText("Mute"))
        super.init(frame: frame)
        translatesAutoresizingMaskIntoConstraints = false
        for (button, action) in [(lyricsButton, #selector(showLyrics)), (chatButton, #selector(moveChat)), (closeButton, #selector(close)), (previous, #selector(goPrevious)), (back, #selector(goBack)), (playPause, #selector(toggle)),
                                 (forward, #selector(goForward)), (next, #selector(goNext)), (speaker, #selector(mute)), (scenesButton, #selector(showScene))] as [(PanelButton, Selector)] {
            button.target = self; button.action = action
        }
        heading.font = .systemFont(ofSize: 13, weight: .semibold)
        sourceButton.isBordered = false
        sourceButton.target = self
        sourceButton.action = #selector(showSource)
        sourceButton.font = .systemFont(ofSize: 12, weight: .medium)
        sourceButton.toolTip = ashaText("Go to the Tab")
        sourceButton.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let spacer = NSView(); spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let header = NSStackView(views: [heading, sourceButton, spacer, scenesButton, lyricsButton, chatButton, closeButton])
        header.orientation = .horizontal
        header.spacing = 3
        heading.lineBreakMode = .byTruncatingTail
        heading.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        sourceButton.cell?.lineBreakMode = .byTruncatingTail

        // The cover, and the record half out of its sleeve behind it.
        stage.wantsLayer = true
        stage.translatesAutoresizingMaskIntoConstraints = false
        vinyl.translatesAutoresizingMaskIntoConstraints = false
        stage.addSubview(vinyl)
        cover.contentsGravity = .resizeAspectFill
        cover.cornerRadius = 10
        cover.masksToBounds = true
        cover.borderWidth = 0
        let coverHost = CALayer()
        coverHost.shadowColor = NSColor.black.cgColor
        coverHost.shadowOpacity = 0.35
        coverHost.shadowRadius = 10
        coverHost.shadowOffset = CGSize(width: 0, height: -4)
        coverHost.addSublayer(cover)
        let coverView = NSView()
        coverView.wantsLayer = true
        coverView.layer = coverHost
        coverView.translatesAutoresizingMaskIntoConstraints = false
        stage.addSubview(coverView)
        vinylOffset = vinyl.leadingAnchor.constraint(equalTo: stage.leadingAnchor, constant: 12)
        stageHeight = stage.heightAnchor.constraint(equalToConstant: 196)
        coverWidth = coverView.widthAnchor.constraint(equalToConstant: 188)
        coverHeight = coverView.heightAnchor.constraint(equalToConstant: 188)
        vinylWidth = vinyl.widthAnchor.constraint(equalToConstant: 180)
        vinylHeight = vinyl.heightAnchor.constraint(equalToConstant: 180)
        NSLayoutConstraint.activate([
            stageHeight, coverWidth, coverHeight, vinylWidth, vinylHeight,
            coverView.leadingAnchor.constraint(equalTo: stage.leadingAnchor),
            coverView.centerYAnchor.constraint(equalTo: stage.centerYAnchor),
            vinyl.centerYAnchor.constraint(equalTo: stage.centerYAnchor),
            vinylOffset
        ])
        coverView.postsFrameChangedNotifications = true
        NotificationCenter.default.addObserver(forName: NSView.frameDidChangeNotification, object: coverView, queue: .main) { [weak self, weak coverView] _ in
            guard let self, let coverView else { return }
            CATransaction.begin(); CATransaction.setDisableActions(true)
            self.cover.frame = coverView.bounds
            coverHost.shadowPath = CGPath(roundedRect: coverView.bounds, cornerWidth: 10, cornerHeight: 10, transform: nil)
            CATransaction.commit()
        }

        titleLabel.font = .systemFont(ofSize: 16, weight: .semibold)
        titleLabel.lineBreakMode = .byTruncatingTail
        titleLabel.maximumNumberOfLines = 2
        titleLabel.cell?.wraps = true
        artistLabel.font = .systemFont(ofSize: 13)
        artistLabel.lineBreakMode = .byTruncatingTail
        for label in [titleLabel, artistLabel] { label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal); label.isSelectable = true }

        scrubber.target = self
        scrubber.action = #selector(scrubbed)
        scrubber.isContinuous = true
        scrubber.controlSize = .small
        scrubber.setAccessibilityLabel(ashaText("Position"))
        scrubber.onRelease = { [weak self] value in self?.seek(to: value) }
        for label in [elapsed, remaining] { label.font = .monospacedDigitSystemFont(ofSize: 11, weight: .medium) }
        let timeSpacer = NSView(); timeSpacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let times = NSStackView(views: [elapsed, timeSpacer, remaining]); times.orientation = .horizontal

        let transport = NSStackView(views: [previous, back, playPause, forward, next])
        transport.orientation = .horizontal
        transport.distribution = .equalCentering
        transport.alignment = .centerY

        volume.target = self
        volume.action = #selector(volumeChanged)
        volume.controlSize = .small
        volume.setAccessibilityLabel(ashaText("Volume"))
        let volumeRow = NSStackView(views: [speaker, volume]); volumeRow.orientation = .horizontal; volumeRow.spacing = 4

        // One list: a speed to pick and effects to tick, several at once. The
        // list stays open while you tick, like a menu of checkboxes.
        soundMenu.setAccessibilityLabel(ashaText("Sound"))
        soundMenu.controlSize = .regular
        soundMenu.menu = makeSoundMenu()
        let modeLabel = NSTextField(labelWithString: ashaText("Sound"))
        modeLabel.font = .systemFont(ofSize: 12, weight: .medium)
        let modeRow = NSStackView(views: [modeLabel, soundMenu]); modeRow.orientation = .horizontal; modeRow.spacing = 8
        soundMenu.setContentHuggingPriority(.defaultLow, for: .horizontal)
        soundMenu.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        modeNote.font = .systemFont(ofSize: 11)
        muffleSwitch.controlSize = .mini
        muffleSwitch.target = self
        muffleSwitch.action = #selector(muffleChanged)
        let muffleLabel = NSTextField(wrappingLabelWithString: ashaText("Muffle when I leave the tab or app"))
        muffleLabel.font = .systemFont(ofSize: 12)
        muffleSwitch.setAccessibilityLabel(muffleLabel.stringValue)
        let muffleRow = NSStackView(views: [muffleLabel, muffleSwitch]); self.muffleRow = muffleRow; muffleRow.orientation = .horizontal; muffleRow.spacing = 8

        empty.font = .systemFont(ofSize: 12)
        othersTitle.font = .systemFont(ofSize: 12, weight: .medium)
        othersList.orientation = .vertical
        othersList.alignment = .leading
        othersList.spacing = 2
        content = NSStackView(views: [header, stage, titleLabel, artistLabel, scrubber, times, transport, volumeRow, othersTitle, othersList, modeRow, modeNote, muffleRow, empty])
        content.orientation = .vertical
        content.alignment = .leading
        content.spacing = 8
        content.setCustomSpacing(14, after: header)
        content.setCustomSpacing(14, after: stage)
        content.setCustomSpacing(2, after: titleLabel)
        content.setCustomSpacing(12, after: artistLabel)
        content.setCustomSpacing(0, after: scrubber)
        content.setCustomSpacing(6, after: times)
        content.setCustomSpacing(14, after: volumeRow)
        content.translatesAutoresizingMaskIntoConstraints = false
        addSubview(content)
        NSLayoutConstraint.activate([
            content.topAnchor.constraint(equalTo: topAnchor, constant: 14),
            content.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            content.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16)
        ])
        content.setCustomSpacing(4, after: othersTitle)
        content.setCustomSpacing(14, after: othersList)
        for view in [header, stage, titleLabel, artistLabel, scrubber, times, transport, volumeRow, othersTitle, othersList, modeRow, modeNote, muffleRow, empty] {
            view.widthAnchor.constraint(equalTo: content.widthAnchor).isActive = true
        }
        muffleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel(ashaText("Music Player"))
        apply(AshaThemeStore.shared.selected.palette)
        update(AshaMusicState(), hasSource: false, autoMuffle: false)
    }
    required init?(coder: NSCoder) { fatalError() }

    func apply(_ palette: AshaPalette) {
        heading.textColor = palette.text
        othersTitle.textColor = palette.secondary
        titleLabel.textColor = palette.text
        artistLabel.textColor = palette.secondary
        elapsed.textColor = palette.secondary
        remaining.textColor = palette.secondary
        modeNote.textColor = palette.secondary
        empty.textColor = palette.secondary
        sourceButton.contentTintColor = palette.accent
        for button in [previous, back, playPause, forward, next, speaker, closeButton, lyricsButton, scenesButton, chatButton] { button.contentTintColor = palette.text }
        if lyricsShown { lyricsButton.contentTintColor = palette.accent }
        if compact { chatButton.contentTintColor = palette.accent }
        playPause.contentTintColor = palette.accent
        vinyl.setLabel(artworkImage, tint: palette.accent)
        if artworkImage == nil { cover.contents = Self.placeholder(palette).cgImage(forProposedRect: nil, context: nil, hints: nil) }
    }

    // The cover grows with the player; with the chat below it is small, and in a low
    // window it makes room altogether.
    func fit(width: CGFloat, chatBelow: Bool, height: CGFloat, chatAllowed: Bool) {
        chatButton.isHidden = !chatAllowed
        let most = min(width / Self.defaultWidth, 1.6)
        var scale = (chatBelow ? 0.45 : 1) * most, hides = chatBelow && height < 620
        if chatBelow, let wanted = Self.chatStage {
            // The chat keeps room for a line and a few answers, however big the record was made.
            let rest = content.frame.height - (stage.isHidden ? 0 : stage.frame.height)
            scale = min(wanted, height - rest - 230, 196 * most) / 196
            hides = scale < 0.2
            scale = max(scale, 0.2)
        }
        if scale != stageScale {
            stageScale = scale
            stageHeight.constant = (196 * scale).rounded()
            for side in [coverWidth, coverHeight] { side?.constant = (188 * scale).rounded() }
            for side in [vinylWidth, vinylHeight] { side?.constant = (180 * scale).rounded() }
            vinylOffset.constant = vinylPlace(state.playing)
        }
        guard chatBelow != compact || hides != coverHidden else { return }
        compact = chatBelow
        coverHidden = hides
        if empty.isHidden { stage.isHidden = hides }
        chatButton.setSymbol("bubble.left.and.text.bubble.right", label: chatBelow ? ashaText("Move Chat to the Sidebar") : ashaText("Chat in the Player"))
        apply(AshaThemeStore.shared.selected.palette)
    }
    private func vinylPlace(_ playing: Bool) -> CGFloat { ((playing ? 80 : 12) * stageScale).rounded() }

    func setLyricsShown(_ on: Bool) {
        lyricsShown = on
        lyricsButton.setSymbol(on ? "captions.bubble.fill" : "captions.bubble", label: on ? ashaText("Hide Lyrics") : ashaText("Lyrics"))
        apply(AshaThemeStore.shared.selected.palette)
    }

    static func placeholder(_ palette: AshaPalette) -> NSImage {
        NSImage(size: NSSize(width: 300, height: 300), flipped: false) { rect in
            NSGradient(colors: [palette.accent.withAlphaComponent(0.85), palette.surface])?.draw(in: rect, angle: -60)
            let note = NSImage(systemSymbolName: "music.note", accessibilityDescription: nil)?
                .withSymbolConfiguration(.init(pointSize: 90, weight: .regular))
            note?.isTemplate = true
            if let note {
                let size = note.size
                let target = NSRect(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2, width: size.width, height: size.height)
                NSGraphicsContext.current?.saveGraphicsState()
                note.draw(in: target, from: .zero, operation: .sourceOver, fraction: 0.55)
                NSGraphicsContext.current?.restoreGraphicsState()
            }
            return true
        }
    }

    func setArtwork(_ image: NSImage?) {
        artworkImage = image
        let palette = AshaThemeStore.shared.selected.palette
        CATransaction.begin(); CATransaction.setAnimationDuration(0.25)
        cover.contents = (image ?? Self.placeholder(palette)).cgImage(forProposedRect: nil, context: nil, hints: nil)
        CATransaction.commit()
        vinyl.setLabel(image, tint: palette.accent)
    }

    struct Other: Equatable { let id: String; let title: String; let host: String; let playing: Bool }
    private var others: [Other] = []

    // The other tracks playing at once, when One Track at a Time is off.
    func setOthers(_ list: [Other]) {
        guard list != others else { return }
        others = list
        othersList.arrangedSubviews.forEach { $0.removeFromSuperview() }
        let palette = AshaThemeStore.shared.selected.palette
        for other in list.prefix(4) {
            let row = AshaOtherTrackRow(other, palette: palette,
                                        focus: { [weak self] in self?.onCommand?(.focus(other.id)) },
                                        toggle: { [weak self] in self?.onCommand?(.toggleOther(other.id)) })
            othersList.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: othersList.widthAnchor).isActive = true
        }
        othersTitle.isHidden = list.isEmpty || compact || content.arrangedSubviews[1].isHidden
        othersList.isHidden = othersTitle.isHidden
    }

    func update(_ next: AshaMusicState, hasSource: Bool, autoMuffle: Bool, note: String = "") {
        let previousState = state
        state = next
        for view in content.arrangedSubviews.dropFirst() { view.isHidden = !hasSource }
        othersTitle.isHidden = !hasSource || others.isEmpty
        othersList.isHidden = othersTitle.isHidden
        empty.isHidden = hasSource
        lyricsButton.isHidden = !hasSource && !lyricsShown
        // The site's name is heading enough; both don't fit beside the buttons.
        heading.isHidden = hasSource
        // With the chat under it the player keeps what is used most.
        if compact { for view in [muffleRow, othersTitle, othersList] as [NSView?] { view?.isHidden = true } }
        if coverHidden { stage.isHidden = true }
        guard hasSource else { vinyl.setSpinning(false); return }
        titleLabel.stringValue = next.title.isEmpty ? ashaText("Untitled") : next.title
        artistLabel.stringValue = next.artist.isEmpty ? next.album : next.artist
        artistLabel.isHidden = artistLabel.stringValue.isEmpty
        sourceButton.title = next.host
        let duration = next.duration
        scrubber.isEnabled = duration > 0
        // After a seek the page may still report the old time for a moment.
        if let pending = pendingSeek, abs(next.time - pending.time) < 1.5 || Date() > pending.until { pendingSeek = nil }
        let shown = pendingSeek?.time ?? next.time
        if !scrubber.isTracking {
            scrubber.maxValue = max(duration, 1)
            scrubber.doubleValue = min(shown, scrubber.maxValue)
            elapsed.stringValue = ashaTimeText(shown)
            remaining.stringValue = duration > 0 ? "−" + ashaTimeText(max(0, duration - shown)) : ashaText("Live")
        }
        playPause.setSymbol(next.playing ? "pause.fill" : "play.fill", label: next.playing ? ashaText("Pause") : ashaText("Play"))
        self.next.isEnabled = next.hasNext
        previous.isEnabled = true
        back.isEnabled = duration > 0
        forward.isEnabled = duration > 0
        if NSApp.currentEvent?.type != .leftMouseDragged || NSApp.currentEvent?.window !== window { volume.doubleValue = next.muted ? 0 : next.volume }
        speaker.setSymbol(next.muted || next.volume == 0 ? "speaker.slash.fill" : next.volume < 0.4 ? "speaker.wave.1.fill" : "speaker.wave.2.fill",
                          label: next.muted ? ashaText("Unmute") : ashaText("Mute"))
        let listening = AshaListening.saved
        effectsAvailable = next.effects
        updateSoundTitle(listening)
        modeNote.stringValue = !note.isEmpty ? note : !listening.effects.isEmpty && !next.effects ? ashaText("This site streams its audio in a way WebKit can't filter, so effects are off here. Speed works everywhere.") : ""
        modeNote.isHidden = modeNote.stringValue.isEmpty || compact
        muffleSwitch.state = autoMuffle ? .on : .off
        // The record slides out of the sleeve to play and back in when paused.
        if next.playing != previousState.playing || vinyl.isSpinning != next.playing {
            vinyl.setSpinning(next.playing)
            NSAnimationContext.runAnimationGroup { context in
                context.duration = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0 : 0.45
                context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                self.vinylOffset.animator().constant = self.vinylPlace(next.playing)
            }
        }
    }

    // While dragging only the times move; the seek happens once, on release.
    // Keyboard and VoiceOver changes seek at once.
    @objc private func scrubbed() {
        let value = scrubber.doubleValue
        elapsed.stringValue = ashaTimeText(value)
        if state.duration > 0 { remaining.stringValue = "−" + ashaTimeText(max(0, state.duration - value)) }
        if !scrubber.isTracking { seek(to: value) }
    }

    func seek(to time: Double) {
        guard state.duration > 0 else { return }
        let target = min(max(0, time), state.duration)
        pendingSeek = (target, Date().addingTimeInterval(3))
        scrubber.doubleValue = target
        elapsed.stringValue = ashaTimeText(target)
        onCommand?(.seek(target))
    }

    // For checks: the time the scrubber shows.
    var shownTime: Double { scrubber.doubleValue }
    @objc private func toggle() { onCommand?(.toggle) }
    @objc private func goPrevious() { onCommand?(.previous) }
    @objc private func goNext() { onCommand?(.next) }
    @objc private func goBack() { onCommand?(.skip(-10)) }
    @objc private func goForward() { onCommand?(.skip(10)) }
    @objc private func mute() { onCommand?(.mute) }
    @objc private func volumeChanged() { onCommand?(.volume(volume.doubleValue)) }
    // "Slowed · Bass Boost, Around the Head", shortened to fit.
    private func updateSoundTitle(_ listening: AshaListening) {
        let effects = AshaEffect.allCases.filter(listening.effects.contains).map(\.title)
        var title = listening.speed.title
        if !effects.isEmpty { title += " · " + (effects.count > 2 ? effects.prefix(2).joined(separator: ", ") + " +\(effects.count - 2)" : effects.joined(separator: ", ")) }
        soundMenu.item(at: 0)?.title = title
        soundMenu.toolTip = ([listening.speed.title] + effects).joined(separator: ", ")
        soundMenu.menu?.items.forEach { $0.view?.needsDisplay = true }
    }

    // One plain list, as it first was, where several rows can be ticked:
    // Original clears everything, Slowed and Sped Up replace each other, and
    // every effect ticks on its own.
    private func makeSoundMenu() -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        menu.addItem(NSMenuItem(title: AshaSpeed.original.title, action: nil, keyEquivalent: ""))
        menu.addItem(AshaMenuToggle.item(title: AshaSpeed.original.title, radio: false,
            isOn: { AshaListening.saved == .original }, isEnabled: { true }) { [weak self] in self?.choose(.original) })
        for speed in [AshaSpeed.slowed, .spedUp] {
            menu.addItem(AshaMenuToggle.item(title: speed.title, radio: false,
                isOn: { AshaListening.saved.speed == speed }, isEnabled: { true }) { [weak self] in
                var listening = AshaListening.saved
                listening.speed = listening.speed == speed ? .original : speed
                self?.choose(listening)
            })
        }
        let order: [AshaEffect] = [.reverb, .muffled, .bass, .vocal, .night, .spatial, .lofi]
        for effect in order {
            menu.addItem(AshaMenuToggle.item(title: effect.title, radio: false,
                isOn: { AshaListening.saved.effects.contains(effect) }, isEnabled: { [weak self] in self?.effectsAvailable ?? true }) { [weak self] in
                var listening = AshaListening.saved
                if listening.effects.contains(effect) { listening.effects.remove(effect) } else { listening.effects.insert(effect) }
                self?.choose(listening)
            })
        }
        return menu
    }

    private func choose(_ listening: AshaListening) {
        onCommand?(.listening(listening))
        updateSoundTitle(listening)
    }
    @objc private func muffleChanged() { onCommand?(.autoMuffle(muffleSwitch.state == .on)) }
    @objc private func showSource() { onCommand?(.showSource) }
    @objc private func close() { onCommand?(.close) }
    @objc private func showScene() { onCommand?(.scene) }

    @objc private func showLyrics() { onCommand?(.lyrics) }
    @objc private func moveChat() { onCommand?(.chat) }
}

final class AshaMusicHandler: NSObject, WKScriptMessageHandler {
    var onMessage: ((WKWebView, WKFrameInfo, [String: Any]) -> Void)?
    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let view = message.webView, let body = message.body as? [String: Any] else { return }
        onMessage?(view, message.frameInfo, body)
    }
}

// Covers come from the page's own metadata. YouTube's are letterboxed 4:3, so
// its wide versions are tried first; everything is cut to a square.
final class AshaArtworkLoader {
    private let cache = NSCache<NSString, NSImage>()
    private let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 10
        configuration.httpCookieStorage = nil
        return URLSession(configuration: configuration)
    }()

    static func candidates(for address: String) -> [URL] {
        // Covers of the music kept on this Mac.
        if let url = URL(string: address), url.isFileURL, url.path.contains("/Music/.Covers/") { return [url] }
        guard let url = URL(string: address), ["http", "https"].contains(url.scheme ?? "") else { return [] }
        if url.host?.hasSuffix("ytimg.com") == true {
            let parts = url.path.split(separator: "/")
            if let index = parts.firstIndex(where: { $0 == "vi" || $0 == "vi_webp" }), parts.count > index + 1 {
                let id = parts[index + 1]
                return ["maxresdefault.jpg", "sddefault.jpg", "mqdefault.jpg"].compactMap { URL(string: "https://i.ytimg.com/vi/\(id)/\($0)") } + [url]
            }
        }
        return [url]
    }

    static func square(_ image: NSImage) -> NSImage? {
        guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        var side = min(cg.width, cg.height)
        var rect = CGRect(x: (cg.width - side) / 2, y: (cg.height - side) / 2, width: side, height: side)
        // A 4:3 YouTube thumbnail carries black bars: take the middle band.
        if cg.width * 3 == cg.height * 4 { side = cg.height * 3 / 4; rect = CGRect(x: (cg.width - side) / 2, y: (cg.height - side) / 2, width: side, height: side) }
        guard let cropped = cg.cropping(to: rect) else { return nil }
        return NSImage(cgImage: cropped, size: NSSize(width: side, height: side))
    }

    func load(_ address: String, completion: @escaping (NSImage?) -> Void) {
        if let hit = cache.object(forKey: address as NSString) { completion(hit); return }
        var queue = Self.candidates(for: address)
        func attempt() {
            guard !queue.isEmpty else { DispatchQueue.main.async { completion(nil) }; return }
            let url = queue.removeFirst()
            session.dataTask(with: url) { [weak self] data, response, _ in
                let status = url.isFileURL ? 200 : (response as? HTTPURLResponse)?.statusCode ?? 0
                guard (200..<300).contains(status), let data, data.count < 15_000_000, let image = NSImage(data: data),
                      image.size.width > 130, let square = Self.square(image) else { attempt(); return }
                self?.cache.setObject(square, forKey: address as NSString)
                DispatchQueue.main.async { completion(square) }
            }.resume()
        }
        attempt()
    }
}

// A menu row that ticks without closing the menu, so several can be chosen
// in one go. It draws like a standard menu item.
final class AshaMenuToggle: NSView {
    private let title: String
    private let radio: Bool
    private let plain: Bool
    private let isOn: () -> Bool
    private let isEnabled: () -> Bool
    private let action: () -> Void

    static func item(title: String, radio: Bool, plain: Bool = false, isOn: @escaping () -> Bool, isEnabled: @escaping () -> Bool, action: @escaping () -> Void) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.view = AshaMenuToggle(title: title, radio: radio, plain: plain, isOn: isOn, isEnabled: isEnabled, action: action)
        return item
    }

    init(title: String, radio: Bool, plain: Bool, isOn: @escaping () -> Bool, isEnabled: @escaping () -> Bool, action: @escaping () -> Void) {
        self.title = title
        self.radio = radio
        self.plain = plain
        self.isOn = isOn
        self.isEnabled = isEnabled
        self.action = action
        let width = (title as NSString).size(withAttributes: [.font: NSFont.menuFont(ofSize: 0)]).width + 52
        super.init(frame: NSRect(x: 0, y: 0, width: max(width, 190), height: 22))
        autoresizingMask = [.width]
        setAccessibilityElement(true)
        setAccessibilityRole(radio ? .radioButton : plain ? .button : .checkBox)
        setAccessibilityLabel(title)
    }
    required init?(coder: NSCoder) { fatalError() }

    override func accessibilityValue() -> Any? { plain ? nil : (isOn() ? 1 : 0) }
    override func accessibilityPerformPress() -> Bool { press(); return true }

    override func draw(_ dirtyRect: NSRect) {
        let enabled = isEnabled()
        let highlighted = enabled && enclosingMenuItem?.isHighlighted == true
        if highlighted {
            NSColor.selectedContentBackgroundColor.setFill()
            NSBezierPath(roundedRect: bounds.insetBy(dx: 5, dy: 0), xRadius: 4, yRadius: 4).fill()
        }
        let color: NSColor = !enabled ? .disabledControlTextColor : highlighted ? .selectedMenuItemTextColor : .labelColor
        let font = NSFont.menuFont(ofSize: 0)
        if isOn() {
            let mark = (radio ? "●" : "✓") as NSString
            let markFont = radio ? NSFont.systemFont(ofSize: 7) : NSFont.systemFont(ofSize: font.pointSize, weight: .semibold)
            let size = mark.size(withAttributes: [.font: markFont])
            mark.draw(at: NSPoint(x: 13 + (10 - size.width) / 2, y: (bounds.height - size.height) / 2), withAttributes: [.font: markFont, .foregroundColor: color])
        }
        let text = title as NSString
        let size = text.size(withAttributes: [.font: font])
        text.draw(at: NSPoint(x: 28, y: (bounds.height - size.height) / 2), withAttributes: [.font: font, .foregroundColor: color])
    }

    override func mouseUp(with event: NSEvent) {
        guard bounds.contains(convert(event.locationInWindow, from: nil)) else { return }
        press()
    }

    private func press() {
        guard isEnabled() else { return }
        action()
        // Every row redraws: picking a speed moves its dot.
        enclosingMenuItem?.menu?.items.forEach { $0.view?.needsDisplay = true }
        if plain { enclosingMenuItem?.menu?.cancelTracking() }
    }
}

// A track playing alongside the one in the card: click to bring it into the
// card, or pause and play it from here.
final class AshaOtherTrackRow: NSView {
    private let focus: () -> Void
    private let highlight = NSView()
    private var tracking: NSTrackingArea?

    init(_ other: AshaMusicPanel.Other, palette: AshaPalette, focus: @escaping () -> Void, toggle: @escaping () -> Void) {
        self.focus = focus
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        highlight.wantsLayer = true
        highlight.layer?.cornerRadius = 7
        highlight.translatesAutoresizingMaskIntoConstraints = false
        addSubview(highlight)
        let title = NSTextField(labelWithString: other.title.isEmpty ? ashaText("Untitled") : other.title)
        title.font = .systemFont(ofSize: 12, weight: .medium)
        title.textColor = palette.text
        title.lineBreakMode = .byTruncatingTail
        title.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let host = NSTextField(labelWithString: other.host)
        host.font = .systemFont(ofSize: 11)
        host.textColor = palette.secondary
        host.lineBreakMode = .byTruncatingTail
        host.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let labels = NSStackView(views: [title, host]); labels.orientation = .vertical; labels.alignment = .leading; labels.spacing = 0
        let button = NSButton(image: NSImage(systemSymbolName: other.playing ? "pause.fill" : "play.fill", accessibilityDescription: other.playing ? ashaText("Pause") : ashaText("Play"))!,
                              target: nil, action: nil)
        button.isBordered = false
        button.contentTintColor = palette.accent
        button.setAccessibilityLabel(other.playing ? ashaText("Pause") : ashaText("Play"))
        let action = AshaClosureTarget(toggle)
        button.target = action
        button.action = #selector(AshaClosureTarget.run)
        objc_setAssociatedObject(button, "ashaAction", action, .OBJC_ASSOCIATION_RETAIN)
        let spacer = NSView(); spacer.setContentHuggingPriority(.init(1), for: .horizontal)
        let row = NSStackView(views: [labels, spacer, button]); row.orientation = .horizontal; row.spacing = 8
        row.translatesAutoresizingMaskIntoConstraints = false
        labels.setContentHuggingPriority(.defaultLow, for: .horizontal)
        addSubview(row)
        NSLayoutConstraint.activate([
            highlight.topAnchor.constraint(equalTo: topAnchor), highlight.bottomAnchor.constraint(equalTo: bottomAnchor),
            highlight.leadingAnchor.constraint(equalTo: leadingAnchor, constant: -6), highlight.trailingAnchor.constraint(equalTo: trailingAnchor, constant: 6),
            row.topAnchor.constraint(equalTo: topAnchor, constant: 4), row.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -4),
            row.leadingAnchor.constraint(equalTo: leadingAnchor), row.trailingAnchor.constraint(equalTo: trailingAnchor),
            button.widthAnchor.constraint(equalToConstant: 22)
        ])
        toolTip = ashaText("Show in the Player")
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel([other.title, other.host].filter { !$0.isEmpty }.joined(separator: ", "))
    }
    required init?(coder: NSCoder) { fatalError() }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        tracking = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self)
        addTrackingArea(tracking!)
    }
    override func mouseEntered(with event: NSEvent) { highlight.layer?.backgroundColor = NSColor.labelColor.withAlphaComponent(0.08).cgColor }
    override func mouseExited(with event: NSEvent) { highlight.layer?.backgroundColor = NSColor.clear.cgColor }
    override func mouseUp(with event: NSEvent) { if bounds.contains(convert(event.locationInWindow, from: nil)) { focus() } }
    override func accessibilityPerformPress() -> Bool { focus(); return true }
}

final class AshaClosureTarget: NSObject {
    private let body: () -> Void
    init(_ body: @escaping () -> Void) { self.body = body }
    @objc func run() { body() }
}

// A slider that knows when it is held: NSSlider runs its own loop while
// the button is down, and returns from mouseDown only once it is released.
final class AshaScrubber: NSSlider {
    var onRelease: ((Double) -> Void)?
    private(set) var isTracking = false

    override func mouseDown(with event: NSEvent) {
        isTracking = true
        super.mouseDown(with: event)
        isTracking = false
        onRelease?(doubleValue)
    }
}
