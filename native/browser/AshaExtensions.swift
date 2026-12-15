import AppKit
import WebKit

// Chrome and Firefox extensions in WebKit, through Apple's WKWebExtension.
// An extension is a folder with manifest.json, or a .crx, .xpi or .zip that is
// unpacked into Asha's own Extensions folder. They are loaded again at launch
// and run in every normal window; private windows have none.
@available(macOS 15.4, *)
@MainActor
final class AshaExtensions: NSObject, WKWebExtensionControllerDelegate {
    static let shared = AshaExtensions()
    private static let savedKey = "asha-extensions"

    let controller = WKWebExtensionController()
    private(set) var contexts: [WKWebExtensionContext] = []

    static var folder: URL {
        // Beside chrome.css and Scripts: everything of Asha's in one folder.
        let url = AshaChromeStyles.shared.folder.appendingPathComponent("Extensions", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private var saved: [String] {
        get { UserDefaults.standard.stringArray(forKey: Self.savedKey) ?? [] }
        set { UserDefaults.standard.set(newValue, forKey: Self.savedKey) }
    }

    override init() {
        super.init()
        controller.delegate = self
        for path in saved {
            Task {
                do { let name = try await self.load(folder: URL(fileURLWithPath: path), remember: false); NSLog("Asha extension loaded: %@", name) }
                catch { NSLog("Asha extension failed: %@ %@", path, String(describing: error)) }
            }
        }
    }

    func install(on configuration: WKWebViewConfiguration) {
        configuration.webExtensionController = controller
    }

    // A folder as it is; a package is unpacked first. Returns the extension's name.
    @discardableResult
    func add(_ url: URL) async throws -> String {
        var isFolder: ObjCBool = false
        FileManager.default.fileExists(atPath: url.path, isDirectory: &isFolder)
        let folder = isFolder.boolValue ? url : try Self.unpack(url)
        return try await load(folder: folder, remember: true)
    }

    @discardableResult
    private func load(folder: URL, remember: Bool) async throws -> String {
        let manifest = folder.appendingPathComponent("manifest.json")
        guard FileManager.default.fileExists(atPath: manifest.path) else {
            throw NSError(domain: "Asha", code: 1, userInfo: [NSLocalizedDescriptionKey: ashaText("There is no manifest.json in it, so it isn't an extension.")])
        }
        let webExtension = try await WKWebExtension(resourceBaseURL: folder)
        let context = WKWebExtensionContext(for: webExtension)
        // The user chose to add it, so it gets what its manifest asks for.
        for permission in webExtension.requestedPermissions { context.setPermissionStatus(.grantedExplicitly, for: permission) }
        for pattern in webExtension.allRequestedMatchPatterns { context.setPermissionStatus(.grantedExplicitly, for: pattern) }
        context.isInspectable = true
        try controller.load(context)
        contexts.append(context)
        if remember, !saved.contains(folder.path) { saved.append(folder.path) }
        return webExtension.displayName ?? folder.lastPathComponent
    }

    func removeAll() {
        for context in contexts { try? controller.unload(context) }
        contexts.removeAll()
        saved = []
    }

    // .crx has a header before its zip; unzip skips it, as it does for .xpi and .zip.
    private static func unpack(_ file: URL) throws -> URL {
        let target = folder.appendingPathComponent(file.deletingPathExtension().lastPathComponent + "-" + String(UUID().uuidString.prefix(6)), isDirectory: true)
        try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
        let unzip = Process()
        unzip.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
        unzip.arguments = ["-qq", "-o", file.path, "-d", target.path]
        unzip.standardOutput = FileHandle.nullDevice
        unzip.standardError = FileHandle.nullDevice
        try unzip.run()
        unzip.waitUntilExit()
        // A package may keep everything in one folder inside.
        let inside = (try? FileManager.default.contentsOfDirectory(at: target, includingPropertiesForKeys: nil)) ?? []
        if !FileManager.default.fileExists(atPath: target.appendingPathComponent("manifest.json").path),
           inside.count == 1, FileManager.default.fileExists(atPath: inside[0].appendingPathComponent("manifest.json").path) {
            return inside[0]
        }
        return target
    }

    // The store's download for an extension page on Chrome Web Store or
    // addons.mozilla.org; nil for any other page.
    static func storeDownload(for page: URL) async -> URL? {
        guard let host = page.host?.lowercased() else { return nil }
        if host == "chromewebstore.google.com" || host == "chrome.google.com" {
            // The extension's id is the last 32-letter part of the address.
            guard let id = page.pathComponents.last(where: { $0.count == 32 && $0.allSatisfy { ("a"..."p").contains($0) } }) else { return nil }
            return URL(string: "https://clients2.google.com/service/update2/crx?response=redirect&prodversion=150.0&acceptformat=crx2,crx3&x=id%3D\(id)%26uc")
        }
        if host == "addons.mozilla.org" {
            let parts = page.pathComponents
            guard let index = parts.firstIndex(of: "addon"), index + 1 < parts.count,
                  let api = URL(string: "https://addons.mozilla.org/api/v5/addons/addon/\(parts[index + 1])/"),
                  let (data, _) = try? await URLSession.shared.data(from: api),
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let version = json["current_version"] as? [String: Any], let file = version["file"] as? [String: Any],
                  let address = file["url"] as? String else { return nil }
            return URL(string: address)
        }
        return nil
    }

    // Downloads the extension of the store page in front into Extensions and adds it.
    func installFromStore(page: URL, in window: NSWindow?) {
        Task {
            let alert = NSAlert()
            do {
                guard let download = await Self.storeDownload(for: page) else {
                    throw NSError(domain: "Asha", code: 2, userInfo: [NSLocalizedDescriptionKey: ashaText("Open an extension's page on Chrome Web Store or addons.mozilla.org first.")])
                }
                let (temporary, response) = try await URLSession.shared.download(from: download)
                guard (response as? HTTPURLResponse)?.statusCode ?? 200 < 400 else { throw URLError(.badServerResponse) }
                let package = Self.folder.appendingPathComponent((page.pathComponents.dropLast().last ?? "extension") + (page.host?.contains("mozilla") == true ? ".xpi" : ".crx"))
                try? FileManager.default.removeItem(at: package)
                try FileManager.default.moveItem(at: temporary, to: package)
                let name = try await add(package)
                try? FileManager.default.removeItem(at: package)
                alert.messageText = ashaText("%@ is added", name)
                alert.informativeText = ashaText("It works on pages you open or reload now.")
            } catch {
                alert.messageText = ashaText("The extension wasn't added")
                alert.informativeText = error.localizedDescription
            }
            if let window { await alert.beginSheetModal(for: window) } else { alert.runModal() }
        }
    }

    // Asks where the extension is, adds it, and says how it went.
    func chooseAndAdd(in window: NSWindow?) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = false
        panel.title = ashaText("Add Extension")
        panel.message = ashaText("A folder with manifest.json, or a .crx, .xpi or .zip file.")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        Task {
            let alert = NSAlert()
            do {
                let name = try await add(url)
                alert.messageText = ashaText("%@ is added", name)
                alert.informativeText = ashaText("It works on pages you open or reload now.")
            } catch {
                alert.messageText = ashaText("The extension wasn't added")
                alert.informativeText = error.localizedDescription
            }
            if let window { await alert.beginSheetModal(for: window) } else { alert.runModal() }
        }
    }
}
