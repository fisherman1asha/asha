import AppKit
import WebKit

// Run: swiftc -parse-as-library ChromeImagesTests.swift <every Asha*.swift in build.sh except AshaBrowser.swift> -o /tmp/images && /tmp/images [--network]
final class Loaded: NSObject, WKNavigationDelegate {
    var done = false
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { done = true }
}

@main struct ChromeImagesTests {
    static func spin(_ seconds: Double, until done: () -> Bool = { false }) {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end, !done() { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
    }
    static func png(_ width: Int, _ height: Int) -> Data {
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        return rep.representation(using: .png, properties: [:])!
    }

    static func main() {
        NSApplication.shared.setActivationPolicy(.prohibited)
        let manager = FileManager.default
        let root = manager.temporaryDirectory.appendingPathComponent("asha-images-\(UUID().uuidString)")
        defer { try? manager.removeItem(at: root) }
        try! manager.createDirectory(at: root, withIntermediateDirectories: true)

        // Reading and rewriting CSS.
        let css = """
        .a { background: url("images/cat.gif") } .b { background: url(images/sky%20blue.png) center }
        .c { background: url('https://example.com/x.gif') } .d { background-image: url(https://cdn.site/p.webp?w=2) }
        .e { background: url("data:image/svg+xml;utf8,<svg/>") } .f { background: url(http://plain.site/a.png) }
        """
        precondition(AshaChromeImages.localNames(in: css) == ["cat.gif", "sky blue.png"], "\(AshaChromeImages.localNames(in: css))")
        precondition(AshaChromeImages.remoteURLs(in: css).map(\.absoluteString) == ["https://example.com/x.gif", "https://cdn.site/p.webp?w=2", "http://plain.site/a.png"])
        let page = AshaChromeImages.pageStylesheet(css)
        precondition(page.contains(#"url("asha-image:///cat.gif")"#) && page.contains(#"url("asha-image:///sky%20blue.png")"#))
        precondition(!page.contains("https://") && !page.contains("http://"), "web links never reach the page")
        precondition(page.contains("data:image/svg+xml"), "inline pictures stay")
        let rewritten = AshaChromeImages.replacing(URL(string: "https://cdn.site/p.webp?w=2")!, with: "p-1234.webp", in: css)
        precondition(rewritten.contains(#"background-image: url("images/p-1234.webp")"#) && rewritten.contains("example.com/x.gif"))

        // Pictures are recognized by their bytes.
        precondition(AshaChromeImages.type(of: png(2, 2)) == .png)
        precondition(AshaChromeImages.type(of: Data("GIF89a....".utf8)) == .gif)
        precondition(AshaChromeImages.type(of: Data([0xFF, 0xD8, 0xFF, 0xE0])) == .jpeg)
        precondition(AshaChromeImages.type(of: Data("<?xml version='1.0'?><svg xmlns='http://www.w3.org/2000/svg'/>".utf8)) == .svg)
        precondition(AshaChromeImages.type(of: Data("<html>not a picture</html>".utf8)) == nil)
        precondition(AshaChromeImages.fileName(for: png(2, 2), type: .png, suggested: "My Cat!!.PNG").hasPrefix("my-cat-") && AshaChromeImages.fileName(for: png(2, 2), type: .png, suggested: "x").hasSuffix(".png"))

        // Store: adding pictures, designs that carry them, applying and deleting.
        let bundle = root.appendingPathComponent("Bundle/chrome"); try! manager.createDirectory(at: bundle, withIntermediateDirectories: true)
        try! "/* standard */".write(to: bundle.appendingPathComponent("chrome.css"), atomically: true, encoding: .utf8)
        let styles = AshaChromeStyles(folder: root.appendingPathComponent("Support"), bundle: Bundle(path: root.appendingPathComponent("Bundle").path)!)
        let source = root.appendingPathComponent("cat.png"); try! png(4, 3).write(to: source)
        let notPicture = root.appendingPathComponent("fake.png"); try! "nope".write(to: notPicture, atomically: true, encoding: .utf8)
        let names = styles.addImages([source, notPicture])
        precondition(names.count == 1 && manager.fileExists(atPath: styles.imagesFolder.appendingPathComponent(names[0]).path), "only the real picture")
        precondition(styles.addImages([source]) == names, "same picture, same name")
        precondition(styles.replace(with: ".s { background: url(\"images/\(names[0])\") }"))
        let design = styles.saveDesign(named: "Cats")!
        precondition(design.folder?.lastPathComponent == "Cats" && manager.fileExists(atPath: design.folder!.appendingPathComponent("images/\(names[0])").path), "design keeps its picture")
        precondition(styles.designs.contains(design) && styles.designExists(named: "Cats"))
        try! manager.removeItem(at: styles.imagesFolder)
        precondition(styles.resetToDefault())
        precondition(styles.apply(design) && manager.fileExists(atPath: styles.imagesFolder.appendingPathComponent(names[0]).path), "applying brings the picture back")
        precondition(styles.current?.contains(names[0]) == true)
        let plain = styles.saveDesign(named: "Cats")!
        precondition(plain.folder != nil && styles.designs.filter { $0.name == "Cats" }.count == 1, "saving again replaces")
        styles.delete(plain)
        precondition(!styles.designExists(named: "Cats"))

        // A version with web links is not kept until its pictures are local.
        let before = styles.versions.count
        try! ".x { background: url(http://insecure.example/a.png) }".write(to: styles.file, atomically: true, encoding: .utf8)
        precondition(!styles.recordVersion() && styles.versions.count == before)
        var finished = false
        styles.localizeImages { finished = true }
        spin(5) { finished }
        precondition(finished && styles.downloadFailures.count == 1 && styles.current?.contains("insecure.example") == true, "http refused, link left as written")
        precondition(styles.versions.count == before + 1, "kept after trying")

        // The interface page gets pictures through the private scheme, and only from the folder.
        let configuration = WKWebViewConfiguration()
        configuration.setURLSchemeHandler(AshaChromeImageHandler(folder: { styles.imagesFolder }), forURLScheme: AshaChromeImages.scheme)
        let web = WKWebView(frame: NSRect(x: 0, y: 0, width: 300, height: 200), configuration: configuration)
        let loaded = Loaded(); web.navigationDelegate = loaded
        try! "secret".write(to: styles.folder.appendingPathComponent("chrome-secret.txt"), atomically: true, encoding: .utf8)
        let divStyle = AshaChromeImages.pageStylesheet("background: url(\"images/" + names[0] + "\")")
        web.loadHTMLString("""
        <img id=a src="asha-image:///\(names[0])"><img id=b src="asha-image:///../chrome-secret.txt"><img id=c src="asha-image:///missing.png">
        <div id=d style='width:10px;height:10px;\(divStyle)'></div>
        """, baseURL: nil)
        spin(5) { loaded.done }
        var result: Any?
        web.evaluateJavaScript("[a.naturalWidth, b.naturalWidth, c.naturalWidth, getComputedStyle(d).backgroundImage].join(' ')") { r, _ in result = r }
        spin(3) { result != nil }
        let parts = (result as? String ?? "").split(separator: " ")
        precondition(parts.count >= 4 && parts[0] == "4" && parts[1] == "0" && parts[2] == "0" && parts[3].contains("asha-image"), "scheme: \(result ?? "nil")")

        if CommandLine.arguments.contains("--network") {
            try! ".n { background: url(\"https://upload.wikimedia.org/wikipedia/commons/2/2c/Rotating_earth_%28large%29.gif\") }"
                .write(to: styles.file, atomically: true, encoding: .utf8)
            var downloaded = false
            styles.localizeImages { downloaded = true }
            spin(30) { downloaded }
            let text = styles.current ?? ""
            let local = AshaChromeImages.localNames(in: text)
            precondition(styles.downloadFailures.isEmpty && local.count == 1 && local[0].hasSuffix(".gif"), "network: \(text) \(styles.downloadFailures)")
            precondition(AshaChromeImages.remoteURLs(in: text).isEmpty && styles.versions.last.flatMap { try? String(contentsOf: $0, encoding: .utf8) } == text)
            print("network: downloaded \(local[0])")
        }
        print("ChromeImagesTests passed")
        exit(0)
    }
}
