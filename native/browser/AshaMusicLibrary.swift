import AVFoundation
import CryptoKit
import ImageIO
import UniformTypeIdentifiers
import WebKit

// Asha's own music: a plain folder of audio files, playlists, and a page that plays
// them without the internet (music/music.html). The same file works on the Mac and on
// the iPhone; the player panel, lyrics and effects find the page's audio by themselves.
struct AshaTrack: Codable, Equatable {
    var file: String            // inside the folder
    var title: String
    var artist: String
    var album: String
    var length: Double
    var added: Double           // when the file came, in seconds since 1970
    var size: Int
    var cover: String?
}

struct AshaPlaylist: Codable, Equatable {
    var id: String
    var name: String
    var files: [String]
}

final class AshaMusicLibrary: NSObject, WKScriptMessageHandlerWithReply, @unchecked Sendable {
    static let shared = AshaMusicLibrary()
    static let handlerName = "ashaLibrary"
    static let pageName = ".Music.html"
    static let types: Set<String> = ["mp3", "m4a", "m4b", "aac", "wav", "aif", "aiff", "flac", "caf"]
    static let changed = Notification.Name("AshaMusicLibraryChanged")

    let folder: URL
    // Reading tags takes a while: one queue does it, and what it read is kept.
    private let queue = DispatchQueue(label: "app.asha.library", qos: .userInitiated)
    // How the platform deletes, shows a file, and gets songs from the Mac.
    var delete: (URL) throws -> Void = { try FileManager.default.removeItem(at: $0) }
    var reveal: (URL) -> Void = { _ in }
    var fetchFromMac: (() async -> String)?
    var macNews: () async -> String = { "" }

    init(folder: URL = AshaMusicLibrary.home) {
        self.folder = folder
        super.init()
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    static var home: URL {
        #if os(macOS)
        AshaUserFolder.url.appendingPathComponent("Music", isDirectory: true)
        #else
        URL.documentsDirectory.appendingPathComponent("Music", isDirectory: true)
        #endif
    }

    // MARK: The page

    // Written anew each time, so an update of Asha updates it too.
    func page(language: String) -> URL {
        let file = folder.appendingPathComponent(Self.pageName)
        #if os(macOS)
        let mac = true, inside: String? = "music"
        #else
        let mac = false, inside: String? = nil
        #endif
        func part(_ name: String, _ ending: String) -> String? {
            Bundle.main.url(forResource: name, withExtension: ending, subdirectory: inside).flatMap { try? String(contentsOf: $0, encoding: .utf8) }
        }
        guard var html = part("music", "html"), let code = (mac ? part("music", "js") : part("music.js", "txt")) else { return file }
        if let start = html.range(of: "/*SETUP*/"), let end = html.range(of: "/*END*/") {
            html.replaceSubrange(start.lowerBound..<end.upperBound, with: "{ language: \"\(language.prefix(2).filter(\.isLetter))\", mac: \(mac) }")
        }
        html = html.replacingOccurrences(of: "/*CODE*/", with: code)
        try? html.write(to: file, atomically: true, encoding: .utf8)
        return file
    }

    static func isPage(_ url: URL?) -> Bool {
        guard let url, url.isFileURL, url.lastPathComponent == pageName else { return false }
        return url.deletingLastPathComponent().resolvingSymlinksInPath().path == home.resolvingSymlinksInPath().path
    }

    // MARK: Files

    private var listFile: URL { folder.appendingPathComponent(".Playlists.json") }
    private var namesFile: URL { folder.appendingPathComponent(".Names.json") }
    private var cacheFile: URL { folder.appendingPathComponent(".Library.json") }

    // A path from the page, kept inside the folder and to audio files.
    func resolve(_ file: String) -> URL? {
        guard !file.isEmpty, !file.split(separator: "/", omittingEmptySubsequences: false).contains(where: { $0.isEmpty || $0.hasPrefix(".") }) else { return nil }
        let url = folder.appendingPathComponent(file)
        let base = folder.resolvingSymlinksInPath().standardizedFileURL.path + "/"
        guard Self.types.contains(url.pathExtension.lowercased()), url.resolvingSymlinksInPath().standardizedFileURL.path.hasPrefix(base) else { return nil }
        return url
    }

    private func read<T: Decodable>(_ type: T.Type, _ file: URL) -> T? { (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode(type, from: $0) } }
    private func write<T: Encodable>(_ value: T, _ file: URL) { try? JSONEncoder().encode(value).write(to: file, options: .atomic) }

    func playlists() -> [AshaPlaylist] { read([AshaPlaylist].self, listFile) ?? [] }
    func save(_ lists: [AshaPlaylist]) { write(lists, listFile) }

    func tracks() -> [AshaTrack] {
        var known = Dictionary((read([AshaTrack].self, cacheFile) ?? []).map { ($0.file, $0) }, uniquingKeysWith: { a, _ in a })
        let names = read([String: [String]].self, namesFile) ?? [:]
        let base = folder.resolvingSymlinksInPath().standardizedFileURL.path + "/"
        let keys: [URLResourceKey] = [.fileSizeKey, .creationDateKey, .isRegularFileKey]
        var result: [AshaTrack] = [], fresh = false
        let walk = FileManager.default.enumerator(at: folder.resolvingSymlinksInPath(), includingPropertiesForKeys: keys, options: [.skipsHiddenFiles, .skipsPackageDescendants])
        while let url = walk?.nextObject() as? URL, result.count < 20_000 {
            guard Self.types.contains(url.pathExtension.lowercased()), let values = try? url.resourceValues(forKeys: Set(keys)), values.isRegularFile == true else { continue }
            let path = url.standardizedFileURL.path
            guard path.hasPrefix(base) else { continue }
            let file = String(path.dropFirst(base.count)).precomposedStringWithCanonicalMapping, size = values.fileSize ?? 0
            if let old = known.removeValue(forKey: file), old.size == size { result.append(old); continue }
            result.append(tags(of: url, file: file, size: size, added: values.creationDate ?? Date()))
            fresh = true
        }
        if fresh || !known.isEmpty {
            for gone in known.values { if let cover = gone.cover, !result.contains(where: { $0.cover == cover }) { try? FileManager.default.removeItem(at: folder.appendingPathComponent(cover)) } }
            write(result, cacheFile)
        }
        return result.map { track in
            guard let name = names[track.file], name.count == 2 else { return track }
            var track = track
            track.title = name[0]; track.artist = name[1]
            return track
        }
    }

    private func tags(of url: URL, file: String, size: Int, added: Date) -> AshaTrack {
        let asset = AVURLAsset(url: url)
        var track = AshaTrack(file: file, title: "", artist: "", album: "", length: 0, added: added.timeIntervalSince1970, size: size, cover: nil)
        let seconds = asset.duration.seconds
        track.length = seconds.isFinite ? seconds : 0
        for item in asset.commonMetadata {
            switch item.commonKey {
            case .commonKeyTitle: track.title = item.stringValue ?? ""
            case .commonKeyArtist: track.artist = item.stringValue ?? ""
            case .commonKeyAlbumName: track.album = item.stringValue ?? ""
            case .commonKeyArtwork: if let data = item.dataValue { track.cover = keepCover(data) }
            default: break
            }
        }
        let named = Self.names(from: url.deletingPathExtension().lastPathComponent)
        if track.title.trimmingCharacters(in: .whitespaces).isEmpty { track.title = named.title; if track.artist.isEmpty { track.artist = named.artist } }
        return track
    }

    // "03 - Artist - Song" without tags still says who and what.
    static func names(from file: String) -> (title: String, artist: String) {
        let text = file.replacingOccurrences(of: "_", with: " ").replacingOccurrences(of: "^\\d{1,3}\\s*[-.)]\\s*", with: "", options: .regularExpression)
        let parts = text.components(separatedBy: " - ").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        guard parts.count > 1 else { return (parts.first ?? file, "") }
        return (parts.dropFirst().joined(separator: " - "), parts[0])
    }

    // Covers of a whole album are one file, small enough for a list of hundreds.
    private func keepCover(_ data: Data) -> String? {
        let name = ".Covers/" + SHA256.hash(data: data).prefix(12).map { String(format: "%02x", $0) }.joined() + ".jpg"
        let file = folder.appendingPathComponent(name)
        if FileManager.default.fileExists(atPath: file.path) { return name }
        let options = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 600, kCGImageSourceCreateThumbnailWithTransform: true] as CFDictionary
        guard let source = CGImageSourceCreateWithData(data as CFData, nil), let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options) else { return nil }
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard let target = CGImageDestinationCreateWithURL(file as CFURL, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(target, image, [kCGImageDestinationLossyCompressionQuality: 0.85] as CFDictionary)
        return CGImageDestinationFinalize(target) ? name : nil
    }

    // What a song is called on the other device, when its own tags say something else.
    func call(_ file: String, title: String, artist: String) {
        var names = read([String: [String]].self, namesFile) ?? [:]
        names[file] = [title, artist]
        write(names, namesFile)
    }

    // A free name: "song.mp3", then "song 2.mp3".
    func place(for suggested: String) -> URL? {
        var name = suggested.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-").trimmingCharacters(in: .whitespacesAndNewlines)
        while name.hasPrefix(".") { name.removeFirst() }
        let ending = (name as NSString).pathExtension, base = String((name as NSString).deletingPathExtension.prefix(150))
        guard Self.types.contains(ending.lowercased()), !base.isEmpty else { return nil }
        var url = folder.appendingPathComponent(base + "." + ending), number = 2
        while FileManager.default.fileExists(atPath: url.path) { url = folder.appendingPathComponent("\(base) \(number).\(ending)"); number += 1 }
        return url
    }

    // A song that was downloaded: copied, which on this disk takes no space. Short
    // sounds and voice messages stay just downloads.
    func welcome(_ file: URL) {
        queue.async { [self] in
            guard Self.types.contains(file.pathExtension.lowercased()), AVURLAsset(url: file).duration.seconds >= 60 else { return }
            let size = (try? file.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? -1
            let twin = folder.appendingPathComponent(file.lastPathComponent)
            if (try? twin.resourceValues(forKeys: [.fileSizeKey]))?.fileSize == size { return }
            guard let place = place(for: file.lastPathComponent), (try? FileManager.default.copyItem(at: file, to: place)) != nil else { return }
            announce()
        }
    }

    func announce() { DispatchQueue.main.async { NotificationCenter.default.post(name: Self.changed, object: self) } }

    func inBackground<T>(_ work: @escaping () -> T) async -> T {
        await withCheckedContinuation { done in queue.async { done.resume(returning: work()) } }
    }

    // MARK: What the page asks

    @MainActor
    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) async -> (Any?, String?) {
        // Only the page itself, not a site that found the name.
        guard message.frameInfo.isMainFrame, Self.isPage(message.frameInfo.request.url), Self.isPage(message.webView?.url),
              let body = message.body as? [String: Any], let action = body["action"] as? String else { return (nil, "Not the music page.") }
        let file = body["file"] as? String ?? ""
        switch action {
        case "load":
            let (tracks, lists) = await inBackground { (self.tracks(), self.playlists()) }
            return (["tracks": tracks.map(Self.plain), "playlists": lists.map(Self.plain)], nil)
        case "playlists":
            guard let value = body["value"], JSONSerialization.isValidJSONObject(value), let data = try? JSONSerialization.data(withJSONObject: value),
                  let lists = try? JSONDecoder().decode([AshaPlaylist].self, from: data) else { return (nil, "Not playlists.") }
            await inBackground { self.save(lists) }
            return (true, nil)
        case "piece":
            guard let id = body["id"] as? String, id.count < 40, id.allSatisfy(\.isLetter) || id.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) }),
                  let name = body["name"] as? String, let text = body["data"] as? String, let data = Data(base64Encoded: text) else { return (nil, "Not a piece.") }
            let first = body["first"] as? Bool ?? false, last = body["last"] as? Bool ?? false
            let done: Any? = await inBackground { self.take(data, id: id, name: name, first: first, last: last) }
            return (done, done == nil ? "Couldn't save." : nil)
        case "rename":
            guard resolve(file) != nil else { return (nil, "No such song.") }
            let title = body["title"] as? String ?? "", artist = body["artist"] as? String ?? ""
            await inBackground {
                var names = self.read([String: [String]].self, self.namesFile) ?? [:]
                names[file] = [String(title.prefix(300)), String(artist.prefix(300))]
                self.write(names, self.namesFile)
            }
            return (true, nil)
        case "remove":
            guard let url = resolve(file) else { return (nil, "No such song.") }
            do { try delete(url) } catch { return (nil, error.localizedDescription) }
            return (true, nil)
        case "reveal":
            if let url = resolve(file) { reveal(url) }
            return (true, nil)
        case "mac": return (await fetchFromMac?() ?? "", nil)
        case "macNews": return (await macNews(), nil)
        default: return (nil, "Unknown action.")
        }
    }

    private static func plain<T: Encodable>(_ value: T) -> Any { (try? JSONEncoder().encode(value)).flatMap { try? JSONSerialization.jsonObject(with: $0) } ?? NSNull() }

    // Pieces of one file gather under a hidden name until the last one is here.
    func take(_ data: Data, id: String, name: String, first: Bool, last: Bool) -> Any? {
        let part = folder.appendingPathComponent(".part-" + id)
        if first { guard (try? data.write(to: part)) != nil else { return nil } }
        else {
            guard let handle = try? FileHandle(forWritingTo: part) else { return nil }
            defer { try? handle.close() }
            guard (try? handle.seekToEnd()) != nil, (try? handle.write(contentsOf: data)) != nil else { return nil }
        }
        guard last else { return true }
        guard let place = place(for: name), (try? FileManager.default.moveItem(at: part, to: place)) != nil else { try? FileManager.default.removeItem(at: part); return nil }
        return place.lastPathComponent.precomposedStringWithCanonicalMapping
    }
}
