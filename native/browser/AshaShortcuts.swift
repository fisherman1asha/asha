import AppKit

// One keyboard shortcut as it is written in shortcuts.txt ("cmd shift t")
// and as the menu needs it (key equivalent and modifiers).
struct AshaKeyCombo: Hashable {
    let key: String
    let modifiers: NSEvent.ModifierFlags

    static func == (a: AshaKeyCombo, b: AshaKeyCombo) -> Bool { a.key == b.key && a.modifiers == b.modifiers }
    func hash(into hasher: inout Hasher) { hasher.combine(key); hasher.combine(modifiers.rawValue) }

    static let usedModifiers: NSEvent.ModifierFlags = [.command, .control, .option, .shift, .function]

    private static func function(_ code: Int) -> String { String(UnicodeScalar(code)!) }

    // Named keys, first name is the one written back.
    static let namedKeys: [(names: [String], key: String)] = {
        var keys: [(names: [String], key: String)] = [
            (["space"], " "),
            (["tab", "⇥"], "\t"),
            (["esc", "escape", "⎋"], "\u{1b}"),
            (["del", "delete", "backspace", "⌫"], "\u{8}"),
            (["fdel", "forwarddelete", "⌦"], function(NSDeleteFunctionKey)),
            (["enter", "return", "↩"], "\r"),
            (["left", "←"], function(NSLeftArrowFunctionKey)),
            (["right", "→"], function(NSRightArrowFunctionKey)),
            (["up", "↑"], function(NSUpArrowFunctionKey)),
            (["down", "↓"], function(NSDownArrowFunctionKey)),
            (["home", "↖"], function(NSHomeFunctionKey)),
            (["end", "↘"], function(NSEndFunctionKey)),
            (["pgup", "pageup", "⇞"], function(NSPageUpFunctionKey)),
            (["pgdn", "pagedown", "⇟"], function(NSPageDownFunctionKey)),
            (["comma"], ","),
            (["plus"], "+")
        ]
        for number in 1...12 { keys.append((["f\(number)"], function(NSF1FunctionKey + number - 1))) }
        return keys
    }()

    // With fn, the Mac keyboard turns these keys into others.
    static let fnKeys: [String: String] = [
        "\u{8}": function(NSDeleteFunctionKey),
        function(NSLeftArrowFunctionKey): function(NSHomeFunctionKey),
        function(NSRightArrowFunctionKey): function(NSEndFunctionKey),
        function(NSUpArrowFunctionKey): function(NSPageUpFunctionKey),
        function(NSDownArrowFunctionKey): function(NSPageDownFunctionKey)
    ]

    // A Russian letter means the key it sits on, so "cmd ы" is Command-S and
    // works in either keyboard layout, as macOS does for menu shortcuts.
    static let russianKeys: [Character: String] = {
        let russian = Array("йцукенгшщзхъфывапролджэячсмитьбюё")
        let latin = Array("qwertyuiop[]asdfghjkl;'zxcvbnm,.`")
        return Dictionary(uniqueKeysWithValues: zip(russian, latin.map { String($0) }))
    }()

    var isFunctionKey: Bool {
        guard let scalar = key.unicodeScalars.first?.value else { return false }
        return scalar >= UInt32(NSF1FunctionKey) && scalar <= UInt32(NSF12FunctionKey)
    }

    enum Problem: Error, Equatable {
        case unknown(String), noKey, twoKeys(String, String), needsCommand
    }

    // Parses "cmd shift t", "ctrl+tab", "cmd ы", "f5".
    static func parse(_ text: String) -> Result<AshaKeyCombo, Problem> {
        var tokens: [String] = []
        for word in text.split(whereSeparator: \.isWhitespace).map(String.init) {
            if word.count > 1, word.contains("+") {
                let parts = word.split(separator: "+", omittingEmptySubsequences: false).map(String.init)
                for (index, part) in parts.enumerated() {
                    if !part.isEmpty { tokens.append(part) }
                    else if index == parts.count - 1 || (index > 0 && parts[index - 1].isEmpty) { tokens.append("+") }
                }
            } else { tokens.append(word) }
        }
        var modifiers: NSEvent.ModifierFlags = []
        var fn = false
        var key: String?
        for token in tokens {
            let lower = token.lowercased()
            switch lower {
            case "cmd", "command", "⌘": modifiers.insert(.command); continue
            case "ctrl", "control", "⌃": modifiers.insert(.control); continue
            case "opt", "option", "alt", "⌥": modifiers.insert(.option); continue
            case "shift", "⇧": modifiers.insert(.shift); continue
            case "fn": fn = true; continue
            default: break
            }
            let found: String?
            if let named = namedKeys.first(where: { $0.names.contains(lower) }) { found = named.key }
            else if lower.count == 1, let character = lower.first {
                found = russianKeys[character] ?? (character.isASCII && !character.isWhitespace ? lower : nil)
            } else { found = nil }
            guard let found else { return .failure(.unknown(token)) }
            if let key { return .failure(.twoKeys(describeKey(key), token)) }
            key = found
        }
        guard var key else { return .failure(.noKey) }
        // fn turns del and arrows into other keys, is implied for f1 to f12, and
        // with anything else is the globe key's own shortcut, like fn f.
        if fn {
            if let replaced = fnKeys[key] { key = replaced }
            else if !AshaKeyCombo(key: key, modifiers: []).isFunctionKey { modifiers.insert(.function) }
        }
        let combo = AshaKeyCombo(key: key, modifiers: modifiers)
        // Without Command, Control or fn the key would stop typing its letter.
        if !combo.isFunctionKey, modifiers.isDisjoint(with: [.command, .control, .function]) { return .failure(.needsCommand) }
        return .success(combo)
    }

    static func describeKey(_ key: String) -> String {
        if let named = namedKeys.first(where: { $0.key == key }), key != ",", key != "+" { return named.names[0] }
        return key
    }

    // "cmd shift t", in the order macOS draws modifiers.
    var text: String {
        var parts: [String] = []
        if modifiers.contains(.function) { parts.append("fn") }
        if modifiers.contains(.control) { parts.append("ctrl") }
        if modifiers.contains(.option) { parts.append("opt") }
        if modifiers.contains(.shift) { parts.append("shift") }
        if modifiers.contains(.command) { parts.append("cmd") }
        parts.append(Self.describeKey(key))
        return parts.joined(separator: " ")
    }

    // "⌃⇧⌘T" for menus and the address bar.
    var symbols: String {
        var text = modifiers.contains(.function) ? "fn " : ""
        if modifiers.contains(.control) { text += "⌃" }
        if modifiers.contains(.option) { text += "⌥" }
        if modifiers.contains(.shift) { text += "⇧" }
        if modifiers.contains(.command) { text += "⌘" }
        if let named = Self.namedKeys.first(where: { $0.key == key }) {
            let symbol = named.names.first(where: { $0.unicodeScalars.count == 1 && !$0.unicodeScalars.first!.isASCII })
            text += symbol ?? (key == " " ? "Space" : named.names[0].uppercased())
        } else { text += key.uppercased() }
        return text
    }
}

// The menu's shortcuts as a text file next to chrome.css. Saving the file
// applies it at once; every saved version is kept, so a change can be undone.
//
//   Asha Browser/shortcuts.txt            one action per line
//   Asha Browser/shortcuts history/       earlier versions, newest last
final class AshaShortcuts {
    static let shared = AshaShortcuts()
    static let changed = Notification.Name("AshaShortcutsChanged")
    static let maximumVersions = 50

    struct Action {
        let id: String
        let title: String
        let section: String
        let defaults: [AshaKeyCombo]
        let item: NSMenuItem
        var alternates: [NSMenuItem]
    }

    struct Problem: Equatable {
        let line: Int
        let message: String
    }

    let folder: URL
    var file: URL { folder.appendingPathComponent("shortcuts.txt") }
    var historyFolder: URL { folder.appendingPathComponent("shortcuts history", isDirectory: true) }
    private(set) var actions: [Action] = []
    private(set) var problems: [Problem] = []
    private var watchers: [DispatchSourceFileSystemObject] = []
    private var pending: DispatchWorkItem?
    private let formatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH.mm.ss.SSS"
        return formatter
    }()

    static let identifierPrefix = "asha.shortcut:"

    init(folder: URL? = nil) {
        self.folder = folder
            ?? ProcessInfo.processInfo.environment["ASHA_SUPPORT_DIR"].map { URL(fileURLWithPath: $0, isDirectory: true) }
            ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Asha Browser", isDirectory: true).resolvingSymlinksInPath()
    }

    // Marks a menu item as an action the file can change. Hidden items with
    // the same id are its second spellings.
    static func mark(_ item: NSMenuItem, id: String) {
        item.identifier = NSUserInterfaceItemIdentifier(identifierPrefix + id)
    }

    // MARK: Menu

    // Learns the standard shortcuts from the menu as built, then applies the file.
    func attach(to menu: NSMenu) {
        actions = []
        func walk(_ menu: NSMenu, section: String) {
            for item in menu.items {
                if let submenu = item.submenu { walk(submenu, section: section.isEmpty ? submenu.title : section); continue }
                guard let raw = item.identifier?.rawValue, raw.hasPrefix(Self.identifierPrefix) else { continue }
                let id = String(raw.dropFirst(Self.identifierPrefix.count))
                let combo = item.keyEquivalent.isEmpty ? nil : AshaKeyCombo(key: item.keyEquivalent.lowercased(), modifiers: item.keyEquivalentModifierMask.intersection(AshaKeyCombo.usedModifiers))
                if let index = actions.firstIndex(where: { $0.id == id }) {
                    if let combo { actions[index] = Action(id: id, title: actions[index].title, section: actions[index].section, defaults: actions[index].defaults + [combo], item: actions[index].item, alternates: actions[index].alternates + [item]) }
                } else {
                    actions.append(Action(id: id, title: item.title, section: section, defaults: combo.map { [$0] } ?? [], item: item, alternates: []))
                }
            }
        }
        for item in menu.items { if let submenu = item.submenu { walk(submenu, section: submenu.title) } }
        // The first file is a version too, so undo can always come back to it.
        if !FileManager.default.fileExists(atPath: file.path), write(standardText) { recordVersion() }
        else { addMissingActions() }
        reload()
    }

    // Actions added in a newer Asha get their lines in the file, so every
    // shortcut can be found there. The user's own keys stay as written; a file
    // with lines Asha can't read is only added to at the end, never rewritten.
    private func addMissingActions() {
        guard let text = current else { return }
        let parsed = Self.parse(text, actions: actions)
        let missing = actions.filter { !parsed.mentioned.contains($0.id) }
        guard !missing.isEmpty else { return }
        let updated: String
        if parsed.problems.isEmpty {
            updated = Self.text(for: actions, bindings: parsed.bindings)
        } else {
            let added = missing.map { action in
                let keys = action.defaults.map(\.text).joined(separator: ", ")
                return keys.isEmpty ? action.title + ":" : action.title + ": " + keys
            }
            updated = text.trimmingCharacters(in: .newlines) + "\n\n" + added.joined(separator: "\n") + "\n"
        }
        if write(updated) { recordVersion() }
    }

    // The shortcuts the file asks for, or the standard ones for actions it leaves out.
    func reload() {
        lastApplied = current
        let parsed = Self.parse(current ?? "", actions: actions)
        problems = parsed.problems
        for index in actions.indices {
            apply(parsed.bindings[actions[index].id] ?? actions[index].defaults, to: index)
        }
        NotificationCenter.default.post(name: Self.changed, object: self)
    }

    private func apply(_ combos: [AshaKeyCombo], to index: Int) {
        let action = actions[index]
        action.item.keyEquivalent = combos.first?.key ?? ""
        action.item.keyEquivalentModifierMask = combos.first?.modifiers ?? []
        for old in action.alternates { old.menu?.removeItem(old) }
        var alternates: [NSMenuItem] = []
        if let menu = action.item.menu {
            var position = menu.index(of: action.item) + 1
            for combo in combos.dropFirst() {
                let item = NSMenuItem(title: action.item.title, action: action.item.action, keyEquivalent: combo.key)
                item.keyEquivalentModifierMask = combo.modifiers
                item.target = action.item.target
                item.tag = action.item.tag
                item.identifier = action.item.identifier
                item.isHidden = true
                item.allowsKeyEquivalentWhenHidden = true
                menu.insertItem(item, at: position)
                position += 1
                alternates.append(item)
            }
        }
        actions[index].alternates = alternates
    }

    func isTaken(_ combo: AshaKeyCombo) -> Bool {
        actions.contains { action in
            ([action.item] + action.alternates).contains { $0.keyEquivalent == combo.key && $0.keyEquivalentModifierMask.intersection(AshaKeyCombo.usedModifiers) == combo.modifiers }
        }
    }

    // The item a key press belongs to, for keys WebKit takes before the menu.
    func item(for event: NSEvent) -> NSMenuItem? {
        guard let key = event.charactersIgnoringModifiers?.lowercased() else { return nil }
        let modifiers = event.modifierFlags.intersection(AshaKeyCombo.usedModifiers)
        let pressed = key == "\u{19}" ? "\t" : key // Shift-Tab arrives as back-tab.
        for action in actions {
            for item in [action.item] + action.alternates where item.keyEquivalent == pressed && item.keyEquivalentModifierMask.intersection(AshaKeyCombo.usedModifiers) == modifiers {
                return item
            }
        }
        return nil
    }

    // MARK: Text

    static func header(_ language: AshaLanguage = .current) -> String {
        [
            ashaText("Asha shortcuts. Save this file and the shortcuts change at once. Settings › General › Shortcuts can undo a change or put back the standard ones.", in: language),
            "",
            ashaText("One action per line: the action, a colon, the keys. Several shortcuts go after one another with commas. Nothing after the colon means no shortcut. A line you delete gets its standard shortcut back.", in: language),
            ashaText("Modifiers: cmd, ctrl, opt, shift, fn. Keys: letters, digits, punctuation, space, tab, esc, del, enter, left, right, up, down, home, end, pgup, pgdn, f1 to f12.", in: language),
            ashaText("Russian letters mean the same keys: cmd ы is cmd s, and it works in both layouts.", in: language),
            "",
            ashaText("Be careful:", in: language),
            ashaText("- Every shortcut needs cmd, ctrl or fn, so the key still types. Only f1 to f12 can be used alone.", in: language),
            ashaText("- Cmd q quits without asking, cmd w closes the tab. Don't put them next to shortcuts you use often.", in: language),
            ashaText("- Cmd c, cmd v, cmd x, cmd z and cmd a copy, paste, cut, undo and select everywhere, in fields too. Changing them changes that.", in: language),
            ashaText("- A shortcut macOS already uses, such as cmd space or cmd tab, never reaches Asha.", in: language),
            ashaText("- A shortcut that two actions share works only for the first; Settings shows which lines were skipped.", in: language)
        ].map { $0.isEmpty ? "#" : "# " + $0 }.joined(separator: "\n")
    }

    var standardText: String { Self.text(for: actions, bindings: [:]) }

    static func text(for actions: [Action], bindings: [String: [AshaKeyCombo]]) -> String {
        var lines = [header(), ""]
        var section: String?
        let width = actions.map(\.title.count).max() ?? 0
        for action in actions {
            if action.section != section {
                if section != nil { lines.append("") }
                lines.append("# " + action.section)
                section = action.section
            }
            let combos = bindings[action.id] ?? action.defaults
            let keys = combos.map(\.text).joined(separator: ", ")
            let name = action.title + ":"
            lines.append(keys.isEmpty ? name : name.padding(toLength: width + 2, withPad: " ", startingAt: 0) + keys)
        }
        return lines.joined(separator: "\n") + "\n"
    }

    // "cmd ," is a shortcut, not the end of one: a piece without a key takes the comma.
    static func splitCombos(_ value: String) -> [String] {
        let pieces = value.components(separatedBy: ",")
        var result: [String] = []
        var index = 0
        while index < pieces.count {
            var piece = pieces[index]
            let words = piece.split(whereSeparator: \.isWhitespace)
            if !words.isEmpty, index + 1 < pieces.count, words.allSatisfy({ ["cmd", "command", "ctrl", "control", "opt", "option", "alt", "shift", "fn", "⌘", "⌃", "⌥", "⇧"].contains($0.lowercased()) }) {
                piece += ","
                index += 1
                // The comma's own piece is empty, or starts the next shortcut.
                if !pieces[index].trimmingCharacters(in: .whitespaces).isEmpty { result.append(piece); piece = pieces[index] }
            }
            if !piece.trimmingCharacters(in: .whitespaces).isEmpty { result.append(piece) }
            index += 1
        }
        return result
    }

    static func parse(_ text: String, actions: [Action]) -> (bindings: [String: [AshaKeyCombo]], problems: [Problem], mentioned: Set<String>) {
        var names: [String: String] = [:]
        func normalized(_ name: String) -> String {
            name.trimmingCharacters(in: .whitespaces).lowercased().replacingOccurrences(of: "...", with: "…").folding(options: [.diacriticInsensitive], locale: nil)
        }
        for action in actions {
            names[normalized(action.id)] = action.id
            names[normalized(action.title)] = action.id
            for language in AshaLanguage.allCases { names[normalized(ashaText(action.id, in: language))] = action.id }
        }
        var bindings: [String: [AshaKeyCombo]] = [:]
        var owners: [AshaKeyCombo: String] = [:]
        var lineOf: [String: Int] = [:]
        var problems: [Problem] = []
        let titles = Dictionary(actions.map { ($0.id, $0.title) }, uniquingKeysWith: { first, _ in first })
        for (offset, raw) in text.components(separatedBy: .newlines).enumerated() {
            let number = offset + 1
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.hasPrefix("#") { continue }
            guard let colon = line.firstIndex(of: ":") else {
                problems.append(Problem(line: number, message: ashaText("No colon between the action and the keys", in: .current)))
                continue
            }
            let name = String(line[..<colon])
            guard let id = names[normalized(name)] else {
                problems.append(Problem(line: number, message: ashaText("No action called “%@”", name.trimmingCharacters(in: .whitespaces))))
                continue
            }
            if let earlier = lineOf[id] {
                problems.append(Problem(line: number, message: ashaText("“%@” is already on line %d; this line is used instead", titles[id] ?? id, earlier)))
                for combo in bindings[id] ?? [] where owners[combo] == id { owners[combo] = nil }
            }
            lineOf[id] = number
            var combos: [AshaKeyCombo] = []
            for piece in splitCombos(String(line[line.index(after: colon)...])) {
                let written = piece.trimmingCharacters(in: .whitespaces)
                switch AshaKeyCombo.parse(written) {
                case .success(let combo):
                    if let owner = owners[combo], owner != id {
                        problems.append(Problem(line: number, message: ashaText("%@ already belongs to “%@”; skipped", written, titles[owner] ?? owner)))
                    } else if !combos.contains(combo) {
                        combos.append(combo)
                        owners[combo] = id
                    }
                case .failure(let problem):
                    problems.append(Problem(line: number, message: describe(problem, in: written)))
                }
            }
            bindings[id] = combos
        }
        let mentioned = Set(bindings.keys)
        // Actions the file leaves out keep their standard shortcut, unless a line took it.
        for action in actions where bindings[action.id] == nil {
            let kept = action.defaults.filter { owners[$0] == nil }
            for combo in kept { owners[combo] = action.id }
            bindings[action.id] = kept
        }
        return (bindings, problems, mentioned)
    }

    static func describe(_ problem: AshaKeyCombo.Problem, in written: String) -> String {
        switch problem {
        case .unknown(let word): return ashaText("%@: unknown key “%@”", written, word)
        case .noKey: return ashaText("%@: no key after the modifiers", written)
        case .twoKeys(let first, let second): return ashaText("%@: two keys, %@ and %@; a shortcut has one", written, first, second)
        case .needsCommand: return ashaText("%@: needs cmd, ctrl or fn, or the key would stop typing", written)
        }
    }

    // MARK: Versions

    private func read(_ url: URL) -> String? { try? String(contentsOf: url, encoding: .utf8) }
    var current: String? { read(file) }

    var versions: [URL] {
        let names = (try? FileManager.default.contentsOfDirectory(at: historyFolder, includingPropertiesForKeys: nil)) ?? []
        return names.filter { $0.pathExtension == "txt" }.sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    var canUndo: Bool {
        guard let current else { return false }
        return versions.reversed().contains { read($0) != current }
    }

    @discardableResult
    func recordVersion() -> Bool {
        guard let text = current, text != versions.last.flatMap(read) else { return false }
        let manager = FileManager.default
        try? manager.createDirectory(at: historyFolder, withIntermediateDirectories: true)
        var name = formatter.string(from: Date())
        while manager.fileExists(atPath: historyFolder.appendingPathComponent(name + ".txt").path) { name += "+" }
        guard (try? text.write(to: historyFolder.appendingPathComponent(name + ".txt"), atomically: true, encoding: .utf8)) != nil else { return false }
        for old in versions.dropLast(Self.maximumVersions) { try? manager.removeItem(at: old) }
        return true
    }

    // Back one version; the undone one is dropped, so pressing again keeps going back.
    @discardableResult
    func undo() -> Bool {
        recordVersion()
        guard let present = current else { return false }
        let stack = versions
        guard let index = stack.lastIndex(where: { read($0) != present }), let text = read(stack[index]) else { return false }
        for undone in stack[(index + 1)...] { try? FileManager.default.removeItem(at: undone) }
        guard write(text) else { return false }
        reload()
        return true
    }

    // The standard shortcuts, as a change of its own that can be undone.
    @discardableResult
    func resetToStandard() -> Bool {
        recordVersion()
        guard write(standardText) else { return false }
        recordVersion()
        reload()
        return true
    }

    private func write(_ text: String) -> Bool {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return (try? text.write(to: file, atomically: true, encoding: .utf8)) != nil
    }

    // MARK: Watching

    func startWatching() {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        recordVersion()
        rearm()
    }

    private func rearm() {
        watchers.forEach { $0.cancel() }
        watchers.removeAll()
        for path in [file.path, folder.path] {
            let descriptor = open(path, O_EVTONLY)
            guard descriptor >= 0 else { continue }
            let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: descriptor, eventMask: [.write, .rename, .delete], queue: .main)
            source.setEventHandler { [weak self] in self?.fileChanged() }
            source.setCancelHandler { close(descriptor) }
            source.resume()
            watchers.append(source)
        }
    }

    private var lastApplied: String?

    private func fileChanged() {
        rearm()
        pending?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.current != self.lastApplied else { return }
            self.lastApplied = self.current
            self.recordVersion()
            self.reload()
        }
        pending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: work)
    }
}
