import AppKit

// chrome.css with a safety net: every saved version is kept, so a failed
// experiment can be undone, and named designs can be saved and switched.
//
//   Asha Browser/chrome.css            the active stylesheet
//   Asha Browser/chrome.css history/   earlier versions, newest last
//   Asha Browser/Designs/<name>.css    saved designs
//   Resources/chrome/designs/*.css     designs that ship with the browser
final class AshaChromeStyles {
    static let shared = AshaChromeStyles()
    static let changed = Notification.Name("AshaChromeStylesChanged")
    static let maximumVersions = 50

    struct Design: Equatable {
        let name: String
        // The stylesheet; for a design with pictures, design.css in its folder.
        let url: URL
        let builtIn: Bool
        var folder: URL? = nil

        // A folder URL may or may not end in "/": compare paths.
        static func == (a: Design, b: Design) -> Bool {
            a.name == b.name && a.builtIn == b.builtIn && a.url.standardizedFileURL.path == b.url.standardizedFileURL.path
                && a.folder?.standardizedFileURL.path == b.folder?.standardizedFileURL.path
        }
    }

    // Downloads in progress and what failed last time, for Settings.
    private(set) var downloading = 0
    private(set) var downloadFailures: [AshaImageDownloader.Failure] = []
    private let downloader = AshaImageDownloader()

    let folder: URL
    var file: URL { folder.appendingPathComponent("chrome.css") }
    var historyFolder: URL { folder.appendingPathComponent("chrome.css history", isDirectory: true) }
    var designsFolder: URL { folder.appendingPathComponent("Designs", isDirectory: true) }
    var imagesFolder: URL { folder.appendingPathComponent("Images", isDirectory: true) }
    private let builtInFolder: URL?
    private let bundledDefault: URL?
    private var watchers: [DispatchSourceFileSystemObject] = []
    private var pending: DispatchWorkItem?
    private let formatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH.mm.ss.SSS"
        return formatter
    }()

    init(folder: URL? = nil, bundle: Bundle = .main) {
        self.folder = folder
            ?? ProcessInfo.processInfo.environment["ASHA_SUPPORT_DIR"].map { URL(fileURLWithPath: $0, isDirectory: true) }
            ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Asha Browser", isDirectory: true).resolvingSymlinksInPath()
        bundledDefault = bundle.url(forResource: "chrome", withExtension: "css", subdirectory: "chrome")
        builtInFolder = bundle.resourceURL?.appendingPathComponent("chrome/designs", isDirectory: true)
    }

    // MARK: Versions

    private func read(_ url: URL) -> String? { try? String(contentsOf: url, encoding: .utf8) }
    var current: String? { read(file) }
    var defaultStylesheet: String { bundledDefault.flatMap(read) ?? "" }

    var versions: [URL] {
        let names = (try? FileManager.default.contentsOfDirectory(at: historyFolder, includingPropertiesForKeys: nil)) ?? []
        return names.filter { $0.pathExtension == "css" }.sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    var canUndo: Bool {
        guard let current else { return false }
        return versions.reversed().contains { read($0) != current }
    }

    // Keeps the file's present content as the newest version, unless it already is.
    @discardableResult
    func recordVersion(keepingLinks: Bool = false) -> Bool {
        guard let text = current, text != versions.last.flatMap(read) else { return false }
        // A version with web links is kept once its pictures are local, so undo
        // never lands on a link that would be downloaded again.
        if !keepingLinks, !AshaChromeImages.remoteURLs(in: text).isEmpty { return false }
        let manager = FileManager.default
        try? manager.createDirectory(at: historyFolder, withIntermediateDirectories: true)
        var name = formatter.string(from: Date())
        while manager.fileExists(atPath: historyFolder.appendingPathComponent(name + ".css").path) { name += "+" }
        guard (try? text.write(to: historyFolder.appendingPathComponent(name + ".css"), atomically: true, encoding: .utf8)) != nil else { return false }
        for old in versions.dropLast(Self.maximumVersions) { try? manager.removeItem(at: old) }
        NotificationCenter.default.post(name: Self.changed, object: self)
        return true
    }

    // Goes back to the version before the present one. The undone version is
    // dropped, so pressing again keeps going back.
    @discardableResult
    func undo() -> Bool {
        recordVersion()
        guard let present = current else { return false }
        let stack = versions
        // Nothing is dropped unless there is an earlier version to go back to.
        guard let index = stack.lastIndex(where: { read($0) != present }), let text = read(stack[index]) else { return false }
        for undone in stack[(index + 1)...] { try? FileManager.default.removeItem(at: undone) }
        return write(text)
    }

    func resetToDefault() -> Bool { replace(with: defaultStylesheet) }

    // Writes new content as a change of its own, so it can be undone.
    func replace(with text: String) -> Bool {
        recordVersion()
        guard write(text) else { return false }
        if AshaChromeImages.remoteURLs(in: text).isEmpty { recordVersion() } else { localizeImages() }
        return true
    }

    private func write(_ text: String) -> Bool {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        guard (try? text.write(to: file, atomically: true, encoding: .utf8)) != nil else { return false }
        NotificationCenter.default.post(name: Self.changed, object: self)
        return true
    }

    // MARK: Designs

    var designs: [Design] {
        func list(_ folder: URL?, builtIn: Bool) -> [Design] {
            guard let folder else { return [] }
            let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
            let sheets = files.filter { $0.pathExtension == "css" }
                .map { Design(name: $0.deletingPathExtension().lastPathComponent, url: folder.appendingPathComponent($0.lastPathComponent), builtIn: builtIn) }
            // A folder with design.css is a design with pictures.
            let packages = files.filter { FileManager.default.fileExists(atPath: $0.appendingPathComponent("design.css").path) }
                .map { Design(name: $0.lastPathComponent, url: folder.appendingPathComponent($0.lastPathComponent).appendingPathComponent("design.css"),
                              builtIn: builtIn, folder: folder.appendingPathComponent($0.lastPathComponent)) }
            return (sheets + packages).sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        }
        let standard = bundledDefault.map { Design(name: ashaText("Standard"), url: $0, builtIn: true) }
        return [standard].compactMap { $0 } + list(builtInFolder, builtIn: true) + list(designsFolder, builtIn: false)
    }

    static func cleanName(_ raw: String) -> String {
        let forbidden = CharacterSet(charactersIn: "/:\\\0").union(.newlines).union(.controlCharacters)
        let name = raw.components(separatedBy: forbidden).joined(separator: " ").trimmingCharacters(in: .whitespaces)
        return String(name.trimmingCharacters(in: CharacterSet(charactersIn: ".")).prefix(80))
    }

    func designURL(named name: String) -> URL? {
        let clean = Self.cleanName(name)
        return clean.isEmpty ? nil : designsFolder.appendingPathComponent(clean + ".css")
    }

    func designExists(named name: String) -> Bool {
        guard let url = designURL(named: name) else { return false }
        return FileManager.default.fileExists(atPath: url.path) || FileManager.default.fileExists(atPath: url.deletingPathExtension().path)
    }

    // Saves what is active now; with no chrome.css yet, the standard design.
    // With pictures it becomes a folder: design.css and images/ beside it.
    @discardableResult
    func saveDesign(named name: String) -> Design? {
        guard let url = designURL(named: name) else { return nil }
        let manager = FileManager.default
        let text = current ?? defaultStylesheet
        let package = url.deletingPathExtension()
        try? manager.createDirectory(at: designsFolder, withIntermediateDirectories: true)
        try? manager.removeItem(at: url)
        try? manager.removeItem(at: package)
        let pictures = AshaChromeImages.localNames(in: text).filter { manager.fileExists(atPath: imagesFolder.appendingPathComponent($0).path) }
        if pictures.isEmpty {
            guard (try? text.write(to: url, atomically: true, encoding: .utf8)) != nil else { return nil }
            NotificationCenter.default.post(name: Self.changed, object: self)
            return Design(name: url.deletingPathExtension().lastPathComponent, url: url, builtIn: false)
        }
        let images = package.appendingPathComponent("images", isDirectory: true)
        do {
            try manager.createDirectory(at: images, withIntermediateDirectories: true)
            for picture in pictures where !picture.contains("/") {
                try manager.copyItem(at: imagesFolder.appendingPathComponent(picture), to: images.appendingPathComponent(picture))
            }
            try text.write(to: package.appendingPathComponent("design.css"), atomically: true, encoding: .utf8)
        } catch {
            try? manager.removeItem(at: package)
            return nil
        }
        NotificationCenter.default.post(name: Self.changed, object: self)
        return Design(name: package.lastPathComponent, url: package.appendingPathComponent("design.css"), builtIn: false, folder: package)
    }

    func apply(_ design: Design) -> Bool {
        guard let text = read(design.url) else { return false }
        if let folder = design.folder {
            let manager = FileManager.default
            let images = folder.appendingPathComponent("images", isDirectory: true)
            try? manager.createDirectory(at: imagesFolder, withIntermediateDirectories: true)
            for picture in (try? manager.contentsOfDirectory(at: images, includingPropertiesForKeys: nil)) ?? [] {
                let target = imagesFolder.appendingPathComponent(picture.lastPathComponent)
                if let existing = try? Data(contentsOf: target), existing == (try? Data(contentsOf: picture)) { continue }
                try? manager.removeItem(at: target)
                try? manager.copyItem(at: picture, to: target)
            }
        }
        return replace(with: text)
    }

    // The design's own file, or its folder for one with pictures.
    func location(of design: Design) -> URL { design.folder ?? design.url }

    func delete(_ design: Design) {
        guard !design.builtIn else { return }
        try? FileManager.default.removeItem(at: location(of: design))
        NotificationCenter.default.post(name: Self.changed, object: self)
    }

    // MARK: Pictures

    // Copies pictures into Images; returns the names to use as url("images/<name>").
    func addImages(_ urls: [URL]) -> [String] {
        try? FileManager.default.createDirectory(at: imagesFolder, withIntermediateDirectories: true)
        var names: [String] = []
        for url in urls {
            guard let data = try? Data(contentsOf: url), data.count <= AshaChromeImages.maximumBytes,
                  let type = AshaChromeImages.type(of: data) else { continue }
            let name = AshaChromeImages.fileName(for: data, type: type, suggested: url.lastPathComponent)
            let target = imagesFolder.appendingPathComponent(name)
            if FileManager.default.fileExists(atPath: target.path) || (try? data.write(to: target, options: .atomic)) != nil { names.append(name) }
        }
        if !names.isEmpty { NotificationCenter.default.post(name: Self.changed, object: self) }
        return names
    }

    // Downloads the pictures chrome.css links to and points it at the copies.
    func localizeImages(completion: (() -> Void)? = nil) {
        guard let text = current else { completion?(); return }
        let links = AshaChromeImages.remoteURLs(in: text)
        guard !links.isEmpty else { completion?(); return }
        downloading += links.count
        NotificationCenter.default.post(name: Self.changed, object: self)
        downloader.download(links, into: imagesFolder) { [weak self] saved, failures in
            guard let self else { return }
            self.downloading = max(0, self.downloading - links.count)
            self.downloadFailures = failures
            if var latest = self.current {
                for (url, name) in saved { latest = AshaChromeImages.replacing(url, with: name, in: latest) }
                if latest != self.current { _ = self.write(latest) }
            }
            // Links that could not be fetched stay in the file as written.
            self.recordVersion(keepingLinks: true)
            NotificationCenter.default.post(name: Self.changed, object: self)
            completion?()
        }
    }

    // MARK: Watching

    // Records a version whenever chrome.css is saved, by any editor, in either
    // interface mode. Editors write in place or swap the file, so watch both.
    func startWatching() {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        recordVersion()
        rearm()
    }

    private func rearm() {
        watchers.forEach { $0.cancel() }
        watchers.removeAll()
        for path in [file.path, folder.path] {
            let descriptor = open(path, O_EVTONLY)
            guard descriptor >= 0 else { continue }
            let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: descriptor, eventMask: [.write, .rename, .delete], queue: .main)
            source.setEventHandler { [weak self] in self?.fileChanged() }
            source.setCancelHandler { close(descriptor) }
            source.resume()
            watchers.append(source)
        }
    }

    private func fileChanged() {
        rearm()
        pending?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            if let text = self.current, !AshaChromeImages.remoteURLs(in: text).isEmpty, self.downloading == 0 { self.localizeImages() }
            else { self.recordVersion() }
            NotificationCenter.default.post(name: Self.changed, object: self)
        }
        pending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: work)
    }
}
