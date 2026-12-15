import AppKit

// Run: swiftc -parse-as-library ScrubberTests.swift <every Asha*.swift in build.sh except AshaBrowser.swift> -o /tmp/scrub && /tmp/scrub
@main struct ScrubberTests {
    static func descendants(_ v: NSView) -> [NSView] { v.subviews + v.subviews.flatMap(descendants) }

    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let window = NSWindow(contentRect: NSRect(x: 200, y: 200, width: 320, height: 720), styleMask: [.titled], backing: .buffered, defer: false)
        let panel = AshaMusicPanel()
        window.contentView = panel
        window.orderFrontRegardless()
        var seeks: [Double] = []
        panel.onCommand = { if case .seek(let t) = $0 { seeks.append(t) } }
        func state(_ time: Double) -> AshaMusicState { var s = AshaMusicState(); s.title = "T"; s.duration = 200; s.time = time; s.playing = true; s.effects = true; return s }
        panel.update(state(10), hasSource: true, autoMuffle: false)
        window.layoutIfNeeded()
        let scrubber = descendants(panel).compactMap { $0 as? AshaScrubber }.first!
        precondition(abs(panel.shownTime - 10) < 0.01)

        // A click at 75 %: the slider ends its tracking and seeks exactly once.
        // (A synthetic drag can't be held: NSSlider checks the real button.)
        func point(_ fraction: Double) -> NSPoint {
            let knob = (scrubber.cell as! NSSliderCell).knobRect(flipped: scrubber.isFlipped).width
            let x = knob / 2 + (scrubber.bounds.width - knob) * fraction
            return scrubber.convert(NSPoint(x: x, y: scrubber.bounds.midY), to: nil)
        }
        func mouse(_ type: NSEvent.EventType, _ at: NSPoint) -> NSEvent {
            NSEvent.mouseEvent(with: type, location: at, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                               context: nil, eventNumber: 0, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1)!
        }
        DispatchQueue.main.async {
            app.postEvent(mouse(.leftMouseUp, point(0.75)), atStart: false)
            window.sendEvent(mouse(.leftMouseDown, point(0.75)))
            precondition(!scrubber.isTracking, "released")
            precondition(seeks.count == 1 && abs(seeks[0] - 150) < 8, "one seek where clicked: \(seeks)")
            // The page reports the old time once more: the knob holds the new place.
            panel.update(state(11.5), hasSource: true, autoMuffle: false)
            precondition(abs(panel.shownTime - seeks[0]) < 0.01, "no jump back: \(panel.shownTime)")
            // Then it catches up and the scrubber follows the page again.
            panel.update(state(seeks[0] + 0.4), hasSource: true, autoMuffle: false)
            panel.update(state(seeks[0] + 2), hasSource: true, autoMuffle: false)
            precondition(abs(panel.shownTime - (seeks[0] + 2)) < 0.01, "follows again")
            // A seek the page ignores is let go after three seconds.
            panel.seek(to: 100)
            panel.update(state(40), hasSource: true, autoMuffle: false)
            precondition(abs(panel.shownTime - 100) < 0.01)
            DispatchQueue.main.asyncAfter(deadline: .now() + 3.2) {
                panel.update(state(41), hasSource: true, autoMuffle: false)
                precondition(abs(panel.shownTime - 41) < 0.01, "gives up on an ignored seek")
                // Keyboard: one step seeks at once.
                seeks.removeAll()
                scrubber.doubleValue = 60
                _ = scrubber.sendAction(scrubber.action, to: scrubber.target)
                precondition(seeks == [60], "keyboard seeks: \(seeks)")
                print("ScrubberTests passed")
                exit(0)
            }
        }
        app.run()
    }
}
