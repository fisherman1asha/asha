import Foundation

// What the sidebar chat keeps between conversations, on this Mac only: past
// chats, to reopen and continue, and short notes the model writes about the
// user with the remember tool, which every new chat starts with.

enum AshaChatNotes {
    static let limit = 20_000

    // Memory.md in the User Folder, so the user can read and edit it. Notes
    // kept before it moved there come along once.
    static var file: URL {
        if let synced = AshaPhoneSync.memoryFile { return synced }
        let file = AshaAgentServer.folder.appendingPathComponent("Memory.md")
        let old = AshaChatHistory.folder.appendingPathComponent("About You.txt")
        if !FileManager.default.fileExists(atPath: file.path), FileManager.default.fileExists(atPath: old.path) {
            try? FileManager.default.moveItem(at: old, to: file)
        }
        return file
    }

    static func read() -> String {
        (try? String(contentsOf: file, encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }

    // One line per note; the oldest go first once the notes grow past the limit.
    static func remember(_ note: String) {
        let line = note.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespaces)
        guard !line.isEmpty else { return }
        var lines = read().split(separator: "\n").map(String.init)
        guard !lines.contains(where: { $0.caseInsensitiveCompare(line) == .orderedSame }) else { return }
        lines.append(line)
        while lines.joined(separator: "\n").count > limit, lines.count > 1 { lines.removeFirst() }
        write(lines.joined(separator: "\n") + "\n")
    }

    static func write(_ text: String) {
        try? FileManager.default.createDirectory(at: AshaChatHistory.folder, withIntermediateDirectories: true)
        try? Data(text.utf8).write(to: file, options: .atomic)
    }

    static func forget() { try? FileManager.default.removeItem(at: file) }
}

struct AshaChatTurn: Codable, Equatable {
    enum Kind: String, Codable { case user, answer, step, failure, files }
    var kind: Kind
    var text: String
    // For the user's messages: how many API messages came before, so an edit
    // can take the conversation back to that point.
    var mark: Int?
}

struct AshaChatRecord: Codable, Equatable {
    var id = UUID()
    var backend: String
    var title: String
    var updated = Date()
    var session: String?
    // The API conversation in its provider's own format, as JSON.
    var messages: Data?
    var turns: [AshaChatTurn] = []

    // The first message, cut at a word, names the chat.
    static func title(for text: String) -> String {
        let line = text.split(separator: "\n").first.map(String.init) ?? text
        guard line.count > 48 else { return line }
        let cut = line.prefix(48)
        return (cut.lastIndex(of: " ").map { String(cut[..<$0]) } ?? String(cut)) + "…"
    }
}

enum AshaChatHistory {
    static let keep = 50

    static var folder: URL { AshaAgentServer.folder.appendingPathComponent("Chat", isDirectory: true) }
    static var file: URL { folder.appendingPathComponent("History.json") }

    static func load() -> [AshaChatRecord] {
        guard let data = try? Data(contentsOf: file) else { return [] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return ((try? decoder.decode([AshaChatRecord].self, from: data)) ?? []).sorted { $0.updated > $1.updated }
    }

    // Newest first; the oldest drop off past the limit.
    static func save(_ record: AshaChatRecord) {
        var records = load().filter { $0.id != record.id }
        records.insert(record, at: 0)
        write(Array(records.prefix(keep)))
    }

    static func write(_ records: [AshaChatRecord]) {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(records) else { return }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? data.write(to: file, options: .atomic)
        NotificationCenter.default.post(name: changed, object: nil)
    }

    static let changed = Notification.Name("AshaChatHistoryChanged")

    static func forget() { try? FileManager.default.removeItem(at: file) }
}

// A file given to the chat, copied into the chat's folder so every backend
// reads the same copy: images and PDFs go to the APIs as they are, text
// files as text, and the agents get the path.
struct AshaChatAttachment: Equatable {
    enum Kind: Equatable { case image(String), pdf, text, other }

    static let sizeLimit = 20 * 1024 * 1024
    static var folder: URL { AshaChatHistory.folder.appendingPathComponent("Files", isDirectory: true) }

    let url: URL
    let kind: Kind
    var name: String { url.lastPathComponent.split(separator: "-", maxSplits: 1).last.map(String.init) ?? url.lastPathComponent }

    static func kind(for url: URL) -> Kind {
        switch url.pathExtension.lowercased() {
        case "png": return .image("image/png")
        case "jpg", "jpeg": return .image("image/jpeg")
        case "gif": return .image("image/gif")
        case "webp": return .image("image/webp")
        case "pdf": return .pdf
        case "txt", "md", "markdown", "csv", "json", "xml", "html", "htm", "css", "js", "ts", "swift", "py", "rb", "go",
             "rs", "c", "h", "m", "mm", "cpp", "java", "kt", "sh", "yml", "yaml", "toml", "log", "sql", "tsv":
            return .text
        default: return .other
        }
    }

    // Copies a file in; nil when it can't be read or is too big.
    static func importing(_ source: URL) -> AshaChatAttachment? {
        let size = (try? source.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        guard size > 0, size <= sizeLimit else { return nil }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let copy = folder.appendingPathComponent(String(UUID().uuidString.prefix(8)) + "-" + source.lastPathComponent)
        guard (try? FileManager.default.copyItem(at: source, to: copy)) != nil else { return nil }
        return AshaChatAttachment(url: copy, kind: kind(for: copy))
    }

    // A pasted or dropped picture without a file.
    static func importing(png data: Data) -> AshaChatAttachment? {
        guard !data.isEmpty, data.count <= sizeLimit else { return nil }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let copy = folder.appendingPathComponent(String(UUID().uuidString.prefix(8)) + "-" + "Image.png")
        guard (try? data.write(to: copy)) != nil else { return nil }
        return AshaChatAttachment(url: copy, kind: .image("image/png"))
    }

    var textContent: String? {
        guard kind == .text, let text = try? String(contentsOf: url, encoding: .utf8) else { return nil }
        return String(text.prefix(200_000))
    }

    // The message's content for the Claude API.
    static func anthropicContent(_ text: String, _ files: [AshaChatAttachment]) -> Any {
        guard !files.isEmpty else { return text }
        var blocks: [[String: Any]] = []
        var notes: [String] = []
        for file in files {
            switch file.kind {
            case let .image(type):
                blocks.append(["type": "image", "source": ["type": "base64", "media_type": type, "data": file.reference]])
            case .pdf:
                blocks.append(["type": "document", "source": ["type": "base64", "media_type": "application/pdf", "data": file.reference],
                               "title": file.name])
            case .text:
                if let body = file.textContent { blocks.append(["type": "text", "text": "File \(file.name):\n\(body)"]) }
            case .other:
                notes.append(file.name)
            }
        }
        if !notes.isEmpty { blocks.append(["type": "text", "text": "Also attached, in a format that can't be read here: " + notes.joined(separator: ", ")]) }
        blocks.append(["type": "text", "text": text])
        return blocks
    }

    // The message's content for Chat Completions, Ollama included.
    static func openAIContent(_ text: String, _ files: [AshaChatAttachment]) -> Any {
        guard !files.isEmpty else { return text }
        var parts: [[String: Any]] = []
        var notes: [String] = []
        for file in files {
            switch file.kind {
            case let .image(type):
                parts.append(["type": "image_url", "image_url": ["url": "data:\(type);base64," + file.reference]])
            case .text:
                if let body = file.textContent { parts.append(["type": "text", "text": "File \(file.name):\n\(body)"]) }
            case .pdf, .other:
                notes.append(file.name)
            }
        }
        if !notes.isEmpty { parts.append(["type": "text", "text": "Also attached, in a format this model can't read: " + notes.joined(separator: ", ")]) }
        parts.append(["type": "text", "text": text])
        return parts
    }

    // Kept conversations hold where a file is, not its bytes, so history stays
    // small; the bytes are read in when the request is sent.
    static let referencePrefix = "asha-file:"
    var reference: String { Self.referencePrefix + url.lastPathComponent }

    static func expand(_ value: Any) -> Any {
        switch value {
        case let list as [Any]: return list.map(expand)
        case let object as [String: Any]: return object.mapValues(expand)
        case let text as String:
            guard let range = text.range(of: referencePrefix) else { return text }
            let name = String(text[range.upperBound...])
            guard !name.contains("/"), let data = try? Data(contentsOf: folder.appendingPathComponent(name)) else { return text }
            return String(text[..<range.lowerBound]) + data.base64EncodedString()
        default: return value
        }
    }
    static func expand(_ messages: [[String: Any]]) -> [[String: Any]] { messages.map { $0.mapValues(expand) } }

    // For Claude Code and Codex, which read the files themselves.
    static func agentPrompt(_ text: String, _ files: [AshaChatAttachment]) -> String {
        guard !files.isEmpty else { return text }
        return text + "\n\nAttached files, read them with your Read tool:\n" + files.map { "- " + $0.url.path }.joined(separator: "\n")
    }
}
