import AppKit
import Foundation

// Sync with iPhone, through the user's own iCloud Drive and nothing of ours.
// Chat, Notes, Documents and Memory.md move into iCloud Drive/Asha and the
// User Folder keeps links to them, so everything in Asha finds them where it
// always did. Asha for iPhone opens that folder from Files. Messages written
// on the iPhone wait in Chat/Requests; Asha on this Mac answers them with the
// chat's agent and writes the answer into the history the iPhone reads.
enum AshaPhoneSync {
    static let key = "asha-phone-sync"
    static let synced = ["Chat", "Notes", "Documents"]
    static let changed = Notification.Name("AshaPhoneSyncChanged")

    static var isOn: Bool { UserDefaults.standard.bool(forKey: key) }

    static var iCloudDrive: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs", isDirectory: true)
    }
    static var cloud: URL { iCloudDrive.appendingPathComponent("Asha", isDirectory: true) }

    // Moves the folders in and leaves links behind. Returns a problem to show, or nil.
    static func turnOn() -> String? {
        let files = FileManager.default
        guard files.fileExists(atPath: iCloudDrive.path) else {
            return ashaText("iCloud Drive is off on this Mac. Turn it on in System Settings › Apple Account › iCloud.")
        }
        do {
            try files.createDirectory(at: cloud, withIntermediateDirectories: true)
            for name in synced {
                let local = AshaUserFolder.url.appendingPathComponent(name, isDirectory: true)
                let remote = cloud.appendingPathComponent(name, isDirectory: true)
                if (try? files.destinationOfSymbolicLink(atPath: local.path)) != nil { continue }
                if files.fileExists(atPath: local.path) {
                    if files.fileExists(atPath: remote.path) {
                        // Both have files: the Mac's join the ones already there.
                        for item in try files.contentsOfDirectory(at: local, includingPropertiesForKeys: nil) {
                            try files.moveItem(at: item, to: free(remote.appendingPathComponent(item.lastPathComponent)))
                        }
                        try files.removeItem(at: local)
                    } else {
                        try files.moveItem(at: local, to: remote)
                    }
                } else {
                    try files.createDirectory(at: remote, withIntermediateDirectories: true)
                }
                try files.createSymbolicLink(at: local, withDestinationURL: remote)
            }
            let memory = AshaUserFolder.url.appendingPathComponent("Memory.md")
            let cloudMemory = cloud.appendingPathComponent("Memory.md")
            if files.fileExists(atPath: memory.path) {
                try files.moveItem(at: memory, to: files.fileExists(atPath: cloudMemory.path) ? free(cloud.appendingPathComponent("Memory from Mac.md")) : cloudMemory)
            }
        } catch {
            return ashaText("Sync didn't start: %@", error.localizedDescription)
        }
        UserDefaults.standard.set(true, forKey: key)
        NotificationCenter.default.post(name: changed, object: nil)
        AshaPhoneChat.shared.start()
        return nil
    }

    // Copies everything back and removes the links. The copy in iCloud Drive
    // stays, so the iPhone keeps what it has.
    static func turnOff() -> String? {
        let files = FileManager.default
        do {
            for name in synced {
                let local = AshaUserFolder.url.appendingPathComponent(name, isDirectory: true)
                guard (try? files.destinationOfSymbolicLink(atPath: local.path)) != nil else { continue }
                try files.removeItem(at: local)
                let remote = cloud.appendingPathComponent(name, isDirectory: true)
                if files.fileExists(atPath: remote.path) { try files.copyItem(at: remote, to: local) }
            }
            let memory = AshaUserFolder.url.appendingPathComponent("Memory.md")
            let cloudMemory = cloud.appendingPathComponent("Memory.md")
            if files.fileExists(atPath: cloudMemory.path), !files.fileExists(atPath: memory.path) { try files.copyItem(at: cloudMemory, to: memory) }
        } catch {
            return ashaText("Sync didn't stop: %@", error.localizedDescription)
        }
        UserDefaults.standard.set(false, forKey: key)
        NotificationCenter.default.post(name: changed, object: nil)
        return nil
    }

    // Memory.md lives in iCloud Drive while sync is on.
    static var memoryFile: URL? { isOn ? cloud.appendingPathComponent("Memory.md") : nil }

    private static func free(_ url: URL) -> URL {
        guard FileManager.default.fileExists(atPath: url.path) else { return url }
        let base = url.deletingPathExtension().lastPathComponent
        let ext = url.pathExtension
        for index in 2... {
            let candidate = url.deletingLastPathComponent().appendingPathComponent("\(base) \(index)" + (ext.isEmpty ? "" : ".\(ext)"))
            if !FileManager.default.fileExists(atPath: candidate.path) { return candidate }
        }
        return url
    }
}

// A message from the iPhone, as Asha for iPhone writes it.
struct AshaPhoneRequest: Codable {
    var id: UUID
    var chat: UUID
    var text: String
    var date: Date
}

// Answers the iPhone's messages one at a time, while Asha is open.
final class AshaPhoneChat {
    static let shared = AshaPhoneChat()
    private var timer: Timer?
    private var run: AshaChatRun?
    private var record: AshaChatRecord?
    private var answerText = ""
    private var answerTurn: Int?
    private var lastSave = Date.distantPast
    // Questions that came straight from the iPhone (AshaPairMac), and those already had.
    private var queue: [AshaPhoneRequest] = []
    private var taken: [UUID] = []
    private var turn = 0
    // While the iPhone watches, the answer is passed on as it is written.
    var isWatched = false
    static let changed = Notification.Name("AshaPhoneChatChanged")
    var answeringNow: [UUID] { (record.map { [$0.id] } ?? []) + queue.map(\.chat) }

    func ask(_ request: AshaPhoneRequest) {
        guard !taken.contains(request.id) else { return }
        taken = Array((taken + [request.id]).suffix(200))
        queue.append(request)
        next()
        NotificationCenter.default.post(name: Self.changed, object: nil)
    }

    func stopAnswer(_ chat: UUID) {
        queue.removeAll { $0.chat == chat }
        guard record?.id == chat, let run else { return }
        run.stop()
        keep(.failure, ashaText("Stopped."))
        finish()
    }

    private func next() {
        guard run == nil, !queue.isEmpty else { return }
        answer(queue.removeFirst())
    }

    static var requests: URL { AshaChatHistory.folder.appendingPathComponent("Requests", isDirectory: true) }
    static var answering: URL { AshaChatHistory.folder.appendingPathComponent("Answering.json") }

    func start() {
        guard AshaPhoneSync.isOn, timer == nil else { return }
        setAnswering(nil)
        timer = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in self?.poll() }
        poll()
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    private var checking = false

    // Files from the iPhone may still be coming down from iCloud, so they are
    // read off the main thread.
    private func poll() {
        guard AshaPhoneSync.isOn else { stop(); return }
        guard run == nil, !checking else { return }
        checking = true
        let folder = Self.requests
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            let waiting = files.filter { $0.pathExtension == "json" }.compactMap { file -> (URL, AshaPhoneRequest)? in
                guard let data = try? Data(contentsOf: file), let request = try? decoder.decode(AshaPhoneRequest.self, from: data) else { return nil }
                return (file, request)
            }.sorted { $0.1.date < $1.1.date }
            DispatchQueue.main.async {
                guard let self else { return }
                self.checking = false
                guard self.run == nil, let (file, request) = waiting.first else { return }
                try? FileManager.default.removeItem(at: file)
                self.answer(request)
            }
        }
    }

    private func answer(_ request: AshaPhoneRequest) {
        let text = String(request.text.prefix(50_000))
        var record = AshaChatHistory.load().first { $0.id == request.chat }
            ?? AshaChatRecord(id: request.chat, backend: AshaChatBackend.saved.rawValue, title: AshaChatRecord.title(for: text))
        // The iPhone is answered by an agent on this Mac: the chat's own when it is one.
        let own = AshaChatBackend(rawValue: record.backend)
        let backend = own.flatMap { $0.provider == nil ? $0 : nil } ?? .claude
        if backend != own { record.session = nil }
        record.backend = backend.rawValue
        let before = AshaReport.context(record)
        record.turns.append(AshaChatTurn(kind: .user, text: text))
        record.updated = Date()
        AshaChatHistory.save(record)
        self.record = record
        answerText = ""
        answerTurn = nil
        setAnswering(request.chat)
        let prompt = before + text + "\n\n(Sent from the user's iPhone through Asha. They see your answer as plain text on the phone, not the browser on this Mac.)"
        turn += 1
        let mine = turn
        do {
            run = try AshaChatRun(backend: backend, prompt: prompt, session: record.session, tab: nil) { [weak self] event in
                // What a stopped run still has to say goes nowhere.
                guard let self, self.turn == mine, self.run != nil else { return }
                self.handle(event)
            }
        } catch {
            keep(.failure, ashaText("The agent didn't start: %@", error.localizedDescription))
            finish()
        }
    }

    private func handle(_ event: AshaChatEvent) {
        switch event {
        case let .session(id):
            record?.session = id
        case let .text(chunk):
            answerText += chunk
            let shown = AshaChatParser.plain(answerText).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !shown.isEmpty else { return }
            if let answerTurn, record?.turns.indices.contains(answerTurn) == true {
                record?.turns[answerTurn].text = shown
            } else {
                keep(.answer, shown)
                answerTurn = (record?.turns.count ?? 1) - 1
            }
            // The answer reaches the phone as it is written, a few times a second at most.
            if Date().timeIntervalSince(lastSave) > (isWatched ? 0.4 : 1.5) { save() }
        case let .step(tool):
            answerTurn = nil
            answerText = ""
            keep(.step, AshaChatParser.stepTitle(tool))
            save()
        case .done:
            finish()
        case let .failure(message):
            keep(.failure, message)
            finish()
        }
    }

    private func keep(_ kind: AshaChatTurn.Kind, _ text: String) {
        record?.turns.append(AshaChatTurn(kind: kind, text: text))
    }

    private func save() {
        guard var saved = record else { return }
        saved.updated = Date()
        record = saved
        lastSave = Date()
        AshaChatHistory.save(saved)
    }

    private func finish() {
        save()
        run = nil
        record = nil
        setAnswering(nil)
        NotificationCenter.default.post(name: Self.changed, object: nil)
        DispatchQueue.main.async { [weak self] in
            self?.next()
            if AshaPhoneSync.isOn { self?.poll() }
        }
    }

    private func setAnswering(_ chat: UUID?) {
        guard AshaPhoneSync.isOn else { return }
        let ids = chat.map { [$0.uuidString] } ?? []
        try? JSONSerialization.data(withJSONObject: ids).write(to: Self.answering, options: .atomic)
    }
}
