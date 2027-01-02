// A stand-in for Asha 0.1 that updates itself to the newest real release, to try the
// updater for real. Built and run by asha-update.command in a temporary folder.
import AppKit
func ashaText(_ text: String) -> String { text }
func ashaText(_ format: String, _ first: CVarArg, _ rest: CVarArg...) -> String { String(format: format, arguments: [first] + rest) }
final class AshaFlags { static let shared = AshaFlags(); static let updates = "asha.updates"; func isEnabled(_ key: String) -> Bool { true } }
func note(_ text: String) { print(text); fflush(stdout) }
func expect(_ fine: Bool, _ what: String) { note((fine ? "ok   " : "FAIL ") + what); if !fine { exit(1) } }

@main struct Check {
    static func main() {
        expect(AshaUpdate.isNewer("v0.10", than: "0.9.2") && !AshaUpdate.isNewer("0.3", than: "0.3.0") && !AshaUpdate.isNewer("0.2", than: "0.3.0") && !AshaUpdate.isNewer("oops", than: "0.1"), "versions compare as numbers")
        func answer(_ change: (inout [String: Any], inout [String: Any]) -> Void) -> Data {
            var asset: [String: Any] = ["name": "Asha.dmg", "size": 5, "digest": "sha256:" + String(repeating: "a", count: 64), "browser_download_url": "https://github.com/fisherman1asha/asha/releases/download/v9/Asha.dmg"], body: [String: Any] = ["tag_name": "v9"]
            change(&body, &asset); body["assets"] = [asset]
            return try! JSONSerialization.data(withJSONObject: body)
        }
        expect(AshaUpdate.release(from: answer { _, _ in })?.version == "9", "a proper release is read")
        expect(AshaUpdate.release(from: answer { _, a in a["browser_download_url"] = "https://github.com/someone/asha/releases/download/v9/Asha.dmg" }) == nil, "a file from another place is refused")
        expect(AshaUpdate.release(from: answer { _, a in a["browser_download_url"] = "http://github.com/fisherman1asha/asha/releases/download/v9/Asha.dmg" }) == nil, "a file without https is refused")
        expect(AshaUpdate.release(from: answer { _, a in a["digest"] = nil }) == nil, "a file without a checksum is refused")
        expect(AshaUpdate.release(from: answer { b, _ in b["prerelease"] = true }) == nil, "a trial release is skipped")
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        var last = ""
        AshaUpdate.answer = { title in note("asked: " + title); if title.contains("didn't") || title.contains("newest") { note("FAIL " + title); exit(1) }; if title.contains("is ready") { DispatchQueue.main.async { NSApp.terminate(nil) }; return false }; return true }
        NotificationCenter.default.addObserver(forName: AshaUpdate.changed, object: nil, queue: .main) { _ in
            let title = AshaUpdate.shared.menuTitle
            if case .loading(_, let percent) = AshaUpdate.shared.state, percent % 20 != 0 { return }
            if title != last { note("     " + title); last = title }
            if case .failed(_, let why) = AshaUpdate.shared.state { note("FAIL " + why); exit(1) }
        }
        // Without opening: a second Asha would only confuse macOS.
        UserDefaults.standard.register(defaults: [:])
        AshaUpdate.shared.start()
        DispatchQueue.main.async { AshaUpdate.shared.act() }
        DispatchQueue.main.asyncAfter(deadline: .now() + 900) { note("FAIL took too long"); exit(1) }
        app.run()
    }
}
