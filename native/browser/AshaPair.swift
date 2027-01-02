import CryptoKit
import Foundation
import Network
import Security

// The Mac and the iPhone, straight to each other over the home Wi-Fi: no account, no
// server. A QR code on the Mac's screen carries a random key to the iPhone's camera;
// from then on the two find each other by a random name and talk through TLS that
// only opens with that key. The same file is in Asha for iPhone.

struct AshaPairing: Codable, Equatable {
    static let service = "_asha-sync._tcp"
    var id: String
    var key: Data
    var name: String

    static func new(name: String) -> AshaPairing {
        AshaPairing(id: UUID().uuidString.lowercased(), key: SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }, name: name)
    }

    // What the QR code says.
    var code: String {
        var parts = URLComponents()
        parts.scheme = "asha"
        parts.host = "pair"
        parts.queryItems = [URLQueryItem(name: "i", value: id), URLQueryItem(name: "k", value: key.map { String(format: "%02x", $0) }.joined()),
                            URLQueryItem(name: "n", value: name)]
        return parts.string ?? ""
    }

    init(id: String, key: Data, name: String) { self.id = id; self.key = key; self.name = name }

    init?(code: String) {
        guard let parts = URLComponents(string: code), parts.scheme == "asha", parts.host == "pair" else { return nil }
        func value(_ name: String) -> String { parts.queryItems?.first { $0.name == name }?.value ?? "" }
        let hex = Array(value("k").utf8)
        guard hex.count == 64, UUID(uuidString: value("i")) != nil else { return nil }
        var key = Data()
        for index in stride(from: 0, to: 64, by: 2) {
            guard let byte = UInt8(String(decoding: hex[index...index + 1], as: UTF8.self), radix: 16) else { return nil }
            key.append(byte)
        }
        self.init(id: value("i"), key: key, name: String(value("n").prefix(60)))
    }

    var parameters: NWParameters {
        let tls = NWProtocolTLS.Options()
        let secret = key.withUnsafeBytes { DispatchData(bytes: $0) }
        let identity = Data(id.utf8).withUnsafeBytes { DispatchData(bytes: $0) }
        sec_protocol_options_add_pre_shared_key(tls.securityProtocolOptions, secret as __DispatchData, identity as __DispatchData)
        sec_protocol_options_append_tls_ciphersuite(tls.securityProtocolOptions, tls_ciphersuite_t(rawValue: UInt16(TLS_PSK_WITH_AES_128_GCM_SHA256))!)
        sec_protocol_options_set_max_tls_protocol_version(tls.securityProtocolOptions, .TLSv12)
        let tcp = NWProtocolTCP.Options()
        tcp.enableKeepalive = true
        return NWParameters(tls: tls, tcp: tcp)
    }

    // The key is a secret: it stays in the keychain of each device.
    private static let place: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: Bundle.main.bundleIdentifier == "app.asha.browser.clean" ? "Asha Clean sync" : "Asha sync", kSecAttrAccount as String: "pairing"]
    static func saved() -> AshaPairing? {
        var query = place, result: CFTypeRef?
        query[kSecReturnData as String] = true
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess, let data = result as? Data else { return nil }
        return try? JSONDecoder().decode(AshaPairing.self, from: data)
    }
    @discardableResult
    static func keep(_ pairing: AshaPairing?) -> Bool {
        SecItemDelete(place as CFDictionary)
        guard let pairing else { return true }
        guard let data = try? JSONEncoder().encode(pairing) else { return false }
        var item = place
        item[kSecValueData as String] = data
        #if os(iOS)
        item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        #endif
        return SecItemAdd(item as CFDictionary, nil) == errSecSuccess
    }
}

// MARK: What travels

struct AshaPairVisit: Codable, Equatable {
    var url: String
    var title: String
    var date: Date

    // Tells a visit apart without keeping the address of a forgotten one.
    var mark: String {
        SHA256.hash(data: Data((url + "|" + String(Int(date.timeIntervalSince1970))).utf8)).prefix(12).map { String(format: "%02x", $0) }.joined()
    }

    static let limit = 5_000

    // Both lists as one, newest first, without what either device was told to forget.
    // Going back to a page within half an hour is the same visit, as in both histories.
    static func merge(_ mine: [AshaPairVisit], _ theirs: [AshaPairVisit], forgotten: Set<String>, before: Date?) -> [AshaPairVisit] {
        var seen = Set<String>(), result: [AshaPairVisit] = []
        for visit in (mine + theirs).sorted(by: { ($0.date, $0.url) > ($1.date, $1.url) }) {
            let mark = visit.mark
            if let before, visit.date <= before { continue }
            guard !forgotten.contains(mark), seen.insert(mark).inserted else { continue }
            if let last = result.last, last.url == visit.url, last.date.timeIntervalSince(visit.date) < 30 * 60 {
                if last.title.isEmpty { result[result.count - 1].title = visit.title }
                continue
            }
            result.append(visit)
            if result.count == limit { break }
        }
        return result
    }
}

struct AshaPairBookmark: Codable, Equatable {
    var url: String
    var title: String
    var folder: String?
    var created: Date?
}

struct AshaPairLogin: Codable, Equatable {
    var host: String
    var account: String
    var password: String
    var changed: Date
}

struct AshaPairPack: Codable, Equatable {
    var version = 1
    var visits: [AshaPairVisit] = []
    var forgotten: [String] = []
    var forgottenBefore: Date?
    var bookmarks: [AshaPairBookmark] = []
    // Bookmarks both devices had, taken away on the sender's.
    var removedBookmarks: [String] = []
    // Passwords travel only when the iPhone's owner asks, after Face ID.
    var wantsLogins = false
    var logins: [AshaPairLogin] = []
    // A line kept open for the chat; nothing else travels on it.
    var talk: AshaPairTalk?
    // Songs, one piece at a time; nothing else travels with them.
    var music: AshaPairMusic?
}

// The iPhone asks what music the Mac has, then for each song it lacks, piece by piece.
struct AshaPairSong: Codable, Equatable {
    var file: String
    var size: Int
    var title: String
    var artist: String
}

struct AshaPairList: Codable, Equatable {
    var id: String
    var name: String
    var files: [String]
}

struct AshaPairMusic: Codable, Equatable {
    static let piece = 8 * 1_024 * 1_024
    var songs: [AshaPairSong] = []
    var lists: [AshaPairList] = []
    var want: String?
    var from = 0
    var data: Data?
}

// The chat with the Mac's pigeon, both ways: the iPhone asks, the Mac sends each
// conversation that changed, as the answer is being written.
struct AshaPairTurn: Codable, Equatable {
    var kind: String
    var text: String
}

struct AshaPairChat: Codable, Equatable {
    var id: UUID
    var title: String
    var updated: Date
    var turns: [AshaPairTurn]
}

struct AshaPairAsk: Codable, Equatable {
    var id = UUID()
    var chat: UUID
    var text: String
}

struct AshaPairTalk: Codable, Equatable {
    var asks: [AshaPairAsk] = []
    var stop: UUID?
    var chats: [AshaPairChat] = []
    var answering: [UUID] = []
    // Questions the Mac has, so the iPhone needn't send them again.
    var taken: [UUID] = []
}

// What was deleted from this device's history, so that the other's copy doesn't bring it back.
enum AshaPairForgotten {
    private static let marksKey = "asha-pair-forgotten", beforeKey = "asha-pair-forgotten-before"
    static var marks: [String] {
        get { UserDefaults.standard.stringArray(forKey: marksKey) ?? [] }
        set { UserDefaults.standard.set(Array(newValue.suffix(3_000)), forKey: marksKey) }
    }
    static var before: Date? {
        get { UserDefaults.standard.object(forKey: beforeKey) as? Date }
        set { UserDefaults.standard.set(newValue, forKey: beforeKey) }
    }
    static func forget(_ visits: [AshaPairVisit]) { marks += visits.map(\.mark) }
    static func forgetAll() { before = Date(); marks = [] }
    // The other device's deletions join this one's.
    static func learn(_ pack: AshaPairPack) {
        let known = Set(marks)
        marks += pack.forgotten.filter { !known.contains($0) }
        if let theirs = pack.forgottenBefore { before = max(before ?? theirs, theirs) }
    }
}

// MARK: The line

// One message each way: its length, then JSON.
enum AshaPairLine {
    static let limit = 64 * 1_024 * 1_024

    static func send(_ pack: AshaPairPack, on connection: NWConnection, done: @escaping (Bool) -> Void) {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        guard let body = try? encoder.encode(pack), body.count <= limit else { return done(false) }
        let count = UInt32(body.count)
        var message = Data([UInt8(count >> 24 & 255), UInt8(count >> 16 & 255), UInt8(count >> 8 & 255), UInt8(count & 255)])
        message.append(body)
        connection.send(content: message, completion: .contentProcessed { error in done(error == nil) })
    }

    static func receive(on connection: NWConnection, done: @escaping (AshaPairPack?) -> Void) {
        connection.receive(minimumIncompleteLength: 4, maximumLength: 4) { head, _, _, _ in
            guard let head, head.count == 4 else { return done(nil) }
            let count = head.reduce(0) { $0 << 8 | Int($1) }
            guard count > 0, count <= limit else { return done(nil) }
            connection.receive(minimumIncompleteLength: count, maximumLength: count) { body, _, _, _ in
                let decoder = JSONDecoder()
                decoder.dateDecodingStrategy = .secondsSince1970
                done(body.flatMap { try? decoder.decode(AshaPairPack.self, from: $0) })
            }
        }
    }
}
