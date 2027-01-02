import AppKit
import WebKit

// Downloads: files go to the Downloads folder under their own name (never
// over an existing file), with the source recorded and macOS quarantine set
// as Safari does, and the Dock's Downloads stack bounces when one is done.

final class AshaDownloadItem {
    enum State: Equatable { case downloading, finished, failed(String), cancelled }

    let id = UUID()
    let source: URL?
    let page: URL?
    fileprivate(set) var download: WKDownload?
    fileprivate(set) var destination: URL?
    fileprivate(set) var name: String
    fileprivate(set) var state: State = .downloading
    fileprivate(set) var received: Int64 = 0
    fileprivate(set) var total: Int64 = 0
    fileprivate var observation: NSKeyValueObservation?

    init(download: WKDownload, source: URL?, page: URL?) {
        self.download = download
        self.source = source
        self.page = page
        name = source?.lastPathComponent ?? ashaText("Download")
    }

    var fraction: Double? { total > 0 ? Double(received) / Double(total) : nil }
}

final class AshaDownloads: NSObject, WKDownloadDelegate {
    static let shared = AshaDownloads()
    static let changed = Notification.Name("AshaDownloadsChanged")

    private(set) var items: [AshaDownloadItem] = []
    // ASHA_DOWNLOADS_DIR is for checks, so test files don't land in Downloads.
    // Downloads land in the User Folder, where the chat reads them at once,
    // unless the user chose ~/Downloads in Settings.
    var folder: URL {
        get {
            if let set = fixedFolder { return set }
            if let test = ProcessInfo.processInfo.environment["ASHA_DOWNLOADS_DIR"] { return URL(fileURLWithPath: test, isDirectory: true) }
            return AshaUserFolder.keepsDownloads ? AshaUserFolder.downloads : FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask)[0]
        }
        set { fixedFolder = newValue }
    }
    private var fixedFolder: URL?
    private var notifyScheduled = false

    var active: [AshaDownloadItem] { items.filter { $0.state == .downloading } }

    // Overall progress of what is still downloading, when sizes are known.
    var progress: Double? {
        let running = active
        let total = running.reduce(Int64(0)) { $0 + $1.total }
        guard !running.isEmpty, total > 0 else { return nil }
        return Double(running.reduce(Int64(0)) { $0 + $1.received }) / Double(total)
    }

    func adopt(_ download: WKDownload, page: URL?) {
        let item = AshaDownloadItem(download: download, source: download.originalRequest?.url, page: page)
        download.delegate = self
        item.observation = download.progress.observe(\.completedUnitCount) { [weak self, weak item] progress, _ in
            DispatchQueue.main.async {
                guard let item else { return }
                item.received = progress.completedUnitCount
                item.total = max(progress.totalUnitCount, 0)
                self?.notify()
            }
        }
        items.insert(item, at: 0)
        notify(now: true)
    }

    func cancel(_ item: AshaDownloadItem) {
        guard item.state == .downloading else { return }
        item.download?.cancel { _ in }
        item.state = .cancelled
        if let destination = item.destination { try? FileManager.default.removeItem(at: destination) }
        notify(now: true)
    }

    func clearFinished() {
        items.removeAll { $0.state != .downloading }
        notify(now: true)
    }

    // A free name in the folder: "song.mp3", then "song 2.mp3", "song 3.mp3"…
    static func freeDestination(for suggested: String, in folder: URL) -> URL {
        var name = suggested.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if name.isEmpty || name.hasPrefix(".") { name = ashaText("Download") + name }
        let base = (name as NSString).deletingPathExtension, ext = (name as NSString).pathExtension
        var candidate = folder.appendingPathComponent(name)
        var number = 2
        while FileManager.default.fileExists(atPath: candidate.path) {
            candidate = folder.appendingPathComponent(ext.isEmpty ? "\(base) \(number)" : "\(base) \(number).\(ext)")
            number += 1
        }
        return candidate
    }

    private func item(for download: WKDownload) -> AshaDownloadItem? { items.first { $0.download === download } }

    // MARK: WKDownloadDelegate

    func download(_ download: WKDownload, decideDestinationUsing response: URLResponse, suggestedFilename: String,
                  completionHandler: @escaping (URL?) -> Void) {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let destination = Self.freeDestination(for: suggestedFilename, in: folder)
        if let item = item(for: download) {
            item.destination = destination
            item.name = destination.lastPathComponent
            if response.expectedContentLength > 0 { item.total = response.expectedContentLength }
        }
        notify(now: true)
        completionHandler(destination)
    }

    func downloadDidFinish(_ download: WKDownload) {
        guard let item = item(for: download) else { return }
        item.state = .finished
        if item.total == 0, let destination = item.destination,
           let size = (try? destination.resourceValues(forKeys: [.fileSizeKey]))?.fileSize { item.total = Int64(size); item.received = Int64(size) }
        item.received = max(item.received, item.total)
        if let destination = item.destination {
            Self.markDownloaded(destination, source: item.source, page: item.page)
            AshaMusicLibrary.shared.welcome(destination)
            // The Dock's Downloads stack bounces, as for Safari.
            DistributedNotificationCenter.default().post(name: Notification.Name("com.apple.DownloadFileFinished"), object: destination.path)
        }
        item.observation = nil
        notify(now: true)
    }

    func download(_ download: WKDownload, didFailWithError error: Error, resumeData: Data?) {
        guard let item = item(for: download), item.state == .downloading else { return }
        item.state = .failed(error.localizedDescription)
        item.observation = nil
        notify(now: true)
    }

    // Quarantine makes macOS check downloaded apps before they first open, and
    // "Where from" shows in Get Info, like files from Safari.
    static func markDownloaded(_ file: URL, source: URL?, page: URL?) {
        var properties: [String: Any] = [
            kLSQuarantineAgentNameKey as String: "Asha Browser",
            kLSQuarantineTypeKey as String: kLSQuarantineTypeWebDownload as String
        ]
        if let source, ["http", "https"].contains(source.scheme ?? "") { properties[kLSQuarantineDataURLKey as String] = source }
        if let page { properties[kLSQuarantineOriginURLKey as String] = page }
        var values = URLResourceValues()
        values.quarantineProperties = properties
        var target = file
        try? target.setResourceValues(values)
        let froms = [source, page].compactMap { $0?.absoluteString }
        if !froms.isEmpty, let data = try? PropertyListSerialization.data(fromPropertyList: froms, format: .binary, options: 0) {
            _ = data.withUnsafeBytes { setxattr(file.path, "com.apple.metadata:kMDItemWhereFroms", $0.baseAddress, data.count, 0, 0) }
        }
    }

    private func notify(now: Bool = false) {
        if now { notifyScheduled = false; NotificationCenter.default.post(name: Self.changed, object: self); return }
        guard !notifyScheduled else { return }
        notifyScheduled = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
            guard let self, self.notifyScheduled else { return }
            self.notifyScheduled = false
            NotificationCenter.default.post(name: Self.changed, object: self)
        }
    }
}

// MARK: List

final class AshaDownloadsView: NSView {
    private let list = NSStackView()
    private let empty = NSTextField(labelWithString: ashaText("No downloads yet."))
    private let clear = NSButton(title: ashaText("Clear"), target: nil, action: nil)

    override init(frame: NSRect) {
        super.init(frame: NSRect(x: 0, y: 0, width: 360, height: 80))
        let title = NSTextField(labelWithString: ashaText("Downloads"))
        title.font = .systemFont(ofSize: 13, weight: .semibold)
        clear.target = self
        clear.action = #selector(clearFinished)
        clear.controlSize = .small
        let folder = NSButton(title: ashaText("Show in Finder"), target: self, action: #selector(showFolder))
        folder.controlSize = .small
        let spacer = NSView(); spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let header = NSStackView(views: [title, spacer, clear, folder]); header.orientation = .horizontal
        list.orientation = .vertical
        list.alignment = .leading
        list.spacing = 6
        empty.textColor = .secondaryLabelColor
        let stack = NSStackView(views: [header, list, empty]); stack.orientation = .vertical; stack.alignment = .leading; stack.spacing = 10
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 12), stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -12),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14), stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
            header.widthAnchor.constraint(equalTo: stack.widthAnchor), list.widthAnchor.constraint(equalTo: stack.widthAnchor),
            widthAnchor.constraint(equalToConstant: 380)
        ])
        NotificationCenter.default.addObserver(self, selector: #selector(refresh), name: AshaDownloads.changed, object: nil)
        refresh()
    }
    required init?(coder: NSCoder) { fatalError() }

    @objc private func clearFinished() { AshaDownloads.shared.clearFinished() }
    @objc private func showFolder() { NSWorkspace.shared.open(AshaDownloads.shared.folder) }

    @objc func refresh() {
        let items = Array(AshaDownloads.shared.items.prefix(12))
        list.arrangedSubviews.forEach { $0.removeFromSuperview() }
        for item in items {
            let row = AshaDownloadRow(item)
            list.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: list.widthAnchor).isActive = true
        }
        empty.isHidden = !items.isEmpty
        clear.isHidden = !items.contains { $0.state != .downloading }
    }
}

private final class AshaDownloadRow: NSView {
    private let item: AshaDownloadItem

    init(_ item: AshaDownloadItem) {
        self.item = item
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        let icon = NSImageView(image: item.destination.map { NSWorkspace.shared.icon(forFile: $0.path) } ?? NSImage(systemSymbolName: "doc", accessibilityDescription: nil)!)
        icon.widthAnchor.constraint(equalToConstant: 32).isActive = true
        icon.heightAnchor.constraint(equalToConstant: 32).isActive = true
        let name = NSTextField(labelWithString: item.name)
        name.font = .systemFont(ofSize: 13, weight: .medium)
        name.lineBreakMode = .byTruncatingMiddle
        name.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let status = NSTextField(labelWithString: Self.status(item))
        status.font = .systemFont(ofSize: 11)
        status.textColor = .secondaryLabelColor
        var labels: [NSView] = [name]
        if item.state == .downloading {
            let bar = NSProgressIndicator()
            bar.style = .bar
            bar.controlSize = .small
            if let fraction = item.fraction { bar.isIndeterminate = false; bar.doubleValue = fraction * 100 } else { bar.isIndeterminate = true; bar.startAnimation(nil) }
            labels.append(bar)
        }
        labels.append(status)
        let text = NSStackView(views: labels); text.orientation = .vertical; text.alignment = .leading; text.spacing = 2
        for view in labels { view.widthAnchor.constraint(equalTo: text.widthAnchor).isActive = true }
        var buttons: [NSButton] = []
        if item.state == .downloading {
            buttons.append(Self.button("xmark.circle.fill", ashaText("Cancel"), self, #selector(cancel)))
        } else if item.state == .finished {
            buttons.append(Self.button("magnifyingglass.circle.fill", ashaText("Show in Finder"), self, #selector(reveal)))
        }
        let row = NSStackView(views: [icon, text] + buttons); row.orientation = .horizontal; row.spacing = 10; row.alignment = .centerY
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        NSLayoutConstraint.activate([
            row.topAnchor.constraint(equalTo: topAnchor), row.bottomAnchor.constraint(equalTo: bottomAnchor),
            row.leadingAnchor.constraint(equalTo: leadingAnchor), row.trailingAnchor.constraint(equalTo: trailingAnchor)
        ])
        setAccessibilityElement(true)
        setAccessibilityLabel("\(item.name), \(Self.status(item))")
    }
    required init?(coder: NSCoder) { fatalError() }

    private static func button(_ symbol: String, _ label: String, _ target: AnyObject, _ action: Selector) -> NSButton {
        let button = NSButton(image: NSImage(systemSymbolName: symbol, accessibilityDescription: label)!, target: target, action: action)
        button.isBordered = false
        button.contentTintColor = .secondaryLabelColor
        button.toolTip = label
        button.setAccessibilityLabel(label)
        return button
    }

    static func status(_ item: AshaDownloadItem) -> String {
        let format = ByteCountFormatter()
        switch item.state {
        case .downloading:
            if item.total > 0 { return ashaText("%@ of %@", format.string(fromByteCount: item.received), format.string(fromByteCount: item.total)) }
            return format.string(fromByteCount: item.received)
        case .finished: return format.string(fromByteCount: max(item.total, item.received)) + " · " + (item.source?.host ?? "")
        case .failed(let reason): return ashaText("Failed: %@", reason)
        case .cancelled: return ashaText("Cancelled")
        }
    }

    // Clicking a finished download opens it.
    override func mouseUp(with event: NSEvent) {
        guard item.state == .finished, let destination = item.destination else { return }
        NSWorkspace.shared.open(destination)
    }
    @objc private func reveal() { if let destination = item.destination { NSWorkspace.shared.activateFileViewerSelecting([destination]) } }
    @objc private func cancel() { AshaDownloads.shared.cancel(item) }
}
