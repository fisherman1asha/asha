import Foundation

struct AshaHistoryEntry: Codable, Equatable {
    var id: UUID
    var url: String
    var title: String
    var date: Date
}

// Browsing history lives only in this file on this Mac. Visits are saved in the
// background shortly after they happen and once more when the app quits.
final class AshaHistoryStore {
    static let shared = AshaHistoryStore(file: (ProcessInfo.processInfo.environment["ASHA_SUPPORT_DIR"].map { URL(fileURLWithPath: $0, isDirectory: true) } ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
        .appendingPathComponent("Asha Browser", isDirectory: true).resolvingSymlinksInPath())?
        .appendingPathComponent("history.json"))
    static let changed = Notification.Name("AshaHistoryChanged")
    static let maximumEntries = 5_000
    private static let titleLookback = 32

    private(set) var entries: [AshaHistoryEntry] = []
    private let file: URL?
    private let saveDelay: TimeInterval
    private let writer = DispatchQueue(label: "app.asha.browser.history", qos: .utility)
    private var saveScheduled = false

    init(file: URL?, saveDelay: TimeInterval = 1.5) {
        self.file = file
        self.saveDelay = saveDelay
        guard let file, let data = try? Data(contentsOf: file) else { return }
        if let decoded = try? Self.decoder.decode([AshaHistoryEntry].self, from: data) {
            entries = Array(decoded.prefix(Self.maximumEntries))
        } else {
            // An unreadable file is set aside, not overwritten by the next visit.
            try? FileManager.default.moveItem(at: file, to: file.appendingPathExtension("unreadable"))
        }
    }

    // Only real destinations are history. Credentials in a URL are never stored.
    static func recordableAddress(_ url: URL) -> String? {
        guard ["http", "https", "file"].contains(url.scheme?.lowercased() ?? "") else { return nil }
        guard var parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        parts.user = nil
        parts.password = nil
        return parts.url?.absoluteString
    }

    func visit(_ url: URL, at date: Date = Date()) {
        guard let address = Self.recordableAddress(url) else { return }
        if entries.first?.url == address {
            entries[0].date = date
        } else {
            let title = entries.prefix(Self.titleLookback).first { $0.url == address }?.title ?? ""
            entries.insert(AshaHistoryEntry(id: UUID(), url: address, title: title, date: date), at: 0)
            if entries.count > Self.maximumEntries { entries.removeLast(entries.count - Self.maximumEntries) }
        }
        didChange()
    }

    // Visits from another browser, merged by date; addresses already in the
    // history are not added twice, and the newest entries are kept.
    @discardableResult
    func importVisits(_ visits: [AshaImportedVisit]) -> Int {
        var known = Set(entries.map(\.url))
        var imported: [AshaHistoryEntry] = []
        for visit in visits {
            guard let url = URL(string: visit.url), let address = Self.recordableAddress(url), !known.contains(address) else { continue }
            known.insert(address)
            imported.append(AshaHistoryEntry(id: UUID(), url: address, title: String(visit.title.prefix(500)), date: visit.date))
        }
        guard !imported.isEmpty else { return 0 }
        let merged = (entries + imported).sorted { $0.date > $1.date }
        entries = Array(merged.prefix(Self.maximumEntries))
        didChange()
        return imported.filter { entry in entries.contains { $0.id == entry.id } }.count
    }

    func updateTitle(_ title: String, for url: URL) {
        let clean = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, let address = Self.recordableAddress(url),
              let index = entries.prefix(Self.titleLookback).firstIndex(where: { $0.url == address }),
              entries[index].title != clean else { return }
        entries[index].title = String(clean.prefix(500))
        didChange()
    }

    // The two devices' history, already put together; known entries keep their identity.
    func adopt(_ visits: [AshaPairVisit]) {
        var ids: [String: UUID] = [:]
        for entry in entries { ids[entry.url + "|\(Int(entry.date.timeIntervalSince1970))"] = entry.id }
        entries = visits.sorted { $0.date > $1.date }.prefix(Self.maximumEntries).map {
            AshaHistoryEntry(id: ids[$0.url + "|\(Int($0.date.timeIntervalSince1970))"] ?? UUID(), url: $0.url, title: String($0.title.prefix(500)), date: $0.date)
        }
        didChange()
    }

    func remove(_ id: UUID) {
        NotificationCenter.default.post(name: Self.forgotten, object: self, userInfo: ["entries": entries.filter { $0.id == id }])
        entries.removeAll { $0.id == id }
        didChange()
    }

    func clear() {
        NotificationCenter.default.post(name: Self.forgotten, object: self)
        entries = []
        didChange()
        // A half-written text says where the person was, too.
        MainActor.assumeIsolated { AshaCare.shared.forgetTexts() }
    }

    func search(_ query: String, limit: Int = 500) -> [AshaHistoryEntry] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty else { return Array(entries.prefix(limit)) }
        let options: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive]
        return Array(entries.lazy.filter {
            $0.title.range(of: needle, options: options) != nil || $0.url.range(of: needle, options: options) != nil
        }.prefix(limit))
    }

    func saveNow() {
        let snapshot = entries
        writer.sync { self.write(snapshot) }
        saveScheduled = false
    }

    private func didChange() {
        NotificationCenter.default.post(name: Self.changed, object: self)
        guard file != nil, !saveScheduled else { return }
        saveScheduled = true
        DispatchQueue.main.asyncAfter(deadline: .now() + saveDelay) { [weak self] in
            guard let self, self.saveScheduled else { return }
            self.saveScheduled = false
            let snapshot = self.entries
            self.writer.async { self.write(snapshot) }
        }
    }

    private func write(_ snapshot: [AshaHistoryEntry]) {
        guard let file, let data = try? Self.encoder.encode(snapshot) else { return }
        let manager = FileManager.default
        try? manager.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard (try? data.write(to: file, options: .atomic)) != nil else { return }
        try? manager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
    }

    private static let encoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }()
    private static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }()
}
