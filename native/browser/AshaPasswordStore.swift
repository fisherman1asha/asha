import Foundation
import Security

// A saved login is tied to one exact origin. Only the origin and the account are
// ever kept in memory; the password is read from the store when it is needed.
struct AshaPasswordOrigin: Hashable {
    let scheme: String
    let host: String
    let port: Int?

    // Passwords are only handled on HTTPS, or plain HTTP on this machine.
    init?(url: URL) {
        guard let scheme = url.scheme?.lowercased(), let host = url.host?.lowercased(), !host.isEmpty else { return nil }
        let local = host == "localhost" || host == "127.0.0.1" || host == "::1" || host.hasSuffix(".localhost")
        guard scheme == "https" || (scheme == "http" && local) else { return nil }
        self.init(scheme: scheme, host: host, port: url.port)
    }

    init(scheme: String, host: String, port: Int?) {
        self.scheme = scheme
        self.host = host
        self.port = port
    }

    var display: String { port.map { "\(host):\($0)" } ?? host }
    var url: URL? { URL(string: "\(scheme)://\(display)/") }
}

struct AshaSavedLogin: Hashable {
    let origin: AshaPasswordOrigin
    let account: String
}

protocol AshaPasswordBackend {
    func logins() -> [AshaSavedLogin]
    func password(for login: AshaSavedLogin) -> String?
    func save(_ login: AshaSavedLogin, password: String) -> Bool
    func remove(_ login: AshaSavedLogin) -> Bool
}

// macOS Keychain, which encrypts the items and locks them with the login. The
// description marks our items, so listing them does not touch those of other apps.
struct AshaKeychainPasswords: AshaPasswordBackend {
    static let marker = "Asha Browser password"
    // Items saved while the browser was called Apsa, if the keychain kept
    // their old marker (see AshaMigration).
    private static let markers = [marker, AshaMigration.oldPasswordMarker]

    private func query(_ login: AshaSavedLogin, marker: String = Self.marker) -> [String: Any] {
        var query: [String: Any] = [
            kSecClass as String: kSecClassInternetPassword,
            kSecAttrDescription as String: marker,
            kSecAttrServer as String: login.origin.host,
            kSecAttrAccount as String: login.account,
            kSecAttrProtocol as String: login.origin.scheme == "https" ? kSecAttrProtocolHTTPS : kSecAttrProtocolHTTP
        ]
        if let port = login.origin.port { query[kSecAttrPort as String] = port }
        return query
    }

    // Asha Clean, for filming, shares this keychain: it neither sees nor touches anything here.
    private var isShut: Bool { Bundle.main.bundleIdentifier == "app.asha.browser.clean" }

    func logins() -> [AshaSavedLogin] {
        guard !isShut else { return [] }
        var items: [[String: Any]] = []
        for marker in Self.markers {
            let search: [String: Any] = [
                kSecClass as String: kSecClassInternetPassword,
                kSecAttrDescription as String: marker,
                kSecMatchLimit as String: kSecMatchLimitAll,
                kSecReturnAttributes as String: true
            ]
            var result: CFTypeRef?
            if SecItemCopyMatching(search as CFDictionary, &result) == errSecSuccess, let found = result as? [[String: Any]] { items += found }
        }
        var seen = Set<AshaSavedLogin>()
        return items.compactMap { item -> AshaSavedLogin? in
            guard let host = item[kSecAttrServer as String] as? String,
                  let account = item[kSecAttrAccount as String] as? String else { return nil }
            let scheme = (item[kSecAttrProtocol as String] as? String) == (kSecAttrProtocolHTTP as String) ? "http" : "https"
            let port = (item[kSecAttrPort as String] as? Int).flatMap { $0 == 0 ? nil : $0 }
            let login = AshaSavedLogin(origin: AshaPasswordOrigin(scheme: scheme, host: host, port: port), account: account)
            return seen.insert(login).inserted ? login : nil
        }
    }

    // When each password was last changed, without reading any.
    func changes() -> [AshaSavedLogin: Date] {
        var dates: [AshaSavedLogin: Date] = [:]
        for login in logins() {
            for marker in Self.markers {
                var search = query(login, marker: marker)
                search[kSecReturnAttributes as String] = true
                search[kSecMatchLimit as String] = kSecMatchLimitOne
                var result: CFTypeRef?
                guard SecItemCopyMatching(search as CFDictionary, &result) == errSecSuccess, let item = result as? [String: Any] else { continue }
                dates[login] = item[kSecAttrModificationDate as String] as? Date ?? .distantPast
                break
            }
        }
        return dates
    }

    func password(for login: AshaSavedLogin) -> String? {
        guard !isShut else { return nil }
        for marker in Self.markers {
            var search = query(login, marker: marker)
            search[kSecReturnData as String] = true
            search[kSecMatchLimit as String] = kSecMatchLimitOne
            var result: CFTypeRef?
            if SecItemCopyMatching(search as CFDictionary, &result) == errSecSuccess, let data = result as? Data { return String(data: data, encoding: .utf8) }
        }
        return nil
    }

    func save(_ login: AshaSavedLogin, password: String) -> Bool {
        guard !isShut else { return false }
        let data = Data(password.utf8)
        let existing = query(login)
        let updated = SecItemUpdate(existing as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if updated == errSecSuccess { return true }
        guard updated == errSecItemNotFound else { return false }
        // An item from the Apsa days takes the new marker as it is saved again.
        let renamed = SecItemUpdate(query(login, marker: AshaMigration.oldPasswordMarker) as CFDictionary,
                                    [kSecValueData as String: data, kSecAttrDescription as String: Self.marker] as CFDictionary)
        if renamed == errSecSuccess { return true }
        var item = existing
        item[kSecValueData as String] = data
        item[kSecAttrLabel as String] = "\(login.origin.display) (Asha Browser)"
        return SecItemAdd(item as CFDictionary, nil) == errSecSuccess
    }

    func remove(_ login: AshaSavedLogin) -> Bool {
        guard !isShut else { return false }
        return Self.markers.allSatisfy { marker in
            let status = SecItemDelete(query(login, marker: marker) as CFDictionary)
            return status == errSecSuccess || status == errSecItemNotFound
        }
    }
}

final class AshaPasswordStore {
    static let shared = AshaPasswordStore(backend: AshaKeychainPasswords(), defaults: .standard)
    static let changed = Notification.Name("AshaPasswordsChanged")
    private static let neverKey = "asha-browser-password-never-hosts"

    private let backend: AshaPasswordBackend
    private let defaults: UserDefaults

    init(backend: AshaPasswordBackend, defaults: UserDefaults) {
        self.backend = backend
        self.defaults = defaults
    }

    var logins: [AshaSavedLogin] {
        backend.logins().sorted { ($0.origin.host, $0.account) < ($1.origin.host, $1.account) }
    }

    // Where the person has passwords: only the names of the sites.
    var sites: Set<String> { Set(search("").map(\.origin.host)) }
    func logins(for origin: AshaPasswordOrigin) -> [AshaSavedLogin] {
        logins.filter { $0.origin == origin }
    }

    func search(_ query: String) -> [AshaSavedLogin] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty else { return logins }
        let options: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive]
        return logins.filter { $0.origin.host.range(of: needle, options: options) != nil || $0.account.range(of: needle, options: options) != nil }
    }

    func password(for login: AshaSavedLogin) -> String? { backend.password(for: login) }

    @discardableResult
    func save(_ login: AshaSavedLogin, password: String) -> Bool {
        guard !password.isEmpty, backend.save(login, password: password) else { return false }
        NotificationCenter.default.post(name: Self.changed, object: self)
        return true
    }

    @discardableResult
    func remove(_ login: AshaSavedLogin) -> Bool {
        guard backend.remove(login) else { return false }
        NotificationCenter.default.post(name: Self.changed, object: self)
        return true
    }

    func isNever(_ origin: AshaPasswordOrigin) -> Bool {
        (defaults.stringArray(forKey: Self.neverKey) ?? []).contains(origin.display)
    }

    func setNever(_ origin: AshaPasswordOrigin) {
        var hosts = defaults.stringArray(forKey: Self.neverKey) ?? []
        guard !hosts.contains(origin.display) else { return }
        hosts.append(origin.display)
        defaults.set(hosts, forKey: Self.neverKey)
    }

    // What a submitted form should do: nothing, save a new login, or update one.
    enum Offer: Equatable { case none, save, update }

    func offer(for login: AshaSavedLogin, password: String) -> Offer {
        guard !password.isEmpty, !isNever(login.origin) else { return .none }
        guard logins.contains(login) else { return .save }
        return backend.password(for: login) == password ? .none : .update
    }
}
