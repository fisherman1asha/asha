import AppKit
import UniformTypeIdentifiers
import WebKit

// Documents: plain HTML files in the User Folder's Documents, edited right in
// a tab and saved as you type. The editor (document/editor.js) gives "/" for
// any block, Markdown as you type, any HTML tag and the HTML of a block or the
// whole page. Pictures go into "<document> files" beside the document. The chat
// can read and change the open document with its document tool.
final class AshaDocuments: NSObject, WKScriptMessageHandler, WKScriptMessageHandlerWithReply {
    static let shared = AshaDocuments()
    static let handlerName = "ashaDocument"
    static let replyHandlerName = "ashaDocumentAsk"
    static let askChat = Notification.Name("AshaDocumentAskChat")
    static let changedOnDisk = Notification.Name("AshaDocumentChangedOnDisk")
    static let indexName = ".Documents.html"

    static var folder: URL {
        let folder = AshaUserFolder.url.appendingPathComponent("Documents", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    static func isDocument(_ url: URL) -> Bool {
        guard url.isFileURL, ["html", "htm"].contains(url.pathExtension.lowercased()) else { return false }
        let base = folder.resolvingSymlinksInPath().path + "/"
        return url.resolvingSymlinksInPath().path.hasPrefix(base)
    }

    // The editor's own text, in the browser's language.
    static let words = [
        "Text", "Heading 1", "Heading 2", "Heading 3", "Heading 4", "Heading 5", "Heading 6", "Bulleted List", "Numbered List",
        "Checklist", "Quote", "Callout", "Code", "Divider", "Table", "Toggle", "Two Columns", "Image", "Video", "Audio",
        "Embed Page", "Link", "Contents", "Definitions", "Today's Date", "Any Tag…", "Edit HTML of Block", "Edit HTML of Page",
        "Ask Asha", "Term", "Definition", "Nothing matches", "Bold", "Italic", "Underline", "Strikethrough", "Highlight",
        "Video address", "Audio address", "Page address", "Image address, or leave empty to choose a file", "Link address",
        "Tag, such as mark, kbd, abbr title=\"…\" or section class=\"note\"", "Add headings, then insert contents again.",
        "Command-Return applies, Escape cancels", "HTML of the page", "HTML of the block", "Title", "Heading", "List",
        "Type / for commands", "Untitled"
    ]

    static var style: String {
        Bundle.main.url(forResource: "document", withExtension: "css", subdirectory: "document")
            .flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? "body{max-width:740px;margin:56px auto;padding:0 28px;font:17px/1.6 -apple-system,system-ui,sans-serif}"
    }

    // A new, empty document, ready to type in.
    static func create(title: String? = nil, body: String? = nil) -> URL {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH.mm"
        let name = title.map { $0.isEmpty ? ashaText("Untitled") : String($0.prefix(120)) } ?? ashaText("Untitled") + " " + formatter.string(from: Date())
        let file = AshaDownloads.freeDestination(for: name + ".html", in: folder)
        try? page(title: title ?? ashaText("Untitled"), body: body).write(to: file, atomically: true, encoding: .utf8)
        return file
    }

    static func escape(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
    }

    static func page(title: String, body: String? = nil) -> String {
        """
        <!doctype html>
        <html><head><meta charset="utf-8"><meta name="viewport" content="width=device-width"><title>\(escape(title))</title>
        <style id="asha-document-style">\(style)</style>
        </head><body>\(body ?? "<h1>\(escape(title))</h1><p><br></p>")</body></html>
        """
    }

    private static func json(_ value: Any) -> String {
        (try? JSONSerialization.data(withJSONObject: value)).map { String(decoding: $0, as: UTF8.self) } ?? "null"
    }

    // Only files in Documents become editable.
    // MARK: Drafts

    // A document made with New Document or Edit as Document is a draft until
    // its tab is closed: then the person keeps it or lets it go for good.
    private static let draftsKey = "asha-document-drafts"
    private static var discarded = Set<String>()

    static func isDraft(_ url: URL) -> Bool {
        UserDefaults.standard.stringArray(forKey: draftsKey)?.contains(url.standardizedFileURL.path) ?? false
    }

    static func setDraft(_ url: URL, _ draft: Bool) {
        let path = url.standardizedFileURL.path
        var drafts = UserDefaults.standard.stringArray(forKey: draftsKey) ?? []
        drafts.removeAll { $0 == path || !FileManager.default.fileExists(atPath: $0) }
        if draft { drafts.append(path) }
        UserDefaults.standard.set(drafts, forKey: draftsKey)
    }

    // Deletes the document and its pictures, and ignores any save still on its way.
    static func discard(_ url: URL) {
        let file = url.standardizedFileURL
        guard isDocument(file), file.lastPathComponent != indexName else { return }
        discarded.insert(file.path)
        setDraft(file, false)
        let assets = file.deletingLastPathComponent().appendingPathComponent(file.deletingPathExtension().lastPathComponent + " files", isDirectory: true)
        try? FileManager.default.removeItem(at: file)
        try? FileManager.default.removeItem(at: assets)
    }

    static var userScript: WKUserScript {
        let folders = [folder.path, folder.resolvingSymlinksInPath().path].map { $0 + "/" }
        let text = Dictionary(words.map { ($0, ashaText($0)) }, uniquingKeysWith: { first, _ in first })
        let editor = Bundle.main.url(forResource: "editor", withExtension: "js", subdirectory: "document")
            .flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? ""
        let source = "window.__ashaDocumentFolders = \(json(folders));\nwindow.__ashaDocumentText = \(json(text));\nwindow.__ashaDocumentStyle = \(json([style]))[0];\n" + editor
        return WKUserScript(source: source, injectionTime: .atDocumentEnd, forMainFrameOnly: true)
    }

    // A page may only speak for itself: the frame's own file, in Documents.
    private static func sender(_ message: WKScriptMessage) -> URL? {
        guard let url = message.frameInfo.request.url, message.frameInfo.isMainFrame, url.isFileURL, isDocument(url) else { return nil }
        return url.standardizedFileURL
    }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let from = Self.sender(message), from.lastPathComponent != Self.indexName,
              let body = message.body as? [String: Any], let path = body["path"] as? String, let html = body["html"] as? String else { return }
        let file = URL(fileURLWithPath: path).standardizedFileURL
        guard file.resolvingSymlinksInPath().path == from.resolvingSymlinksInPath().path, html.utf8.count < 20_000_000,
              !Self.discarded.contains(file.path) else { return }
        try? html.write(to: file, atomically: true, encoding: .utf8)
    }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage, replyHandler: @escaping (Any?, String?) -> Void) {
        guard let from = Self.sender(message), let body = message.body as? [String: Any] else { replyHandler(nil, "Not a document."); return }
        switch body["action"] as? String {
        case "pickImage":
            guard from.lastPathComponent != Self.indexName else { replyHandler(nil, nil); return }
            let panel = NSOpenPanel()
            panel.allowedContentTypes = [.image]
            panel.allowsMultipleSelection = false
            let window = message.webView?.window
            let finish: (NSApplication.ModalResponse) -> Void = { response in
                guard response == .OK, let picked = panel.url, let data = try? Data(contentsOf: picked) else { replyHandler(nil, nil); return }
                replyHandler(Self.keepImage(data, named: picked.lastPathComponent, for: from), nil)
            }
            if let window { panel.beginSheetModal(for: window, completionHandler: finish) } else { finish(panel.runModal()) }
        case "saveImage":
            guard let encoded = body["data"] as? String, encoded.utf8.count < 40_000_000, let data = Data(base64Encoded: encoded) else { replyHandler(nil, nil); return }
            replyHandler(Self.keepImage(data, named: body["name"] as? String ?? "image.png", for: from), nil)
        case "ask":
            let text = (body["text"] as? String ?? "").prefix(4_000)
            let title = (body["title"] as? String ?? "").prefix(200)
            NotificationCenter.default.post(name: Self.askChat, object: message.webView, userInfo: ["text": String(text), "title": String(title)])
            replyHandler(true, nil)
        case "create":
            replyHandler(Self.create().absoluteString, nil)
        case "list":
            replyHandler(Self.list().map { ["title": $0.title, "url": $0.url.absoluteString, "date": $0.date.timeIntervalSince1970 * 1000] }, nil)
        default:
            replyHandler(nil, "Unknown action.")
        }
    }

    // Pictures sit in "<document> files" next to it, linked by a relative path.
    static func keepImage(_ data: Data, named name: String, for document: URL) -> String? {
        let base = document.deletingPathExtension().lastPathComponent
        let assets = document.deletingLastPathComponent().appendingPathComponent(base + " files", isDirectory: true)
        try? FileManager.default.createDirectory(at: assets, withIntermediateDirectories: true)
        let file = AshaDownloads.freeDestination(for: name, in: assets)
        guard (try? data.write(to: file)) != nil else { return nil }
        let relative = base + " files/" + file.lastPathComponent
        return relative.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? relative
    }

    // MARK: The list of documents

    struct Entry {
        let title: String
        let url: URL
        let date: Date
    }

    static func title(of file: URL) -> String {
        guard let handle = try? FileHandle(forReadingFrom: file) else { return file.deletingPathExtension().lastPathComponent }
        defer { try? handle.close() }
        let head = String(decoding: handle.readData(ofLength: 64_000), as: UTF8.self)
        if let start = head.range(of: "<title>", options: .caseInsensitive), let end = head.range(of: "</title>", options: .caseInsensitive, range: start.upperBound..<head.endIndex) {
            let text = head[start.upperBound..<end.lowerBound].trimmingCharacters(in: .whitespacesAndNewlines)
                .replacingOccurrences(of: "&lt;", with: "<").replacingOccurrences(of: "&gt;", with: ">")
                .replacingOccurrences(of: "&quot;", with: "\"").replacingOccurrences(of: "&amp;", with: "&")
            if !text.isEmpty { return text }
        }
        return file.deletingPathExtension().lastPathComponent
    }

    static func list() -> [Entry] {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey], options: [.skipsHiddenFiles])) ?? []
        return files.filter { ["html", "htm"].contains($0.pathExtension.lowercased()) }.map { file in
            let date = (try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            return Entry(title: title(of: file), url: file, date: date)
        }.sorted { $0.date > $1.date }
    }

    // A page of every document, newest first: type to filter, arrows and Return
    // to open. Control-Command-N makes a new one from anywhere.
    static func index() -> URL {
        let file = folder.appendingPathComponent(indexName)
        let entries = list()
        let rows = entries.map { entry in
            "<a class=\"doc\" href=\"\(escape(entry.url.lastPathComponent.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? ""))\"><span>\(escape(entry.title))</span><time>\(escape(entry.date.formatted(date: .abbreviated, time: .shortened)))</time></a>"
        }.joined()
        let page = """
        <!doctype html>
        <html><head><meta charset="utf-8"><title>\(escape(ashaText("Documents")))</title>
        <style id="asha-document-style">\(style)
        .search{width:100%;box-sizing:border-box;font:inherit;color:inherit;background:rgba(127,127,127,.12);border:0;border-radius:10px;padding:10px 14px;outline:none;margin:0 0 18px}
        .doc{display:flex;justify-content:space-between;gap:16px;padding:9px 12px;border-radius:9px;text-decoration:none}
        .doc time{opacity:.5;white-space:nowrap;font-size:.9em}
        .doc.on{background:rgba(127,127,127,.18)}
        .hint{opacity:.5;font-size:.9em;margin-top:20px}</style>
        </head><body><h1>\(escape(ashaText("Documents")))</h1>
        <input class="search" placeholder="\(escape(ashaText("Find a document")))" autofocus>
        <div class="list"><a class="doc new" href="#new"><span>\(escape(ashaText("New Document")))</span><time>⌃⌘N</time></a>\(rows)</div>
        <p class="hint">\(escape(entries.isEmpty ? ashaText("No documents yet.") : ashaText("Type to find, arrows to choose, Return to open.")))</p>
        <script>
        (() => {
          const search = document.querySelector(".search");
          const all = [...document.querySelectorAll(".doc")];
          let chosen = 0;
          const shown = () => all.filter(item => item.style.display !== "none");
          const mark = () => { const list = shown(); chosen = Math.max(0, Math.min(chosen, list.length - 1)); all.forEach(item => item.classList.remove("on")); list[chosen]?.classList.add("on"); list[chosen]?.scrollIntoView({block: "nearest"}); };
          const open = item => {
            if (!item) return;
            if (!item.classList.contains("new")) { location.href = item.href; return; }
            window.webkit?.messageHandlers?.ashaDocumentAsk?.postMessage({ action: "create" }).then(url => { if (url) location.href = url; });
          };
          search.addEventListener("input", () => {
            const words = search.value.toLowerCase().split(/\\s+/).filter(Boolean);
            all.forEach(item => { item.style.display = item.classList.contains("new") || words.every(word => item.textContent.toLowerCase().includes(word)) ? "" : "none"; });
            chosen = words.length ? 1 : 0; mark();
          });
          addEventListener("keydown", event => {
            if (event.key === "ArrowDown" || event.key === "ArrowUp") { event.preventDefault(); chosen += event.key === "ArrowDown" ? 1 : -1; mark(); }
            if (event.key === "Enter") { event.preventDefault(); open(shown()[chosen]); }
          });
          all.forEach(item => item.addEventListener("click", event => { if (item.classList.contains("new")) { event.preventDefault(); open(item); } }));
          chosen = all.length > 1 ? 1 : 0; mark(); search.focus();
        })();
        </script></body></html>
        """
        try? page.write(to: file, atomically: true, encoding: .utf8)
        return file
    }
}
