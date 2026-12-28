import AppKit

// Run: swiftc -parse-as-library ShortcutsTests.swift AshaShortcuts.swift AshaLocalization.swift -o /tmp/shortcuts && /tmp/shortcuts
@main struct ShortcutsTests {
    final class Target: NSObject {
        var fired: [String] = []
        @objc func newTab(_ sender: Any?) { fired.append("new tab") }
        @objc func nextTab(_ sender: Any?) { fired.append("next tab") }
        @objc func save(_ sender: Any?) { fired.append("save") }
        @objc func flags(_ sender: Any?) { fired.append("flags") }
    }

    static func spin(_ seconds: Double, until done: () -> Bool = { false }) {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end, !done() { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
    }

    static func combo(_ text: String) -> AshaKeyCombo {
        guard case .success(let combo) = AshaKeyCombo.parse(text) else { preconditionFailure("could not parse \(text)") }
        return combo
    }

    static func failure(_ text: String) -> AshaKeyCombo.Problem? {
        if case .failure(let problem) = AshaKeyCombo.parse(text) { return problem }
        return nil
    }

    static func main() {
        // Writing shortcuts.
        precondition(combo("cmd t") == AshaKeyCombo(key: "t", modifiers: .command))
        precondition(combo("CMD T") == AshaKeyCombo(key: "t", modifiers: .command), "case doesn't add shift")
        precondition(combo("cmd+shift+t") == AshaKeyCombo(key: "t", modifiers: [.command, .shift]))
        precondition(combo("shift cmd t") == combo("cmd shift t"), "modifier order doesn't matter")
        precondition(combo("⌃ ⇥") == combo("ctrl tab"))
        precondition(combo("ctrl tab").key == "\t")
        precondition(combo("cmd ы") == combo("cmd s"), "Russian letters are the keys they sit on")
        precondition(combo("cmd Т") == combo("cmd n"))
        precondition(combo("cmd х") == combo("cmd ["))
        precondition(combo("cmd ё") == combo("cmd `"))
        precondition(combo("cmd ,").key == ",")
        precondition(combo("cmd comma") == combo("cmd ,"))
        precondition(combo("cmd +").key == "+")
        precondition(combo("cmd++") == combo("cmd +"))
        precondition(combo("opt cmd left").key == String(UnicodeScalar(NSLeftArrowFunctionKey)!))
        precondition(combo("f5").key == String(UnicodeScalar(NSF5FunctionKey)!), "F-keys can go alone")
        precondition(combo("f12").isFunctionKey && !combo("cmd t").isFunctionKey)
        precondition(combo("fn f1") == combo("f1"))
        precondition(combo("cmd fn del") == combo("cmd fdel"), "fn del is forward delete")
        precondition(combo("cmd fn left") == combo("cmd home"))
        precondition(combo("ctrl esc").key == "\u{1b}")
        precondition(combo("cmd space").key == " ")
        precondition(combo("cmd enter").key == "\r")
        precondition(combo("ctrl opt cmd shift del").modifiers == [.control, .option, .command, .shift])

        precondition(failure("t") == .needsCommand, "a plain letter would stop typing")
        precondition(failure("shift t") == .needsCommand)
        precondition(failure("opt t") == .needsCommand)
        precondition(failure("esc") == .needsCommand)
        precondition(failure("cmd") == .noKey)
        precondition(failure("") == .noKey)
        precondition(failure("cmd t y") == .twoKeys("t", "y"))
        precondition(failure("cmd banana") == .unknown("banana"))
        precondition(combo("fn f") == AshaKeyCombo(key: "f", modifiers: .function), "the globe key's own shortcuts")
        precondition(combo("fn f").text == "fn f" && combo("ctrl cmd fn f").text == "fn ctrl cmd f")
        precondition(combo(combo("fn ctrl f").text) == combo("fn ctrl f"))

        // Written back the way it reads.
        precondition(combo("shift cmd t").text == "shift cmd t")
        precondition(combo("ctrl tab").text == "ctrl tab")
        precondition(combo("cmd ,").text == "cmd ,")
        precondition(combo("opt cmd left").text == "opt cmd left")
        precondition(combo("f5").text == "f5")
        precondition(combo("ctrl shift cmd t").symbols == "⌃⇧⌘T")
        precondition(combo("ctrl tab").symbols == "⌃⇥")
        precondition(combo("f5").symbols == "F5")
        precondition(combo("cmd space").symbols == "⌘Space")
        for text in ["cmd t", "ctrl shift tab", "cmd ,", "cmd +", "opt cmd right", "f12", "cmd del", "cmd fdel", "ctrl enter", "cmd ]", "cmd space", "ctrl esc"] {
            precondition(combo(combo(text).text) == combo(text), "round trip \(text)")
        }

        // Commas between shortcuts, and a comma that is the key.
        precondition(AshaShortcuts.splitCombos(" cmd t, cmd n").map { $0.trimmingCharacters(in: .whitespaces) } == ["cmd t", "cmd n"])
        precondition(AshaShortcuts.splitCombos(" cmd ,").map { $0.trimmingCharacters(in: .whitespaces) } == ["cmd ,"])
        precondition(AshaShortcuts.splitCombos(" cmd ,, cmd t").map { $0.trimmingCharacters(in: .whitespaces) } == ["cmd ,", "cmd t"])
        precondition(AshaShortcuts.splitCombos(" cmd t, cmd ,").map { $0.trimmingCharacters(in: .whitespaces) } == ["cmd t", "cmd ,"])
        precondition(AshaShortcuts.splitCombos("").isEmpty)

        // A menu like the browser's.
        let target = Target()
        let main = NSMenu()
        func submenu(_ title: String) -> NSMenu {
            let item = NSMenuItem(); main.addItem(item)
            let menu = NSMenu(title: title); item.submenu = menu
            return menu
        }
        func add(_ menu: NSMenu, _ title: String, _ action: Selector, _ key: String, _ modifiers: NSEvent.ModifierFlags = .command, hidden: Bool = false) -> NSMenuItem {
            let item = menu.addItem(withTitle: title, action: action, keyEquivalent: key)
            item.keyEquivalentModifierMask = modifiers; item.target = target
            item.isHidden = hidden; item.allowsKeyEquivalentWhenHidden = hidden
            AshaShortcuts.mark(item, id: title)
            return item
        }
        let file = submenu("File")
        let newTab = add(file, "New Tab", #selector(Target.newTab(_:)), "t")
        let save = add(file, "Save", #selector(Target.save(_:)), "s")
        let flags = add(file, "Flags", #selector(Target.flags(_:)), "")
        let unmarked = file.addItem(withTitle: "Recent Page", action: #selector(Target.save(_:)), keyEquivalent: "")
        let tabs = submenu("Tabs")
        let nextTab = add(tabs, "Next Tab", #selector(Target.nextTab(_:)), "\t", .control)
        _ = add(tabs, "Next Tab", #selector(Target.nextTab(_:)), "]", [.command, .shift], hidden: true)

        let root = FileManager.default.temporaryDirectory.appendingPathComponent("asha-shortcuts-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let shortcuts = AshaShortcuts(folder: root)
        shortcuts.attach(to: main)
        precondition(shortcuts.actions.map(\.id) == ["New Tab", "Save", "Flags", "Next Tab"], "\(shortcuts.actions.map(\.id))")
        precondition(shortcuts.actions[3].defaults == [combo("ctrl tab"), combo("cmd shift ]")], "a hidden second spelling belongs to its action")
        precondition(!shortcuts.actions.contains { $0.item === unmarked }, "only marked items are actions")

        // The first launch writes the standard file, and it reads back unchanged.
        let standard = shortcuts.current!
        precondition(standard == shortcuts.standardText)
        precondition(standard.contains("New Tab:  cmd t\n"), standard)
        precondition(standard.contains("Next Tab: ctrl tab, shift cmd ]\n"), standard)
        precondition(standard.contains("\nFlags:\n"), "an action without a shortcut is listed, ready to fill in")
        precondition(standard.contains("# File\n") && standard.contains("# Tabs\n"))
        precondition(standard.hasPrefix("# Asha shortcuts."))
        precondition(shortcuts.problems.isEmpty, "\(shortcuts.problems)")
        let parsedStandard = AshaShortcuts.parse(standard, actions: shortcuts.actions)
        for action in shortcuts.actions { precondition(parsedStandard.bindings[action.id] == action.defaults, action.id) }

        // Changing the file changes the menu.
        let edited = standard
            .replacingOccurrences(of: "New Tab:  cmd t", with: "New Tab: cmd ы, ctrl n")
            .replacingOccurrences(of: "Save:     cmd s", with: "Save:")
            .replacingOccurrences(of: "\nFlags:\n", with: "\nFlags: f5\n")
        try! edited.write(to: shortcuts.file, atomically: true, encoding: .utf8)
        shortcuts.reload()
        precondition(shortcuts.problems.isEmpty, "\(shortcuts.problems)")
        precondition(newTab.keyEquivalent == "s" && newTab.keyEquivalentModifierMask == .command)
        precondition(save.keyEquivalent == "", "nothing after the colon: no shortcut")
        precondition(flags.keyEquivalent == String(UnicodeScalar(NSF5FunctionKey)!) && flags.keyEquivalentModifierMask == [])
        let alternate = file.items.first { $0.isHidden && $0.identifier == newTab.identifier }
        precondition(alternate?.keyEquivalent == "n" && alternate?.keyEquivalentModifierMask == .control && alternate?.allowsKeyEquivalentWhenHidden == true)
        precondition(alternate?.action == newTab.action && alternate?.target === target)
        precondition(file.items.filter { $0.identifier == newTab.identifier }.count == 2)

        // Applying again doesn't pile up second spellings.
        shortcuts.reload(); shortcuts.reload()
        precondition(file.items.filter { $0.identifier == newTab.identifier }.count == 2)

        // A deleted line brings back the standard shortcut; Russian names work.
        try! "Новая вкладка: cmd y\n".write(to: shortcuts.file, atomically: true, encoding: .utf8)
        shortcuts.reload()
        precondition(newTab.keyEquivalent == "y", "Russian action names work")
        precondition(save.keyEquivalent == "s" && nextTab.keyEquivalent == "\t")
        precondition(tabs.items.filter { $0.identifier == nextTab.identifier }.count == 2)
        precondition(file.items.filter { $0.identifier == newTab.identifier }.count == 1)

        // Mistakes are reported by line and skipped; the rest still applies.
        let broken = """
        # comment
        New Tab: t, cmd shift t
        Nonsense: cmd j
        Save cmd s
        Flags: cmd shift t
        Next Tab: cmd zz
        Save: cmd q y
        """
        try! broken.write(to: shortcuts.file, atomically: true, encoding: .utf8)
        shortcuts.reload()
        let lines = shortcuts.problems.map(\.line)
        precondition(lines == [2, 3, 4, 5, 6, 7], "\(shortcuts.problems)")
        precondition(newTab.keyEquivalent == "t" && newTab.keyEquivalentModifierMask == [.command, .shift])
        precondition(flags.keyEquivalent == "", "a shortcut already taken is skipped")
        precondition(nextTab.keyEquivalent == "", "a line with only bad keys leaves no shortcut")
        precondition(save.keyEquivalent == "")
        precondition(shortcuts.problems[0].message.contains("cmd, ctrl or fn"))

        // A line that takes another action's standard shortcut wins over the standard.
        try! "Flags: cmd s\n".write(to: shortcuts.file, atomically: true, encoding: .utf8)
        shortcuts.reload()
        precondition(flags.keyEquivalent == "s" && save.keyEquivalent == "", "no two actions share cmd s")
        precondition(shortcuts.problems.isEmpty)

        // Control-Tab, which WebKit takes before the menu, finds its action.
        let event = { (characters: String, modifiers: NSEvent.ModifierFlags) in
            NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers, timestamp: 0, windowNumber: 0, context: nil, characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: 48)!
        }
        precondition(shortcuts.item(for: event("\t", .control)) === nextTab)
        precondition(shortcuts.item(for: event("\t", [.control, .shift])) == nil)
        try! "Next Tab: cmd j\n".write(to: shortcuts.file, atomically: true, encoding: .utf8)
        shortcuts.reload()
        precondition(shortcuts.item(for: event("\t", .control)) == nil, "a moved shortcut frees Control-Tab")

        // Undo goes back one version at a time, and Reset can be undone.
        try! "".write(to: shortcuts.file, atomically: true, encoding: .utf8)
        shortcuts.reload()
        let fresh = root.appendingPathComponent("undo")
        let history = AshaShortcuts(folder: fresh)
        // As in the browser: watching starts before the menu, and the file, exist.
        history.startWatching()
        history.attach(to: main)
        precondition(!history.canUndo)
        try! "New Tab: cmd 1\n".write(to: history.file, atomically: true, encoding: .utf8)
        spin(3) { newTab.keyEquivalent == "1" }
        precondition(newTab.keyEquivalent == "1", "saving the file applies it at once")
        try! "New Tab: cmd 2\n".write(to: history.file, atomically: true, encoding: .utf8)
        spin(3) { newTab.keyEquivalent == "2" }
        precondition(newTab.keyEquivalent == "2")
        precondition(history.canUndo)
        precondition(history.undo() && newTab.keyEquivalent == "1")
        precondition(history.undo() && newTab.keyEquivalent == "t" && history.current == history.standardText)
        precondition(!history.undo(), "nothing before the first version")
        try! "New Tab: cmd 3\n".write(to: history.file, atomically: true, encoding: .utf8)
        spin(3) { newTab.keyEquivalent == "3" }
        precondition(history.resetToStandard() && newTab.keyEquivalent == "t")
        precondition(history.undo() && newTab.keyEquivalent == "3", "reset can be undone")
        spin(0.6)
        precondition(newTab.keyEquivalent == "3")

        // Every shortcut the real browser ships with is one the file can write.
        let browserDefaults = ["cmd ,", "cmd h", "opt cmd h", "cmd q", "cmd n", "shift cmd n", "cmd t", "shift cmd t", "cmd o", "cmd l", "cmd w", "shift cmd w", "cmd p", "shift cmd l", "opt cmd p", "cmd z", "shift cmd z", "cmd x", "cmd c", "cmd v", "cmd a", "cmd f", "cmd g", "shift cmd g", "cmd k", "cmd e", "shift cmd m", "ctrl cmd f", "cmd r", "opt cmd r", "cmd .", "shift cmd r", "opt cmd l", "shift cmd p", "opt cmd t", "opt cmd a", "cmd =", "cmd +", "cmd -", "cmd 0", "opt cmd [", "opt cmd ]", "cmd [", "cmd ]", "shift cmd h", "cmd y", "cmd d", "shift cmd d", "opt cmd b", "shift cmd b", "ctrl tab", "ctrl shift tab", "shift cmd ]", "shift cmd [", "opt cmd right", "opt cmd left", "opt cmd n", "cmd 9", "ctrl cmd p", "ctrl cmd right", "ctrl cmd left", "ctrl cmd ]", "ctrl cmd [", "ctrl cmd up", "ctrl cmd down", "ctrl cmd 0", "ctrl cmd l", "ctrl cmd m", "cmd m"]
        for text in browserDefaults { precondition(combo(combo(text).text) == combo(text), text) }

        // A file from an older Asha gains the actions added since, keeping its keys.
        let older = root.appendingPathComponent("older")
        try! FileManager.default.createDirectory(at: older, withIntermediateDirectories: true)
        try! "New Tab: cmd 1\nSave:\n".write(to: older.appendingPathComponent("shortcuts.txt"), atomically: true, encoding: .utf8)
        let upgraded = AshaShortcuts(folder: older)
        upgraded.attach(to: main)
        let upgradedText = upgraded.current!
        precondition(upgradedText.contains("Next Tab:") && upgradedText.contains("Flags:"), upgradedText)
        precondition(newTab.keyEquivalent == "1" && save.keyEquivalent == "", "the user's keys stay")
        // A file with a line Asha can't read is added to at the end, not rewritten.
        try! "Nonsense line\nNew Tab: cmd 1\n".write(to: upgraded.file, atomically: true, encoding: .utf8)
        upgraded.attach(to: main)
        precondition(upgraded.current!.hasPrefix("Nonsense line\nNew Tab: cmd 1\n") && upgraded.current!.contains("\nSave:") && upgraded.current!.contains("\nFlags:"), upgraded.current!)

        print("ShortcutsTests passed")
    }
}
