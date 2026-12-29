import AppKit
import Security

// Starting over. The erasing happens on the next launch, before anything has opened
// its files: a running browser would write back what it still holds in memory.
//
// Asha's own records (history, tabs, bookmarks, chats, sign-ins) are deleted. What the
// user made or downloaded in the User Folder goes to the Trash, so a wrong click costs
// no one a document. Folders synced with the iPhone are links here; iCloud's copy stays.
enum AshaReset {
    static let pendingKey = "asha-erase-profile-pending"

    // Checks run with a folder of their own and share the real keychain and settings.
    static var isAllowed: Bool { ProcessInfo.processInfo.environment["ASHA_SUPPORT_DIR"] == nil }

    static func ask() {
        guard isAllowed else { NSSound.beep(); return }
        let alert = NSAlert()
        alert.alertStyle = .critical
        alert.messageText = ashaText("Erase everything and start over?")
        var details = ashaText("Asha will quit and open as on the first launch.\n\nDeleted for good: site sign-ins and cookies, saved passwords and API keys, history, bookmarks, open tabs and spaces, chats, settings.\n\nMoved to the Trash: downloads, documents, notes, scripts and the rest of the User Folder.")
        if AshaPhoneSync.isOn { details += "\n\n" + ashaText("The copy in iCloud Drive › Asha stays.") }
        alert.informativeText = details
        alert.addButton(withTitle: ashaText("Cancel")).keyEquivalent = "\r"
        let erase = alert.addButton(withTitle: ashaText("Erase Everything"))
        erase.hasDestructiveAction = true
        erase.keyEquivalent = ""
        guard alert.runModal() == .alertSecondButtonReturn else { return }
        UserDefaults.standard.set(true, forKey: pendingKey)
        AshaLanguage.relaunch()
    }

    static func runIfAsked() {
        let identifier = Bundle.main.bundleIdentifier ?? ""
        guard isAllowed, !identifier.isEmpty, UserDefaults.standard.bool(forKey: pendingKey) else { return }
        // WebKit's helpers of the last run let go of their files a moment after it.
        Thread.sleep(forTimeInterval: 0.7)
        let library = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask)[0]
        eraseFiles(library: library, identifier: identifier) { try FileManager.default.trashItem(at: $0, resultingItemURL: nil) }
        let passwords = AshaKeychainPasswords()
        passwords.logins().forEach { _ = passwords.remove($0) }
        AshaAPIKeychain.removeAll()
        // Last, for the request itself is kept here: cut short, it finishes next time.
        UserDefaults.standard.removePersistentDomain(forName: identifier)
        // What an old Apsa left behind must not come back into the clean browser.
        UserDefaults.standard.set(true, forKey: AshaMigration.doneKey)
        UserDefaults.standard.synchronize()
    }

    static func eraseFiles(library: URL, identifier: String, trash: (URL) throws -> Void) {
        let files = FileManager.default
        let inside = library.appendingPathComponent("Application Support/Asha Browser", isDirectory: true)
        // Usually a link to ~/Asha; the folder it leads to is the one to empty.
        let profile = inside.resolvingSymlinksInPath()
        defer { if (try? files.destinationOfSymbolicLink(atPath: inside.path)) != nil, !files.fileExists(atPath: inside.path) { try? files.removeItem(at: inside) } }
        for name in (try? files.contentsOfDirectory(atPath: profile.path)) ?? []
        where AshaUserFolder.ashaOwn.contains(name.lowercased()) && name.lowercased() != "extensions" {
            // A link is removed as a link; the folder it leads to is left alone.
            try? files.removeItem(at: profile.appendingPathComponent(name))
        }
        let rest = ((try? files.contentsOfDirectory(atPath: profile.path)) ?? []).filter { $0 != ".DS_Store" }
        if rest.isEmpty {
            try? files.removeItem(at: profile)
        } else {
            let old = profile.deletingLastPathComponent().appendingPathComponent("Asha User Folder " + String(UUID().uuidString.prefix(4)), isDirectory: true)
            // If the Trash refuses it, the folder stays beside the new one under that name.
            if (try? files.moveItem(at: profile, to: old)) != nil { try? trash(old) }
        }
        for path in ["WebKit/\(identifier)", "Caches/\(identifier)", "HTTPStorages/\(identifier)", "HTTPStorages/\(identifier).binarycookies",
                     "HTTPStorages/\(identifier).session-cookies.plist", "Cookies/\(identifier).binarycookies", "Saved Application State/\(identifier).savedState"] {
            try? files.removeItem(at: library.appendingPathComponent(path))
        }
    }
}
