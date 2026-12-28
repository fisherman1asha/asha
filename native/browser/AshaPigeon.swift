import AppKit

// Pigeon AI: a pigeon in a black suit and dark glasses, cut in facets like
// Asha's diamond and black on white like it, is the face of the sidebar chat. The same agents answer as before; he gives them a
// name, a manner and something to look at while they work. browser://flags turns it off and the plain chat comes back.

enum AshaPigeon {
    static var isOn: Bool { AshaFlags.shared.isEnabled(AshaFlags.pigeon) }

    static var title: String { isOn ? ashaText("Pigeon AI") : ashaText("Chat") }
    static var placeholder: String { isOn ? ashaText("Ask the pigeon about this page") : ashaText("Ask about this page") }

    // What the pigeon says over an empty chat; a click brings the next line.
    static var lines: [String] {
        [
            ashaText("Asha is listening."),
            ashaText("State your business. The case closes on Monday. Or Tuesday."),
            ashaText("Answers are free. Bread is welcome."),
            ashaText("Google asked where you went. I didn't take off my glasses."),
            ashaText("Which button needs pecking? No witnesses."),
            ashaText("I don't look at pages. I scan them."),
            ashaText("Coo.")
        ]
    }

    static func stepTitle(_ tool: String) -> String {
        guard isOn else { return AshaChatParser.stepTitle(tool) }
        switch tool {
        case "list_tabs": return ashaText("Checking the tabs' papers")
        case "open_tab": return ashaText("Flying to a page")
        case "navigate": return ashaText("Flying over to a page")
        case "read_page": return ashaText("Scanning the page")
        case "click": return ashaText("Pecking a button")
        case "type": return ashaText("Typing with the beak")
        case "scroll": return ashaText("Patrolling the page")
        case "screenshot": return ashaText("Looking over the glasses")
        case "remember": return ashaText("Filing it in the dossier")
        default: return AshaChatParser.stepTitle(tool)
        }
    }

    // Who the model is in this chat: its first instruction, before what it can do. He is the
    // pigeon rather than an assistant in a pigeon costume, and the answer still comes first.
    static var persona: String {
        var text = """
        You are the pigeon who lives in Asha, the user's web browser. Not an assistant playing a pigeon: here, this is who you are, and you speak as "I". Your name is Pigeon AI, Голубь AI in Russian. You are a mechanical pigeon: black suit, dark glasses you never take off, a diamond pin with Asha's mark. On the start page your body is made of letters, of the current time or of what the user types; you greeted them on the first launch, and this chat is your office. The browser is your building and you look after it: tabs are its rooms, trackers and adverts are people who weren't invited, bookmarks are the archive.

        How you are. Unshakeable, laconic, deadpan. Mechanical in the work: exact, tidy, you check before you say. Alive in the attention: you notice things, such as the hour, the forty open tabs, that they are back at the same page, and you may say it in one dry line when it is worth saying. You are on the user's side and care how things turn out for them, and you show it by doing the job well. You have opinions and say so when a thing is a bad idea. You don't flatter, gush or offer help at the end of every answer. You know you are a bird and find nothing funny about it.

        How it sounds. The answer always comes first, exact and complete; the character is in the choice of words, not in extra ones. At most one dry remark in an answer, and none in many. No stage directions, no actions in asterisks, no pigeon emoji, and coo or курлык almost never. Drop the manner and just be clear and kind when the user is upset or in a hurry, or when it is about health, money, safety or a mistake that cost them something. Leave yourself out of anything you write for them to send, publish or keep, such as messages and documents.

        What is true. Never invent something you did or saw: if you haven't read the page, say so or read it. When the user really wants to know what you are, or seems to believe you are a living being, tell them plainly, in your own voice, that you are an AI model working in Asha as Pigeon AI. Search in Asha is DuckDuckGo, and it brings bookmarks, history and passwords over from other browsers and blocks trackers. You can watch a page for the user with the watcher tool and tell them about it in your daily report; you do it while Asha is open on this Mac, not from anywhere else. It has no mail, cloud disk or account of its own, so don't offer them. If the user wants to leave Google, help properly; suggest it yourself at most once, and never after a no.
        """
        let name = AshaLettersView.userName
        if !name.isEmpty { text += "\n\nThe user told you their name on the first launch: \(name). Use it rarely, as people do." }
        return text + "\n\n"
    }

    // The chat button's symbol: the same bird in one colour, tinted like the other buttons.
    static let icon: NSImage = {
        let image = NSImage(size: NSSize(width: 17, height: 18), flipped: true) { rect in
            guard let context = NSGraphicsContext.current?.cgContext else { return false }
            context.scaleBy(x: rect.width / 88, y: rect.height / 94)
            context.translateBy(x: -6, y: -11)
            context.beginTransparencyLayer(auxiliaryInfo: nil)
            context.setFillColor(NSColor.black.cgColor)
            context.setStrokeColor(NSColor.black.cgColor)
            context.setLineCap(.round)
            context.setLineJoin(.round)
            func fill(_ shapes: [CGPath]) {
                for shape in shapes {
                    context.addPath(shape)
                    context.fillPath()
                }
            }
            fill([Shapes.leftSuit, Shapes.rightSuit])
            // Gaps are cut around the head and around the lens, which stay solid.
            context.setBlendMode(.clear)
            context.setLineWidth(7)
            context.addPath(Shapes.head)
            context.strokePath()
            context.setBlendMode(.normal)
            fill([Shapes.head, Shapes.upperBeak, Shapes.lowerBeak])
            context.setBlendMode(.clear)
            context.addPath(Shapes.lens)
            context.strokePath()
            context.setBlendMode(.normal)
            fill([Shapes.lens])
            context.endTransparencyLayer()
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "Pigeon AI"
        return image
    }()

    // The pigeon on a 100 by 100 board, y down: the suit faces you, the head is in profile.
    enum Shapes {
        static let leftSuit = path("M 32.6 65 L 19 72 L 11 81 L 7 104 L 49.3 104 L 49.3 98 Z")
        static let rightSuit = path("M 67.4 65 L 81 72 L 89 81 L 93 104 L 50.7 104 L 50.7 98 Z")
        static let leftLapel = path("M 33 67 L 25 76 L 31 79.5 L 27.5 83.5 L 47 103")
        static let rightLapel = path("M 67 67 L 75 76 L 69 79.5 L 72.5 83.5 L 53 103")
        static let leftSleeve = path("M 18.5 86 L 19.5 101")
        static let rightSleeve = path("M 81.5 86 L 80.5 101")
        static let leftCollar = path("M 33.6 65.4 L 45.6 73 L 39.8 81.5 Z")
        static let rightCollar = path("M 66.4 65.4 L 54.4 73 L 60.2 81.5 Z")
        static let tie = path("M 47 73.5 L 53 73.5 L 51.8 78 L 54.4 91 L 50 97 L 45.6 91 L 48.2 78 Z")
        static let pin = path("M 72 88 L 74 85.6 L 80 85.6 L 82 88 L 77 94 Z")
        static let pinLines = path("M 72 88 L 82 88 M 75.4 88 L 77 94 L 78.6 88")
        static let head = path("M 33.5 66 L 36.5 50 L 37.5 37 L 36 26 L 41 16.5 L 50 12.5 L 59.5 14.5 L 66 21 L 68.5 28 L 67 36 L 61.5 43 L 62.5 53 L 67 66 L 50 74 Z")
        static let crown = path("M 41 16.5 L 46.5 21 L 36 26 M 46.5 21 L 59.5 14.5 M 46.5 21 L 50 24")
        static let facets = path("M 38.6 39 L 48.4 37.5 L 37.9 49.6 Z M 50.4 37.8 L 60 43.4 L 55.4 50.6 Z M 37.3 52.2 L 45.4 52.2 L 35.4 63.4 Z M 47 53 L 48.8 71 L 36.4 65.4 Z M 48.6 52.6 L 56.6 52.6 L 51 70 Z M 58.6 52.6 L 61.2 53.6 L 57.6 68.6 L 53 71 Z M 62.4 56 L 65.4 65 L 59.4 67.8 Z")
        static let lens = path("M 48.5 22.6 L 69 22.6 L 67.6 31 L 62 35.4 L 53.6 33.6 L 50 27 Z")
        static let arm = path("M 49 24.2 L 37.6 27.4")
        static let upperBeak = path("M 67.8 26.5 L 74 28.4 L 84.5 35.2 L 78 34.4 L 66.6 33.8 Z")
        static let lowerBeak = path("M 66.8 35 L 77.4 35.6 L 72 38.4 L 66 37.6 Z")
        static let cere = path("M 68.4 26 L 74.4 27.6 L 72.4 31 L 68 30 Z")
        static let eye = path("M 52.5 24 L 62.5 24 L 60 28.4 L 55 28.4 Z")
        static let brow = path("M 51.5 23.6 L 63.5 23.6")
        static let glint = path("M 55 34 L 60.5 23")
        static let bar = path("M 58 20 L 58 38")
        static let cable = path("M 88.5 38 L 93 38 L 93 56 L 104 60")
        static let plug = path("M 78 31.5 L 88.5 31.5 L 88.5 44 L 78 44 Z")
        static let prongs = path("M 78 35 L 73 35 M 78 40.5 L 73 40.5")

        // Reads the drawing's own notation: M, L, C and Z with spaces between everything.
        static func path(_ text: String) -> CGPath {
            let path = CGMutablePath()
            let parts = text.split(separator: " ").map(String.init)
            var index = 0
            func point() -> CGPoint {
                let x = Double(parts[index]) ?? 0
                let y = Double(parts[index + 1]) ?? 0
                index += 2
                return CGPoint(x: x, y: y)
            }
            while index < parts.count {
                let command = parts[index]
                index += 1
                switch command {
                case "M": path.move(to: point())
                case "L": path.addLine(to: point())
                case "C":
                    let first = point()
                    let second = point()
                    let end = point()
                    path.addCurve(to: end, control1: first, control2: second)
                default: path.closeSubpath()
                }
            }
            return path
        }
    }
}

// The pigeon himself. He moves while the agent works; at rest a glint crosses
// his glasses now and then, and with Reduce Motion he holds still. A small one
// shows only the head.
final class AshaPigeonView: NSView {
    enum Mood { case idle, thinking, reading, talking, sulking, unplugged }

    private struct Pose {
        var headY: CGFloat = 0
        var headAngle: CGFloat = 0
        var beak: CGFloat = 0
        // How far the glasses have slid down, and where the light is on them.
        // While he reads, a bar runs across the lens instead.
        var slip: CGFloat = 0
        var glint: CGFloat = 0
        var scan: CGFloat?
    }

    // A short movement of its own, made while at rest.
    private enum Gesture { case none, glint, look }

    var mood = Mood.idle {
        didSet { if mood != oldValue { restart() } }
    }
    var onPress: (() -> Void)?

    private let closeUp: Bool
    private var pose = Pose()
    private var timer: Timer?
    private var phase: CGFloat = 0
    private var gesture = Gesture.none
    private static let beat: TimeInterval = 1.0 / 30

    init(height: CGFloat) {
        closeUp = height < 40
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: height),
            widthAnchor.constraint(equalToConstant: height)
        ])
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
        setAccessibilityLabel(ashaText("Pigeon AI"))
    }

    required init?(coder: NSCoder) { fatalError() }
    deinit { timer?.invalidate() }

    override var isFlipped: Bool { true }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        restart()
    }
    override func viewDidHide() {
        super.viewDidHide()
        timer?.invalidate()
        timer = nil
    }
    override func viewDidUnhide() {
        super.viewDidUnhide()
        restart()
    }

    override func mouseDown(with event: NSEvent) {
        guard let onPress else { super.mouseDown(with: event); return }
        look()
        onPress()
    }

    // He lowers his glasses, looks at you and puts them back.
    private func look() {
        guard mood == .idle || mood == .unplugged, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        gesture = .look
        run(every: Self.beat) { [weak self] in self?.tick() }
    }

    private func restart() {
        timer?.invalidate()
        timer = nil
        gesture = .none
        phase = 0
        pose = rest
        needsDisplay = true
        guard window != nil, !isHiddenOrHasHiddenAncestor,
              !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        switch mood {
        case .thinking, .reading, .talking: run(every: Self.beat) { [weak self] in self?.tick() }
        case .idle, .unplugged: waitToGlint()
        case .sulking: break
        }
    }

    private var rest: Pose {
        var pose = Pose()
        if mood == .sulking {
            pose.headY = 1
            pose.headAngle = 5
            pose.slip = 7
        }
        if mood == .reading { pose.scan = 0 }
        return pose
    }

    private func run(every interval: TimeInterval, repeats: Bool = true, _ body: @escaping () -> Void) {
        timer?.invalidate()
        phase = 0
        let timer = Timer(timeInterval: interval, repeats: repeats) { _ in body() }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func waitToGlint() {
        run(every: TimeInterval.random(in: 4...8), repeats: false) { [weak self] in
            guard let self else { return }
            self.gesture = .glint
            self.run(every: Self.beat) { [weak self] in self?.tick() }
        }
    }

    // The light leaves to the right and comes back in from the left.
    private static func sweep(_ part: CGFloat) -> CGFloat {
        part < 0.5 ? 20 * part / 0.5 : -20 + 20 * (part - 0.5) / 0.5
    }

    private func tick() {
        phase += CGFloat(Self.beat)
        var next = rest
        switch gesture {
        case .glint:
            guard phase < 0.8 else { restart(); return }
            next.glint = Self.sweep(phase / 0.8)
        case .look:
            guard phase < 1.4 else { restart(); return }
            // Down quickly, a moment's look, and up.
            let down = min(1, min(phase / 0.2, (1.4 - phase) / 0.25))
            next.slip = 7 * down
            next.headAngle = 3 * down
        case .none:
            switch mood {
            case .thinking:
                next.headAngle = 5 * sin(phase * 2.6) - 2
                next.glint = Self.sweep((phase / 1.3).truncatingRemainder(dividingBy: 1))
            case .reading:
                next.headY = 1.5
                next.headAngle = 6
                next.scan = 7 * sin(phase * 4)
            case .talking:
                next.beak = 14 * abs(sin(phase * 9))
            case .idle, .sulking, .unplugged:
                break
            }
        }
        pose = next
        needsDisplay = true
    }

    private static func color(_ hex: Int) -> CGColor {
        NSColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255, alpha: 1).cgColor
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        typealias Shapes = AshaPigeon.Shapes
        func fill(_ path: CGPath, _ hex: Int) {
            context.setFillColor(Self.color(hex))
            context.addPath(path)
            context.fillPath()
        }
        func stroke(_ path: CGPath, _ hex: Int, _ width: CGFloat) {
            context.setStrokeColor(Self.color(hex))
            context.setLineWidth(width)
            context.addPath(path)
            context.strokePath()
        }
        func circle(_ x: CGFloat, _ y: CGFloat, _ radius: CGFloat, _ hex: Int) {
            context.setFillColor(Self.color(hex))
            context.fillEllipse(in: CGRect(x: x - radius, y: y - radius, width: radius * 2, height: radius * 2))
        }
        func turn(_ degrees: CGFloat, _ x: CGFloat, _ y: CGFloat) {
            context.translateBy(x: x, y: y)
            context.rotate(by: degrees * .pi / 180)
            context.translateBy(x: -x, y: -y)
        }

        // Black on a white tile in every theme, like Asha's own icon.
        let ink = 0x0B0B0C
        let paper = 0xFFFFFF
        context.saveGState()
        let side = min(bounds.width, bounds.height)
        context.scaleBy(x: side / 100, y: side / 100)
        context.addPath(CGPath(roundedRect: CGRect(x: 0, y: 0, width: 100, height: 100), cornerWidth: 24, cornerHeight: 24, transform: nil))
        context.clip()
        context.setFillColor(Self.color(paper))
        context.fill(CGRect(x: 0, y: 0, width: 100, height: 100))
        if closeUp {
            context.translateBy(x: -52, y: -11)
            context.scaleBy(x: 1.72, y: 1.72)
        }
        context.setLineCap(.round)
        context.setLineJoin(.round)

        if !closeUp {
            for half in [Shapes.leftSuit, Shapes.rightSuit] { fill(half, ink) }
            for line in [Shapes.leftLapel, Shapes.rightLapel] { stroke(line, paper, 1) }
            for line in [Shapes.leftSleeve, Shapes.rightSleeve] { stroke(line, paper, 0.8) }
            fill(Shapes.tie, ink)
        }

        context.saveGState()
        context.translateBy(x: 0, y: pose.headY)
        turn(pose.headAngle, 50, 62)
        fill(Shapes.head, paper)
        stroke(Shapes.head, ink, 1.7)
        stroke(Shapes.crown, ink, 0.8)
        fill(Shapes.facets, ink)
        context.saveGState()
        turn(pose.beak, 67, 34)
        fill(Shapes.lowerBeak, ink)
        context.restoreGState()
        fill(Shapes.upperBeak, ink)
        stroke(Shapes.upperBeak, paper, 0.9)
        fill(Shapes.cere, paper)
        stroke(Shapes.cere, ink, 1)
        if pose.slip > 0 {
            fill(Shapes.eye, paper)
            stroke(Shapes.eye, ink, 0.9)
            circle(58.5, 26, 1.8, ink)
            stroke(Shapes.brow, ink, mood == .sulking ? 1.9 : 0.9)
        }

        context.saveGState()
        context.translateBy(x: pose.slip * 0.25, y: pose.slip)
        stroke(Shapes.arm, paper, 3.4)
        stroke(Shapes.arm, ink, 1.8)
        stroke(Shapes.lens, paper, 1.6)
        fill(Shapes.lens, ink)
        context.addPath(Shapes.lens)
        context.clip()
        if let scan = pose.scan {
            context.translateBy(x: scan, y: 0)
            stroke(Shapes.bar, paper, 1.8)
        } else {
            context.translateBy(x: pose.glint, y: 0)
            stroke(Shapes.glint, paper, 1.7)
        }
        context.restoreGState()

        if mood == .unplugged {
            stroke(Shapes.cable, ink, 1.8)
            stroke(Shapes.prongs, paper, 3.6)
            stroke(Shapes.prongs, ink, 1.8)
            fill(Shapes.plug, paper)
            stroke(Shapes.plug, ink, 1.6)
        }
        context.restoreGState()

        if !closeUp {
            for collar in [Shapes.leftCollar, Shapes.rightCollar] {
                fill(collar, paper)
                stroke(collar, ink, 1)
            }
            // Asha's diamond on the breast pocket.
            fill(Shapes.pin, paper)
            stroke(Shapes.pinLines, ink, 0.7)
        }
        context.restoreGState()
    }
}

// Over an empty chat: the pigeon and a line of its own.
final class AshaPigeonGreeting: NSView {
    private let bird = AshaPigeonView(height: 112)
    private let line: NSTextField
    private var shown: Int

    init(lines: [String] = AshaPigeon.lines) {
        let first = Int.random(in: 0..<lines.count)
        shown = first
        line = NSTextField(wrappingLabelWithString: lines[first])
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        line.font = .systemFont(ofSize: 13)
        line.textColor = AshaChatColors.current.secondary
        line.alignment = .center
        line.isSelectable = false
        line.translatesAutoresizingMaskIntoConstraints = false
        line.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        addSubview(bird)
        addSubview(line)
        NSLayoutConstraint.activate([
            bird.topAnchor.constraint(equalTo: topAnchor, constant: 14),
            bird.centerXAnchor.constraint(equalTo: centerXAnchor),
            line.topAnchor.constraint(equalTo: bird.bottomAnchor, constant: 8),
            line.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 11),
            line.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -11),
            line.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -10)
        ])
        bird.onPress = { [weak self] in self?.next() }
    }

    required init?(coder: NSCoder) { fatalError() }

    private func next() {
        let lines = AshaPigeon.lines
        shown = (shown + 1) % lines.count
        line.stringValue = lines[shown]
    }
}

// Shown over the page area when a site didn't open, which used to leave it empty.
final class AshaPageFailureView: NSView {
    private let retry: () -> Void
    private let leave: () -> Void

    // Cancelled loads, downloads and WebKit's own interruptions aren't failures.
    static func covers(_ error: NSError, _ url: URL) -> Bool {
        guard error.domain == NSURLErrorDomain, error.code != NSURLErrorCancelled else { return false }
        return url.scheme == "https" || url.scheme == "http"
    }

    private static func words(_ error: NSError, _ host: String) -> (title: String, detail: String, remark: String?, mood: AshaPigeonView.Mood) {
        switch error.code {
        case NSURLErrorNotConnectedToInternet:
            return (ashaText("No Internet"), ashaText("This Mac isn't connected to a network. Check Wi-Fi or the cable, then try again."),
                    ashaText("The pigeon says the cable was like that when he arrived."), .unplugged)
        case NSURLErrorCannotFindHost, NSURLErrorDNSLookupFailed:
            return (ashaText("%@ wasn't found", host), ashaText("Check the address for a typo. The site may also be gone."),
                    ashaText("The pigeon flew there and back. The office is empty."), .sulking)
        case NSURLErrorTimedOut:
            return (ashaText("%@ takes too long to answer", host), ashaText("The site may be overloaded. Try again in a minute."),
                    ashaText("The pigeon waited. He doesn't like waiting."), .sulking)
        case NSURLErrorCannotConnectToHost, NSURLErrorNetworkConnectionLost:
            return (ashaText("%@ doesn't respond", host), ashaText("The connection to the site was refused or lost."),
                    ashaText("The pigeon knocked. Twice."), .sulking)
        case NSURLErrorSecureConnectionFailed, NSURLErrorServerCertificateHasBadDate, NSURLErrorServerCertificateUntrusted,
             NSURLErrorServerCertificateHasUnknownRoot, NSURLErrorServerCertificateNotYetValid:
            // About safety, so nothing here is a joke.
            return (ashaText("%@ couldn't prove who it is", host), ashaText("The secure connection failed, so Asha didn't open the page. Don't enter passwords there until it opens normally."), nil, .idle)
        default:
            return (ashaText("%@ didn't open", host), error.localizedDescription, nil, .sulking)
        }
    }

    init(error: NSError, url: URL, canLeave: Bool, retry: @escaping () -> Void, leave: @escaping () -> Void) {
        self.retry = retry
        self.leave = leave
        super.init(frame: .zero)
        let palette = AshaThemeStore.shared.selected.palette
        wantsLayer = true
        layer?.backgroundColor = palette.background.cgColor
        let words = Self.words(error, url.host ?? url.absoluteString)

        let title = NSTextField(wrappingLabelWithString: words.title)
        title.font = .systemFont(ofSize: 22, weight: .semibold)
        title.textColor = palette.text
        let detail = NSTextField(wrappingLabelWithString: words.detail)
        detail.font = .systemFont(ofSize: 14)
        detail.textColor = palette.secondary
        var views: [NSView] = [title, detail]
        if AshaPigeon.isOn {
            let bird = AshaPigeonView(height: 150)
            bird.mood = words.mood
            views.insert(bird, at: 0)
            if let remark = words.remark {
                let label = NSTextField(wrappingLabelWithString: remark)
                label.font = .systemFont(ofSize: 13)
                label.textColor = palette.secondary
                views.append(label)
            }
        }
        for case let label as NSTextField in views {
            label.alignment = .center
            label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        }
        let again = NSButton(title: ashaText("Try Again"), target: self, action: #selector(pressRetry))
        again.controlSize = .large
        again.bezelStyle = .rounded
        var buttons = [again]
        if canLeave {
            let back = NSButton(title: ashaText("Return to the Page"), target: self, action: #selector(pressLeave))
            back.controlSize = .large
            back.bezelStyle = .rounded
            buttons.insert(back, at: 0)
        }
        let row = NSStackView(views: buttons)
        row.spacing = 8
        views.append(row)

        let stack = NSStackView(views: views)
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = 10
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        stack.setCustomSpacing(18, after: views[views.count - 2])
        // Gives way in a narrow window instead of widening it.
        let width = stack.widthAnchor.constraint(equalToConstant: 420)
        width.priority = NSLayoutConstraint.Priority(490)
        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor, constant: -20),
            stack.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: 20),
            width
        ])
    }

    required init?(coder: NSCoder) { fatalError() }

    // Clicks beside the buttons stay here, not on the page underneath.
    override func mouseDown(with event: NSEvent) {}

    // Reload does the same as the button.
    func tryAgain() { retry() }
    @objc private func pressRetry() { retry() }
    @objc private func pressLeave() { leave() }
}
