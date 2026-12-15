import AppKit
import CryptoKit
import UniformTypeIdentifiers
import WebKit

// Pictures and GIFs for chrome.css. They live in "Asha Browser/Images" and a
// stylesheet names them as url("images/cat.gif"). A link to a picture on the
// web, url("https://…"), is downloaded once into that folder and the link is
// replaced, so the interface itself never touches the network.
enum AshaChromeImages {
    static let scheme = "asha-image"
    static let maximumBytes = 20 * 1_024 * 1_024
    static let allowedTypes: [UTType] = [.png, .jpeg, .gif, .webP, .svg, .heic, .bmp, .tiff, .ico]

    // url("images/x.gif"), url('images/x.gif') and url(images/x.gif).
    private static let localPattern = try! NSRegularExpression(pattern: #"url\(\s*(['"]?)images/([^'")\s]+)\1\s*\)"#, options: [.caseInsensitive])
    private static let remotePattern = try! NSRegularExpression(pattern: #"url\(\s*(['"]?)(https?://[^'")\s]+)\1\s*\)"#, options: [.caseInsensitive])

    static func localNames(in css: String) -> [String] {
        let range = NSRange(css.startIndex..., in: css)
        var names: [String] = []
        for match in localPattern.matches(in: css, range: range) {
            guard let r = Range(match.range(at: 2), in: css) else { continue }
            let name = String(css[r]).removingPercentEncoding ?? String(css[r])
            if !names.contains(name) { names.append(name) }
        }
        return names
    }

    static func remoteURLs(in css: String) -> [URL] {
        let range = NSRange(css.startIndex..., in: css)
        var urls: [URL] = []
        for match in remotePattern.matches(in: css, range: range) {
            guard let r = Range(match.range(at: 2), in: css), let url = URL(string: String(css[r])), !urls.contains(url) else { continue }
            urls.append(url)
        }
        return urls
    }

    // What the interface page gets: local pictures through the private scheme,
    // web links that are not downloaded yet as nothing.
    static func pageStylesheet(_ css: String) -> String {
        var text = localPattern.stringByReplacingMatches(in: css, range: NSRange(css.startIndex..., in: css), withTemplate: "url(\"\(scheme):///$2\")")
        text = remotePattern.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: "none")
        return text
    }

    static func replacing(_ url: URL, with name: String, in css: String) -> String {
        let escaped = NSRegularExpression.escapedPattern(for: url.absoluteString)
        let pattern = try! NSRegularExpression(pattern: #"url\(\s*(['"]?)"# + escaped + #"\1\s*\)"#)
        return pattern.stringByReplacingMatches(in: css, range: NSRange(css.startIndex..., in: css), withTemplate: "url(\"images/\(NSRegularExpression.escapedTemplate(for: name))\")")
    }

    static func type(of data: Data, fileName: String? = nil) -> UTType? {
        let bytes = [UInt8](data.prefix(16))
        func starts(_ prefix: [UInt8]) -> Bool { bytes.count >= prefix.count && Array(bytes.prefix(prefix.count)) == prefix }
        if starts([0x89, 0x50, 0x4E, 0x47]) { return .png }
        if starts([0xFF, 0xD8, 0xFF]) { return .jpeg }
        if starts([0x47, 0x49, 0x46, 0x38]) { return .gif }
        if starts([0x52, 0x49, 0x46, 0x46]), bytes.count >= 12, Array(bytes[8..<12]) == [0x57, 0x45, 0x42, 0x50] { return .webP }
        if starts([0x42, 0x4D]) { return .bmp }
        if starts([0x49, 0x49, 0x2A, 0x00]) || starts([0x4D, 0x4D, 0x00, 0x2A]) { return .tiff }
        if bytes.count >= 12, Array(bytes[4..<8]) == Array("ftyp".utf8), ["heic", "heix", "mif1", "msf1"].contains(String(decoding: bytes[8..<12], as: UTF8.self)) { return .heic }
        if starts([0x00, 0x00, 0x01, 0x00]) { return .ico }
        let head = String(decoding: data.prefix(1_024), as: UTF8.self).lowercased()
        if head.contains("<svg") { return .svg }
        return nil
    }

    static func fileName(for data: Data, type: UTType, suggested: String) -> String {
        var base = AshaChromeStyles.cleanName((suggested as NSString).deletingPathExtension)
            .replacingOccurrences(of: " ", with: "-").lowercased()
        base = String(base.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) || $0 == "-" || $0 == "_" }.prefix(40))
        if base.isEmpty { base = "image" }
        let hash = SHA256.hash(data: data).prefix(4).map { String(format: "%02x", $0) }.joined()
        return "\(base)-\(hash).\(type.preferredFilenameExtension ?? "img")"
    }
}

// Serves files from the Images folder to the interface page, and nothing else.
final class AshaChromeImageHandler: NSObject, WKURLSchemeHandler {
    let folder: () -> URL
    init(folder: @escaping () -> URL) { self.folder = folder }

    func webView(_ webView: WKWebView, start task: WKURLSchemeTask) {
        let root = folder().standardizedFileURL
        guard let url = task.request.url, let name = url.path.removingPercentEncoding?.trimmingCharacters(in: CharacterSet(charactersIn: "/")),
              !name.isEmpty else { return fail(task) }
        let file = root.appendingPathComponent(name).standardizedFileURL
        guard file.path.hasPrefix(root.path + "/"), let data = try? Data(contentsOf: file), data.count <= AshaChromeImages.maximumBytes,
              let type = AshaChromeImages.type(of: data) else { return fail(task) }
        let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1",
                                       headerFields: ["Content-Type": type.preferredMIMEType ?? "application/octet-stream", "Content-Length": "\(data.count)"])!
        task.didReceive(response)
        task.didReceive(data)
        task.didFinish()
    }

    func webView(_ webView: WKWebView, stop task: WKURLSchemeTask) {}

    private func fail(_ task: WKURLSchemeTask) {
        task.didFailWithError(NSError(domain: NSURLErrorDomain, code: NSURLErrorFileDoesNotExist))
    }
}

// Downloads pictures named by web links. Only https, only real images (by
// their bytes, not the name), at most 20 MB each, nothing stored but the file.
final class AshaImageDownloader {
    struct Failure: Equatable { let url: URL; let reason: String }

    private let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 20
        configuration.httpCookieStorage = nil
        configuration.urlCache = nil
        configuration.httpAdditionalHeaders = ["Accept": "image/*"]
        return URLSession(configuration: configuration)
    }()

    func download(_ urls: [URL], into folder: URL, completion: @escaping ([URL: String], [Failure]) -> Void) {
        let group = DispatchGroup()
        let lock = NSLock()
        var saved: [URL: String] = [:]
        var failures: [Failure] = []
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for url in urls {
            guard url.scheme?.lowercased() == "https" else {
                failures.append(Failure(url: url, reason: ashaText("Only https links are downloaded.")))
                continue
            }
            group.enter()
            session.dataTask(with: url) { data, response, error in
                defer { group.leave() }
                var result: Result<String, Failure>
                if let error {
                    result = .failure(Failure(url: url, reason: error.localizedDescription))
                } else if let status = (response as? HTTPURLResponse)?.statusCode, !(200..<300).contains(status) {
                    result = .failure(Failure(url: url, reason: "HTTP \(status)"))
                } else if let data, data.count > AshaChromeImages.maximumBytes {
                    result = .failure(Failure(url: url, reason: ashaText("Larger than 20 MB.")))
                } else if let data, let type = AshaChromeImages.type(of: data) {
                    let name = AshaChromeImages.fileName(for: data, type: type, suggested: url.lastPathComponent)
                    let target = folder.appendingPathComponent(name)
                    if FileManager.default.fileExists(atPath: target.path) || (try? data.write(to: target, options: .atomic)) != nil {
                        result = .success(name)
                    } else {
                        result = .failure(Failure(url: url, reason: ashaText("Couldn't save the file.")))
                    }
                } else {
                    result = .failure(Failure(url: url, reason: ashaText("Not a picture.")))
                }
                lock.lock()
                switch result {
                case .success(let name): saved[url] = name
                case .failure(let failure): failures.append(failure)
                }
                lock.unlock()
            }.resume()
        }
        group.notify(queue: .main) { completion(saved, failures) }
    }
}

extension AshaImageDownloader.Failure: Error {}
