import Foundation

// Asha's settings as a file, settings.json beside chrome.css, so they live with
// everything else of the user's and can be read, edited and carried over.
// The file is read at launch and wins; every change is written back to it.
enum AshaSettingsFile {
    static var file: URL { AshaChromeStyles.shared.folder.appendingPathComponent("settings.json") }
    private static var pending: DispatchWorkItem?
    private static var applying = false

    static func isOurs(_ key: String) -> Bool { key.hasPrefix("asha") }

    // Only what JSON can hold; pictures and other data stay in the system's store.
    static func jsonValue(_ value: Any) -> Any? {
        switch value {
        case is String, is NSNumber: return value
        case let array as [Any]: let mapped = array.compactMap(jsonValue); return mapped.count == array.count ? mapped : nil
        case let dictionary as [String: Any]:
            var out: [String: Any] = [:]
            for (key, item) in dictionary { guard let mapped = jsonValue(item) else { return nil }; out[key] = mapped }
            return out
        default: return nil
        }
    }

    static func snapshot(_ defaults: UserDefaults = .standard) -> [String: Any] {
        guard let domain = Bundle.main.bundleIdentifier, let all = defaults.persistentDomain(forName: domain) else { return [:] }
        var out: [String: Any] = [:]
        for (key, value) in all where isOurs(key) { if let mapped = jsonValue(value) { out[key] = mapped } }
        return out
    }

    static func start() {
        if let data = try? Data(contentsOf: file), let saved = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            applying = true
            for (key, value) in saved where isOurs(key) { UserDefaults.standard.set(value, forKey: key) }
            applying = false
        }
        write()
        NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { _ in
            guard !applying else { return }
            pending?.cancel()
            let work = DispatchWorkItem { write() }
            pending = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: work)
        }
    }

    static func write() {
        guard let data = try? JSONSerialization.data(withJSONObject: snapshot(), options: [.prettyPrinted, .sortedKeys]) else { return }
        if (try? Data(contentsOf: file)) != data { try? data.write(to: file, options: .atomic) }
    }
}
