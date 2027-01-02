import Foundation
#if canImport(AppKit)
import AppKit
#endif

// Addresses made to be misread: steamcomrnunity.com, paypaI.com, github.com.login.example. Nothing
// is looked up anywhere: the name is compared with well-known ones and with the sites the person has
// passwords for, on this Mac. It knows tricks with letters, not every bad site there is.
enum AshaLookalike {
    // Sites whose names are worn by thieves most, with what people call them.
    static let names: [String: String] = [
        "steamcommunity.com": "Steam", "steampowered.com": "Steam", "discord.com": "Discord", "github.com": "GitHub", "google.com": "Google", "paypal.com": "PayPal",
        "facebook.com": "Facebook", "instagram.com": "Instagram", "telegram.org": "Telegram", "whatsapp.com": "WhatsApp", "binance.com": "Binance", "coinbase.com": "Coinbase",
        "metamask.io": "MetaMask", "roblox.com": "Roblox", "netflix.com": "Netflix", "spotify.com": "Spotify", "apple.com": "Apple", "icloud.com": "iCloud",
        "microsoft.com": "Microsoft", "youtube.com": "YouTube", "amazon.com": "Amazon", "epicgames.com": "Epic Games", "minecraft.net": "Minecraft", "tiktok.com": "TikTok",
        "soundcloud.com": "SoundCloud", "chatgpt.com": "ChatGPT", "openai.com": "OpenAI", "claude.ai": "Claude", "privatbank.ua": "PrivatBank", "monobank.ua": "monobank"
    ]
    // Real names that stand one letter away from another real name.
    private static let honest: Set<String> = ["paypay", "openal"]
    private static let bait: Set<String> = ["login", "signin", "logon", "verify", "verification", "secure", "security", "account", "accounts", "gift", "gifts", "free", "nitro", "wallet", "airdrop", "bonus", "trade", "unlock", "confirm", "password", "tradeoffer"]
    // Endings under which anyone may take a name.
    private static let shared: Set<String> = ["co.uk", "org.uk", "ac.uk", "com.ua", "net.ua", "org.ua", "gov.ua", "kiev.ua", "kharkov.ua", "com.au", "com.br", "com.tr", "com.pl", "com.mx", "com.cn", "com.hk", "com.sg", "co.jp", "co.kr", "co.in", "co.nz", "co.za"]

    static func domain(_ host: String) -> String {
        let parts = host.split(separator: ".").map(String.init)
        guard parts.count > 2 else { return host }
        let two = parts.suffix(2).joined(separator: ".")
        return shared.contains(two) ? parts.suffix(3).joined(separator: ".") : two
    }

    // The site whose name this one wears, or nil.
    static func imitated(by host: String, known: () -> Set<String>) -> String? {
        let host = host.hasSuffix(".") ? String(host.dropLast()) : host
        guard host.contains("."), !host.allSatisfy({ $0.isNumber || $0 == "." }), !host.contains(":") else { return nil }
        let own = domain(host), label = readable(String(own.prefix { $0 != "." }))
        if names[own] != nil { return nil }
        let mine = known().map(domain)
        if mine.contains(own) { return nil }
        let bone = skeleton(label)
        for real in names.keys.sorted() + Set(mine).subtracting(names.keys).sorted() {
            let brand = readable(String(real.prefix { $0 != "." })), wellKnown = names[real] != nil
            guard brand.count >= 5 || wellKnown else { continue }
            // The very same name under another ending is most often the same company.
            if label == brand { if inside(host, own, real) { return real }; continue }
            if honest.contains(label) { continue }
            if bone == skeleton(brand) { return real }
            if wellKnown, brand.count >= 8, brand != "telegram", oneSlip(label, brand) { return real }
            let words = label.split(separator: "-").map(String.init)
            if wellKnown, words.count > 1, words.contains(where: { skeleton($0) == skeleton(brand) }), words.contains(where: bait.contains) { return real }
            if inside(host, own, real) { return real }
        }
        return nil
    }

    // steamcommunity.com.trade.example: the real name stands in front of somebody else's.
    private static func inside(_ host: String, _ own: String, _ real: String) -> Bool {
        host.count > own.count + 1 && ("." + host.dropLast(own.count + 1) + ".").contains("." + real + ".")
    }

    // What the eye takes it for.
    static func skeleton(_ text: String) -> String {
        var out = ""
        for c in text.lowercased() { out.append(twins[c] ?? c) }
        for (a, b) in [("rn", "m"), ("vv", "w"), ("0", "o"), ("1", "l"), ("i", "l"), ("5", "s"), ("3", "e")] { out = out.replacingOccurrences(of: a, with: b) }
        return out
    }
    private static let twins: [Character: Character] = ["а": "a", "е": "e", "о": "o", "р": "p", "с": "c", "у": "y", "х": "x", "і": "i", "ї": "i", "ј": "j", "ѕ": "s", "ԁ": "d", "ɡ": "g", "һ": "h", "к": "k", "м": "m", "т": "t", "в": "b", "н": "h", "ո": "n", "ս": "u", "ӏ": "l", "ı": "i", "α": "a", "ο": "o", "ρ": "p", "ν": "v", "τ": "t", "é": "e", "è": "e", "ė": "e", "ē": "e", "á": "a", "à": "a", "ä": "a", "ā": "a", "ö": "o", "ó": "o", "ō": "o", "ü": "u", "ú": "u", "í": "i", "ì": "i", "ī": "i", "ñ": "n", "ń": "n", "ś": "s", "ş": "s", "ç": "c", "ć": "c", "ł": "l", "ţ": "t", "ť": "t", "ḿ": "m", "ṃ": "m"]

    // One letter lost, added, changed, or two that traded places.
    static func oneSlip(_ a: String, _ b: String) -> Bool {
        let x = Array(a), y = Array(b)
        guard abs(x.count - y.count) <= 1, a != b else { return false }
        var i = 0
        while i < x.count, i < y.count, x[i] == y[i] { i += 1 }
        if x.count == y.count {
            if x[(i + 1)...].elementsEqual(y[(i + 1)...]) { return true }
            return i + 1 < x.count && x[i] == y[i + 1] && x[i + 1] == y[i] && x[(i + 2)...].elementsEqual(y[(i + 2)...])
        }
        let (long, short) = x.count > y.count ? (x, y) : (y, x)
        return long[(i + 1)...].elementsEqual(short[i...])
    }

    // xn--… back into the letters it stands for (RFC 3492).
    static func readable(_ label: String) -> String {
        guard label.hasPrefix("xn--") else { return label }
        let body = label.dropFirst(4)
        var out: [UInt32] = [], tail = Substring(body)
        if let dash = body.lastIndex(of: "-") { out = body[..<dash].unicodeScalars.map(\.value); tail = body[body.index(after: dash)...] }
        var n = 128, i = 0, bias = 72, first = true
        var digits = tail.unicodeScalars.makeIterator()
        while let head = digits.next() {
            let before = i
            var weight = 1, k = 36, next: Unicode.Scalar? = head
            while true {
                guard let c = next?.value else { return label }
                let digit: Int
                switch c { case 97...122: digit = Int(c) - 97; case 48...57: digit = Int(c) - 22; default: return label }
                guard digit <= (Int(Int32.max) - i) / weight else { return label }
                i += digit * weight
                let t = k <= bias ? 1 : k >= bias + 26 ? 26 : k - bias
                if digit < t { break }
                weight *= 36 - t
                guard weight < Int(Int32.max) else { return label }
                k += 36
                next = digits.next()
            }
            let size = out.count + 1
            var delta = first ? (i - before) / 700 : (i - before) / 2
            delta += delta / size
            var step = 0
            while delta > 455 { delta /= 35; step += 36 }
            bias = step + 36 * delta / (delta + 38)
            first = false
            n += i / size
            i %= size
            guard Unicode.Scalar(UInt32(n)) != nil else { return label }
            out.insert(UInt32(n), at: i)
            i += 1
        }
        return String(String.UnicodeScalarView(out.compactMap(Unicode.Scalar.init)))
    }
}

#if canImport(AppKit)
extension AshaLookalike {
    enum Choice { case leave, real, anyway }
    @MainActor private static var trusted = Set<String>()
    @MainActor static func trust(_ host: String) { trusted.insert(host) }
    @MainActor static func isTrusted(_ host: String) -> Bool { trusted.contains(host) }

    @MainActor static func warn(_ host: String, _ real: String, over window: NSWindow?, done: @escaping (Choice) -> Void) {
        guard let window else { done(.leave); return }
        let alert = NSAlert()
        alert.alertStyle = .critical
        if let pigeon = AshaPigeonPicture.stern { alert.icon = pigeon }
        alert.messageText = ashaText("This is not %@.", names[real] ?? real)
        alert.informativeText = ashaText("The address is %@. The real one is %@. Names like this are made to steal passwords, so the pigeon isn't letting you in.", readableHost(host), real)
        alert.addButton(withTitle: ashaText("Take Me Away"))
        alert.addButton(withTitle: ashaText("Open the Real One"))
        alert.addButton(withTitle: ashaText("Open Anyway")).hasDestructiveAction = true
        alert.beginSheetModal(for: window) { answer in
            done(answer == .alertSecondButtonReturn ? .real : answer == .alertThirdButtonReturn ? .anyway : .leave)
        }
    }
    private static func readableHost(_ host: String) -> String {
        let shown = host.split(separator: ".").map { readable(String($0)) }.joined(separator: ".")
        return shown == host ? host : shown + " (" + host + ")"
    }
}

// The pigeon as he is drawn on the site, for windows of his own.
enum AshaPigeonPicture {
    static let stern = image(drink: false)
    static let calm = image(drink: true)
    private static func image(drink: Bool) -> NSImage? {
        let line = "fill='none' stroke='#111' stroke-width='5' stroke-linecap='round' stroke-linejoin='round'"
        let glass = "<path d='M262 118H312L304 176H270Z' fill='#ffb1a6' stroke='#111' stroke-width='4' stroke-linejoin='round'/><path \(line) d='M288 118 304 78 322 74'/><circle cx='264' cy='114' r='12' fill='#ffd24a' stroke='#111' stroke-width='4'/><path d='M226 218C244 204 258 192 270 172' fill='none' stroke='#6d7681' stroke-width='13' stroke-linecap='round'/>"
        let svg = "<svg xmlns='http://www.w3.org/2000/svg' viewBox='70 10 360 340' width='360' height='340'><path d='M136 170C168 262 262 300 372 278L430 292 384 252C360 214 300 200 262 206 226 176 200 160 176 128Z' fill='#8f98a3' stroke='#111' stroke-width='5' stroke-linejoin='round'/><path d='M214 210C246 238 300 262 352 262 330 226 270 206 214 210Z' fill='#6d7681' stroke='#111' stroke-width='4'/><path d='M250 272 246 322 226 332M246 322 266 332M290 280 290 326 270 334M290 326 310 334' fill='none' stroke='#ff7f6e' stroke-width='7' stroke-linecap='round' stroke-linejoin='round'/><path d='M128 176C110 120 122 72 168 70 210 68 226 104 214 134 208 152 196 168 190 184Z' fill='#59636f' stroke='#111' stroke-width='5'/><path d='M134 158C150 172 176 176 196 166L190 186C170 192 148 190 130 178Z' fill='#5fae8f'/><path d='M214 108 254 122 212 130Z' fill='#f0a23c' stroke='#111' stroke-width='4' stroke-linejoin='round'/><path d='M160 94H222L216 114C212 124 196 124 192 112H186C182 124 166 124 162 112Z' fill='#111'/><path d='M170 100 176 108M200 100 206 108' fill='none' stroke='#fff' stroke-width='3' stroke-linecap='round'/><path d='M140 108C132 60 190 40 206 74' fill='none' stroke='#111' stroke-width='7' stroke-linecap='round'/><rect x='126' y='98' width='22' height='34' rx='10' fill='#ff3b3b' stroke='#111' stroke-width='4'/>\(drink ? glass : "")</svg>"
        return NSImage(data: Data(svg.utf8))
    }
}
#endif
