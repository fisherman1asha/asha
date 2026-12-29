import AppKit

// The fence around code agents the chat starts. What comes from the internet
// is only text on a page to a person, but an instruction to a model, so an agent
// that reads pages must not have the whole Mac. macOS itself holds the fence, for
// the agent and everything it starts: in the home folder only ~/Asha and the
// folders the user opened exist for it, besides the tools' own files it needs to run.
// It can't talk another app into doing it either.
enum AshaCage {
    static let foldersKey = "asha-agent-folders"
    static let changed = Notification.Name("AshaAgentFoldersChanged")
    private static let tool = "/usr/bin/sandbox-exec"

    // Folders the user opened for the agent, such as a project.
    static var folders: [URL] {
        get {
            (UserDefaults.standard.stringArray(forKey: foldersKey) ?? [])
                .map { URL(fileURLWithPath: $0, isDirectory: true).resolvingSymlinksInPath() }.filter { !isTooWide($0) }
        }
        set {
            UserDefaults.standard.set(newValue.map(\.path), forKey: foldersKey)
            NotificationCenter.default.post(name: changed, object: nil)
        }
    }

    // The home folder, anything above it and Library would take the fence down.
    static func isTooWide(_ folder: URL, home: String = NSHomeDirectory()) -> Bool {
        let path = folder.path == "/" ? "" : folder.path
        return (home + "/").hasPrefix(path + "/") || path == "/Volumes" || (path + "/").hasPrefix(home + "/Library/")
            || [".ssh", ".aws", ".gnupg"].contains { (path + "/").hasPrefix(home + "/" + $0 + "/") }
    }

    static func quote(_ text: String) -> String {
        "\"" + text.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"") + "\""
    }

    // Later rules win: the home folder is closed, then what is needed is opened.
    static func profile(home: String, open: [String], app: String, extras: [String] = []) -> String {
        func under(_ paths: [String]) -> String { paths.map { "(subpath \(quote($0)))" }.joined(separator: " ") }
        func inHome(_ names: [String]) -> [String] { names.map { home + "/" + $0 } }
        // Where agents and their tools are installed.
        let tools = inHome([".local", ".nvm", ".bun", ".volta", ".asdf", ".fnm", ".deno", ".cargo/bin", ".rustup", ".oh-my-zsh", ".npm-global", ".swiftpm", ".config/git"])
        // What they keep for themselves: sign-in, sessions, caches.
        let own = inHome([".claude", ".codex", ".npm", ".cache", ".cargo/registry", ".local/share/claude", ".local/state", "Library/Keychains",
                          "Library/Caches/claude-cli-nodejs", "Library/Caches/org.swift.swiftpm", "Library/Caches/pip", "Library/Developer/Xcode/DerivedData"])
        let files = [".zshrc", ".zprofile", ".zshenv", ".zlogin", ".profile", ".gitconfig", ".npmrc", ".CFUserTextEncoding",
                     "Library/Preferences/.GlobalPreferences.plist"].map { "(literal \(quote(home + "/" + $0)))" }.joined(separator: " ")
        // Rules of the agents themselves; a page must not be able to rewrite them.
        let rules = [".claude/settings.json", ".claude/settings.local.json", ".claude/CLAUDE.md", ".codex/config.toml", ".codex/AGENTS.md"]
            .map { "(literal \(quote(home + "/" + $0)))" }.joined(separator: " ")
        let state = "(regex #\"^" + home.replacingOccurrences(of: ".", with: "\\.") + "/\\.claude\\.json" + "\")"
        return (["(version 1)", "(allow default)",
                 "(deny file-read-data file-write* \(under([home, "/Volumes"])))",
                 "(deny file-write* (subpath \"/Applications\"))",
                 "(allow file-read-data \(under(tools + own + [app])) \(files) \(state))",
                 "(allow file-write* \(under(own)) \(state))",
                 "(deny file-write* \(rules))",
                 "(allow file-read-data file-write* \(under(open)))"] + extras).joined(separator: "\n")
    }

    // Ways out of the fence through others: asking an app to do it, starting one,
    // leaving a job behind, changing Asha's settings.
    private static let ways = ["(deny appleevent-send)", "(deny lsopen)", "(deny job-creation)", "(deny user-preference-write)"]
    private static let holding: [String] = ways.filter { works("(version 1)\n(allow default)\n" + $0) }

    private static func works(_ profile: String) -> Bool {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = ["-p", profile, "/usr/bin/true"]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return false }
        process.waitUntilExit()
        return process.terminationStatus == 0
    }

    // What the agent may touch: Asha's folder, and with Full Control the opened folders.
    static var open: [URL] {
        var open = [AshaUserFolder.url.standardizedFileURL.resolvingSymlinksInPath()]
        if AshaPhoneSync.isOn { open.append(AshaPhoneSync.cloud) }
        return AshaAgentServer.fullControl ? open + folders : open
    }

    private static func current() -> String {
        profile(home: NSHomeDirectory(), open: open.map(\.path), app: Bundle.main.bundleURL.resolvingSymlinksInPath().path, extras: holding)
    }

    private static var lastGood: String?
    // Whether macOS holds the fence. Without it an agent gets no files and no terminal.
    static var holds: Bool {
        let profile = current()
        if profile == lastGood { return true }
        guard works(profile) else { return false }
        lastGood = profile
        return true
    }

    // Puts the fence around a command.
    static func fence(_ process: Process) {
        guard let command = process.executableURL?.path else { return }
        process.arguments = ["-p", current(), command] + (process.arguments ?? [])
        process.executableURL = URL(fileURLWithPath: tool)
    }

    // Scripts for other apps run outside the fence, so the user sees each one first.
    static func confirm(_ title: String, _ detail: String) -> Bool {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = String(detail.prefix(1_500)) + (detail.count > 1_500 ? "\n…" : "")
        alert.addButton(withTitle: ashaText("Don't Run"))
        alert.addButton(withTitle: ashaText("Run"))
        NSApp.activate(ignoringOtherApps: true)
        return alert.runModal() == .alertSecondButtonReturn
    }
}

// Settings: the opened folders, to add and take away.
final class AshaAgentFoldersButton: NSPopUpButton {
    init() {
        super.init(frame: .zero, pullsDown: true)
        setAccessibilityLabel(ashaText("Folders for the Agent"))
        fill()
        NotificationCenter.default.addObserver(self, selector: #selector(fill), name: AshaCage.changed, object: nil)
    }
    required init?(coder: NSCoder) { nil }

    @objc private func fill() {
        let menu = NSMenu()
        let folders = AshaCage.folders
        menu.addItem(withTitle: folders.isEmpty ? ashaText("Only ~/Asha") : "~/Asha + \(folders.count)", action: nil, keyEquivalent: "")
        let add = menu.addItem(withTitle: ashaText("Add Folder…"), action: #selector(addFolder), keyEquivalent: "")
        add.target = self
        if !folders.isEmpty { menu.addItem(.separator()) }
        for folder in folders {
            let item = menu.addItem(withTitle: ashaText("Close") + " " + (folder.path as NSString).abbreviatingWithTildeInPath, action: #selector(closeFolder(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = folder.path
        }
        self.menu = menu
    }

    @objc private func addFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.message = ashaText("The agent will be able to read and change everything in this folder.")
        guard panel.runModal() == .OK, let folder = panel.url?.resolvingSymlinksInPath() else { return }
        guard !AshaCage.isTooWide(folder) else {
            let alert = NSAlert()
            alert.messageText = ashaText("That folder is too wide")
            alert.informativeText = ashaText("Choose a project's folder rather than the whole home folder or Library.")
            alert.runModal()
            return
        }
        if !AshaCage.folders.contains(where: { $0.path == folder.path }) { AshaCage.folders.append(folder) }
    }

    @objc private func closeFolder(_ sender: NSMenuItem) {
        guard let path = sender.representedObject as? String else { return }
        AshaCage.folders.removeAll { $0.path == path }
    }
}
