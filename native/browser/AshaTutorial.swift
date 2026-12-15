import AppKit
import SwiftUI

// The first launch on the Mac: the name, then what is different here, one
// step each, with the real shortcuts. Help › Asha Tour shows it again.
struct AshaTutorialView: View {
    let palette: AshaPalette
    let finish: () -> Void

    private enum Step: Int, CaseIterable { case welcome, engine, interface, music, reading, ready }
    @State private var step = Step.welcome
    @State private var engine = AshaEngine.current

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Spacer(minLength: 0)
            content
                .id(step)
                .transition(.asymmetric(insertion: .opacity.combined(with: .offset(y: 16)), removal: .opacity))
            Spacer(minLength: 24)
            HStack {
                if step != .welcome, step != .ready {
                    Button(ashaText("Skip")) { finish() }
                        .buttonStyle(.plain)
                        .foregroundStyle(Color(nsColor: palette.secondary))
                }
                Spacer()
                Button(step == .ready ? ashaText("Open Asha") : ashaText("Continue")) { advance() }
                    .keyboardShortcut(.defaultAction)
                    .controlSize(.large)
                    .tint(Color(nsColor: palette.accent))
            }
        }
        .padding(36)
        .frame(width: 560, height: 440)
        .foregroundStyle(Color(nsColor: palette.text))
        .background(Color(nsColor: palette.background))
    }

    @ViewBuilder private var content: some View {
        switch step {
        case .welcome:
            VStack(alignment: .leading, spacing: 8) {
                word(ashaText("welcome to"), size: 30)
                word("asha.", size: 76)
            }
        case .engine:
            VStack(alignment: .leading, spacing: 18) {
                word(ashaText("engine"), size: 46)
                VStack(alignment: .leading, spacing: 10) {
                    engineChoice(.webkit, ashaText("Made for the Mac: the least memory and battery, and it updates with macOS."))
                    engineChoice(.blink, ashaText("Chromium, like Google Chrome: for sites that work only in Chrome. Uses more memory."))
                }
                Text(ashaText("You can switch at any time in Settings › General, and you stay signed in to your sites."))
                    .font(.system(size: 13))
                    .foregroundStyle(Color(nsColor: palette.secondary))
                    .fixedSize(horizontal: false, vertical: true)
            }
        case .interface:
            section(ashaText("interface"), [
                (ashaText("Tabs live in the sidebar on the left; the button at its top shows or hides it."), nil),
                (ashaText("Go to the address bar"), "⌘L"),
                (ashaText("Every command, typed in the address bar"), "⌘K"),
                (ashaText("Full screen"), "⌃⌘F")
            ])
        case .music:
            section(ashaText("music"), [
                (ashaText("Whatever a site plays goes to the player, with slowed, sped up and effects on every site."), nil),
                (ashaText("Show or hide the player"), "⌃⌘M"),
                (ashaText("Play or pause"), "⌃⌘P"),
                (ashaText("Background Listening: only the playing tab stays, for music under a game"), "⌃⌘B")
            ])
        case .reading:
            section(ashaText("reading"), [
                (ashaText("Reader Mode"), "⇧⌘R"),
                (ashaText("Translate the page"), "⌥⌘T"),
                (ashaText("Picture in Picture"), "⇧⌘P"),
                (ashaText("Find on the page"), "⌘F")
            ])
        case .ready:
            VStack(alignment: .leading, spacing: 18) {
                word("asha.", size: 76)
                Text(ashaText("Ads and trackers are blocked on every site. This tour is in Help whenever you want it again."))
                    .font(.system(size: 16))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func word(_ text: String, size: CGFloat) -> some View {
        Text(text).font(.system(size: size, weight: .bold)).tracking(-size * 0.03)
    }

    private func section(_ title: String, _ rows: [(String, String?)]) -> some View {
        VStack(alignment: .leading, spacing: 18) {
            word(title, size: 46)
            VStack(alignment: .leading, spacing: 10) {
                ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                    HStack(alignment: .firstTextBaseline) {
                        Text(row.0).font(.system(size: 16)).fixedSize(horizontal: false, vertical: true)
                        if let keys = row.1 {
                            Spacer(minLength: 16)
                            Text(keys).font(.system(size: 15, weight: .medium)).foregroundStyle(Color(nsColor: palette.secondary))
                        }
                    }
                }
            }
        }
    }

    private func engineChoice(_ choice: AshaEngine, _ detail: String) -> some View {
        Button { engine = choice } label: {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: engine == choice ? "largecircle.fill.circle" : "circle")
                    .font(.system(size: 16))
                    .foregroundStyle(Color(nsColor: engine == choice ? palette.accent : palette.secondary))
                VStack(alignment: .leading, spacing: 3) {
                    Text(choice.title).font(.system(size: 16, weight: .semibold))
                    Text(detail).font(.system(size: 14)).foregroundStyle(Color(nsColor: palette.secondary))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(engine == choice ? .isSelected : [])
    }

    private func advance() {
        if step == .engine { AshaEngine.current = engine }
        var next = Step(rawValue: step.rawValue + 1)
        // Without Chromium in this build there is nothing to choose.
        if next == .engine, !AshaBlinkEngine.isAvailable { next = .interface }
        guard let next else { finish(); return }
        withAnimation(.smooth(duration: 0.4)) { step = next }
    }
}

// Shown once, over the browser window; closing it counts as seen.
final class AshaTutorial: NSObject, NSWindowDelegate {
    static let shared = AshaTutorial()
    private static let seenKey = "asha-mac-tutorial-seen"
    private var window: NSWindow?

    var wasSeen: Bool { UserDefaults.standard.bool(forKey: Self.seenKey) }

    func show(over parent: NSWindow?) {
        if let window { window.makeKeyAndOrderFront(nil); return }
        let view = AshaTutorialView(palette: AshaThemeStore.shared.selected.palette) { [weak self] in self?.close() }
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 560, height: 440), styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false)
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isMovableByWindowBackground = true
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: view)
        window.delegate = self
        if let parent {
            let frame = parent.frame
            window.setFrameOrigin(NSPoint(x: frame.midX - 280, y: frame.midY - 220))
        } else {
            window.center()
        }
        self.window = window
        window.makeKeyAndOrderFront(nil)
    }

    func close() { window?.close() }

    func windowWillClose(_ notification: Notification) {
        UserDefaults.standard.set(true, forKey: Self.seenKey)
        window = nil
    }
}
