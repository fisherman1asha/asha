import Foundation

// Asha Control: what a person changed on sites, taught Asha to do, and named.
// One file, Control.json, in the User Folder. Rules never hold a page's HTML,
// passwords or cookies: only what the changed thing is.

struct AshaControlPlace: Codable, Equatable {
    var x: Double, y: Double, viewportWidth: Double, viewportHeight: Double
}

// What a thing on a page is, for finding it again after the site has changed.
struct AshaControlThing: Codable, Equatable {
    var tag: String
    var selector: String
    var selectors: [String]?
    var id: String?
    var classes: [String]
    var text: String?
    var ariaLabel: String?
    var role: String?
    var hrefPath: String?
    var link: String?
    var ancestry: [String]?
    var matchAll: Bool?
    var visualAnchor: AshaControlPlace?

    var isValid: Bool {
        func fits(_ text: String?, _ size: Int) -> Bool { (text?.utf8.count ?? 0) <= size }
        return !tag.isEmpty && fits(tag, 64) && !selector.isEmpty && fits(selector, 4096)
            && (selectors?.count ?? 0) <= 12 && (selectors ?? []).allSatisfy { fits($0, 4096) }
            && classes.count <= 16 && classes.allSatisfy { fits($0, 256) }
            && fits(id, 2000) && fits(text, 2000) && fits(ariaLabel, 2000) && fits(role, 400) && fits(hrefPath, 4096) && fits(link, 4096)
            && (ancestry?.count ?? 0) <= 8 && (ancestry ?? []).allSatisfy { fits($0, 800) }
    }
}

struct AshaControlOptions: Codable, Equatable {
    var x: Double?
    var y: Double?
    var width: String?
    var height: String?
    var styles: [String: String]?
    var text: String?
    var representation: String?
    var playbackRate: Double?

    var isValid: Bool {
        for number in [x, y] { if let number, !number.isFinite || abs(number) > 100_000 { return false } }
        for size in [width, height] { if let size, size.isEmpty || size.utf8.count > 100 { return false } }
        guard (styles?.count ?? 0) <= 64, (text?.utf8.count ?? 0) <= 8000 else { return false }
        for (name, value) in styles ?? [:] {
            guard name.range(of: #"^(--)?[a-zA-Z][a-zA-Z0-9-]{0,80}$"#, options: .regularExpression) != nil, value.utf8.count <= 1024,
                  // A style must not reach out to another server.
                  value.range(of: #"url\s*\(|expression\s*\(|javascript:|image-set|@import"#, options: [.regularExpression, .caseInsensitive]) == nil else { return false }
        }
        if let playbackRate { return playbackRate.isFinite && (0.1...16).contains(playbackRate) }
        return true
    }
}

struct AshaControlTrigger: Codable, Equatable {
    static let kinds: Set<String> = ["click", "hover", "focus", "routeChange", "elementAppears", "elementChanges"]
    var kind: String
    var identity: AshaControlThing?
    var waitMilliseconds = 10_000
    var isValid: Bool { Self.kinds.contains(kind) && (kind == "routeChange" ? identity == nil : identity?.isValid == true) }
}

// Where a rule holds.
enum AshaControlScope: String, Codable, CaseIterable {
    case page, site, domain, everywhere

    static func address(_ url: URL) -> String? {
        guard ["http", "https"].contains(url.scheme?.lowercased() ?? ""), var parts = URLComponents(url: url, resolvingAgainstBaseURL: true) else { return nil }
        parts.fragment = nil
        return parts.url?.absoluteString
    }

    // example.com of news.example.com, and example.co.uk of news.example.co.uk.
    static func domain(_ host: String) -> String? {
        let host = host.lowercased(), labels = host.split(separator: ".")
        guard labels.count >= 2, !host.contains(":"), !labels.allSatisfy({ Int($0) != nil }) else { return nil }
        let shared: Set<Substring> = ["co", "com", "net", "org", "gov", "edu", "ac", "in"]
        let count = labels.count > 2 && labels.last!.count == 2 && shared.contains(labels[labels.count - 2]) ? 3 : 2
        return labels.suffix(count).joined(separator: ".")
    }

    func value(for url: URL) -> String? {
        switch self {
        case .page: return Self.address(url)
        case .site: return Self.address(url) == nil ? nil : url.host?.lowercased()
        case .domain: return Self.address(url) == nil ? nil : url.host.flatMap(Self.domain)
        case .everywhere: return Self.address(url) == nil ? nil : "*"
        }
    }

    func holds(_ value: String, at url: URL) -> Bool {
        guard let address = Self.address(url), let host = url.host?.lowercased() else { return false }
        switch self {
        case .page: return address == value
        case .site, .domain: return host == value || host.hasSuffix("." + value)
        case .everywhere: return true
        }
    }
}

struct AshaControlRule: Codable, Equatable {
    static let kinds: Set<String> = ["clear", "remove", "hide", "show", "move", "resize", "style", "replace", "create", "text", "playbackRate", "runAction"]
    var id = UUID().uuidString
    var created = Date()
    var kind: String
    var label: String
    var scope: AshaControlScope
    var value: String
    var identity: AshaControlThing
    var options: AshaControlOptions?
    var interaction: AshaControlTrigger?
    var enabled = true

    var isValid: Bool {
        guard Self.kinds.contains(kind), identity.isValid, options?.isValid != false, interaction?.isValid != false, value.utf8.count <= 8192, label.utf8.count <= 1000 else { return false }
        switch kind {
        case "move": return options?.x != nil && options?.y != nil
        case "resize": return options?.width != nil || options?.height != nil
        case "style": return options?.styles?.isEmpty == false
        case "create": return ["button", "text"].contains(options?.representation ?? "") && options?.text?.isEmpty == false
        case "text": return options?.text != nil
        case "playbackRate": return options?.playbackRate != nil
        case "runAction": return interaction != nil && options?.text?.isEmpty == false
        default: return true
        }
    }
    func holds(at url: URL) -> Bool { scope.holds(value, at: url) }
}

struct AshaControlStep: Codable, Equatable {
    static let acts: Set<String> = ["click", "type", "choose", "enter", "open", "you"]
    var act: String
    var label: String?
    var value: String?
    var identity: AshaControlThing?
    var url: String?

    var isValid: Bool {
        guard Self.acts.contains(act), (value?.utf8.count ?? 0) <= 32_000, (label?.utf8.count ?? 0) <= 1000 else { return false }
        switch act {
        case "open": return url.flatMap(URL.init(string:)).flatMap(AshaControlScope.address) != nil
        case "you": return true
        default: return identity?.isValid == true
        }
    }
}

struct AshaControlTask: Codable, Equatable {
    var id = UUID().uuidString
    var name: String
    var start: String
    var steps: [AshaControlStep]
}

struct AshaControlTag: Codable, Equatable {
    var name: String
    var label: String
    var scope: AshaControlScope
    var value: String
    var identity: AshaControlThing

    static func clean(_ name: String) -> String? {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return name.range(of: #"^\p{L}[\p{L}\p{N}._-]{0,63}$"#, options: .regularExpression) == nil ? nil : name
    }
}

final class AshaControlStore {
    struct Book: Codable, Equatable {
        var version = 1
        var rules: [AshaControlRule] = []
        var tasks: [AshaControlTask] = []
        var tags: [AshaControlTag] = []
        // Sites shown in Asha's own view, and the tables that say what is where on them. Not there in older files.
        var views: [String]?
        var translators: [String: AshaTranslator]?
    }
    static func site(_ url: URL) -> String { let host = url.host?.lowercased() ?? ""; return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host }
    func isViewed(_ url: URL) -> Bool { book.views?.contains(Self.site(url)) ?? false }
    func translator(for url: URL) -> AshaTranslator? {
        let known = AshaTranslator.known[Self.site(url)]
        guard var own = book.translators?[Self.site(url)] else { return known }
        own.battle = known?.battle
        own.name = own.name ?? known?.name
        return own
    }
    private(set) var book = Book()
    let file: URL
    private(set) var trouble: String?

    init(file: URL) {
        self.file = file
        guard let data = try? Data(contentsOf: file) else { return }
        if let read = try? JSONDecoder().decode(Book.self, from: data), read.version == 1 {
            book = read
            book.rules.removeAll { !$0.isValid }
            book.tasks.removeAll { !$0.steps.allSatisfy(\.isValid) }
        } else {
            // Not lost: put aside, and a new one is begun.
            let aside = file.deletingPathExtension().appendingPathExtension("broken-\(Int(Date().timeIntervalSince1970)).json")
            try? FileManager.default.moveItem(at: file, to: aside)
            trouble = aside.lastPathComponent
        }
    }

    // All or nothing: when it can't be written, nothing has changed.
    @discardableResult
    func change(_ edit: (inout Book) -> Void) -> Bool {
        var next = book
        edit(&next)
        guard next.rules.count <= 5000, next.rules.allSatisfy(\.isValid), next.tasks.count <= 1000, next.tasks.allSatisfy({ $0.steps.allSatisfy(\.isValid) }) else { return false }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        do {
            try encoder.encode(next).write(to: file, options: .atomic)
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        } catch { return false }
        book = next
        return true
    }

    func rules(at url: URL) -> [AshaControlRule] { book.rules.filter { $0.enabled && $0.holds(at: url) } }
    // Also the other pages of the site: going between them may not load anything.
    func touches(_ url: URL) -> Bool {
        guard let host = url.host?.lowercased() else { return false }
        return book.rules.contains { rule in
            rule.enabled && (rule.scope == .page ? URL(string: rule.value)?.host?.lowercased() == host : rule.holds(at: url))
        }
    }

    // Undo turns off the newest that works here; redo turns the newest of the turned off back on.
    func canUndo(at url: URL) -> Bool { book.rules.contains { $0.enabled && $0.holds(at: url) } }
    func canRedo(at url: URL) -> Bool { undone.contains { id in book.rules.contains { $0.id == id && !$0.enabled && $0.holds(at: url) } } }
    private var undone: [String] = []
    @discardableResult
    func undo(at url: URL) -> Bool {
        guard let index = book.rules.lastIndex(where: { $0.enabled && $0.holds(at: url) }), change({ $0.rules[index].enabled = false }) else { return false }
        undone.append(book.rules[index].id)
        return true
    }
    @discardableResult
    func redo(at url: URL) -> Bool {
        guard let last = undone.lastIndex(where: { id in book.rules.contains { $0.id == id && !$0.enabled && $0.holds(at: url) } }) else { return false }
        let id = undone.remove(at: last)
        return change { book in for i in book.rules.indices where book.rules[i].id == id { book.rules[i].enabled = true } }
    }
    func tag(_ name: String, at url: URL) -> AshaControlTag? {
        let order: [AshaControlScope] = [.page, .site, .domain, .everywhere]
        return book.tags.filter { $0.name == name && $0.scope.holds($0.value, at: url) }.min { order.firstIndex(of: $0.scope)! < order.firstIndex(of: $1.scope)! }
    }
}

// What is where on a site, for Asha's own view of it. A table of selectors, never code, so
// one person's can be given to everyone. "h1" takes the words, "a@href" an attribute.
struct AshaTranslator: Codable, Equatable {
    // One place or several, tried in turn.
    struct Spot: Codable, Equatable {
        var ways: [String]
        init(_ ways: String...) { self.ways = ways }
        init(from decoder: Decoder) throws {
            let box = try decoder.singleValueContainer()
            if let one = try? box.decode(String.self) { ways = [one] } else { ways = try box.decode([String].self) }
        }
        func encode(to encoder: Encoder) throws { var box = encoder.singleValueContainer(); try box.encode(ways) }
        var isValid: Bool { ways.count <= 6 && ways.allSatisfy { $0.utf8.count <= 600 } }
    }
    // whole: what is written there is read here, not opened first.
    // picture: an address with {v} for what the link has as v, for pictures that load only when seen.
    struct Rows: Codable, Equatable { var item: String; var title: Spot; var link: Spot?; var image: Spot?; var picture: String?; var note: Spot?; var play: Spot?; var whole: Bool? }
    struct Link: Codable, Equatable { var label: String; var to: String }
    // What UBIVATOR fights on a site that works against the person: selectors to count, to hide
    // and to press. It presses buttons by itself, so only Asha's own translators have it.
    struct Battle: Codable, Equatable {
        var shorts: String?, suggestions: String?, ads: String?
        var adPlaying: String?, skip: String?, autoplay: String?, hide: String?, popup: String?
        // What is never there, also on the site as it was made; and marks taken out of its addresses.
        var clean: String?, marks: [String]?, hush: String?
        // The ad is over, but the site still holds the player.
        var adHeld: String?, antirick: Bool?, player: String?
        var turnFrom: String?, turnTo: String?
    }
    // box is what the site opens its comment field with, field and send are in it.
    struct Talk: Codable, Equatable { var item: String; var who: Spot?; var text: Spot; var box: String?, holder: String?, field: String?, send: String? }
    struct Page: Codable, Equatable {
        var match: String?
        var kind: String
        var title: Spot?, author: Spot?, date: Spot?, body: Spot?, video: Spot?, search: Spot?, actions: Spot?
        var menu: String?
        var list: Rows?
        var comments: Talk?
        // The list waits behind a button; a list page is then a quiet start page.
        var tucked: Bool?
        var tabs: String?, expand: String?
    }
    var pages: [Page]
    var name: String?
    var links: [Link]?
    var searchURL: String?
    var battle: Battle?

    var trouble: String? {
        guard !pages.isEmpty, pages.count <= 20 else { return "pages must hold 1 to 20 kinds of page." }
        guard battle == nil else { return "battle is Asha's own; leave it out." }
        func here(_ path: String) -> Bool { path.hasPrefix("/") && !path.hasPrefix("//") && path.utf8.count <= 300 }
        guard (links ?? []).count <= 10, (links ?? []).allSatisfy({ here($0.to) && !$0.label.isEmpty && $0.label.count <= 40 }), searchURL.map({ here($0) && $0.contains("{}") }) ?? true, (name ?? "").count <= 40 else { return "links and searchURL are paths on this site, beginning with /, and searchURL has {} for the words." }
        guard pages.allSatisfy({ $0.expand == nil && $0.comments?.box == nil && $0.comments?.holder == nil && $0.comments?.field == nil && $0.comments?.send == nil }) else { return "expand and the comment field are Asha's own; leave them out." }
        guard pages.allSatisfy({ $0.list?.picture.map { $0.hasPrefix("https://") && $0.utf8.count <= 300 } ?? true }) else { return "picture must begin with https://." }
        for (i, page) in pages.enumerated() {
            guard ["article", "list", "video"].contains(page.kind) else { return "pages[\(i)].kind must be article, list or video." }
            if page.kind == "list", page.list == nil { return "pages[\(i)] is a list, so it needs list with item and title." }
            if page.kind == "article", page.body == nil { return "pages[\(i)] is an article, so it needs body." }
            let spots = [page.title, page.author, page.date, page.body, page.video, page.search, page.actions, page.list?.title, page.list?.link, page.list?.image, page.list?.note, page.list?.play, page.comments?.who, page.comments?.text]
            guard spots.allSatisfy({ $0?.isValid ?? true }), [page.match, page.menu, page.list?.item, page.comments?.item, page.tabs].allSatisfy({ ($0?.utf8.count ?? 0) <= 600 }) else { return "A selector in pages[\(i)] is too long." }
        }
        return nil
    }

    // Written by hand; where one no longer fits, Asha guesses.
    static let known: [String: AshaTranslator] = [
        "soundcloud.com": AshaTranslator(pages: [
            Page(match: "*", kind: "list", title: Spot(".profileHeaderInfo__userName", ".fullHero__title .soundTitle__title", ".searchTitle__text"),
                 search: Spot(".headerSearch__input"), menu: ".header__navMenu a[href]",
                 list: Rows(item: ".soundList__item, .searchList__item, .trackList__item, .badgeList__item, .playableTile", title: Spot(".soundTitle__title", ".trackItem__trackTitle", ".playableTile__mainHeading", ".playableTile__heading"),
                            link: Spot(".soundTitle__title", ".trackItem__trackTitle", ".playableTile__mainHeading", ".playableTile__heading", "a[href]"), image: Spot(".image__full", ".sc-artwork"),
                            note: Spot(".soundTitle__username", ".trackItem__username", ".playableTile__usernameHeading"), play: Spot(".sc-button-play", ".playButton")))
        ]),
        "youtube.com": youtube
    ]

    // Read from the live site on 29 December 2026.
    private static let youtube: AshaTranslator = {
        func rows(_ item: String) -> Rows {
            Rows(item: item, title: Spot("a#video-title", "a.ytLockupMetadataViewModelTitle", "a#video-title-link", "#channel-title #text"), link: Spot("a#video-title", "a.ytLockupMetadataViewModelTitle", "a#video-title-link", "a#main-link"),
                 image: Spot("img"), picture: "https://i.ytimg.com/vi/{v}/mqdefault.jpg",
                 note: Spot("#channel-info ytd-channel-name #text", "#metadata-line", "yt-content-metadata-view-model", "yt-thumbnail-badge-view-model .ytBadgeShapeText", "ytd-thumbnail-overlay-time-status-renderer"))
        }
        let anything = "yt-lockup-view-model, ytd-video-renderer, ytd-grid-video-renderer, ytd-playlist-video-renderer"
        let posts = Rows(item: "ytd-backstage-post-thread-renderer", title: Spot("#content-text"), link: Spot("#published-time-text a"), image: Spot("#content-attachment img"),
                         note: Spot("#published-time-text"), whole: true)
        return AshaTranslator(pages: [
            Page(match: "/", kind: "list", list: rows("ytd-browse[page-subtype=home] yt-lockup-view-model"), tucked: true),
            Page(match: "/watch*", kind: "video", title: Spot("ytd-watch-metadata h1"), author: Spot("ytd-watch-metadata #owner ytd-channel-name #text"), date: Spot("ytd-watch-info-text #info"),
                 body: Spot("#description-inline-expander[is-expanded] #expanded", "#description-inline-expander #snippet-text"), video: Spot("#movie_player"),
                 actions: Spot("ytd-watch-metadata like-button-view-model button as 👍", "ytd-watch-metadata dislike-button-view-model button as 👎", "ytd-watch-metadata #subscribe-button button as 🔔"),
                 list: rows("ytd-watch-next-secondary-results-renderer yt-lockup-view-model"),
                 comments: Talk(item: "ytd-comment-thread-renderer", who: Spot("#author-thumbnail-button@aria-label"), text: Spot("#expander #content"), box: "ytd-comment-simplebox-renderer #placeholder-area", holder: "ytd-comment-simplebox-renderer", field: "#contenteditable-root", send: "#submit-button button"), tucked: true, expand: "#description-inline-expander #expand"),
            Page(match: "/results*", kind: "list", list: rows("ytd-item-section-renderer > #contents > ytd-video-renderer, ytd-item-section-renderer > #contents > yt-lockup-view-model, ytd-item-section-renderer > #contents > ytd-channel-renderer")),
            Page(match: "/@*/posts*", kind: "list", title: Spot("yt-page-header-view-model h1"), list: posts, tabs: "tp-yt-app-header yt-tab-shape:not([tab-title=Shorts])"),
            Page(match: "/@*/community*", kind: "list", title: Spot("yt-page-header-view-model h1"), list: posts, tabs: "tp-yt-app-header yt-tab-shape:not([tab-title=Shorts])"),
            Page(match: "/channel/*/posts*", kind: "list", title: Spot("yt-page-header-view-model h1"), list: posts, tabs: "tp-yt-app-header yt-tab-shape:not([tab-title=Shorts])"),
            Page(match: "/post/*", kind: "list", title: Spot("ytd-backstage-post-renderer #author-text"), list: posts,
                 comments: Talk(item: "ytd-comment-thread-renderer", who: Spot("#author-thumbnail-button@aria-label"), text: Spot("#expander #content"))),
            Page(match: "/@*", kind: "list", title: Spot("yt-page-header-view-model h1"), list: rows(anything), tabs: "tp-yt-app-header yt-tab-shape:not([tab-title=Shorts])"),
            Page(match: "/channel/*", kind: "list", title: Spot("yt-page-header-view-model h1"), list: rows(anything), tabs: "tp-yt-app-header yt-tab-shape:not([tab-title=Shorts])"),
            Page(match: "/feed/*", kind: "list", list: rows(anything)),
            Page(match: "/playlist*", kind: "list", title: Spot("yt-page-header-view-model h1"), list: rows(anything))
        ], name: "YouTube", links: [Link(label: "Subscriptions", to: "/feed/subscriptions"), Link(label: "History", to: "/feed/history"), Link(label: "Watch Later", to: "/playlist?list=WL"), Link(label: "Liked", to: "/playlist?list=LL")],
           searchURL: "/results?search_query={}",
           battle: Battle(shorts: "a[href^='/shorts/']:not([href='/shorts/'])", suggestions: "ytd-watch-next-secondary-results-renderer a.ytLockupViewModelContentImage, ytd-browse[page-subtype=home] a.ytLockupViewModelContentImage",
                          ads: "ytd-ad-slot-renderer, ytd-player-legacy-desktop-watch-ads-renderer", adPlaying: "#movie_player.ad-showing:has(.ytp-ad-player-overlay-layout, .ytp-ad-player-overlay)", skip: ".ytp-skip-ad-button, .ytp-ad-skip-button-modern, .ytp-ad-skip-button",
                          autoplay: ".ytp-autonav-toggle-button[aria-checked=true]",
                          hide: ".ytp-ce-element, .ytp-cards-teaser, .ytp-cards-button, .ytp-endscreen-content, .ytp-autonav-endscreen-countdown-overlay, .ytp-suggested-action, .ytp-pause-overlay, .ytp-fullscreen-grid, .ytp-ad-player-overlay-layout__player-card-container",
                          popup: "ytd-popup-container tp-yt-paper-dialog, ytd-popup-container tp-yt-iron-dropdown",
                          clean: "ytd-reel-shelf-renderer, ytd-rich-shelf-renderer[is-shorts], ytd-rich-section-renderer:has(a[href^='/shorts/']), grid-shelf-view-model:has(a[href^='/shorts/']), ytm-shorts-lockup-view-model-v2, ytd-rich-item-renderer:has(a[href^='/shorts/']), ytd-video-renderer:has(a[href^='/shorts/']), ytd-guide-entry-renderer:has(a[title='Shorts']), ytd-mini-guide-entry-renderer[aria-label='Shorts'], yt-tab-shape[tab-title='Shorts'], ytd-ad-slot-renderer, ytd-rich-item-renderer:has(ytd-ad-slot-renderer), #masthead-ad, ytd-player-legacy-desktop-watch-ads-renderer, ytd-companion-slot-renderer, ytd-engagement-panel-section-list-renderer:has(ytd-ads-engagement-panel-content-renderer), ytd-merch-shelf-renderer, ytd-mealbar-promo-renderer, yt-mealbar-promo-renderer, ytd-statement-banner-renderer, ytd-banner-promo-renderer, .ytp-ad-overlay-container",
                          marks: ["pp", "si"], hush: "#inline-preview-player video, ytd-video-preview video, #video-preview video", adHeld: "#movie_player.ad-showing", antirick: true, player: "#movie_player video", turnFrom: "/shorts/", turnTo: "/watch?v="))
    }()
}

// UBIVATOR's score, site by site: only numbers, never what was watched.
final class AshaBattleScore {
    static let kinds = ["rick", "shorts", "suggestions", "ads", "seconds", "autoplay"]
    private var book: [String: [String: Int]]
    private let file: URL
    init(file: URL) {
        self.file = file
        book = (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode([String: [String: Int]].self, from: $0) } ?? [:]
    }
    func score(_ site: String) -> [String: Int] { book[site] ?? [:] }
    func add(_ more: [String: Any], to site: String, now: Date = Date()) {
        var score = book[site] ?? ["since": Int(now.timeIntervalSince1970)]
        var changed = false
        for kind in Self.kinds { if let n = more[kind] as? Int, n > 0 { score[kind] = (score[kind] ?? 0) + min(n, 1000); changed = true } }
        guard changed else { return }
        book[site] = score
        let coder = JSONEncoder()
        coder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? coder.encode(book).write(to: file, options: .atomic)
    }
}
