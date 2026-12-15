import Foundation
import WebKit

// The user's own page scripts: .js files in Scripts, beside chrome.css. The
// user writes them, or the chat does. A script runs on every site unless its
// header names some, the way userscripts do:
//   // @match *://*.youtube.com/*
//   // @run-at document-start
enum AshaUserScripts {
    static var folder: URL {
        let url = AshaChromeStyles.shared.folder.appendingPathComponent("Scripts", isDirectory: true)
        if !FileManager.default.fileExists(atPath: url.path) {
            try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            try? """
            // An example; rename it to .js to run it. Lines starting with // @match say where.
            // @match *://example.com/*
            document.body.style.outline = "2px solid";
            """.write(to: url.appendingPathComponent("example.js.off"), atomically: true, encoding: .utf8)
        }
        return url
    }

    static var files: [URL] {
        ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.pathExtension == "js" }.sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    static func header(_ source: String, _ key: String) -> [String] {
        source.split(separator: "\n").prefix(40).compactMap { line in
            let parts = line.trimmingCharacters(in: .whitespaces).split(separator: " ", omittingEmptySubsequences: true)
            guard parts.count >= 3, parts[0] == "//", parts[1] == "@" + key else { return nil }
            return parts[2...].joined(separator: " ")
        }
    }

    // * stands for anything; a pattern without a scheme or path is widened.
    static func matches(_ pattern: String, _ url: URL) -> Bool {
        let escaped = NSRegularExpression.escapedPattern(for: pattern).replacingOccurrences(of: "\\*", with: ".*")
        let host = url.host ?? ""
        return url.absoluteString.range(of: "^" + escaped + "$", options: [.regularExpression, .caseInsensitive]) != nil
            || host.range(of: "^" + escaped + "$", options: [.regularExpression, .caseInsensitive]) != nil
    }

    static func scripts(for url: URL?) -> [WKUserScript] {
        guard let url, ["http", "https", "file"].contains(url.scheme ?? "") else { return [] }
        return files.compactMap { file in
            guard let source = try? String(contentsOf: file, encoding: .utf8) else { return nil }
            let patterns = header(source, "match") + header(source, "include")
            guard patterns.isEmpty || patterns.contains(where: { matches($0, url) }) else { return nil }
            let start = header(source, "run-at").first == "document-start"
            // Each in its own function, so one script's error doesn't stop the others.
            return WKUserScript(source: "(function(){\n" + source + "\n})();", injectionTime: start ? .atDocumentStart : .atDocumentEnd, forMainFrameOnly: true)
        }
    }
}
