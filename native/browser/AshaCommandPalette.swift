import AppKit

// Commands in the address bar: every menu command by name, open tabs,
// bookmarks, themes and flags, plus typed commands with an argument such as
// "yt cats", "zoom 125" or "calc 2*(3+4)", as in fisherBrowser. Starting
// with ">" lists commands only.

struct AshaCommand {
    let id: String
    var title: String
    var detail: String = ""
    var keywords: [String] = []
    var shortcut: String = ""
    var symbol: String = "command"
    // A command typed as "<keyword> <argument>". The argument is required.
    var keyword: String?
    var argumentHint: String = ""
    // Shows what running with this argument gives, before running it.
    var preview: ((String) -> String?)?
    let run: (String) -> Void
}

struct AshaCommandMatch {
    let command: AshaCommand
    let argument: String
    var title: String { command.title }
    var detail: String {
        if command.keyword != nil {
            if argument.isEmpty { return command.argumentHint }
            return command.preview?(argument) ?? argument
        }
        return command.detail
    }
}

enum AshaCommandMatcher {
    private static let recentKey = "asha-browser-recent-commands"
    static var recent: [String] {
        get { UserDefaults.standard.stringArray(forKey: recentKey) ?? [] }
        set { UserDefaults.standard.set(Array(newValue.prefix(30)), forKey: recentKey) }
    }
    static func remember(_ command: AshaCommand) { recent = [command.id] + recent.filter { $0 != command.id } }

    // What the address bar offers for typed text: a "<keyword> <argument>"
    // command to put first, and other commands whose name starts like the text.
    static func addressBarMatches(_ text: String, _ commands: [AshaCommand]) -> (first: AshaCommandMatch?, more: [AshaCommandMatch]) {
        let query = text.trimmingCharacters(in: .whitespaces)
        if query.hasPrefix(">") {
            let rest = String(query.dropFirst()).trimmingCharacters(in: .whitespaces)
            let list = rest.isEmpty ? recent.compactMap { id in commands.first { $0.id == id } }.prefix(9).map { AshaCommandMatch(command: $0, argument: "") } : rank(rest, commands, recent: recent)
            return (nil, list.isEmpty && rest.isEmpty ? commands.prefix(9).map { AshaCommandMatch(command: $0, argument: "") } : list)
        }
        if let space = query.firstIndex(of: " ") {
            let head = query[..<space].lowercased()
            let argument = query[query.index(after: space)...].trimmingCharacters(in: .whitespaces)
            if !argument.isEmpty, let command = commands.first(where: { $0.keyword?.lowercased() == head }) {
                let match = AshaCommandMatch(command: command, argument: argument)
                // These words begin ordinary searches too ("new iphone", "find my mac"):
                // Return searches, and the command waits in the list. After ">" it comes first.
                return ["open", "new", "find", "zoom"].contains(head) ? (nil, [match]) : (match, [])
            }
        }
        guard query.count >= 3 else { return (nil, []) }
        // Only strong matches next to sites: the name or a keyword starts with the text.
        let lower = query.lowercased()
        let strong = commands.filter { command in
            command.keyword == nil && ([command.title] + command.keywords).contains { name in
                name.lowercased().hasPrefix(lower) || name.lowercased().split(separator: " ").contains { $0.hasPrefix(lower) && lower.count >= 3 }
            }
        }
        return (nil, rank(query, strong, recent: recent, limit: 1))
    }

    // Higher is better; nil when the query's letters don't all appear in order.
    static func score(_ query: String, _ text: String) -> Double? {
        let q = Array(query.lowercased()), t = Array(text.lowercased())
        guard !q.isEmpty else { return 0 }
        if text.lowercased().hasPrefix(query.lowercased()) { return 100 + Double(q.count) / Double(max(t.count, 1)) }
        var score = 0.0, ti = 0, previous = -2
        for ch in q {
            var found = false
            while ti < t.count {
                if t[ti] == ch {
                    let wordStart = ti == 0 || " ›-_./:".contains(t[ti - 1])
                    score += wordStart ? 8 : (ti == previous + 1 ? 5 : 1)
                    previous = ti; ti += 1; found = true
                    break
                }
                ti += 1
            }
            if !found { return nil }
        }
        return score - Double(t.count) * 0.02
    }

    static func rank(_ rawQuery: String, _ commands: [AshaCommand], recent: [String] = [], limit: Int = 9) -> [AshaCommandMatch] {
        let query = rawQuery.trimmingCharacters(in: .whitespaces)
        var results: [(AshaCommandMatch, Double)] = []
        // "<keyword> <argument>" goes straight to that command.
        if let space = query.firstIndex(of: " ") {
            let head = query[..<space].lowercased()
            let argument = query[query.index(after: space)...].trimmingCharacters(in: .whitespaces)
            for command in commands where command.keyword?.lowercased() == head {
                results.append((AshaCommandMatch(command: command, argument: argument), 10_000))
            }
        }
        for command in commands {
            let names = [command.title] + command.keywords + [command.keyword].compactMap { $0 }
            guard let best = names.compactMap({ score(query, $0) }).max() else { continue }
            if results.contains(where: { $0.0.command.id == command.id }) { continue }
            var total = best
            if let index = recent.firstIndex(of: command.id) { total += Double(30 - min(index, 29)) }
            results.append((AshaCommandMatch(command: command, argument: ""), total))
        }
        return results.sorted { $0.1 > $1.1 }.prefix(limit).map(\.0)
    }

    // Arithmetic for "calc": + - * / % ^, parentheses, decimals. No NSExpression,
    // which raises an uncatchable exception on bad input.
    static func calculate(_ text: String) -> Double? {
        var chars = Array(text.replacingOccurrences(of: ",", with: ".").replacingOccurrences(of: "×", with: "*").replacingOccurrences(of: "÷", with: "/").filter { !$0.isWhitespace })
        var index = 0
        func peek() -> Character? { index < chars.count ? chars[index] : nil }
        func number() -> Double? {
            if peek() == "(" { index += 1; let value = expression(); guard peek() == ")" else { return nil }; index += 1; return value }
            if peek() == "-" { index += 1; return number().map { -$0 } }
            if peek() == "+" { index += 1; return number() }
            let start = index
            while let c = peek(), c.isNumber || c == "." { index += 1 }
            return start == index ? nil : Double(String(chars[start..<index]))
        }
        func power() -> Double? {
            guard let base = number() else { return nil }
            if peek() == "^" { index += 1; guard let exponent = power() else { return nil }; return pow(base, exponent) }
            return base
        }
        func term() -> Double? {
            guard var value = power() else { return nil }
            while let op = peek(), "*/%".contains(op) {
                index += 1
                guard let right = power() else { return nil }
                switch op {
                case "*": value *= right
                case "/": value /= right
                default: value = value.truncatingRemainder(dividingBy: right)
                }
            }
            return value
        }
        func expression() -> Double? {
            guard var value = term() else { return nil }
            while let op = peek(), op == "+" || op == "-" {
                index += 1
                guard let right = term() else { return nil }
                value = op == "+" ? value + right : value - right
            }
            return value
        }
        guard !chars.isEmpty, let result = expression(), index == chars.count, result.isFinite else { return nil }
        chars.removeAll()
        return result
    }

    static func format(_ value: Double) -> String {
        if value == value.rounded(), abs(value) < 1e15 { return String(Int64(value)) }
        return String(format: "%.10g", value)
    }

    static func shortcut(for item: NSMenuItem) -> String {
        guard !item.keyEquivalent.isEmpty else { return "" }
        return AshaKeyCombo(key: item.keyEquivalent, modifiers: item.keyEquivalentModifierMask).symbols
    }

    // Every enabled command in the menu bar, named "Menu › Item".
    static func menuCommands(_ menu: NSMenu?, path: [String] = [], skipping skipped: Set<Selector> = []) -> [AshaCommand] {
        guard let menu else { return [] }
        menu.update()
        var commands: [AshaCommand] = []
        for item in menu.items where !item.isSeparatorItem && !item.isHidden {
            if let submenu = item.submenu {
                let title = submenu.title.isEmpty ? item.title : submenu.title
                commands += menuCommands(submenu, path: path + [title], skipping: skipped)
                continue
            }
            guard item.isEnabled, let action = item.action, !skipped.contains(action), !item.title.isEmpty else { continue }
            let target = item.target
            commands.append(AshaCommand(id: "menu:" + (path + [item.title]).joined(separator: "/"), title: item.title,
                                        detail: path.joined(separator: " › "), shortcut: shortcut(for: item), symbol: "filemenu.and.selection") { [weak item] _ in
                guard let item else { return }
                NSApp.sendAction(action, to: target, from: item)
            })
        }
        return commands
    }
}
