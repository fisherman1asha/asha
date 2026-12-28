import Foundation

@main struct SessionTests {
    static func main() {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let file = folder.appendingPathComponent("session.json")
        defer { try? FileManager.default.removeItem(at: folder) }
        let suite = "asha.session.tests." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        let a = UUID(), b = UUID(), c = UUID(), d = UUID(), work = UUID()
        let open = AshaTabFolder(id: work, name: "Работа", collapsed: false)
        let tabs: [(id: UUID, folder: UUID?)] = [(a, nil), (b, work), (c, work), (d, nil)]
        precondition(ashaTabRows(tabs, folders: [open]) == [.tab(a, nested: false), .folder(open, count: 2), .tab(b, nested: true), .tab(c, nested: true), .tab(d, nested: false)])
        var closed = open; closed.collapsed = true
        precondition(ashaTabRows(tabs, folders: [closed]) == [.tab(a, nested: false), .folder(closed, count: 2), .tab(d, nested: false)])
        precondition(ashaTabRows([(a, work)], folders: []) == [.tab(a, nested: false)], "a tab whose folder is gone stays visible")
        precondition(ashaTabOrder(tabs, moving: d, to: work) == [a, b, c, d])
        precondition(ashaTabOrder([(a, nil), (d, nil), (b, work), (c, work)], moving: a, to: work) == [d, b, c, a])
        precondition(ashaTabOrder(tabs, moving: b, to: nil) == [a, c, b, d], "a tab leaves past its old folder")
        precondition(ashaTabOrder(tabs, moving: a, to: nil) == [a, b, c, d])

        let store = AshaSessionStore(file: file, defaults: defaults, saveDelay: 60)
        precondition(store.restoresTabs && store.load().isEmpty)
        let window = AshaSavedWindow(tabs: [
            AshaSavedTab(id: a, url: "https://example.com/", title: "Пример", folder: work, icon: "data:image/png;base64,AAAA"),
            AshaSavedTab(id: b, url: "asha://home", title: "Новая вкладка", folder: nil, icon: nil)
        ], folders: [closed], activeTab: b, sidebarVisible: false, frame: [10, 20, 800, 600])
        store.save([window])
        precondition(store.load().isEmpty, "saving is delayed")
        store.saveNow()
        precondition(store.load() == [window])
        let attributes = try! FileManager.default.attributesOfItem(atPath: file.path)
        precondition((attributes[.posixPermissions] as! NSNumber).intValue == 0o600)

        var odd = window
        odd.tabs[0].icon = "https://tracker.example/x.png"
        odd.tabs[0].folder = UUID()
        odd.activeTab = UUID()
        odd.folders = [closed]
        store.save([odd, AshaSavedWindow(tabs: [], folders: [], activeTab: nil, sidebarVisible: true, frame: nil)])
        store.saveNow()
        let clean = store.load()
        precondition(clean.count == 1 && clean[0].tabs[0].icon == nil && clean[0].tabs[0].folder == nil)
        precondition(clean[0].folders.isEmpty && clean[0].activeTab == b)

        // Spaces: each keeps its own tabs, and a file from before them still opens.
        let home = AshaSavedSpace(id: UUID(), name: "Главное", icon: "house", theme: "fisherman", tabs: [], folders: [], activeTab: nil)
        let school = AshaSavedSpace(id: UUID(), name: "Школа", icon: "graduationcap", theme: nil, tabs: [AshaSavedTab(id: c, url: "https://example.org/", title: "C", folder: UUID(), icon: nil)], folders: [], activeTab: UUID())
        var spaced = window
        spaced.spaces = [home, school]; spaced.space = home.id
        store.save([spaced]); store.saveNow()
        let back = store.load()
        precondition(back.count == 1 && back[0].tabs == window.tabs && back[0].space == home.id && back[0].spaces?.count == 2)
        precondition(back[0].spaces?[1].tabs.first?.folder == nil && back[0].spaces?[1].activeTab == c && back[0].spaces?[0] == home)
        spaced.space = UUID()
        store.save([spaced]); store.saveNow()
        precondition(store.load() == [window], "spaces without a front one are dropped, the tabs stay")
        let old = try! JSONSerialization.data(withJSONObject: [["tabs": [["id": a.uuidString, "url": "https://example.com/", "title": "A"]], "folders": [], "sidebarVisible": true]])
        precondition(try! JSONDecoder().decode([AshaSavedWindow].self, from: old)[0].spaces == nil)

        store.restoresTabs = false
        store.saveNow()
        Thread.sleep(forTimeInterval: 0.2)
        precondition(!FileManager.default.fileExists(atPath: file.path), "turning restore off removes the saved session")
        store.save([window])
        store.saveNow()
        precondition(!FileManager.default.fileExists(atPath: file.path))
        store.restoresTabs = true

        try! FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try! Data("не json".utf8).write(to: file)
        precondition(store.load().isEmpty && FileManager.default.fileExists(atPath: file.path + ".unreadable"))
        print("Session: folders, ordering, persistence, cleanup and damage OK")
    }
}
