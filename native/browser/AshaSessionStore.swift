import Foundation

struct AshaTabFolder: Codable, Equatable {
    var id: UUID
    var name: String
    var collapsed: Bool
}

enum AshaTabRow: Equatable {
    case folder(AshaTabFolder, count: Int)
    case tab(UUID, nested: Bool)
}

// The tab list keeps a folder's members next to each other, so its order is also
// the order on screen and the order Command-1 to 9 count in.
func ashaTabRows(_ tabs: [(id: UUID, folder: UUID?)], folders: [AshaTabFolder]) -> [AshaTabRow] {
    var rows: [AshaTabRow] = []
    var shown = Set<UUID>()
    for tab in tabs {
        guard let id = tab.folder, let folder = folders.first(where: { $0.id == id }) else {
            rows.append(.tab(tab.id, nested: false))
            continue
        }
        guard shown.insert(id).inserted else { continue }
        let members = tabs.filter { $0.folder == id }
        rows.append(.folder(folder, count: members.count))
        if !folder.collapsed { rows += members.map { .tab($0.id, nested: true) } }
    }
    return rows
}

// Where a tab goes when it enters or leaves a folder: after the folder's last member.
func ashaTabOrder(_ tabs: [(id: UUID, folder: UUID?)], moving id: UUID, to folder: UUID?) -> [UUID] {
    guard let source = tabs.first(where: { $0.id == id }) else { return tabs.map(\.id) }
    let group = folder ?? source.folder
    var order = tabs.filter { $0.id != id }
    guard let group, let last = order.lastIndex(where: { $0.folder == group }) else {
        if folder == nil { return tabs.map(\.id) }
        return tabs.map(\.id)
    }
    order.insert(source, at: last + 1)
    return order.map(\.id)
}

struct AshaSavedTab: Codable, Equatable {
    var id: UUID
    var url: String
    var title: String
    var folder: UUID?
    var icon: String?
}

// A space's own tabs. The one in front keeps none here: its tabs are the window's.
struct AshaSavedSpace: Codable, Equatable {
    var id: UUID
    var name: String
    var icon: String
    var theme: String?
    var tabs: [AshaSavedTab]
    var folders: [AshaTabFolder]
    var activeTab: UUID?
}

struct AshaSavedWindow: Codable, Equatable {
    var tabs: [AshaSavedTab]
    var folders: [AshaTabFolder]
    var activeTab: UUID?
    var sidebarVisible: Bool
    var frame: [Double]?
    var spaces: [AshaSavedSpace]? = nil
    var space: UUID? = nil
}

// Open windows and tabs, on this Mac only. A tab's address is stored, not its page,
// so a restored tab costs nothing until it is opened.
final class AshaSessionStore {
    static let shared = AshaSessionStore(file: (ProcessInfo.processInfo.environment["ASHA_SUPPORT_DIR"].map { URL(fileURLWithPath: $0, isDirectory: true) } ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
        .appendingPathComponent("Asha Browser", isDirectory: true).resolvingSymlinksInPath())?
        .appendingPathComponent("session.json"))
    private static let enabledKey = "asha-browser-restore-tabs"
    private static let maximumTabsPerWindow = 500
    private static let maximumIconBytes = 64 * 1_024

    private let file: URL?
    private let defaults: UserDefaults
    private let saveDelay: TimeInterval
    private let writer = DispatchQueue(label: "app.asha.browser.session", qos: .utility)
    private var pending: [AshaSavedWindow]?
    private var saveScheduled = false
    private var lastWritten: Data?

    init(file: URL?, defaults: UserDefaults = .standard, saveDelay: TimeInterval = 1) {
        self.file = file
        self.defaults = defaults
        self.saveDelay = saveDelay
    }

    var restoresTabs: Bool {
        get { defaults.object(forKey: Self.enabledKey) as? Bool ?? true }
        set {
            defaults.set(newValue, forKey: Self.enabledKey)
            if !newValue { clear() }
        }
    }

    func load() -> [AshaSavedWindow] {
        guard restoresTabs, let file, let data = try? Data(contentsOf: file) else { return [] }
        guard let windows = try? JSONDecoder().decode([AshaSavedWindow].self, from: data) else {
            try? FileManager.default.moveItem(at: file, to: file.appendingPathExtension("unreadable"))
            return []
        }
        return windows.compactMap(Self.sanitized)
    }

    private static func sanitized(_ window: AshaSavedWindow) -> AshaSavedWindow? {
        var clean = window
        // Spaces count only when the window says which one is in front.
        if let spaces = window.spaces, spaces.count > 1, spaces.contains(where: { $0.id == window.space }) {
            clean.spaces = spaces.map { space in
                var kept = space
                let content = sanitized(AshaSavedWindow(tabs: space.tabs, folders: space.folders, activeTab: space.activeTab, sidebarVisible: true, frame: nil))
                kept.tabs = content?.tabs ?? []
                kept.folders = content?.folders ?? []
                kept.activeTab = content?.activeTab
                return kept
            }
        } else {
            clean.spaces = nil
            clean.space = nil
        }
        clean.tabs = Array(window.tabs.filter { URL(string: $0.url) != nil }.prefix(maximumTabsPerWindow))
        guard !clean.tabs.isEmpty else { return nil }
        let used = Set(clean.tabs.compactMap(\.folder))
        clean.folders = window.folders.filter { used.contains($0.id) }
        let known = Set(clean.folders.map(\.id))
        for index in clean.tabs.indices {
            if let folder = clean.tabs[index].folder, !known.contains(folder) { clean.tabs[index].folder = nil }
            if let icon = clean.tabs[index].icon, icon.utf8.count > maximumIconBytes || !icon.hasPrefix("data:image/png;base64,") { clean.tabs[index].icon = nil }
        }
        if !clean.tabs.contains(where: { $0.id == clean.activeTab }) { clean.activeTab = clean.tabs.last?.id }
        return clean
    }

    func save(_ windows: [AshaSavedWindow]) {
        guard restoresTabs, file != nil else { return }
        pending = windows
        guard !saveScheduled else { return }
        saveScheduled = true
        DispatchQueue.main.asyncAfter(deadline: .now() + saveDelay) { [weak self] in
            guard let self, self.saveScheduled else { return }
            self.flush(wait: false)
        }
    }

    func saveNow() { flush(wait: true) }

    private func flush(wait: Bool) {
        saveScheduled = false
        guard let windows = pending, let file, let data = try? JSONEncoder().encode(windows) else { return }
        pending = nil
        guard data != lastWritten else { return }
        lastWritten = data
        let work = {
            let manager = FileManager.default
            try? manager.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            guard (try? data.write(to: file, options: .atomic)) != nil else { return }
            try? manager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        }
        if wait { writer.sync(execute: work) } else { writer.async(execute: work) }
    }

    func clear() {
        pending = nil
        saveScheduled = false
        lastWritten = nil
        if let file { writer.async { try? FileManager.default.removeItem(at: file) } }
    }
}

// Where a tab dragged in the sidebar lands.
enum AshaTabDrop: Equatable {
    // Between rows: before the row at this index of ashaTabRows (count is the end).
    case insert(beforeRow: Int)
    // Onto another tab: they share a folder, a new one if the target has none.
    case onTab(UUID)
    // Onto a folder's heading: the tab joins it, at the end.
    case onFolder(UUID)
}

struct AshaTabDropResult: Equatable {
    var order: [UUID]
    // Tabs whose folder changes, to the folder they now belong to.
    var folders: [UUID: UUID?]
    var newFolder: AshaTabFolder?
}

// The order and folders after a drop, or nil when nothing would change.
// A folder's members stay next to each other, as ashaTabRows expects.
func ashaTabDropResult(_ tabs: [(id: UUID, folder: UUID?)], folders: [AshaTabFolder], moving id: UUID,
                       drop: AshaTabDrop, newFolder: AshaTabFolder) -> AshaTabDropResult? {
    guard let source = tabs.first(where: { $0.id == id }) else { return nil }
    let rest = tabs.filter { $0.id != id }
    func inserted(before anchor: UUID?) -> [UUID] {
        var order = rest.map(\.id)
        if let anchor, let index = order.firstIndex(of: anchor) { order.insert(id, at: index) } else { order.append(id) }
        return order
    }
    func inserted(after anchor: UUID) -> [UUID] {
        var order = rest.map(\.id)
        order.insert(id, at: (order.firstIndex(of: anchor) ?? order.count - 1) + 1)
        return order
    }
    func result(_ order: [UUID], folder: UUID?, extra: [UUID: UUID?] = [:], new: AshaTabFolder? = nil) -> AshaTabDropResult? {
        var changes = extra
        if source.folder != folder { changes[id] = .some(folder) }
        guard order != tabs.map(\.id) || !changes.isEmpty || new != nil else { return nil }
        return AshaTabDropResult(order: order, folders: changes, newFolder: new)
    }

    switch drop {
    case let .onFolder(folder):
        guard folders.contains(where: { $0.id == folder }) else { return nil }
        guard let last = rest.last(where: { $0.folder == folder }) else { return result(inserted(before: nil), folder: folder) }
        if source.folder == folder { return nil }
        return result(inserted(after: last.id), folder: folder)

    case let .onTab(target):
        guard target != id, let anchor = rest.first(where: { $0.id == target }) else { return nil }
        if let folder = anchor.folder {
            if source.folder == folder { return nil }
            return result(inserted(after: target), folder: folder)
        }
        return result(inserted(after: target), folder: newFolder.id, extra: [target: .some(newFolder.id)], new: newFolder)

    case let .insert(index):
        let rows = ashaTabRows(tabs, folders: folders)
        let index = max(0, min(index, rows.count))
        // A gap above a folder member, or right under an open folder's heading, is
        // inside that folder. The gap under a folder's last member is outside it:
        // that is how a tab leaves; onto the heading adds it at the end instead.
        var folder: UUID?
        if rows.indices.contains(index), case let .tab(tab, true) = rows[index] {
            folder = tabs.first { $0.id == tab }?.folder
        } else if index > 0, case let .folder(heading, _) = rows[index - 1], !heading.collapsed {
            folder = heading.id
        }
        // The first tab at or after the gap, other than the one moving.
        var anchor: UUID?
        for row in rows[index...] {
            switch row {
            case let .tab(tab, _) where tab != id: anchor = tab
            case let .folder(heading, _): anchor = rest.first { $0.folder == heading.id }?.id
            default: continue
            }
            if anchor != nil { break }
        }
        return result(inserted(before: anchor), folder: folder)
    }
}
