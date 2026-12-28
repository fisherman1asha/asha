import Foundation
import WebKit

// WebKit forgets cookies without an expiry date when the app quits, and many
// sites keep their sign-in in one. Asha brings tabs back after a restart, so it
// brings these cookies back too, as Chrome does when it restores tabs. They are
// kept beside WebKit's own cookie file, outside the User Folder, which the chat
// and iCloud can read. Private windows have a store of their own and never get here.
final class AshaSessionCookies: NSObject, WKHTTPCookieStoreObserver {
    static let shared = AshaSessionCookies()

    static var defaultFile: URL {
        let name = (Bundle.main.bundleIdentifier ?? "app.asha.browser") + ".session-cookies.plist"
        if let folder = ProcessInfo.processInfo.environment["ASHA_SUPPORT_DIR"] { return URL(fileURLWithPath: folder, isDirectory: true).appendingPathComponent(name) }
        return FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask)[0].appendingPathComponent("HTTPStorages/" + name)
    }

    private let file: URL
    private let delay: TimeInterval
    private var store: WKHTTPCookieStore?
    private var scheduled = false
    private var written: Data?

    init(file: URL = AshaSessionCookies.defaultFile, delay: TimeInterval = 2) {
        self.file = file
        self.delay = delay
    }

    // Puts the saved cookies back, then keeps the file current. Pages must not
    // load before this is done, or sites answer as if nobody were signed in.
    func start(in store: WKHTTPCookieStore, done: @escaping () -> Void) {
        self.store = store
        let group = DispatchGroup()
        for cookie in Self.decode(try? Data(contentsOf: file)) {
            group.enter()
            store.setCookie(cookie) { group.leave() }
        }
        group.notify(queue: .main) { [self] in
            store.add(self)
            done()
        }
    }

    func cookiesDidChange(in cookieStore: WKHTTPCookieStore) {
        guard !scheduled else { return }
        scheduled = true
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            self?.scheduled = false
            self?.save {}
        }
    }

    func save(done: @escaping () -> Void) {
        guard let store else { done(); return }
        store.getAllCookies { [self] cookies in
            write(cookies.filter(\.isSessionOnly))
            done()
        }
    }

    private func write(_ cookies: [HTTPCookie]) {
        guard !cookies.isEmpty else {
            try? FileManager.default.removeItem(at: file)
            written = nil
            return
        }
        guard let data = Self.encode(cookies), data != written else { return }
        let folder = file.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        // Readable by this user alone from the first byte, then swapped in whole.
        let fresh = folder.appendingPathComponent(file.lastPathComponent + ".new")
        try? FileManager.default.removeItem(at: fresh)
        guard FileManager.default.createFile(atPath: fresh.path, contents: data, attributes: [.posixPermissions: 0o600]),
              rename(fresh.path, file.path) == 0 else { return }
        written = data
    }

    static func encode(_ cookies: [HTTPCookie]) -> Data? {
        let records = cookies.sorted { ($0.domain, $0.path, $0.name) < ($1.domain, $1.path, $1.name) }.compactMap { cookie -> [String: Any]? in
            guard let properties = cookie.properties else { return nil }
            let record = Dictionary(uniqueKeysWithValues: properties.map { ($0.key.rawValue, ($0.value as? URL)?.absoluteString ?? $0.value) })
            return PropertyListSerialization.propertyList(record, isValidFor: .binary) ? record : nil
        }
        return try? PropertyListSerialization.data(fromPropertyList: records, format: .binary, options: 0)
    }

    static func decode(_ data: Data?) -> [HTTPCookie] {
        guard let data, let records = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [[String: Any]] else { return [] }
        return records.compactMap { record in
            HTTPCookie(properties: Dictionary(uniqueKeysWithValues: record.map { (HTTPCookiePropertyKey($0.key), $0.value) }))
        }
    }
}
