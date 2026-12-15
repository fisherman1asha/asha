import AppKit
import WebKit

// Run: swiftc -parse-as-library FlagsTests.swift <every Asha*.swift in build.sh except AshaBrowser.swift> -o /tmp/flags && /tmp/flags [snapshot.png]
@main struct FlagsTests {
    static func spin(_ seconds: Double, until done: () -> Bool) {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end, !done() { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
    }
    static func probe(_ js: String) -> Any? {
        let configuration = WKWebViewConfiguration()
        AshaFlags.shared.apply(to: configuration.preferences)
        let web = WKWebView(frame: NSRect(x: 0, y: 0, width: 400, height: 300), configuration: configuration)
        web.loadHTMLString("<select id=s></select>", baseURL: nil)
        spin(5) { !web.isLoading }
        var out: Any?; var finished = false
        web.evaluateJavaScript(js) { r, _ in out = r; finished = true }
        spin(5) { finished }
        return out
    }

    static func main() {
        NSApplication.shared.setActivationPolicy(.prohibited)
        UserDefaults.standard.removeObject(forKey: "asha-browser-flags")
        let flags = AshaFlags.shared
        precondition(flags.all.count > 100, "WebKit flags listed")
        precondition(flags.all.first?.group == .asha, "Asha flags first")
        precondition(!flags.isEnabled(AshaFlags.autocorrection) && flags.isEnabled(AshaFlags.tabHibernation))

        let key = "webkit.SelectShowPickerEnabled"
        guard let flag = flags.all.first(where: { $0.key == key }) else { fatalError("flag present") }
        let js = "typeof document.getElementById('s').showPicker"
        let before = probe(js) as? String
        flags.set(key, to: !flag.defaultValue)
        precondition(flags.override(key) == !flag.defaultValue && flags.changedCount == 1 && flags.needsRestart)
        let after = probe(js) as? String
        precondition(before != after, "flag reaches a new web view: \(before ?? "nil") → \(after ?? "nil")")

        flags.set(key, to: flag.defaultValue)
        precondition(flags.override(key) == nil, "setting the default clears the override")
        flags.set(AshaFlags.tabHibernation, to: false)
        precondition(!flags.isEnabled(AshaFlags.tabHibernation))
        precondition(AshaFlags.launchValue(AshaFlags.tabHibernation, default: true) == false, "saved")
        flags.resetAll()
        precondition(flags.changedCount == 0 && UserDefaults.standard.object(forKey: "asha-browser-flags") == nil)
        precondition(probe(js) as? String == before, "reset restores WebKit default")

        if let out = CommandLine.arguments.dropFirst().first {
            flags.set(AshaFlags.swipeNavigation, to: false)
            let view = AshaFlagsView(frame: NSRect(x: 0, y: 0, width: 960, height: 760))
            let window = NSWindow(contentRect: view.frame, styleMask: [.titled], backing: .buffered, defer: false)
            window.contentView = view
            view.layoutSubtreeIfNeeded()
            func controls(_ v: NSView) -> [NSControl] { (v as? NSControl).map { [$0] } ?? [] + v.subviews.flatMap(controls) }
            let found = controls(view).filter { $0 is NSPopUpButton || ($0 is NSButton && !($0 is NSPopUpButton)) }
            for control in found where !control.isHiddenOrHasHiddenAncestor {
                let frame = control.convert(control.bounds, to: nil)
                precondition(frame.width > 20 && frame.minX >= 0 && frame.maxX <= view.bounds.width, "control on screen: \(control) \(frame)")
            }
            precondition(found.filter { $0 is NSPopUpButton && !$0.isHiddenOrHasHiddenAncestor }.count > 100, "every flag has a picker")
            precondition(found.contains { ($0 as? NSButton)?.title == ashaText("Restart Asha") && !$0.isHidden }, "restart offered after a change")
            let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
            view.cacheDisplay(in: view.bounds, to: rep)
            try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out))
            flags.resetAll()
        }
        print("FlagsTests passed")
    }
}
