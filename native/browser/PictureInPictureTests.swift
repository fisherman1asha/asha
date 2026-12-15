import AppKit
import WebKit

// Run: swiftc -parse-as-library PictureInPictureTests.swift AshaPictureInPicture.swift AshaLocalization.swift -o /tmp/pip && /tmp/pip "$PWD/pip-test"
// Needs a window: WebKit only plays and floats a video that is on screen.
final class Recorder: NSObject, WKNavigationDelegate {
    var loaded = false
    var states: [Bool] = []
    var frames: [WKFrameInfo] = []
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { loaded = true }
}

@main struct PictureInPictureTests {
    static func spin(_ seconds: Double, until done: () -> Bool = { false }) {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end, !done() { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
    }
    static func eval(_ web: WKWebView, _ js: String) -> Any? {
        var out: Any?; var finished = false
        web.evaluateJavaScript(js) { r, _ in out = r; finished = true }
        spin(5) { finished }
        return out
    }
    static func evalFrame(_ web: WKWebView, _ frame: WKFrameInfo, _ js: String) -> Any? {
        var out: Any?; var finished = false
        web.evaluateJavaScript(js, in: frame, in: .page) { r in if case .success(let v) = r { out = v }; finished = true }
        spin(5) { finished }
        return out
    }

    static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        let directory = URL(fileURLWithPath: CommandLine.arguments[1])
        let window = NSWindow(contentRect: NSRect(x: 80, y: 80, width: 900, height: 700), styleMask: [.titled], backing: .buffered, defer: false)
        let configuration = WKWebViewConfiguration()
        configuration.mediaTypesRequiringUserActionForPlayback = []
        AshaPictureInPicture.enable(on: configuration)
        configuration.userContentController.addUserScript(AshaPictureInPicture.userScript)
        let handler = AshaPictureInPictureHandler()
        let recorder = Recorder()
        handler.onChange = { _, active, _ in recorder.states.append(active) }
        handler.onMedia = { _, frame in if !frame.isMainFrame { recorder.frames.append(frame) } }
        configuration.userContentController.add(handler, name: AshaPictureInPicture.handlerName)
        let web = WKWebView(frame: window.contentView!.bounds, configuration: configuration)
        web.navigationDelegate = recorder
        window.contentView!.addSubview(web)
        window.orderFrontRegardless()
        web.loadFileURL(directory.appendingPathComponent("index.html"), allowingReadAccessTo: directory)
        spin(10) { recorder.loaded }
        precondition(recorder.loaded, "page loaded")
        precondition(eval(web, "v.webkitSupportsPresentationMode('picture-in-picture')") as? Bool == true, "WebKit allows Picture in Picture")
        _ = eval(web, "v.play(); 1")
        spin(5) { eval(web, "!v.paused && v.readyState > 2") as? Bool == true && !recorder.frames.isEmpty }
        precondition(!recorder.frames.isEmpty, "embedded player reported")

        // The button appears over the video even with an overlay on top of it.
        _ = eval(web, "dispatchEvent(new PointerEvent('pointermove', { clientX: 320, clientY: 180 })); 1")
        spin(0.4)
        let shown = eval(web, "(() => { const h = document.querySelector('asha-pip-button'); const r = h?.getBoundingClientRect(); return h && h.style.display === 'block' && r.left > 560 && r.left < 640 && r.top > 140 && r.top < 200; })()")
        if shown as? Bool != true { FileHandle.standardError.write("\(eval(web, "(() => { const h = document.querySelector('asha-pip-button'); const r = h?.getBoundingClientRect(); return JSON.stringify([!!h, h?.style.display, r, v.readyState, v.videoWidth, v.duration, v.getBoundingClientRect(), innerWidth]) })()") as Any)\n".data(using: .utf8)!) }
        precondition(shown as? Bool == true, "button shown at the video's right edge")
        _ = eval(web, "dispatchEvent(new PointerEvent('pointermove', { clientX: 800, clientY: 600 })); 1")
        spin(0.4)
        precondition(eval(web, "document.querySelector('asha-pip-button').style.display") as? String == "none", "button hidden away from the video")

        // The button enters PiP despite disablePictureInPicture, and page clicks don't reach the page.
        _ = eval(web, "window.pageClicks = 0; document.addEventListener('click', () => pageClicks++); dispatchEvent(new PointerEvent('pointermove', { clientX: 320, clientY: 180 })); 1")
        spin(0.4)
        _ = eval(web, "document.querySelector('asha-pip-button').click(); 1")
        spin(8) { recorder.states.last == true }
        precondition(recorder.states.last == true, "button entered Picture in Picture")
        precondition(eval(web, "v.webkitPresentationMode") as? String == "picture-in-picture")
        precondition(eval(web, "pageClicks") as? Int == 0, "click stayed in the button")

        precondition(eval(web, AshaPictureInPicture.toggleScript) as? String == "exited")
        spin(8) { recorder.states.last == false }
        if recorder.states.last != false { FileHandle.standardError.write("\(recorder.states) \(eval(web, "[v.webkitPresentationMode, String(document.pictureInPictureElement?.id)].join(' ')") as Any)\n".data(using: .utf8)!) }
        precondition(recorder.states.last == false, "toggle left Picture in Picture")
        precondition(eval(web, "v.paused") as? Bool == false, "video keeps playing after leaving")

        // Leaving a tab: only a video playing with sound floats; it returns when the tab does.
        _ = eval(web, "v.muted = true; 1")
        precondition(eval(web, AshaPictureInPicture.autoEnterScript) as? String == "none", "muted video stays inline")
        _ = eval(web, "v.muted = false; 1")
        precondition(eval(web, AshaPictureInPicture.autoEnterScript) as? String == "entered")
        spin(8) { recorder.states.last == true }
        web.removeFromSuperview()
        spin(1)
        precondition(eval(web, "v.webkitPresentationMode") as? String == "picture-in-picture", "stays floating while the tab is parked")
        window.contentView!.addSubview(web)
        precondition(eval(web, AshaPictureInPicture.autoExitScript) as? String == "exited")
        spin(8) { recorder.states.last == false }
        precondition(recorder.states.last == false)
        precondition(eval(web, AshaPictureInPicture.toggleScript) as? String == "entered")
        spin(8) { recorder.states.last == true }
        precondition(eval(web, AshaPictureInPicture.autoExitScript) as? String == "none", "a video the person floated stays floating")
        _ = eval(web, AshaPictureInPicture.exitScript)
        spin(8) { recorder.states.last == false }

        // An embedded player is reached through its frame.
        _ = eval(web, "v.pause(); 1")
        let frame = recorder.frames.last!
        precondition(evalFrame(web, frame, AshaPictureInPicture.toggleScript) as? String == "entered", "frame toggle")
        spin(8) { evalFrame(web, frame, "e.webkitPresentationMode") as? String == "picture-in-picture" }
        precondition(evalFrame(web, frame, "e.webkitPresentationMode") as? String == "picture-in-picture", "embedded video floats")
        _ = evalFrame(web, frame, AshaPictureInPicture.exitScript)
        spin(2)

        // Turning the button off hides it.
        _ = eval(web, AshaPictureInPicture.buttonScript(false))
        _ = eval(web, "dispatchEvent(new PointerEvent('pointermove', { clientX: 320, clientY: 180 })); 1")
        spin(0.4)
        precondition(eval(web, "document.querySelector('asha-pip-button').style.display") as? String == "none", "button can be turned off")
        print("Picture in Picture tests passed")
        exit(0)
    }
}
