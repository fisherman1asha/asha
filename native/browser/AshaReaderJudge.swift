import Foundation

// Asks the model the user already chats with which pieces of a page are the article.
// It gets no tools, no tabs and no memory, and is asked once: the list goes in, numbers
// come back. AshaReaderCheck writes the list and reads the answer.
final class AshaReaderJudge {
    enum Outcome {
        case keep([Int])
        case notAnArticle
        case failure(String)
    }

    private static let patience: TimeInterval = 120

    private var process: Process?
    private var task: URLSessionDataTask?
    private var completion: ((Outcome) -> Void)?
    private let pieces: [AshaReaderPiece]

    // The chat's own backend when it can be used here. Codex can't: it always has a
    // shell, which a page's text shouldn't come near.
    static func backend(_ done: @escaping (AshaChatBackend?) -> Void) {
        AshaChatBackend.installed { found in
            let usable = found.filter { $0 != .codex }
            done(usable.contains(AshaChatBackend.saved) ? AshaChatBackend.saved : usable.first)
        }
    }

    // Whether the page's text stays on this Mac.
    static func isLocal(_ backend: AshaChatBackend) -> Bool {
        guard backend == .ollama, let host = URL(string: AshaAPIProvider.ollama.address)?.host else { return false }
        return ["localhost", "127.0.0.1", "::1", "[::1]"].contains(host)
    }

    init(pieces: [AshaReaderPiece], title: String, host: String, backend: AshaChatBackend, completion: @escaping (Outcome) -> Void) {
        self.pieces = pieces
        self.completion = completion
        guard let listing = AshaReaderCheck.listing(pieces, title: title, host: host, budget: Self.budget(backend)) else {
            DispatchQueue.main.async { self.finish(.failure(ashaText("This page is too long to check."))) }
            return
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.patience) { [weak self] in
            self?.finish(.failure(ashaText("The check took too long.")))
        }
        if backend.provider == nil { runAgent(listing) } else { send(listing, backend) }
    }

    // Stops quietly: whoever stopped it knows.
    func stop() {
        completion = nil
        halt()
    }

    private func halt() {
        if let process, process.isRunning { process.terminate() }
        process = nil
        task?.cancel()
        task = nil
    }

    private func finish(_ outcome: Outcome) {
        guard let completion else { return }
        self.completion = nil
        halt()
        completion(outcome)
    }

    private func answered(_ text: String) {
        switch AshaReaderCheck.parse(text, pieces: pieces) {
        case let .keep(indices)?: finish(.keep(indices))
        case .notAnArticle?: finish(.notAnArticle)
        case nil: finish(.failure(ashaText("The answer couldn't be read, so the page stays as it was.")))
        }
    }

    // Ollama cuts what doesn't fit its context without a word, so its share is small.
    private static func budget(_ backend: AshaChatBackend) -> Int { backend == .ollama ? 24_000 : 240_000 }

    // MARK: Claude Code

    private func runAgent(_ listing: String) {
        let folder = AshaAgentServer.folder.appendingPathComponent("Reader", isDirectory: true)
        let file = folder.appendingPathComponent(UUID().uuidString)
        let process = Process(), output = Pipe()
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            // A file rather than a pipe: a long page overfills a pipe and would freeze the
            // window. It has no name by the time the agent reads it.
            guard FileManager.default.createFile(atPath: file.path, contents: Data(listing.utf8), attributes: [.posixPermissions: 0o600]) else { throw CocoaError(.fileWriteUnknown) }
            defer { try? FileManager.default.removeItem(at: file) }
            process.standardInput = try FileHandle(forReadingFrom: file)
            process.standardOutput = output
            process.standardError = FileHandle.nullDevice
            process.currentDirectoryURL = folder
            process.executableURL = URL(fileURLWithPath: "/bin/zsh")
            process.arguments = ["-lc", "exec claude \"$@\"", "asha-reader", "-p", "--output-format", "text", "--model", "sonnet",
                                 "--tools", "", "--strict-mcp-config", "--no-session-persistence", "--system-prompt", AshaReaderCheck.instructions]
            try process.run()
        } catch {
            DispatchQueue.main.async { self.finish(.failure(error.localizedDescription)) }
            return
        }
        self.process = process
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let data = output.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            let status = process.terminationStatus
            DispatchQueue.main.async {
                let text = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
                if status == 0 { self?.answered(text) }
                else if status == 127 { self?.finish(.failure(ashaText("The agent isn't installed."))) }
                else { self?.finish(.failure(text.isEmpty ? ashaText("The agent stopped without an answer.") : String(text.suffix(300)))) }
            }
        }
    }

    // MARK: Claude API, OpenAI-compatible services and Ollama

    private func send(_ listing: String, _ backend: AshaChatBackend) {
        guard let provider = backend.provider, let model = backend.model, let request = Self.request(listing, provider, model) else {
            DispatchQueue.main.async { self.finish(.failure(ashaText("The model's address isn't valid."))) }
            return
        }
        task = URLSession.shared.dataTask(with: request) { [weak self] data, _, error in
            DispatchQueue.main.async {
                guard let self else { return }
                if let error { self.finish(.failure(error.localizedDescription)); return }
                guard let data, let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                    self.finish(.failure(ashaText("The model sent no answer.")))
                    return
                }
                switch Self.reply(object, provider) {
                case let .success(text): self.answered(text)
                case let .failure(problem): self.finish(.failure(problem.text))
                }
            }
        }
        task?.resume()
    }

    struct Problem: Error { let text: String }

    static func reply(_ object: [String: Any], _ provider: AshaAPIProvider) -> Result<String, Problem> {
        if provider == .ollama {
            if let error = object["error"] as? String { return .failure(Problem(text: error)) }
            guard let text = (object["message"] as? [String: Any])?["content"] as? String else { return .failure(Problem(text: ashaText("The model sent no answer."))) }
            return .success(text)
        }
        switch provider == .anthropic ? AshaAPIFormat.parseAnthropic(object) : AshaAPIFormat.parseOpenAI(object) {
        case let .failure(message): return .failure(Problem(text: message))
        case let .answer(texts, _, _, _): return .success(texts.joined(separator: "\n"))
        }
    }

    static func request(_ listing: String, _ provider: AshaAPIProvider, _ model: String) -> URLRequest? {
        let base = provider.address.hasSuffix("/") ? String(provider.address.dropLast()) : provider.address
        let user: [String: Any] = ["role": "user", "content": listing]
        let system: [String: Any] = ["role": "system", "content": AshaReaderCheck.instructions]
        var body: [String: Any] = ["model": model, "messages": [system, user]]
        var headers = ["content-type": "application/json"]
        let path: String
        switch provider {
        case .anthropic:
            path = "/v1/messages"
            body = ["model": model, "max_tokens": 16_000, "system": AshaReaderCheck.instructions, "messages": [user]]
            headers["x-api-key"] = provider.key
            headers["anthropic-version"] = AshaAPIFormat.anthropicVersion
        case .openai:
            path = "/chat/completions"
            if !provider.key.isEmpty { headers["Authorization"] = "Bearer " + provider.key }
        case .ollama:
            // Its own address, not the OpenAI-like one, which can't ask for a longer context.
            path = "/api/chat"
            body["stream"] = false
            body["format"] = "json"
            body["options"] = ["num_ctx": 16_384, "temperature": 0] as [String: Any]
        }
        guard let url = URL(string: base + path) else { return nil }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = patience
        for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }
        request.httpBody = AshaMCP.encode(body)
        return request
    }
}
