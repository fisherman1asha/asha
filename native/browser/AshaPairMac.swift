import AppKit
import CoreImage
import LocalAuthentication
import Network
import Security

extension AshaHistoryStore {
    static let forgotten = Notification.Name("AshaHistoryForgotten")
}

// The Mac's end: it waits on the local network for the paired iPhone, puts the two
// histories and bookmarks together and answers with the result.
final class AshaPairMac {
    static let shared = AshaPairMac()
    static let changed = Notification.Name("AshaPairChanged")
    private static let lastKey = "asha-pair-last", nameKey = "asha-pair-on"

    // One key, one listener. A new code gets its own, so an iPhone that is
    // already connected stays so until the new one has really come.
    private final class Door {
        let pairing: AshaPairing
        var listener: NWListener?
        init(_ pairing: AshaPairing) { self.pairing = pairing }
    }
    private var door: Door?
    private var waiting: Door?
    private var lines: [ObjectIdentifier: NWConnection] = [:]
    private var started = false

    var isPaired: Bool { UserDefaults.standard.bool(forKey: Self.nameKey) }
    var isWaiting: Bool { waiting != nil }
    var last: Date? { UserDefaults.standard.object(forKey: Self.lastKey) as? Date }

    func start() {
        guard !started else { return }
        started = true
        NotificationCenter.default.addObserver(forName: AshaHistoryStore.forgotten, object: AshaHistoryStore.shared, queue: .main) { note in
            // Without a list everything was cleared.
            guard let entries = note.userInfo?["entries"] as? [AshaHistoryEntry] else { return AshaPairForgotten.forgetAll() }
            AshaPairForgotten.forget(entries.map { AshaPairVisit(url: $0.url, title: "", date: $0.date) })
        }
        // The keychain is asked only when there is something in it.
        guard isPaired, let pairing = AshaPairing.saved() else { return }
        door = Door(pairing)
        open(door!)
    }

    func newCode() -> AshaPairing {
        close(waiting)
        let door = Door(.new(name: Host.current().localizedName ?? "Mac"))
        waiting = door
        open(door)
        return door.pairing
    }

    func dropCode() { close(waiting); waiting = nil }

    func disconnect() {
        close(door)
        talker?.cancel()
        door = nil
        AshaPairing.keep(nil)
        UserDefaults.standard.removeObject(forKey: Self.nameKey)
        UserDefaults.standard.removeObject(forKey: Self.lastKey)
        NotificationCenter.default.post(name: Self.changed, object: nil)
    }

    private func close(_ door: Door?) { door?.listener?.cancel(); door?.listener = nil }

    private func open(_ door: Door) {
        guard let listener = try? NWListener(using: door.pairing.parameters) else { return }
        listener.service = NWListener.Service(name: door.pairing.id, type: AshaPairing.service)
        listener.newConnectionHandler = { [weak self, weak door] connection in
            guard let self, let door else { return connection.cancel() }
            self.serve(connection, door)
        }
        listener.stateUpdateHandler = { [weak self, weak door] state in
            // The network went away or came back: try again a little later.
            guard case .failed = state, let door else { return }
            door.listener = nil
            DispatchQueue.main.asyncAfter(deadline: .now() + 10) { [weak self, weak door] in
                guard let self, let door, door === self.door || door === self.waiting, door.listener == nil else { return }
                self.open(door)
            }
        }
        door.listener = listener
        listener.start(queue: .main)
    }

    private func serve(_ connection: NWConnection, _ door: Door) {
        guard lines.count < 4 else { return connection.cancel() }
        let id = ObjectIdentifier(connection)
        lines[id] = connection
        connection.stateUpdateHandler = { [weak self] state in
            switch state {
            case .failed, .cancelled:
                self?.lines[id] = nil
                if connection === self?.talker { self?.endTalk() }
            case .waiting: connection.cancel()
            default: break
            }
        }
        // Reading passwords may wait for the keychain's own question.
        DispatchQueue.main.asyncAfter(deadline: .now() + 180) { [weak self, weak connection] in
            guard let connection, connection !== self?.talker else { return }
            connection.cancel()
        }
        connection.start(queue: .main)
        // Only a device with the key gets as far as sending anything.
        AshaPairLine.receive(on: connection) { [weak self] pack in
            guard let self, let pack, pack.version == 1 else { return connection.cancel() }
            if let talk = pack.talk {
                // Only an iPhone that is connected already; a new one syncs first.
                guard door === self.door else { return connection.cancel() }
                return self.startTalk(connection, talk)
            }
            if let music = pack.music {
                guard door === self.door else { return connection.cancel() }
                return self.sing(music) { answer in
                    var pack = AshaPairPack()
                    pack.music = answer
                    AshaPairLine.send(pack, on: connection) { _ in DispatchQueue.main.asyncAfter(deadline: .now() + 5) { connection.cancel() } }
                }
            }
            self.answer(pack) { answer in
                AshaPairLine.send(answer, on: connection) { sent in
                    if sent { self.finished(door) }
                    // The iPhone closes the line once it has read everything.
                    DispatchQueue.main.asyncAfter(deadline: .now() + 5) { connection.cancel() }
                }
            }
        }
    }

    // The list of songs, or a piece of the one asked for.
    private func sing(_ ask: AshaPairMusic, done: @escaping (AshaPairMusic) -> Void) {
        let library = AshaMusicLibrary.shared
        Task {
            let answer = await library.inBackground { () -> AshaPairMusic in
                var answer = AshaPairMusic()
                guard let file = ask.want else {
                    answer.songs = library.tracks().map { AshaPairSong(file: $0.file, size: $0.size, title: $0.title, artist: $0.artist) }
                    answer.lists = library.playlists().map { AshaPairList(id: $0.id, name: $0.name, files: $0.files) }
                    return answer
                }
                answer.want = file
                answer.from = ask.from
                guard ask.from >= 0, let url = library.resolve(file), let handle = try? FileHandle(forReadingFrom: url) else { return answer }
                defer { try? handle.close() }
                try? handle.seek(toOffset: UInt64(ask.from))
                answer.data = try? handle.read(upToCount: AshaPairMusic.piece) ?? Data()
                return answer
            }
            await MainActor.run { done(answer) }
        }
    }

    // MARK: The chat

    // The line of the iPhone that has the chat open, and what it has been sent.
    private var talker: NWConnection?
    private var told: [UUID: Int] = [:]
    private var taken: [UUID] = []
    private var pushing = false
    private var watchers: [NSObjectProtocol] = []

    private func startTalk(_ connection: NWConnection, _ first: AshaPairTalk) {
        // One phone, one line: an old one may be a phone that went to sleep.
        let old = talker
        talker = connection
        old?.cancel()
        told = [:]
        taken = []
        AshaPhoneChat.shared.isWatched = true
        if watchers.isEmpty {
            watchers = [AshaChatHistory.changed, AshaPhoneChat.changed].map {
                NotificationCenter.default.addObserver(forName: $0, object: nil, queue: .main) { [weak self] _ in self?.pushSoon() }
            }
        }
        heard(first)
        push()
        listen(connection)
    }

    private func endTalk() {
        talker = nil
        AshaPhoneChat.shared.isWatched = false
        watchers.forEach(NotificationCenter.default.removeObserver)
        watchers = []
    }

    private func listen(_ connection: NWConnection) {
        AshaPairLine.receive(on: connection) { [weak self] pack in
            guard let self, connection === self.talker, let talk = pack?.talk else { return connection.cancel() }
            self.heard(talk)
            self.pushSoon()
            self.listen(connection)
        }
    }

    private func heard(_ talk: AshaPairTalk) {
        for ask in talk.asks where !ask.text.isEmpty {
            taken.append(ask.id)
            AshaPhoneChat.shared.ask(AshaPhoneRequest(id: ask.id, chat: ask.chat, text: ask.text, date: Date()))
        }
        if let chat = talk.stop { AshaPhoneChat.shared.stopAnswer(chat) }
    }

    private func pushSoon() {
        guard !pushing, talker != nil else { return }
        pushing = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { [weak self] in self?.push() }
    }

    private func push() {
        pushing = false
        guard let talker else { return }
        var talk = AshaPairTalk()
        for record in AshaChatHistory.load() {
            // The file keeps whole seconds, and an answer changes faster than that.
            var hasher = Hasher()
            hasher.combine(record.updated)
            hasher.combine(record.title)
            for turn in record.turns { hasher.combine(turn.kind.rawValue); hasher.combine(turn.text) }
            let mark = hasher.finalize()
            guard told[record.id] != mark else { continue }
            told[record.id] = mark
            talk.chats.append(AshaPairChat(id: record.id, title: record.title, updated: record.updated,
                                           turns: record.turns.map { AshaPairTurn(kind: $0.kind.rawValue, text: $0.text) }))
        }
        talk.answering = AshaPhoneChat.shared.answeringNow
        talk.taken = taken
        var pack = AshaPairPack()
        pack.talk = talk
        AshaPairLine.send(pack, on: talker) { sent in if !sent { talker.cancel() } }
    }

    private func finished(_ door: Door) {
        if door === waiting {
            close(self.door)
            self.door = door
            waiting = nil
            AshaPairing.keep(door.pairing)
            UserDefaults.standard.set(true, forKey: Self.nameKey)
        }
        guard door === self.door else { return }
        UserDefaults.standard.set(Date(), forKey: Self.lastKey)
        NotificationCenter.default.post(name: Self.changed, object: nil)
    }

    private func answer(_ pack: AshaPairPack, done: @escaping (AshaPairPack) -> Void) {
        AshaPairForgotten.learn(pack)
        let history = AshaHistoryStore.shared, bookmarks = AshaBookmarkStore.shared
        var answer = AshaPairPack()

        // Files opened on the Mac mean nothing on the iPhone and stay here.
        let mine = history.entries.map { AshaPairVisit(url: $0.url, title: $0.title, date: $0.date) }
        let web = mine.filter { $0.url.hasPrefix("http") }
        let theirs = pack.visits.filter { $0.url.hasPrefix("http") }
        let merged = AshaPairVisit.merge(web, theirs, forgotten: Set(AshaPairForgotten.marks), before: AshaPairForgotten.before)
        history.adopt(merged + mine.filter { !$0.url.hasPrefix("http") })
        answer.visits = merged
        answer.forgotten = AshaPairForgotten.marks
        answer.forgottenBefore = AshaPairForgotten.before

        let removed = Set(pack.removedBookmarks)
        for bookmark in bookmarks.bookmarks where removed.contains(bookmark.url) { bookmarks.remove(bookmark.id) }
        bookmarks.importBookmarks(pack.bookmarks.filter { !removed.contains($0.url) }.map {
            AshaImportedBookmark(url: $0.url, title: $0.title, folder: $0.folder, created: $0.created ?? Date())
        })
        answer.bookmarks = bookmarks.bookmarks.filter { $0.url.hasPrefix("http") }
            .map { AshaPairBookmark(url: $0.url, title: $0.title, folder: $0.folder, created: $0.created) }

        let ready = answer
        guard pack.wantsLogins else { return done(ready) }
        DispatchQueue.global(qos: .userInitiated).async {
            var copy = ready
            copy.logins = Self.exchange(pack.logins)
            let full = copy
            DispatchQueue.main.async {
                NotificationCenter.default.post(name: AshaPasswordStore.changed, object: AshaPasswordStore.shared)
                done(full)
            }
        }
    }

    // The newer password of the two stays; the iPhone gets the ones it lacks or has old.
    private static func exchange(_ theirs: [AshaPairLogin]) -> [AshaPairLogin] {
        let keychain = AshaKeychainPasswords(), dates = keychain.changes()
        func bare(_ host: String) -> String { host.hasPrefix("www.") ? String(host.dropFirst(4)) : host }
        for login in theirs where !login.password.isEmpty {
            let same = dates.filter { $0.key.account == login.account && bare($0.key.origin.host) == bare(login.host) && $0.key.origin.scheme == "https" }
            if same.isEmpty {
                guard let url = URL(string: "https://" + login.host), let origin = AshaPasswordOrigin(url: url) else { continue }
                _ = keychain.save(AshaSavedLogin(origin: origin, account: login.account), password: login.password)
            }
            for (mine, date) in same where date < login.changed && keychain.password(for: mine) != login.password {
                _ = keychain.save(mine, password: login.password)
            }
        }
        let known = Dictionary(theirs.map { ($0.account + "\n" + bare($0.host), $0.changed) }, uniquingKeysWith: max)
        return dates.compactMap { mine, date in
            guard mine.origin.scheme == "https", mine.origin.port == nil else { return nil }
            if let phone = known[mine.account + "\n" + bare(mine.origin.host)], phone >= date { return nil }
            guard let password = keychain.password(for: mine) else { return nil }
            return AshaPairLogin(host: mine.origin.host, account: mine.account, password: password, changed: date)
        }
    }
}

// The window with the code. It opens a way to the saved passwords, so the Mac
// asks who is there first.
final class AshaPairWindow: NSObject, NSWindowDelegate {
    static let shared = AshaPairWindow()
    private var window: NSWindow?

    func show() {
        let context = LAContext()
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: nil) else { return tell(ashaText("To connect an iPhone, set a login password on your Mac.")) }
        context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: ashaText("show the code that connects your iPhone")) { success, _ in
            if success { DispatchQueue.main.async { self.open() } }
        }
    }

    private func tell(_ text: String) {
        let alert = NSAlert()
        alert.messageText = text
        alert.runModal()
    }

    private func open() {
        window?.close()
        guard let picture = Self.picture(AshaPairMac.shared.newCode().code, side: 260) else { return }
        let image = NSImageView(image: picture)
        image.setAccessibilityLabel(ashaText("QR code"))
        let text = NSTextField(wrappingLabelWithString: ashaText("On the iPhone, open Asha › Settings › Connect to Mac and point the camera here. Both need the same Wi-Fi. Don't show this code to anyone: it opens your history, bookmarks and passwords."))
        text.alignment = .center
        text.preferredMaxLayoutWidth = 300
        let stack = NSStackView(views: [image, text])
        stack.orientation = .vertical
        stack.spacing = 16
        stack.edgeInsets = NSEdgeInsets(top: 24, left: 24, bottom: 24, right: 24)
        text.widthAnchor.constraint(equalToConstant: 300).isActive = true
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 348, height: 420), styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.title = ashaText("Connect iPhone")
        window.isReleasedWhenClosed = false
        // Screen recordings and shared screens don't see it.
        window.sharingType = .none
        window.contentView = stack
        window.delegate = self
        window.center()
        window.makeKeyAndOrderFront(nil)
        self.window = window
        NotificationCenter.default.addObserver(self, selector: #selector(connected), name: AshaPairMac.changed, object: nil)
    }

    @objc private func connected() {
        guard !AshaPairMac.shared.isWaiting else { return }
        window?.close()
        tell(ashaText("The iPhone is connected"))
    }

    func windowWillClose(_ notification: Notification) {
        NotificationCenter.default.removeObserver(self, name: AshaPairMac.changed, object: nil)
        AshaPairMac.shared.dropCode()
        window = nil
    }

    // Black on white with a quiet margin, whatever the theme: cameras need it.
    private static func picture(_ text: String, side: CGFloat) -> NSImage? {
        guard let filter = CIFilter(name: "CIQRCodeGenerator") else { return nil }
        filter.setValue(Data(text.utf8), forKey: "inputMessage")
        filter.setValue("M", forKey: "inputCorrectionLevel")
        guard let code = filter.outputImage, let small = CIContext().createCGImage(code, from: code.extent) else { return nil }
        return NSImage(size: NSSize(width: side, height: side), flipped: false) { box in
            NSColor.white.setFill()
            box.fill()
            NSGraphicsContext.current?.imageInterpolation = .none
            NSGraphicsContext.current?.cgContext.draw(small, in: box.insetBy(dx: 14, dy: 14))
            return true
        }
    }
}

// Settings: connect, or see when the iPhone last came and let it go.
final class AshaPairButton: NSButton {
    init() {
        super.init(frame: .zero)
        bezelStyle = .rounded
        target = self
        action = #selector(press)
        refresh()
        NotificationCenter.default.addObserver(self, selector: #selector(refresh), name: AshaPairMac.changed, object: nil)
    }
    required init?(coder: NSCoder) { nil }

    @objc private func refresh() {
        title = ashaText(AshaPairMac.shared.isPaired ? "iPhone Connected…" : "Connect iPhone…")
        invalidateIntrinsicContentSize()
    }

    @objc private func press() {
        guard AshaPairMac.shared.isPaired else { return AshaPairWindow.shared.show() }
        let alert = NSAlert()
        alert.messageText = ashaText("iPhone connected")
        if let last = AshaPairMac.shared.last {
            alert.informativeText = ashaText("Last sync: %@", DateFormatter.localizedString(from: last, dateStyle: .medium, timeStyle: .short))
        }
        alert.addButton(withTitle: ashaText("OK"))
        alert.addButton(withTitle: ashaText("Connect Another iPhone…"))
        alert.addButton(withTitle: ashaText("Disconnect"))
        switch alert.runModal() {
        case .alertSecondButtonReturn: AshaPairWindow.shared.show()
        case .alertThirdButtonReturn: AshaPairMac.shared.disconnect()
        default: break
        }
    }
}
