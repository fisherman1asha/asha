import AppKit

// Run: swiftc -parse-as-library ChromeStylesTests.swift AshaChromeStyles.swift AshaLocalization.swift -o /tmp/styles && /tmp/styles
@main struct ChromeStylesTests {
    static func spin(_ seconds: Double, until done: () -> Bool = { false }) {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end, !done() { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
    }

    static func main() {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("asha-styles-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let bundleDir = root.appendingPathComponent("Bundle")
        try! FileManager.default.createDirectory(at: bundleDir.appendingPathComponent("chrome/designs"), withIntermediateDirectories: true)
        try! "/* standard */".write(to: bundleDir.appendingPathComponent("chrome/chrome.css"), atomically: true, encoding: .utf8)
        try! "/* shipped */".write(to: bundleDir.appendingPathComponent("chrome/designs/Glass.css"), atomically: true, encoding: .utf8)
        let styles = AshaChromeStyles(folder: root.appendingPathComponent("Support"), bundle: Bundle(path: bundleDir.path)!)
        func put(_ text: String) { try! text.write(to: styles.file, atomically: true, encoding: .utf8) }

        precondition(styles.defaultStylesheet == "/* standard */")
        precondition(styles.designs.map(\.name) == [ashaText("Standard"), "Glass"] && styles.designs.allSatisfy(\.builtIn))
        precondition(!styles.canUndo && !styles.undo(), "nothing to undo without a file")

        // Edits from any editor become versions; undo walks back through them.
        styles.startWatching()
        put("a"); spin(1.5) { styles.versions.count == 1 }
        precondition(styles.versions.count == 1, "first save kept")
        try! "b".write(to: styles.file, atomically: false, encoding: .utf8)
        spin(1.5) { styles.versions.count == 2 }
        precondition(styles.versions.count == 2, "in-place write kept")
        put("c"); spin(1.5) { styles.versions.count == 3 }
        precondition(styles.versions.count == 3, "atomic swap kept")
        precondition(!styles.recordVersion(), "unchanged content is not kept twice")

        precondition(styles.canUndo && styles.undo() && styles.current == "b", "undo → b")
        spin(1)
        precondition(styles.undo() && styles.current == "a", "undo again → a, not back to c")
        spin(1)
        precondition(!styles.canUndo && !styles.undo() && styles.current == "a", "first version is the end")

        // An edit made without the watcher noticing is kept before undoing it.
        put("d")
        precondition(styles.undo() && styles.current == "a", "unrecorded edit undone")
        spin(1)

        // Reset and designs are changes of their own and can be undone.
        precondition(styles.resetToDefault() && styles.current == "/* standard */")
        precondition(styles.undo() && styles.current == "a", "reset undone")
        spin(1)
        put("neon look"); spin(1.5)
        let saved = styles.saveDesign(named: "  Неон: v2/ok ")!
        precondition(saved.name == "Неон  v2 ok" && !saved.builtIn, "name cleaned: \(saved.name)")
        precondition(styles.designs.contains(saved))
        precondition(styles.apply(styles.designs.first { $0.name == "Glass" }!) && styles.current == "/* shipped */")
        precondition(styles.undo() && styles.current == "neon look", "design undone")
        spin(1)
        precondition(styles.apply(saved) && styles.current == "neon look")
        precondition(styles.saveDesign(named: " .. ") == nil, "empty name refused")
        styles.delete(saved)
        precondition(!styles.designs.contains(saved))
        styles.delete(styles.designs[0])
        precondition(styles.designs.count == 2, "built-in designs stay")

        for index in 0..<(AshaChromeStyles.maximumVersions + 5) { _ = styles.replace(with: "v\(index)") }
        precondition(styles.versions.count == AshaChromeStyles.maximumVersions, "history is bounded")
        print("ChromeStylesTests passed")
        exit(0)
    }
}
