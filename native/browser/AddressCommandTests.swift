import AppKit

// Run: swiftc -parse-as-library AddressCommandTests.swift <every Asha*.swift in build.sh except AshaBrowser.swift> -o /tmp/commands && /tmp/commands
final class Target: NSObject {
    var calls: [String] = []
    @objc func reload(_ sender: Any?) { calls.append("reload") }
    @objc func print(_ sender: Any?) { calls.append("print") }
    @objc func disabled(_ sender: Any?) {}
    @objc func validateMenuItem(_ item: NSMenuItem) -> Bool { item.action != #selector(disabled(_:)) }
}

@main struct AddressCommandTests {
    static func spin(_ seconds: Double) { RunLoop.main.run(until: Date().addingTimeInterval(seconds)) }

    static func main() {
        NSApplication.shared.setActivationPolicy(.accessory)
        var ran: [String] = []
        func command(_ id: String, _ title: String, keywords: [String] = [], keyword: String? = nil) -> AshaCommand {
            AshaCommand(id: id, title: title, keywords: keywords, keyword: keyword, preview: keyword == "calc" ? { AshaCommandMatcher.calculate($0).map { "= \(AshaCommandMatcher.format($0))" } } : nil) { ran.append("\(id):\($0)") }
        }
        let commands = [
            command("reload", "Reload"), command("reader", "Reader Mode"), command("reopen", "Reopen Closed Tab"),
            command("copy-url", "Copy Page Address", keywords: ["cu"]), command("yt", "Search YouTube", keyword: "yt"),
            command("calc", "Calculate", keyword: "calc"), command("zoom-in", "Zoom In")
        ]

        // Fuzzy matching: prefixes first, then word starts, then scattered letters.
        precondition(AshaCommandMatcher.rank("rel", commands).first?.command.id == "reload")
        precondition(AshaCommandMatcher.rank("rct", commands).first?.command.id == "reopen", "word starts: \(AshaCommandMatcher.rank("rct", commands).map(\.command.id))")
        precondition(AshaCommandMatcher.rank("cu", commands).first?.command.id == "copy-url", "keywords")
        precondition(AshaCommandMatcher.rank("zzz", commands).isEmpty)
        precondition(AshaCommandMatcher.rank("RE", commands).count >= 2, "case-insensitive")
        // Recently used commands rise.
        precondition(AshaCommandMatcher.rank("re", commands, recent: ["reopen"]).first?.command.id == "reopen")

        // "<keyword> <argument>" picks that command with the rest as its argument.
        let typed = AshaCommandMatcher.rank("yt lofi beats", commands)
        precondition(typed.first?.command.id == "yt" && typed.first?.argument == "lofi beats")
        let calc = AshaCommandMatcher.rank("calc 2*(3+4)", commands).first!
        precondition(calc.command.id == "calc" && calc.detail == "= 14", "calc preview: \(calc.detail)")

        // The calculator never throws on bad input.
        let cases: [(String, Double?)] = [("1+2*3", 7), ("(1+2)*3", 9), ("2^10", 1024), ("-3+5", 2), ("10/4", 2.5), ("7%3", 1), ("1,5*2", 3), ("2×3÷4", 1.5),
                                          ("", nil), ("1+", nil), ("(1", nil), ("abc", nil), ("1/0", nil), ("1..2", nil), (")(", nil), ("2^2^3", 256)]
        for (input, expected) in cases { precondition(AshaCommandMatcher.calculate(input) == expected, "calc \(input) → \(String(describing: AshaCommandMatcher.calculate(input)))") }
        precondition(AshaCommandMatcher.format(3) == "3" && AshaCommandMatcher.format(2.5) == "2.5")

        // Menu commands: enabled leaves only, with their shortcut and menu path.
        let target = Target()
        let menu = NSMenu()
        let viewItem = NSMenuItem(); menu.addItem(viewItem)
        let view = NSMenu(title: "View"); viewItem.submenu = view
        let reload = view.addItem(withTitle: "Reload", action: #selector(Target.reload(_:)), keyEquivalent: "r"); reload.target = target
        view.addItem(.separator())
        let off = view.addItem(withTitle: "Off", action: #selector(Target.disabled(_:)), keyEquivalent: ""); off.target = target
        let hidden = view.addItem(withTitle: "Hidden", action: #selector(Target.reload(_:)), keyEquivalent: ""); hidden.target = target; hidden.isHidden = true
        let printItem = view.addItem(withTitle: "Print…", action: #selector(Target.print(_:)), keyEquivalent: "p"); printItem.target = target
        printItem.keyEquivalentModifierMask = [.command, .shift]
        let found = AshaCommandMatcher.menuCommands(menu, skipping: [#selector(Target.print(_:))])
        precondition(found.map(\.title) == ["Reload"], "menu: \(found.map(\.title))")
        precondition(found[0].detail == "View" && found[0].shortcut == "⌘R")
        precondition(AshaCommandMatcher.shortcut(for: printItem) == "⇧⌘P")
        found[0].run("")
        precondition(target.calls == ["reload"], "menu command runs its action")

        // The address bar: "<keyword> <argument>" goes first, strong name matches follow, ">" lists commands.
        UserDefaults.standard.removeObject(forKey: "asha-browser-recent-commands")
        var bar = AshaCommandMatcher.addressBarMatches("yt cats", commands)
        precondition(bar.first?.command.id == "yt" && bar.first?.argument == "cats" && bar.more.isEmpty)
        precondition(AshaCommandMatcher.addressBarMatches("yt ", commands).first == nil, "keyword alone is just text")
        bar = AshaCommandMatcher.addressBarMatches("reo", commands)
        precondition(bar.first == nil && bar.more.map(\.command.id) == ["reopen"], "strong match: \(bar.more.map(\.command.id))")
        precondition(AshaCommandMatcher.addressBarMatches("youtube.com", commands).more.isEmpty, "addresses don't pull commands")
        precondition(AshaCommandMatcher.addressBarMatches("r", commands).more.isEmpty, "one letter is too little")
        precondition(AshaCommandMatcher.addressBarMatches("cu", commands).more.first?.command.id == "copy-url", "keyword alias")
        precondition(AshaCommandMatcher.addressBarMatches("mode", commands).more.first?.command.id == "reader", "word start of 3+ letters")
        precondition(AshaCommandMatcher.addressBarMatches("ode", commands).more.isEmpty, "letters inside a word don't count")
        precondition(AshaCommandMatcher.addressBarMatches("rea", commands).more.contains { $0.command.id == "reader" })
        bar = AshaCommandMatcher.addressBarMatches(">", commands)
        precondition(bar.more.count == min(9, commands.count), "> lists commands")
        bar = AshaCommandMatcher.addressBarMatches(">calc", commands)
        precondition(bar.more.first?.command.id == "calc", "> mode includes keyword commands")
        AshaCommandMatcher.remember(commands[2])
        precondition(AshaCommandMatcher.addressBarMatches(">", commands).more.first?.command.id == "reopen", "> shows recent first")
        UserDefaults.standard.removeObject(forKey: "asha-browser-recent-commands")
        print("AddressCommandTests passed")
        exit(0)
    }
}
