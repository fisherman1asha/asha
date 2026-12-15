import Foundation
import Security

// The browser was called Apsa. Its identifier, folders and keychain marker
// carried that name, so on the first launch as Asha everything is brought
// over: settings, the browser's own data (history, bookmarks, tabs,
// designs, sound packs), WebKit's cookies and site data so nobody is
// signed out, and saved passwords.
enum AshaMigration {
    static let doneKey = "asha-migrated-from-apsa"
    static let oldIdentifier = "app.apsa.browser"
    static let oldFolderName = "Apsa Browser"
    static let oldPasswordMarker = "Apsa Browser password"

    static func run(defaults: UserDefaults = .standard, library: URL? = nil, newIdentifier: String = Bundle.main.bundleIdentifier ?? "app.asha.browser") {
        guard !defaults.bool(forKey: doneKey) else { return }
        let library = library ?? FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask)[0]
        migrateSettings(defaults)
        migrateFolders(library: library, newIdentifier: newIdentifier)
        migratePasswords()
        defaults.set(true, forKey: doneKey)
    }

    // "apsa-browser-theme" becomes "asha-browser-theme", and names inside
    // values (flag keys, command ids) follow. Settings already set as Asha win.
    static func migrateSettings(_ defaults: UserDefaults, from domain: String = oldIdentifier) {
        guard let old = defaults.persistentDomain(forName: domain) else { return }
        for (key, value) in old where !key.hasPrefix("NS") && !key.hasPrefix("Apple") && !key.hasPrefix("com.apple") {
            let renamed = rename(key)
            if defaults.object(forKey: renamed) == nil { defaults.set(renamedValue(value), forKey: renamed) }
        }
    }

    static func rename(_ text: String) -> String {
        text.replacingOccurrences(of: "APSA", with: "ASHA").replacingOccurrences(of: "Apsa", with: "Asha").replacingOccurrences(of: "apsa", with: "asha")
    }

    static func renamedValue(_ value: Any) -> Any {
        switch value {
        case let text as String: return rename(text)
        case let list as [Any]: return list.map(renamedValue)
        case let dictionary as [String: Any]:
            return Dictionary(dictionary.map { (rename($0.key), renamedValue($0.value)) }, uniquingKeysWith: { first, _ in first })
        default: return value
        }
    }

    // Moved, not copied: the old folders hold the only copy, and the disk is
    // small. Nothing is moved over a folder Asha already has.
    static func migrateFolders(library: URL, newIdentifier: String) {
        let manager = FileManager.default
        let moves: [(String, String)] = [
            ("Application Support/\(oldFolderName)", "Application Support/Asha Browser"),
            ("WebKit/\(oldIdentifier)", "WebKit/\(newIdentifier)"),
            ("HTTPStorages/\(oldIdentifier)", "HTTPStorages/\(newIdentifier)"),
            ("HTTPStorages/\(oldIdentifier).binarycookies", "HTTPStorages/\(newIdentifier).binarycookies")
        ]
        for (from, to) in moves {
            let source = library.appendingPathComponent(from), target = library.appendingPathComponent(to)
            guard manager.fileExists(atPath: source.path), !manager.fileExists(atPath: target.path) else { continue }
            try? manager.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? manager.moveItem(at: source, to: target)
        }
    }

    // Passwords stay in the keychain; only the marker that says they are the
    // browser's changes, so Asha lists them as its own.
    static func migratePasswords() {
        let query: [String: Any] = [
            kSecClass as String: kSecClassInternetPassword,
            kSecAttrDescription as String: oldPasswordMarker
        ]
        let change: [String: Any] = [kSecAttrDescription as String: AshaKeychainPasswords.marker]
        SecItemUpdate(query as CFDictionary, change as CFDictionary)
    }
}
