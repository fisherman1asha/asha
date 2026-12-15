import AppKit
import Carbon

// Shortcuts that work from any app, with no click: Option-Command-J talks to
// the chat, Option-Command-O attaches files (what's selected in Finder, or a
// file dialog otherwise).
final class AshaGlobalKeys {
    static let shared = AshaGlobalKeys()
    private var handlers: [UInt32: () -> Void] = [:]
    private var refs: [EventHotKeyRef] = []
    private var installed = false

    func register(keyCode: Int, modifiers: Int, _ handler: @escaping () -> Void) {
        install()
        let id = UInt32(handlers.count + 1)
        handlers[id] = handler
        var ref: EventHotKeyRef?
        let status = RegisterEventHotKey(UInt32(keyCode), UInt32(modifiers), EventHotKeyID(signature: OSType(0x41534841), id: id),
                                         GetApplicationEventTarget(), 0, &ref)
        if status == noErr, let ref { refs.append(ref) } else { NSLog("Asha: global shortcut %d is taken (%d)", keyCode, status) }
    }

    fileprivate func fire(_ id: UInt32) { handlers[id]?() }

    private func install() {
        guard !installed else { return }
        installed = true
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
            var key = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
                              MemoryLayout<EventHotKeyID>.size, nil, &key)
            let id = key.id
            DispatchQueue.main.async { AshaGlobalKeys.shared.fire(id) }
            return noErr
        }, 1, &spec, nil, nil)
    }

    // The files selected in Finder, when Finder is in front.
    static func finderSelection() -> [URL] {
        let source = """
        tell application "Finder"
            set out to ""
            repeat with f in (get selection as alias list)
                set out to out & POSIX path of f & linefeed
            end repeat
            return out
        end tell
        """
        var error: NSDictionary?
        guard let text = NSAppleScript(source: source)?.executeAndReturnError(&error).stringValue else { return [] }
        return text.split(separator: "\n").map { URL(fileURLWithPath: String($0)) }
            .filter { !$0.hasDirectoryPath && FileManager.default.fileExists(atPath: $0.path) }
    }
}
