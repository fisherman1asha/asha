import Foundation

// Run: swiftc -parse-as-library MigrationTests.swift AshaMigration.swift AshaPasswordStore.swift -o /tmp/migrate && /tmp/migrate
@main struct MigrationTests {
    static func main() {
        let manager = FileManager.default
        let oldDomain = "asha.migration.test.old.\(UUID().uuidString)", newDomain = "asha.migration.test.new.\(UUID().uuidString)"
        let old = UserDefaults(suiteName: oldDomain)!, fresh = UserDefaults(suiteName: newDomain)!
        defer { old.removePersistentDomain(forName: oldDomain); fresh.removePersistentDomain(forName: newDomain) }
        old.set("fisherman", forKey: "apsa-browser-theme")
        old.set(["apsa.autocorrection": true, "webkit.Foo": false], forKey: "apsa-browser-flags")
        old.set(["flag:apsa.autocorrection", "menu:File/New Tab"], forKey: "apsa-browser-recent-commands")
        old.set(1.46, forKey: "apsa-browser-page-zoom")
        old.set(true, forKey: "NSFullScreenMenuItemEverywhere")
        fresh.set("gamer", forKey: "asha-browser-page-zoom-unrelated")
        fresh.set("nature", forKey: "asha-browser-theme-kept")
        old.synchronize()

        AshaMigration.migrateSettings(fresh, from: oldDomain)
        precondition(fresh.string(forKey: "asha-browser-theme") == "fisherman")
        precondition(fresh.double(forKey: "asha-browser-page-zoom") == 1.46)
        precondition((fresh.dictionary(forKey: "asha-browser-flags") as? [String: Bool]) == ["asha.autocorrection": true, "webkit.Foo": false], "keys inside values renamed")
        precondition(fresh.stringArray(forKey: "asha-browser-recent-commands") == ["flag:asha.autocorrection", "menu:File/New Tab"])
        precondition(fresh.object(forKey: "NSFullScreenMenuItemEverywhere") == nil, "system keys stay behind")
        fresh.set("mine", forKey: "asha-browser-theme")
        AshaMigration.migrateSettings(fresh, from: oldDomain)
        precondition(fresh.string(forKey: "asha-browser-theme") == "mine", "settings already made in Asha win")

        // Folders move, and never over ones Asha already has.
        let library = manager.temporaryDirectory.appendingPathComponent("asha-migration-\(UUID().uuidString)")
        defer { try? manager.removeItem(at: library) }
        func put(_ path: String, _ text: String) {
            let url = library.appendingPathComponent(path)
            try! manager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try! text.write(to: url, atomically: true, encoding: .utf8)
        }
        put("Application Support/Apsa Browser/history.json", "[old history]")
        put("WebKit/app.apsa.browser/WebsiteData/LocalStorage/x", "site data")
        put("HTTPStorages/app.apsa.browser/httpstorages.sqlite", "storage")
        put("HTTPStorages/app.apsa.browser.binarycookies", "cookies")
        put("WebKit/app.asha.test/keep", "already here")
        AshaMigration.migrateFolders(library: library, newIdentifier: "app.asha.test")
        func read(_ path: String) -> String? { try? String(contentsOf: library.appendingPathComponent(path), encoding: .utf8) }
        precondition(read("Application Support/Asha Browser/history.json") == "[old history]")
        precondition(read("HTTPStorages/app.asha.test.binarycookies") == "cookies" && read("HTTPStorages/app.asha.test/httpstorages.sqlite") == "storage", "cookies come along")
        precondition(!manager.fileExists(atPath: library.appendingPathComponent("Application Support/Apsa Browser").path), "moved, not copied")
        precondition(read("WebKit/app.asha.test/keep") == "already here" && read("WebKit/app.apsa.browser/WebsiteData/LocalStorage/x") == "site data", "nothing moved over existing data")

        // Running twice does nothing the second time.
        let flags = UserDefaults(suiteName: newDomain + ".done")!
        defer { flags.removePersistentDomain(forName: newDomain + ".done") }
        AshaMigration.run(defaults: flags, library: library, newIdentifier: "app.asha.test")
        precondition(flags.bool(forKey: AshaMigration.doneKey))
        print("MigrationTests passed")
    }
}
