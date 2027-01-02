import Foundation
import Security

// The chat's other way in: a model reached over HTTP, either with the user's own
// API key (Claude or any OpenAI-compatible service) or Ollama on this Mac, free.
// Asha runs the tool loop itself and calls its agent tools directly, so these
// need neither Code Agents nor an installed agent.

enum AshaAPIProvider: String, CaseIterable {
    case anthropic, openai, ollama

    static let changed = Notification.Name("AshaAPIProviderChanged")

    var defaultAddress: String {
        switch self {
        case .anthropic: return "https://api.anthropic.com"
        case .openai: return "https://api.openai.com/v1"
        case .ollama: return "http://localhost:11434"
        }
    }
    var defaultModel: String { self == .anthropic ? "claude-opus-5-6" : "" }

    private func defaultsKey(_ name: String) -> String { "asha-chat-\(rawValue)-\(name)" }

    var address: String {
        get { UserDefaults.standard.string(forKey: defaultsKey("address")).flatMap { $0.isEmpty ? nil : $0 } ?? defaultAddress }
        nonmutating set { UserDefaults.standard.set(newValue.trimmingCharacters(in: .whitespaces), forKey: defaultsKey("address")); Self.announce() }
    }
    var model: String {
        get { UserDefaults.standard.string(forKey: defaultsKey("model")).flatMap { $0.isEmpty ? nil : $0 } ?? defaultModel }
        nonmutating set { UserDefaults.standard.set(newValue.trimmingCharacters(in: .whitespaces), forKey: defaultsKey("model")); Self.announce() }
    }
    var savedModel: String { UserDefaults.standard.string(forKey: defaultsKey("model")) ?? "" }

    // Keys live in the login keychain, never in the preferences file.
    var key: String {
        get { AshaAPIKeychain.read(rawValue) ?? "" }
        nonmutating set { AshaAPIKeychain.write(rawValue, newValue.trimmingCharacters(in: .whitespacesAndNewlines)); Self.announce() }
    }

    private static func announce() { NotificationCenter.default.post(name: changed, object: nil) }

    // Models Ollama has downloaded, from its own list; empty when it isn't running.
    static func ollamaModels(_ done: @escaping ([String]) -> Void) {
        guard let url = URL(string: AshaAPIProvider.ollama.address + "/api/tags") else { done([]); return }
        var request = URLRequest(url: url)
        request.timeoutInterval = 1.5
        URLSession.shared.dataTask(with: request) { data, _, _ in
            let object = data.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
            let names = (object?["models"] as? [[String: Any]] ?? []).compactMap { $0["name"] as? String }
            DispatchQueue.main.async { done(names) }
        }.resume()
    }
}

enum AshaAPIKeychain {
    // Asha Clean, for filming, has keys of its own.
    private static let service = Bundle.main.bundleIdentifier == "app.asha.browser.clean" ? "app.asha.browser.clean.chat-api" : "app.asha.browser.chat-api"

    static func read(_ account: String) -> String? {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                    kSecAttrAccount as String: account, kSecReturnData as String: true]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess, let data = item as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func write(_ account: String, _ value: String) {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                    kSecAttrAccount as String: account]
        SecItemDelete(query as CFDictionary)
        guard !value.isEmpty else { return }
        var add = query
        add[kSecValueData as String] = Data(value.utf8)
        add[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        SecItemAdd(add as CFDictionary, nil)
    }

    // One call may delete one item, so it repeats until none is left.
    static func removeAll() {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service]
        for _ in 0..<50 where SecItemDelete(query as CFDictionary) != errSecSuccess { break }
    }
}

// The conversation so far, in the provider's own format, kept until New Chat.
final class AshaAPIConversation {
    var messages: [[String: Any]] = []
}

protocol AshaChatTask: AnyObject {
    func stop()
}

extension AshaChatRun: AshaChatTask {}

enum AshaAPIFormat {
    static let stepLimit = 40
    static let anthropicVersion = "2026-10-21"
    // Models that take server-side fallbacks when a request is declined.
    static let fallbackModels: Set<String> = ["claude-fable-5-2", "claude-fable-5-1", "claude-opus-5-5", "claude-opus-5", "claude-sonnet-5-5"]

    static func anthropicTools() -> [[String: Any]] {
        AshaMCP.tools.map { ["name": $0.name, "description": $0.description,
                             "input_schema": ["type": "object", "properties": $0.properties, "required": $0.required] as [String: Any]] }
    }

    static func openAITools() -> [[String: Any]] {
        AshaMCP.tools.map { ["type": "function", "function": ["name": $0.name, "description": $0.description,
                                                              "parameters": ["type": "object", "properties": $0.properties, "required": $0.required] as [String: Any]] as [String: Any]] }
    }

    static func anthropicResult(_ id: String, _ reply: AshaAgentReply) -> [String: Any] {
        let content = reply.content.map { item -> [String: Any] in
            switch item {
            case let .text(text): return ["type": "text", "text": text]
            case let .png(data): return ["type": "image", "source": ["type": "base64", "media_type": "image/png", "data": data.base64EncodedString()]]
            }
        }
        return ["type": "tool_result", "tool_use_id": id, "content": content, "is_error": reply.isError]
    }

    // Chat Completions tool messages carry text only.
    static func openAIResult(_ id: String, _ reply: AshaAgentReply) -> [String: Any] {
        let text = reply.content.map { item -> String in
            switch item {
            case let .text(text): return text
            case .png: return "(A screenshot was taken, but images can't be sent back to this model. Use read_page instead.)"
            }
        }.joined(separator: "\n")
        return ["role": "tool", "tool_call_id": id, "content": reply.isError ? "Error: " + text : text]
    }

    enum Turn {
        case answer(texts: [String], calls: [(id: String, name: String, input: [String: Any])], assistant: [String: Any], more: Bool)
        case failure(String)
    }

    static func parseAnthropic(_ object: [String: Any]) -> Turn {
        if let error = object["error"] as? [String: Any] { return .failure(error["message"] as? String ?? "API error") }
        let content = object["content"] as? [[String: Any]] ?? []
        let stop = object["stop_reason"] as? String
        if stop == "refusal" { return .failure(ashaText("The model declined this request.")) }
        var texts: [String] = []
        var calls: [(id: String, name: String, input: [String: Any])] = []
        for block in content {
            switch block["type"] as? String {
            case "text": if let text = block["text"] as? String { texts.append(text) }
            case "tool_use":
                if let id = block["id"] as? String, let name = block["name"] as? String {
                    calls.append((id, name, block["input"] as? [String: Any] ?? [:]))
                }
            default: break
            }
        }
        // The whole content goes back unchanged, thinking blocks included.
        let assistant: [String: Any] = ["role": "assistant", "content": content]
        return .answer(texts: texts, calls: calls, assistant: assistant, more: stop == "tool_use" || stop == "pause_turn")
    }

    static func parseOpenAI(_ object: [String: Any]) -> Turn {
        if let error = object["error"] as? [String: Any] { return .failure(error["message"] as? String ?? "API error") }
        if let error = object["error"] as? String { return .failure(error) }
        guard let choice = (object["choices"] as? [[String: Any]])?.first, let message = choice["message"] as? [String: Any] else {
            return .failure(ashaText("The model sent no answer."))
        }
        let text = message["content"] as? String ?? ""
        var calls: [(id: String, name: String, input: [String: Any])] = []
        for call in message["tool_calls"] as? [[String: Any]] ?? [] {
            guard let id = call["id"] as? String, let function = call["function"] as? [String: Any], let name = function["name"] as? String else { continue }
            var input: [String: Any] = [:]
            if let arguments = function["arguments"] as? String {
                input = (try? JSONSerialization.jsonObject(with: Data(arguments.utf8)) as? [String: Any]) ?? [:]
            } else if let arguments = function["arguments"] as? [String: Any] {
                input = arguments
            }
            calls.append((id, name, input))
        }
        var assistant: [String: Any] = ["role": "assistant", "content": text]
        if let toolCalls = message["tool_calls"] { assistant["tool_calls"] = toolCalls }
        return .answer(texts: text.isEmpty ? [] : [text], calls: calls, assistant: assistant, more: !calls.isEmpty)
    }
}

final class AshaChatAPIRun: AshaChatTask {
    private let provider: AshaAPIProvider
    private let model: String
    private let conversation: AshaAPIConversation
    private weak var host: AshaAgentHost?
    private let onEvent: (AshaChatEvent) -> Void
    private var task: URLSessionDataTask?
    private var finished = false
    private var steps = 0
    private let startCount: Int

    init(provider: AshaAPIProvider, model: String, prompt: String, files: [AshaChatAttachment] = [], tab: String?,
         conversation: AshaAPIConversation, host: AshaAgentHost?, onEvent: @escaping (AshaChatEvent) -> Void) {
        self.provider = provider
        self.model = model
        self.conversation = conversation
        self.host = host
        self.onEvent = onEvent
        startCount = conversation.messages.count
        // The tab goes with the message, so the instructions stay the same every turn.
        let text = tab.map { prompt + "\n\n(The tab in front is \($0).)" } ?? prompt
        let content = provider == .anthropic ? AshaChatAttachment.anthropicContent(text, files) : AshaChatAttachment.openAIContent(text, files)
        conversation.messages.append(["role": "user", "content": content])
        // Started after init returns, so the panel holds the run before any event.
        DispatchQueue.main.async { [weak self] in self?.send() }
    }

    func stop() {
        task?.cancel()
        deliver(.failure(ashaText("Stopped.")))
    }

    private func deliver(_ event: AshaChatEvent) {
        guard !finished else { return }
        if case .done = event { finished = true }
        if case .failure = event {
            finished = true
            // A turn that didn't finish is taken out, so no tool call is left without its result.
            conversation.messages.removeSubrange(min(startCount, conversation.messages.count)...)
        }
        onEvent(event)
    }

    private func request() -> URLRequest? {
        let base = provider.address.hasSuffix("/") ? String(provider.address.dropLast()) : provider.address
        var body: [String: Any]
        let url: URL?
        var request: URLRequest
        switch provider {
        case .anthropic:
            url = URL(string: base + "/v1/messages")
            body = ["model": model, "max_tokens": 16_000, "system": ashaChatInstructions(tab: nil),
                    "tools": AshaAPIFormat.anthropicTools(), "messages": AshaChatAttachment.expand(conversation.messages)]
            if let effort = AshaChatModels.usableEffort(.anthropic) {
                body["output_config"] = ["effort": effort]
                // Thinking counts as output, so hard thinking needs room.
                if ["high", "xhigh", "max"].contains(effort) { body["max_tokens"] = 32_000 }
            }
            guard let url else { return nil }
            request = URLRequest(url: url)
            request.setValue(provider.key, forHTTPHeaderField: "x-api-key")
            request.setValue(AshaAPIFormat.anthropicVersion, forHTTPHeaderField: "anthropic-version")
            if AshaAPIFormat.fallbackModels.contains(model) {
                body["fallbacks"] = "default"
                request.setValue("server-side-fallback-2026-07-01", forHTTPHeaderField: "anthropic-beta")
            }
        case .openai, .ollama:
            url = URL(string: base + (provider == .ollama ? "/v1/chat/completions" : "/chat/completions"))
            body = ["model": model, "tools": AshaAPIFormat.openAITools(),
                    "messages": [["role": "system", "content": ashaChatInstructions(tab: nil)]] + AshaChatAttachment.expand(conversation.messages)]
            if provider == .openai, let effort = AshaChatModels.usableEffort(.openai) { body["reasoning_effort"] = effort }
            guard let url else { return nil }
            request = URLRequest(url: url)
            if !provider.key.isEmpty { request.setValue("Bearer " + provider.key, forHTTPHeaderField: "Authorization") }
        }
        request.httpMethod = "POST"
        request.timeoutInterval = 900
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        request.httpBody = AshaMCP.encode(body)
        return request
    }

    private func send() {
        guard !finished else { return }
        guard let request = request() else { deliver(.failure(ashaText("The model's address isn't valid."))); return }
        task = URLSession.shared.dataTask(with: request) { [weak self] data, _, error in
            DispatchQueue.main.async { self?.received(data, error) }
        }
        task?.resume()
    }

    private func received(_ data: Data?, _ error: Error?) {
        guard !finished else { return }
        if let error {
            if provider == .ollama, (error as? URLError)?.code == .cannotConnectToHost {
                deliver(.failure(ashaText("Ollama isn't running. Open it, then send again.")))
            } else {
                deliver(.failure(error.localizedDescription))
            }
            return
        }
        guard let data, let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            deliver(.failure(ashaText("The model sent no answer.")))
            return
        }
        let turn = provider == .anthropic ? AshaAPIFormat.parseAnthropic(object) : AshaAPIFormat.parseOpenAI(object)
        switch turn {
        case let .failure(message):
            // A failed turn leaves the history as it was before the message.
            deliver(.failure(message))
        case let .answer(texts, calls, assistant, more):
            conversation.messages.append(assistant)
            for text in texts where !text.isEmpty { deliver(.text(text)) }
            guard more else { deliver(.done); return }
            steps += 1
            guard steps <= AshaAPIFormat.stepLimit else {
                deliver(.failure(ashaText("Stopped after too many steps.")))
                return
            }
            if calls.isEmpty { send(); return }   // pause_turn: carry on
            runTools(calls)
        }
    }

    private func runTools(_ calls: [(id: String, name: String, input: [String: Any])]) {
        var results: [(Int, AshaAgentReply)] = []
        func next(_ index: Int) {
            guard !finished else { return }
            guard index < calls.count else { return answerTools(calls, results.sorted { $0.0 < $1.0 }.map(\.1)) }
            let call = calls[index]
            deliver(.step(call.name))
            guard let host, AshaMCP.tools.contains(where: { $0.name == call.name }) else {
                results.append((index, .error("Unknown tool \(call.name)")))
                return next(index + 1)
            }
            // One at a time: tools act on the same tabs.
            host.agentCall(call.name, call.input) { reply in
                DispatchQueue.main.async {
                    results.append((index, reply))
                    next(index + 1)
                }
            }
        }
        next(0)
    }

    private func answerTools(_ calls: [(id: String, name: String, input: [String: Any])], _ replies: [AshaAgentReply]) {
        if provider == .anthropic {
            // Every result in one message.
            conversation.messages.append(["role": "user", "content": zip(calls, replies).map { AshaAPIFormat.anthropicResult($0.0.id, $0.1) }])
        } else {
            for (call, reply) in zip(calls, replies) { conversation.messages.append(AshaAPIFormat.openAIResult(call.id, reply)) }
        }
        send()
    }
}
