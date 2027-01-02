import AppKit

// "Asha Clean": a second Asha for filming and screenshots. It is the same program under
// another identifier (see clean.sh), so macOS keeps its cookies, site data and settings
// apart from the real one's, and everything else goes to a folder of its own.
//
// Each launch starts empty: no history, tabs, bookmarks, chats or sign-ins. Only its
// settings stay, so the look chosen for the camera is there next time. The passwords,
// API keys and iPhone pairing of the real Asha are in the shared keychain; the three
// files that read it look at the identifier themselves and stay out.
enum AshaClean {
    static let identifier = "app.asha.browser.clean"
    static var isOn: Bool { Bundle.main.bundleIdentifier == identifier }

    // First thing in main, before any store opens its files.
    static func prepare() {
        guard isOn else { return }
        let library = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask)[0]
        let folder = library.appendingPathComponent("Application Support/Asha Clean", isDirectory: true)
        let downloads = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask)[0]
        setenv("ASHA_SUPPORT_DIR", folder.path, 1)
        setenv("ASHA_DOWNLOADS_DIR", downloads.path, 1)
        setenv("ASHA_AGENT_PORT", "47829", 1)
        // Without its own folder it would open the real one's. Better not to start.
        guard ProcessInfo.processInfo.environment["ASHA_SUPPORT_DIR"] == folder.path else {
            fputs("Asha Clean: no folder of its own\n", stderr)
            exit(1)
        }
        // Nothing to bring over from Apsa either.
        UserDefaults.standard.set(true, forKey: AshaMigration.doneKey)
        guard NSRunningApplication.runningApplications(withBundleIdentifier: identifier).filter({ $0.processIdentifier != getpid() }).isEmpty else { return }
        erase(library: library)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    // Only paths with the clean name in them.
    static func erase(library: URL) {
        for path in ["Application Support/Asha Clean", "WebKit/\(identifier)", "Caches/\(identifier)", "HTTPStorages/\(identifier)",
                     "HTTPStorages/\(identifier).binarycookies", "Cookies/\(identifier).binarycookies", "Saved Application State/\(identifier).savedState"] {
            try? FileManager.default.removeItem(at: library.appendingPathComponent(path))
        }
    }
}
