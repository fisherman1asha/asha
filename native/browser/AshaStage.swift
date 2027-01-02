import AppKit
import WebKit

// The song on the whole screen: the cover's colours folding slowly, the words filling with the
// voice, the record in its sleeve, and the pigeon made of the song's letters while nobody sings.
// music/stage.html draws it. The page has no network, cookies or storage; everything it shows
// is told to it here, and it answers only with a click on a line.
final class AshaStageView: NSView, WKScriptMessageHandler, WKNavigationDelegate {
    // The keys stay with the words' own view.
    private final class Page: WKWebView { override var acceptsFirstResponder: Bool { false } }

    // Weak, since the page's controller would otherwise keep this view forever.
    private final class Relay: NSObject, WKScriptMessageHandler {
        weak var owner: AshaStageView?
        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
            owner?.userContentController(controller, didReceive: message)
        }
    }

    var onSeek: ((Double) -> Void)?
    private let web: Page, file: URL
    private var ready = false, crashes = 0
    // The last of each kind, told again to a page that has just opened.
    private var said: [String: Any] = [:]

    init?(page: String) {
        guard let file = Bundle.main.url(forResource: page, withExtension: "html", subdirectory: "music") else { return nil }
        self.file = file
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.preferences.javaScriptCanOpenWindowsAutomatically = false
        web = Page(frame: .zero, configuration: configuration)
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = NSColor(white: 0.03, alpha: 1).cgColor
        let relay = Relay()
        relay.owner = self
        configuration.userContentController.add(relay, name: "asha")
        web.navigationDelegate = self
        web.setValue(false, forKey: "drawsBackground")
        web.allowsMagnification = false
        web.allowsBackForwardNavigationGestures = false
        web.allowsLinkPreview = false
        web.autoresizingMask = [.width, .height]
        addSubview(web)
        web.loadFileURL(file, allowingReadAccessTo: file)
        setAccessibilityElement(false)
    }
    required init?(coder: NSCoder) { fatalError() }

    override func layout() { super.layout(); web.frame = bounds }

    func close() {
        web.stopLoading()
        web.configuration.userContentController.removeScriptMessageHandler(forName: "asha")
        web.navigationDelegate = nil
    }

    // MARK: What the page is told

    private func tell(_ what: String, _ value: Any) {
        said[what] = value
        guard ready else { return }
        web.evaluateJavaScript("self.asha?.\(what)(\(AshaLettersView.json(value)))", completionHandler: nil)
    }

    func update(_ state: AshaMusicState) {
        let song = ["title": state.title, "artist": state.artist, "from": Self.service(of: state.host)]
        if said["song"] as? [String: String] != song { tell("song", song) }
    }

    func setTime(_ time: Double, playing: Bool, rate: Double, duration: Double) {
        guard time.isFinite, rate.isFinite else { return }
        tell("time", ["time": time, "playing": playing, "rate": rate, "duration": duration.isFinite ? duration : 0])
    }

    func setWords(_ lyrics: AshaLyrics?) {
        let lines = (lyrics?.lines ?? []).map { line -> [String: Any] in
            let backing = line.backing
            // Word times count the brackets too, so a line with an echo is filled evenly.
            let words = backing.isEmpty ? line.words.map { ["t": $0.time, "text": $0.text] as [String: Any] } : []
            return ["t": line.time, "text": line.main, "backing": backing, "words": words]
        }
        tell("words", ["lines": lines, "synced": lyrics?.synced ?? true])
    }

    func setCover(_ image: NSImage?) { tell("cover", image.flatMap(Self.small) ?? "") }

    func beat(bass: Float, level: Float) {
        guard ready, bass.isFinite, level.isFinite else { return }
        web.evaluateJavaScript("self.asha?.beat(\(bass),\(level))", completionHandler: nil)
    }

    private static func small(_ image: NSImage) -> String? {
        guard let source = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        let side = 640
        guard let context = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        context.interpolationQuality = .high
        // A wide cover fills the square from its middle.
        let scale = CGFloat(side) / CGFloat(max(1, min(source.width, source.height))), width = CGFloat(source.width) * scale, height = CGFloat(source.height) * scale
        context.draw(source, in: CGRect(x: (CGFloat(side) - width) / 2, y: (CGFloat(side) - height) / 2, width: width, height: height))
        guard let square = context.makeImage(), let data = NSBitmapImageRep(cgImage: square).representation(using: .jpeg, properties: [.compressionFactor: 0.88]) else { return nil }
        return "data:image/jpeg;base64," + data.base64EncodedString()
    }

    private static func service(of host: String) -> String {
        let known = [("soundcloud.com", "soundcloud"), ("music.youtube.com", "youtube music"), ("youtube.com", "youtube"), ("spotify.com", "spotify"),
                     ("music.apple.com", "apple music"), ("bandcamp.com", "bandcamp"), ("deezer.com", "deezer")]
        if let found = known.first(where: { host == $0.0 || host.hasSuffix("." + $0.0) }) { return found.1 }
        guard host.contains(".") else { return "" }
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }

    // MARK: What it answers

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.webView === web, message.frameInfo.isMainFrame, let body = message.body as? [String: Any], let type = body["type"] as? String else { return }
        switch type {
        case "ready":
            ready = true
            // The time first: the words are laid out by it.
            for what in ["time", "song", "words", "cover"] { if let value = said[what] { tell(what, value) } }
        case "seek": if let time = (body["value"] as? NSNumber)?.doubleValue, time.isFinite { onSeek?(time) }
        default: break
        }
    }

    // Nothing in the page can lead anywhere else.
    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction, decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        let url = navigationAction.request.url
        decisionHandler(url?.isFileURL == true && url?.path == file.path ? .allow : .cancel)
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        ready = false
        crashes += 1
        if crashes <= 2 { web.loadFileURL(file, allowingReadAccessTo: file) }
    }
}
