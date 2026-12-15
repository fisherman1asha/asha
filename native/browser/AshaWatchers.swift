import AppKit
import CryptoKit
import UserNotifications

// Watchers: pages Asha checks on a timer while it's open, with a notification
// when a text appears, disappears or the page changes. They're kept in
// Watchers.json in the User Folder; the chat makes them from one question.
struct AshaWatcher: Codable, Equatable {
    enum Mode: String, Codable { case appears, disappears, changes }
    var id = UUID().uuidString
    var url: String
    var label: String
    var mode: Mode
    var text: String
    var minutes: Int
    var lastCheck: Date?
    var lastHash: String?
    var lastMatch: Bool?
    var lastNotice: String?
}

final class AshaWatchers: NSObject, UNUserNotificationCenterDelegate {
    static let shared = AshaWatchers()
    private(set) var watchers: [AshaWatcher] = []
    private var timer: Timer?
    private var checking: Set<String> = []
    private var file: URL { AshaUserFolder.url.appendingPathComponent("Watchers.json") }

    func start() {
        load()
        UNUserNotificationCenter.current().delegate = self
        timer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in self?.checkDue() }
        checkDue()
    }

    private func load() {
        guard let data = try? Data(contentsOf: file) else { return }
        watchers = (try? JSONDecoder.asha.decode([AshaWatcher].self, from: data)) ?? []
    }

    private func save() {
        guard let data = try? JSONEncoder.asha.encode(watchers) else { return }
        try? data.write(to: file, options: .atomic)
    }

    func add(_ watcher: AshaWatcher) -> AshaWatcher {
        var watcher = watcher
        watcher.minutes = max(1, watcher.minutes)
        watchers.append(watcher)
        save()
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
        check(watcher.id)
        return watcher
    }

    func remove(_ id: String) -> Bool {
        let count = watchers.count
        watchers.removeAll { $0.id == id || $0.id.hasPrefix(id) }
        save()
        return watchers.count != count
    }

    private func checkDue() {
        load()
        let now = Date()
        for watcher in watchers where !checking.contains(watcher.id) {
            if let last = watcher.lastCheck, now.timeIntervalSince(last) < Double(watcher.minutes * 60) - 5 { continue }
            check(watcher.id)
        }
    }

    private func check(_ id: String) {
        guard let watcher = watchers.first(where: { $0.id == id }), let url = URL(string: watcher.url) else { return }
        checking.insert(id)
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30)
        request.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15", forHTTPHeaderField: "User-Agent")
        URLSession.shared.dataTask(with: request) { [weak self] data, _, _ in
            let page = data.map { Self.visibleText(String(decoding: $0, as: UTF8.self)) }
            DispatchQueue.main.async { self?.finish(id, page: page) }
        }.resume()
    }

    private func finish(_ id: String, page: String?) {
        checking.remove(id)
        guard let index = watchers.firstIndex(where: { $0.id == id }) else { return }
        var watcher = watchers[index]
        watcher.lastCheck = Date()
        defer { watchers[index] = watcher; save() }
        guard let page else { return }
        let hash = SHA256.hash(data: Data(page.utf8)).map { String(format: "%02x", $0) }.joined()
        switch watcher.mode {
        case .changes:
            if let last = watcher.lastHash, last != hash { notify(watcher, ashaText("The page changed.")) }
        case .appears, .disappears:
            let found = page.range(of: watcher.text, options: [.caseInsensitive, .diacriticInsensitive]) != nil
            let match = watcher.mode == .appears ? found : !found
            if match, watcher.lastMatch != true {
                notify(watcher, watcher.mode == .appears ? ashaText("“%@” is on the page now.", watcher.text) : ashaText("“%@” is gone from the page.", watcher.text))
            }
            watcher.lastMatch = match
        }
        watcher.lastHash = hash
    }

    private func notify(_ watcher: AshaWatcher, _ body: String) {
        let content = UNMutableNotificationContent()
        content.title = watcher.label
        content.body = body
        content.sound = .default
        content.userInfo = ["url": watcher.url]
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
        if let index = watchers.firstIndex(where: { $0.id == watcher.id }) { watchers[index].lastNotice = body }
    }

    // A notice opens its page in Asha.
    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse, withCompletionHandler done: @escaping () -> Void) {
        if let string = response.notification.request.content.userInfo["url"] as? String, let url = URL(string: string) {
            DispatchQueue.main.async {
                NSApp.activate(ignoringOtherApps: true)
                NSApp.delegate?.application?(NSApp, open: [url])
            }
        }
        done()
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification, withCompletionHandler done: @escaping (UNNotificationPresentationOptions) -> Void) {
        done([.banner, .sound])
    }

    static func visibleText(_ html: String) -> String {
        var text = html
        for pattern in ["(?is)<script\\b.*?</script>", "(?is)<style\\b.*?</style>", "(?is)<!--.*?-->", "(?s)<[^>]+>"] {
            text = text.replacingOccurrences(of: pattern, with: " ", options: .regularExpression)
        }
        for (entity, value) in ["&nbsp;": " ", "&amp;": "&", "&lt;": "<", "&gt;": ">", "&quot;": "\"", "&#39;": "'"] {
            text = text.replacingOccurrences(of: entity, with: value)
        }
        return text.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression).trimmingCharacters(in: .whitespaces)
    }

    // The watcher tool.
    func handle(_ arguments: [String: Any]) -> (ok: Bool, text: String) {
        switch arguments["action"] as? String ?? "list" {
        case "add":
            guard let url = arguments["url"] as? String, URL(string: url)?.scheme?.hasPrefix("http") == true else { return (false, "An http or https url is needed.") }
            let mode = AshaWatcher.Mode(rawValue: arguments["mode"] as? String ?? "") ?? .changes
            let text = arguments["text"] as? String ?? ""
            guard mode == .changes || !text.isEmpty else { return (false, "text is needed for appears and disappears.") }
            let label = (arguments["label"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? URL(string: url)?.host ?? url
            let minutes = (arguments["minutes"] as? NSNumber)?.intValue ?? 15
            let watcher = add(AshaWatcher(url: url, label: label, mode: mode, text: text, minutes: minutes))
            return (true, "Watching \(url) every \(watcher.minutes) min (id \(watcher.id.prefix(8))). It checks while Asha is open and notifies the user.")
        case "remove":
            return remove(arguments["id"] as? String ?? "") ? (true, "Removed.") : (false, "No watcher with that id.")
        default:
            load()
            guard !watchers.isEmpty else { return (true, "No watchers.") }
            return (true, watchers.map { w in
                "\(w.id.prefix(8)) · \(w.label) · \(w.url) · \(w.mode.rawValue)\(w.text.isEmpty ? "" : " “\(w.text)”") · every \(w.minutes) min" + (w.lastNotice.map { " · last: \($0)" } ?? "")
            }.joined(separator: "\n"))
        }
    }
}

private extension JSONDecoder {
    static var asha: JSONDecoder { let d = JSONDecoder(); d.dateDecodingStrategy = .iso8601; return d }
}
private extension JSONEncoder {
    static var asha: JSONEncoder { let e = JSONEncoder(); e.dateEncodingStrategy = .iso8601; e.outputFormatting = [.prettyPrinted, .sortedKeys]; return e }
}

// The chat's hands on the Mac, with Full Control: apps, AppleScript and Shortcuts.
enum AshaMacHands {
    static func handle(_ arguments: [String: Any], reply: @escaping (Bool, String) -> Void) {
        switch arguments["action"] as? String ?? "" {
        case "open_app":
            guard let name = arguments["name"] as? String, !name.isEmpty else { return reply(false, "name is needed.") }
            run("/usr/bin/open", ["-a", name], reply: reply)
        case "volume":
            let level = max(0, min(100, (arguments["level"] as? NSNumber)?.intValue ?? 50))
            run("/usr/bin/osascript", ["-e", "set volume output volume \(level)"]) { ok, text in reply(ok, ok ? "Volume \(level)%." : text) }
        case "applescript":
            guard let code = arguments["code"] as? String, !code.isEmpty else { return reply(false, "code is needed.") }
            run("/usr/bin/osascript", ["-e", code], reply: reply)
        case "list_shortcuts":
            run("/usr/bin/shortcuts", ["list"], reply: reply)
        case "shortcut":
            guard let name = arguments["name"] as? String, !name.isEmpty else { return reply(false, "name is needed.") }
            var args = ["run", name]
            let input = arguments["input"] as? String ?? ""
            var file: URL?
            if !input.isEmpty {
                file = FileManager.default.temporaryDirectory.appendingPathComponent("asha-shortcut-\(UUID().uuidString).txt")
                try? input.write(to: file!, atomically: true, encoding: .utf8)
                args += ["-i", file!.path]
            }
            run("/usr/bin/shortcuts", args) { ok, text in
                if let file { try? FileManager.default.removeItem(at: file) }
                reply(ok, text)
            }
        default:
            reply(false, "Unknown action.")
        }
    }

    private static func run(_ tool: String, _ arguments: [String], reply: @escaping (Bool, String) -> Void) {
        DispatchQueue.global().async {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: tool)
            process.arguments = arguments
            let out = Pipe(), err = Pipe()
            process.standardOutput = out
            process.standardError = err
            do { try process.run() } catch { return DispatchQueue.main.async { reply(false, error.localizedDescription) } }
            let output = String(decoding: out.fileHandleForReading.readDataToEndOfFile().prefix(20_000), as: UTF8.self)
            let problem = String(decoding: err.fileHandleForReading.readDataToEndOfFile().prefix(4_000), as: UTF8.self)
            process.waitUntilExit()
            let ok = process.terminationStatus == 0
            DispatchQueue.main.async { reply(ok, ok ? (output.isEmpty ? "Done." : output) : (problem.isEmpty ? "Failed." : problem)) }
        }
    }
}
