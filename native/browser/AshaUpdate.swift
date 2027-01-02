import AppKit
import CryptoKit

// New versions of Asha. Once a day it reads latest.json on Asha's site, and nothing
// about the person goes along. A new one shows as a line under the pigeon and in the
// Asha menu, never as a window; it is downloaded and installed only when asked to.
//
// Asha has no Apple developer signature to compare, so what is trusted is GitHub: the
// address of the release, and the SHA-256 GitHub itself gives for the file. The file
// on the site is a copy of GitHub's answer about the release: GitHub itself answers
// only 60 times an hour to one address, which a school or an office uses up.
final class AshaUpdate: NSObject, URLSessionDownloadDelegate {
    static let shared = AshaUpdate()
    static let changed = Notification.Name("AshaUpdateChanged")

    struct Release: Equatable {
        let version: String
        let file: URL
        let size: Int64
        let sha256: String
    }

    enum State {
        case none, checking
        case found(Release)
        case loading(Release, Int)
        case installing(Release)
        case ready(Release)
        case failed(Release, String)
    }

    private struct Problem: Error { let text: String }

    private static let feed = URL(string: "https://fisherman1asha.github.io/asha/latest.json")!
    private static let page = URL(string: "https://github.com/fisherman1asha/asha/releases/latest")!
    private static let filePrefix = "/fisherman1asha/asha/releases/download/"
    private static let checkedKey = "asha-update-checked", triedKey = "asha-update-tried"
    // 0.2 went out calling itself 1.0.0. Every other release carries its own number.
    private static let misnamed = ["0.2": "1.0.0"]
    private static let day: TimeInterval = 24 * 60 * 60

    private(set) var state = State.none { didSet { NotificationCenter.default.post(name: Self.changed, object: nil) } }
    private var timer: Timer?
    private var session: URLSession?
    private var folder: URL?
    private var openAfter = false

    private let app = Bundle.main.bundleURL
    private var staged: URL { app.deletingLastPathComponent().appendingPathComponent(".asha-next.app") }
    private var previous: URL { app.deletingLastPathComponent().appendingPathComponent(".asha-previous.app") }
    static var current: String { Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0" }

    // MARK: Reading a release

    // "v0.10" is newer than "0.9.2", and "0.3" is the same as "0.3.0".
    static func numbers(_ version: String) -> [Int]? {
        let text = version.hasPrefix("v") ? String(version.dropFirst()) : version
        let parts = text.split(separator: ".", omittingEmptySubsequences: false).map { Int($0) }
        guard !parts.isEmpty, parts.count <= 4, !parts.contains(where: { $0 == nil || $0! < 0 }) else { return nil }
        var numbers = parts.compactMap { $0 }
        while numbers.count < 4 { numbers.append(0) }
        return numbers
    }

    static func isNewer(_ version: String, than other: String) -> Bool {
        guard let left = numbers(version), let right = numbers(other) else { return false }
        return right.lexicographicallyPrecedes(left)
    }

    static func release(from data: Data) -> Release? {
        guard let body = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              body["draft"] as? Bool != true, body["prerelease"] as? Bool != true,
              let tag = body["tag_name"] as? String, numbers(tag) != nil,
              let assets = body["assets"] as? [[String: Any]],
              let asset = assets.first(where: { $0["name"] as? String == "Asha.dmg" }),
              let address = asset["browser_download_url"] as? String, let file = URL(string: address),
              file.scheme == "https", file.host == "github.com", file.path.hasPrefix(filePrefix), !file.path.contains(".."),
              let size = (asset["size"] as? NSNumber)?.int64Value, size > 0,
              let digest = asset["digest"] as? String, digest.hasPrefix("sha256:") else { return nil }
        let sum = String(digest.dropFirst(7)).lowercased()
        guard sum.count == 64, sum.allSatisfy(\.isHexDigit) else { return nil }
        return Release(version: tag.hasPrefix("v") ? String(tag.dropFirst()) : tag, file: file, size: size, sha256: sum)
    }

    // MARK: Checking

    func start() {
        // The clean copy for filming is made from the real one, not updated by itself.
        guard Bundle.main.bundleIdentifier != "app.asha.browser.clean" else { return }
        // What the last update left next to the app. Both names are Asha's own.
        for leftover in [staged, previous] where FileManager.default.fileExists(atPath: leftover.path) {
            try? FileManager.default.removeItem(at: leftover)
        }
        if let tried = UserDefaults.standard.string(forKey: Self.triedKey), !Self.isNewer(tried, than: Self.current) {
            UserDefaults.standard.removeObject(forKey: Self.triedKey)
        }
        NotificationCenter.default.addObserver(self, selector: #selector(quitting), name: NSApplication.willTerminateNotification, object: nil)
        let timer = Timer(timeInterval: 60 * 60, repeats: true) { [weak self] _ in self?.checkIfDue() }
        timer.tolerance = 10 * 60
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        DispatchQueue.main.asyncAfter(deadline: .now() + 15) { [weak self] in self?.checkIfDue() }
    }

    private func checkIfDue() {
        guard AshaFlags.shared.isEnabled(AshaFlags.updates), case .none = state else { return }
        let last = UserDefaults.standard.double(forKey: Self.checkedKey), now = Date().timeIntervalSince1970
        // A version found yesterday is looked up again after a restart, so the line comes back.
        let known = UserDefaults.standard.string(forKey: Self.checkedKey + "-version").map { Self.isNewer($0, than: Self.current) } ?? false
        guard known || now - last > Self.day || now < last else { return }
        check(byHand: false)
    }

    // A slip of the network is tried again twice before anyone hears of it.
    private func check(byHand: Bool, attempt: Int = 1) {
        state = .checking
        var request = URLRequest(url: Self.feed, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        request.setValue("Asha", forHTTPHeaderField: "User-Agent")
        let session = URLSession(configuration: .ephemeral)
        session.dataTask(with: request) { [weak self] data, response, error in
            let status = (response as? HTTPURLResponse)?.statusCode
            let answered = status == 200
            let why = status.map(String.init) ?? error?.localizedDescription ?? "?"
            let release = answered ? data.flatMap(Self.release(from:)) : nil
            DispatchQueue.main.asyncAfter(deadline: .now() + (answered ? 0 : 2)) {
                if !answered, status != 403, status != 429, attempt < 3 { self?.check(byHand: byHand, attempt: attempt + 1) }
                else { self?.checked(release, answered: answered, why: why, byHand: byHand) }
            }
        }.resume()
        session.finishTasksAndInvalidate()
    }

    private func checked(_ release: Release?, answered: Bool, why: String, byHand: Bool) {
        if answered {
            UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: Self.checkedKey)
            UserDefaults.standard.set(release?.version, forKey: Self.checkedKey + "-version")
        }
        guard let release, Self.isNewer(release.version, than: Self.current) else {
            state = .none
            guard byHand else { return }
            if answered { tell(ashaText("This is the newest Asha"), ashaText("Version %@.", Self.current)) }
            else { tell(ashaText("Couldn't check for updates"), ashaText("Asha's site didn't answer. Try again later.") + " (\(why))") }
            return
        }
        if UserDefaults.standard.string(forKey: Self.triedKey) == release.version {
            // It was put in place once and this is still the old version.
            state = .failed(release, ashaText("macOS didn't let Asha replace itself."))
        } else { state = .found(release) }
        if byHand, ask(ashaText("Asha %@ is out", release.version), ashaText("You have %@. The new version is %lld MB.", Self.current, release.size / 1_000_000), yes: ashaText("Update"), no: ashaText("Later")) { act() }
    }

    // MARK: What the person sees

    // The line under the pigeon.
    func forPage() -> [String: Any] {
        switch state {
        case .none, .checking: return [:]
        case .found(let release): return ["version": release.version, "state": "new"]
        case .loading(let release, let percent): return ["version": release.version, "state": "loading", "percent": percent]
        case .installing(let release): return ["version": release.version, "state": "installing"]
        case .ready(let release): return ["version": release.version, "state": "ready"]
        case .failed(let release, _): return ["version": release.version, "state": "failed"]
        }
    }

    var menuTitle: String {
        switch state {
        case .none: return ashaText("Check for Updates…")
        case .checking: return ashaText("Checking for Updates…")
        case .found(let release): return ashaText("Update to Asha %@", release.version)
        case .loading(let release, let percent): return ashaText("Downloading Asha %@: %lld%%", release.version, Int64(percent))
        case .installing(let release): return ashaText("Preparing Asha %@…", release.version)
        case .ready(let release): return ashaText("Restart into Asha %@", release.version)
        case .failed(let release, _): return ashaText("Asha %@ Didn't Install…", release.version)
        }
    }

    // The menu item and the pigeon's line do the next sensible thing.
    func act() {
        switch state {
        case .none: check(byHand: true)
        case .checking, .loading, .installing: break
        case .found(let release): download(release)
        case .ready(let release): offerRestart(release)
        case .failed(let release, let why):
            let choice = ask(ashaText("Asha %@ didn't install", release.version), why + "\n" + ashaText("You can download it from the site and drag it to Applications."), yes: ashaText("Open the Site"), no: ashaText("Later"))
            if choice { NSWorkspace.shared.open(Self.page) }
            UserDefaults.standard.removeObject(forKey: Self.triedKey)
            state = .found(release)
        }
    }

    private func offerRestart(_ release: Release) {
        guard ask(ashaText("Asha %@ is ready", release.version), ashaText("Asha will close and open again, and your tabs come back. Or it updates by itself when you quit."), yes: ashaText("Restart"), no: ashaText("When I Quit")) else { return }
        openAfter = true
        NSApp.terminate(nil)
        // Something kept the app open: the update then waits for an ordinary quit.
        DispatchQueue.main.asyncAfter(deadline: .now() + 10) { [weak self] in self?.openAfter = false }
    }

    // The check of the updater itself answers for the person.
    static var answer: ((String) -> Bool)?

    private func tell(_ title: String, _ text: String) {
        if let answer = Self.answer { _ = answer(title + " " + text); return }
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = text
        alert.runModal()
    }

    private func ask(_ title: String, _ text: String, yes: String, no: String) -> Bool {
        if let answer = Self.answer { return answer(title) }
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = text
        alert.addButton(withTitle: yes)
        alert.addButton(withTitle: no)
        return alert.runModal() == .alertFirstButtonReturn
    }

    // MARK: Downloading

    private func download(_ release: Release) {
        let parent = app.deletingLastPathComponent().path
        // macOS runs an app opened straight from a download out of a hidden read-only copy.
        guard !app.path.contains("/AppTranslocation/"), !app.path.hasPrefix("/Volumes/") else {
            state = .failed(release, ashaText("Asha runs from a disk image. Drag it to Applications first."))
            return act()
        }
        guard FileManager.default.isWritableFile(atPath: parent) else {
            state = .failed(release, ashaText("This account can't change the folder Asha is in."))
            return act()
        }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("asha-update-" + UUID().uuidString)
        do { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) } catch {
            state = .failed(release, error.localizedDescription)
            return
        }
        self.folder = folder
        state = .loading(release, 0)
        let session = URLSession(configuration: .ephemeral, delegate: self, delegateQueue: .main)
        self.session = session
        session.downloadTask(with: release.file).resume()
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytes: Int64, totalBytesWritten done: Int64, totalBytesExpectedToWrite total: Int64) {
        guard case .loading(let release, let percent) = state else { return }
        // More than was promised is not the file that was promised.
        if done > release.size { downloadTask.cancel(); return }
        let now = Int(done * 100 / release.size)
        if now != percent { state = .loading(release, now) }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        guard case .loading(let release, _) = state, let folder else { return }
        let image = folder.appendingPathComponent("Asha.dmg")
        guard (downloadTask.response as? HTTPURLResponse)?.statusCode == 200,
              (try? FileManager.default.moveItem(at: location, to: image)) != nil else { return fail(ashaText("The download was cut short.")) }
        state = .installing(release)
        let app = app, staged = staged
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let problem: String?
            do { try Self.prepare(release, image: image, folder: folder, app: app, staged: staged); problem = nil }
            catch let error as Problem { problem = error.text }
            catch { problem = error.localizedDescription }
            DispatchQueue.main.async {
                guard let self else { return }
                if let problem { return self.fail(problem) }
                self.clean()
                self.state = .ready(release)
                self.offerRestart(release)
            }
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        session.finishTasksAndInvalidate()
        if session === self.session { self.session = nil }
        if error != nil, case .loading = state { fail(ashaText("The download was cut short.")) }
    }

    private func fail(_ why: String) {
        clean()
        switch state {
        case .loading(let release, _), .installing(let release): state = .failed(release, why)
        default: break
        }
    }

    private func clean() {
        if let folder { try? FileManager.default.removeItem(at: folder) }
        folder = nil
    }

    // MARK: Installing

    // Checks the file, takes the app out of it and leaves it next to this one.
    private static func prepare(_ release: Release, image: URL, folder: URL, app: URL, staged: URL) throws {
        guard try sha256(of: image) == release.sha256 else { throw Problem(text: ashaText("The downloaded file isn't the one GitHub describes, so it was thrown away.")) }
        let mount = folder.appendingPathComponent("disk")
        try FileManager.default.createDirectory(at: mount, withIntermediateDirectories: true)
        guard run("/usr/bin/hdiutil", ["attach", "-nobrowse", "-readonly", "-noautoopen", "-mountpoint", mount.path, image.path]) else { throw Problem(text: ashaText("The disk image didn't open.")) }
        defer { if !run("/usr/bin/hdiutil", ["detach", mount.path]) { run("/usr/bin/hdiutil", ["detach", "-force", mount.path]) } }
        let fresh = mount.appendingPathComponent("Asha Browser.app")
        guard let info = NSDictionary(contentsOf: fresh.appendingPathComponent("Contents/Info.plist")),
              info["CFBundleIdentifier"] as? String == Bundle.main.bundleIdentifier,
              let version = info["CFBundleShortVersionString"] as? String,
              numbers(version) == numbers(misnamed[release.version] ?? release.version), isNewer(release.version, than: current) else { throw Problem(text: ashaText("There is a different app inside.")) }
        if let needs = info["LSMinimumSystemVersion"] as? String, let wanted = numbers(needs) {
            let system = ProcessInfo.processInfo.operatingSystemVersion
            guard ProcessInfo.processInfo.isOperatingSystemAtLeast(OperatingSystemVersion(majorVersion: wanted[0], minorVersion: wanted[1], patchVersion: wanted[2])) else {
                throw Problem(text: ashaText("It needs macOS %@, and this Mac has %@.", needs, "\(system.majorVersion).\(system.minorVersion)"))
            }
        }
        try? FileManager.default.removeItem(at: staged)
        guard run("/usr/bin/ditto", [fresh.path, staged.path]), run("/usr/bin/codesign", ["--verify", "--deep", staged.path]) else {
            try? FileManager.default.removeItem(at: staged)
            throw Problem(text: ashaText("The new version didn't copy whole."))
        }
    }

    static func sha256(of file: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        var hash = SHA256()
        while true {
            let chunk = try autoreleasepool { try handle.read(upToCount: 4 << 20) ?? Data() }
            if chunk.isEmpty { break }
            hash.update(data: chunk)
        }
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }

    @discardableResult
    private static func run(_ tool: String, _ arguments: [String]) -> Bool {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = arguments
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch { return false }
        process.waitUntilExit()
        return process.terminationStatus == 0
    }

    // The swap waits for this app to be gone. If the new one can't take the place,
    // the old one goes back.
    static let swap = """
    n=0; while kill -0 "$1" 2>/dev/null; do sleep 0.2; n=$((n+1)); [ $n -gt 300 ] && exit 0; done
    if [ -d "$2" ] && [ ! -e "$4" ] && mv "$3" "$4"; then mv "$2" "$3" || mv "$4" "$3"; fi
    if [ "$5" = open ]; then open "$3"; fi
    """

    @objc private func quitting() {
        guard case .ready(let release) = state else { return }
        UserDefaults.standard.set(release.version, forKey: Self.triedKey)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", Self.swap, "asha-update", String(ProcessInfo.processInfo.processIdentifier), staged.path, app.path, previous.path, openAfter ? "open" : "stay"]
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try? process.run()
    }
}
