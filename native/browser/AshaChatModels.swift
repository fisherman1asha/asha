import Foundation

// Which model answers in the chat and how hard it thinks. The lists come from where
// the models are, so new ones appear by themselves: Claude Code's short names always
// mean the newest of a family, Codex keeps its own list, and an API is asked.
struct AshaChatModel: Equatable {
    var id: String
    var name: String
    // How hard it can think; empty when it can't be told.
    var efforts: [String]
}

enum AshaChatModels {
    static let allEfforts = ["low", "medium", "high", "xhigh", "max"]

    static func title(ofEffort effort: String) -> String {
        switch effort {
        case "none": return ashaText("No Thinking")
        case "minimal": return ashaText("Minimal")
        case "low": return ashaText("Low")
        case "medium": return ashaText("Medium")
        case "high": return ashaText("High")
        case "xhigh": return ashaText("Very High")
        case "max": return ashaText("Maximum Effort")
        default: return effort
        }
    }

    // What the user chose; nil leaves it to the agent or the service.
    static func chosen(_ backend: AshaChatBackend) -> String? {
        if let provider = backend.provider { return provider.savedModel.isEmpty ? nil : provider.savedModel }
        return UserDefaults.standard.string(forKey: "asha-chat-\(backend.rawValue)-model").flatMap { $0.isEmpty ? nil : $0 }
    }
    static func choose(_ model: String?, for backend: AshaChatBackend) {
        if let provider = backend.provider { provider.model = model ?? "" }
        else { UserDefaults.standard.set(model, forKey: "asha-chat-\(backend.rawValue)-model") }
    }
    static func effort(_ backend: AshaChatBackend) -> String? { UserDefaults.standard.string(forKey: "asha-chat-\(backend.rawValue)-effort") }
    static func setEffort(_ effort: String?, for backend: AshaChatBackend) { UserDefaults.standard.set(effort, forKey: "asha-chat-\(backend.rawValue)-effort") }

    // The effort goes along only when the chosen model takes it.
    static func usableEffort(_ backend: AshaChatBackend) -> String? {
        guard let effort = effort(backend), efforts(backend).contains(effort) else { return nil }
        return effort
    }
    static func efforts(_ backend: AshaChatBackend) -> [String] {
        let id = chosen(backend) ?? backend.provider?.defaultModel
        if let model = list(backend).first(where: { $0.id == id }) { return model.efforts }
        switch backend {
        case .claude: return allEfforts
        case .codex: return ["low", "medium", "high", "xhigh"]
        case .openai: return ["low", "medium", "high"]
        case .anthropic, .ollama: return []
        }
    }

    // MARK: Lists

    private static var asked: [AshaChatBackend: [AshaChatModel]] = [:]

    static func list(_ backend: AshaChatBackend) -> [AshaChatModel] {
        switch backend {
        case .claude: return claudeFamilies.map { AshaChatModel(id: $0.id, name: name(ofFamily: $0.id), efforts: allEfforts) }
        case .codex: return codexModels()
        case .ollama: return AshaChatBackend.ollamaModels.map { AshaChatModel(id: $0, name: $0, efforts: []) }
        case .anthropic, .openai: return asked[backend] ?? []
        }
    }

    // Claude Code's names for the families, with the newest version known when this was
    // written. An older Claude Code takes "opus" for an older Opus; then the exact one is asked for.
    private static let claudeFamilies: [(id: String, known: String)] = [
        ("opus", "claude-opus-5-6"), ("sonnet", "claude-sonnet-5-6"), ("haiku", "claude-haiku-5-5"), ("fable", "claude-fable-5-2")
    ]
    private static func seenKey(_ family: String) -> String { "asha-chat-claude-seen-\(family)" }

    static func version(_ id: String) -> [Int] {
        id.split(whereSeparator: { "-[]".contains($0) }).compactMap { $0.count < 4 ? Int($0) : nil }
    }
    static func isNewer(_ a: String, than b: String) -> Bool { version(b).lexicographicallyPrecedes(version(a)) }

    // claude-opus-5-6 reads as Opus 5.6.
    static func readable(_ id: String) -> String {
        let parts = id.split(separator: "-").map(String.init)
        guard parts.count >= 3, parts[0] == "claude", Int(parts[1]) == nil else { return id }
        return parts[1].capitalized + " " + version(id).map(String.init).joined(separator: ".")
    }

    private static func newest(_ family: String) -> String {
        let known = claudeFamilies.first { $0.id == family }?.known ?? family
        guard let seen = UserDefaults.standard.string(forKey: seenKey(family)), isNewer(seen, than: known) else { return known }
        return seen
    }
    private static func name(ofFamily family: String) -> String { readable(newest(family)) }

    // What Claude Code is told: the short name, unless it is known to lag behind.
    static func claudeArgument(_ chosen: String) -> String {
        guard let known = claudeFamilies.first(where: { $0.id == chosen })?.known,
              let seen = UserDefaults.standard.string(forKey: seenKey(chosen)), isNewer(known, than: seen) else { return chosen }
        return known
    }

    // Claude Code says which model it took when it starts.
    static func learn(fromClaude line: String, asked model: String?) {
        guard let model, claudeFamilies.contains(where: { $0.id == model }), line.contains("\"init\""),
              let object = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any], object["subtype"] as? String == "init",
              let real = object["model"] as? String, real.hasPrefix("claude-" + model) else { return }
        UserDefaults.standard.set(real, forKey: seenKey(model))
    }

    // The list Codex keeps for its own /model menu.
    static func codexModels(file: URL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".codex/models_cache.json")) -> [AshaChatModel] {
        guard let data = try? Data(contentsOf: file), let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return [] }
        return (object["models"] as? [[String: Any]] ?? [])
            .filter { ($0["visibility"] as? String ?? "list") == "list" }
            .sorted { ($0["priority"] as? Int ?? .max) < ($1["priority"] as? Int ?? .max) }
            .compactMap { model in
                guard let id = model["slug"] as? String else { return nil }
                let levels = (model["supported_reasoning_levels"] as? [Any] ?? []).compactMap { ($0 as? [String: Any])?["effort"] as? String ?? $0 as? String }
                return AshaChatModel(id: id, name: model["display_name"] as? String ?? id, efforts: levels.isEmpty ? ["low", "medium", "high", "xhigh"] : levels)
            }
    }

    // Asks the services whose keys are set what they have now.
    static func refresh(_ backends: [AshaChatBackend], done: @escaping () -> Void) {
        for backend in backends {
            guard backend == .anthropic || backend == .openai, let provider = backend.provider, !provider.key.isEmpty else { continue }
            let base = provider.address.hasSuffix("/") ? String(provider.address.dropLast()) : provider.address
            guard let url = URL(string: base + (backend == .anthropic ? "/v1/models?limit=100" : "/models")) else { continue }
            var request = URLRequest(url: url)
            request.timeoutInterval = 15
            if backend == .anthropic {
                request.setValue(provider.key, forHTTPHeaderField: "x-api-key")
                request.setValue(AshaAPIFormat.anthropicVersion, forHTTPHeaderField: "anthropic-version")
            } else {
                request.setValue("Bearer " + provider.key, forHTTPHeaderField: "Authorization")
            }
            URLSession.shared.dataTask(with: request) { data, _, _ in
                guard let data, let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return }
                let found = parse(object, backend)
                guard !found.isEmpty else { return }
                DispatchQueue.main.async { asked[backend] = found; done() }
            }.resume()
        }
    }

    static func parse(_ object: [String: Any], _ backend: AshaChatBackend) -> [AshaChatModel] {
        let models = (object["data"] as? [[String: Any]] ?? []).compactMap { model -> AshaChatModel? in
            guard let id = model["id"] as? String else { return nil }
            guard backend == .anthropic else {
                // OpenAI lists models for sound, pictures and search data as well.
                let other = ["embedding", "whisper", "tts", "dall-e", "image", "audio", "realtime", "moderation", "transcribe", "sora"]
                return other.contains { id.contains($0) } ? nil : AshaChatModel(id: id, name: id, efforts: ["low", "medium", "high"])
            }
            let effort = (model["capabilities"] as? [String: Any])?["effort"] as? [String: Any] ?? [:]
            let levels = allEfforts.filter { (effort[$0] as? [String: Any])?["supported"] as? Bool == true }
            return AshaChatModel(id: id, name: model["display_name"] as? String ?? readable(id), efforts: levels)
        }
        return backend == .anthropic ? models : models.sorted { $0.id.localizedStandardCompare($1.id) == .orderedDescending }
    }

    // "Opus 5.6 · High" for the chat's header; nil while nothing is chosen.
    static func summary(_ backend: AshaChatBackend) -> String? {
        let model = chosen(backend).map { id in list(backend).first { $0.id == id }?.name ?? readable(id) }
        let parts = [model, usableEffort(backend).map(title(ofEffort:))].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}
