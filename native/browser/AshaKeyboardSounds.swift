import AppKit
import AVFoundation

// Keyboard sounds while typing in Asha. A sound pack is any folder in
// "Asha Browser/Sound Packs":
//
//   • Plain: audio files (wav, aiff, caf, mp3, m4a, flac, ogg, opus). Files
//     named space…, enter… or return…, backspace… or delete…, tab… play for
//     those keys; the rest play at random for every other key.
//   • Mechvibes: a folder with config.json, as published for the Mechvibes
//     app, with one sound sprite ("single") or a file per key ("multi").
//
// Two packs are made in code, so the feature works with nothing installed.

enum AshaKeyRole: String, CaseIterable { case key, space, enter, backspace, tab }

struct AshaSoundPackInfo: Equatable {
    let id: String
    let name: String
    let folder: URL?
}

final class AshaSoundPack {
    static let format = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 2)!
    let info: AshaSoundPackInfo
    // Per role, several variations; per macOS key code, an exact sound (Mechvibes).
    private(set) var byRole: [AshaKeyRole: [AVAudioPCMBuffer]] = [:]
    private(set) var byKeyCode: [UInt16: AVAudioPCMBuffer] = [:]

    init(info: AshaSoundPackInfo, byRole: [AshaKeyRole: [AVAudioPCMBuffer]], byKeyCode: [UInt16: AVAudioPCMBuffer] = [:]) {
        self.info = info
        self.byRole = byRole
        self.byKeyCode = byKeyCode
    }

    var isEmpty: Bool { byRole.values.allSatisfy(\.isEmpty) && byKeyCode.isEmpty }

    func buffer(for keyCode: UInt16) -> AVAudioPCMBuffer? {
        if let exact = byKeyCode[keyCode] { return exact }
        let role = AshaKeyboardSounds.role(for: keyCode)
        if let list = byRole[role], let pick = list.randomElement() { return pick }
        if let list = byRole[.key], let pick = list.randomElement() { return pick }
        return byKeyCode.values.randomElement()
    }

    // MARK: Loading

    static let audioExtensions: Set<String> = ["wav", "wave", "aif", "aiff", "caf", "mp3", "m4a", "aac", "flac", "ogg", "opus"]

    static func load(_ info: AshaSoundPackInfo) -> AshaSoundPack? {
        if let builtIn = builtIn(info.id) { return builtIn }
        guard let folder = info.folder else { return nil }
        let pack = FileManager.default.fileExists(atPath: folder.appendingPathComponent("config.json").path)
            ? loadMechvibes(info, folder: folder)
            : loadPlain(info, folder: folder)
        return pack?.isEmpty == false ? pack : nil
    }

    static func role(forFileName name: String) -> AshaKeyRole {
        let lower = name.lowercased()
        if lower.hasPrefix("space") { return .space }
        if lower.hasPrefix("enter") || lower.hasPrefix("return") { return .enter }
        if lower.hasPrefix("backspace") || lower.hasPrefix("delete") { return .backspace }
        if lower.hasPrefix("tab") { return .tab }
        return .key
    }

    private static func loadPlain(_ info: AshaSoundPackInfo, folder: URL) -> AshaSoundPack? {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        var byRole: [AshaKeyRole: [AVAudioPCMBuffer]] = [:]
        for file in files.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }).prefix(200)
        where audioExtensions.contains(file.pathExtension.lowercased()) {
            guard let buffer = read(file, maximumSeconds: 2) else { continue }
            byRole[role(forFileName: file.deletingPathExtension().lastPathComponent), default: []].append(buffer)
        }
        return AshaSoundPack(info: info, byRole: byRole)
    }

    private static func loadMechvibes(_ info: AshaSoundPackInfo, folder: URL) -> AshaSoundPack? {
        guard let data = try? Data(contentsOf: folder.appendingPathComponent("config.json")),
              let config = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let defines = config["defines"] as? [String: Any] else { return nil }
        let multi = (config["key_define_type"] as? String) == "multi"
        var byCode: [UInt16: AVAudioPCMBuffer] = [:]
        var pool: [AVAudioPCMBuffer] = []
        let scanToMac = Dictionary(macToScanCode.map { ($0.value, $0.key) }, uniquingKeysWith: { first, _ in first })
        if multi {
            var cache: [String: AVAudioPCMBuffer] = [:]
            for (code, value) in defines {
                guard let name = value as? String, !name.isEmpty, !name.contains("..") else { continue }
                let buffer = cache[name] ?? read(folder.appendingPathComponent(name), maximumSeconds: 2)
                guard let buffer else { continue }
                cache[name] = buffer
                if let scan = Int(code), let mac = scanToMac[scan] { byCode[mac] = buffer }
                if pool.count < 40 { pool.append(buffer) }
            }
        } else {
            guard let name = config["sound"] as? String, !name.contains(".."),
                  let sprite = read(folder.appendingPathComponent(name), maximumSeconds: 600) else { return nil }
            for (code, value) in defines {
                guard let pair = value as? [Any], pair.count == 2,
                      let start = (pair[0] as? NSNumber)?.doubleValue, let length = (pair[1] as? NSNumber)?.doubleValue,
                      let slice = slice(sprite, startMs: start, lengthMs: length) else { continue }
                if let scan = Int(code), let mac = scanToMac[scan] { byCode[mac] = slice }
                if pool.count < 40 { pool.append(slice) }
            }
        }
        // Keys the pack doesn't define borrow from the ones it does.
        let named: [AshaKeyRole: UInt16] = [.space: 49, .enter: 36, .backspace: 51, .tab: 48]
        var byRole: [AshaKeyRole: [AVAudioPCMBuffer]] = [.key: pool]
        for (role, code) in named { if let exact = byCode[code] { byRole[role] = [exact] } }
        return AshaSoundPack(info: info, byRole: byRole, byKeyCode: byCode)
    }

    static func read(_ url: URL, maximumSeconds: Double) -> AVAudioPCMBuffer? {
        guard let file = try? AVAudioFile(forReading: url), file.length > 0,
              Double(file.length) / file.processingFormat.sampleRate <= maximumSeconds,
              let source = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)),
              (try? file.read(into: source)) != nil else { return nil }
        return convert(source)
    }

    // Every buffer in one format, so any player node can play any sound.
    static func convert(_ source: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
        if source.format == format { return source }
        guard let converter = AVAudioConverter(from: source.format, to: format) else { return nil }
        let ratio = format.sampleRate / source.format.sampleRate
        guard let output = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(Double(source.frameLength) * ratio) + 1024) else { return nil }
        var given = false
        var error: NSError?
        converter.convert(to: output, error: &error) { _, status in
            if given { status.pointee = .endOfStream; return nil }
            given = true
            status.pointee = .haveData
            return source
        }
        return error == nil && output.frameLength > 0 ? output : nil
    }

    static func slice(_ buffer: AVAudioPCMBuffer, startMs: Double, lengthMs: Double) -> AVAudioPCMBuffer? {
        let rate = buffer.format.sampleRate
        let start = Int(startMs / 1000 * rate), length = Int(min(lengthMs, 2000) / 1000 * rate)
        guard start >= 0, length > 0, start + length <= Int(buffer.frameLength),
              let out = AVAudioPCMBuffer(pcmFormat: buffer.format, frameCapacity: AVAudioFrameCount(length)),
              let from = buffer.floatChannelData, let to = out.floatChannelData else { return nil }
        for channel in 0..<Int(buffer.format.channelCount) {
            (to[channel]).update(from: from[channel] + start, count: length)
        }
        out.frameLength = AVAudioFrameCount(length)
        return out
    }

    // MARK: Built-in packs

    static let builtInPacks = [
        AshaSoundPackInfo(id: "builtin.thock", name: ashaText("Soft Thock"), folder: nil),
        AshaSoundPackInfo(id: "builtin.click", name: ashaText("Crisp Click"), folder: nil),
        AshaSoundPackInfo(id: "builtin.typewriter", name: ashaText("Typewriter"), folder: nil)
    ]

    private static func builtIn(_ id: String) -> AshaSoundPack? {
        guard let info = builtInPacks.first(where: { $0.id == id }) else { return nil }
        func make(_ count: Int, _ build: (Int) -> AVAudioPCMBuffer) -> [AVAudioPCMBuffer] { (0..<count).map(build) }
        switch id {
        case "builtin.thock":
            return AshaSoundPack(info: info, byRole: [
                .key: make(5) { synth(body: 150 + Double($0) * 12, bodyDecay: 0.030, noise: 0.35, noiseDecay: 0.004, brightness: 0.18, length: 0.08) },
                .space: make(2) { synth(body: 105 + Double($0) * 6, bodyDecay: 0.05, noise: 0.45, noiseDecay: 0.007, brightness: 0.12, length: 0.12) },
                .enter: [synth(body: 120, bodyDecay: 0.045, noise: 0.5, noiseDecay: 0.006, brightness: 0.14, length: 0.11)],
                .backspace: [synth(body: 135, bodyDecay: 0.035, noise: 0.4, noiseDecay: 0.005, brightness: 0.16, length: 0.09)]
            ])
        case "builtin.click":
            return AshaSoundPack(info: info, byRole: [
                .key: make(5) { synth(body: 2_400 + Double($0) * 140, bodyDecay: 0.008, noise: 0.7, noiseDecay: 0.002, brightness: 0.85, length: 0.04) },
                .space: [synth(body: 1_500, bodyDecay: 0.012, noise: 0.8, noiseDecay: 0.003, brightness: 0.7, length: 0.06)],
                .enter: [synth(body: 1_700, bodyDecay: 0.012, noise: 0.8, noiseDecay: 0.003, brightness: 0.75, length: 0.06)]
            ])
        default:
            return AshaSoundPack(info: info, byRole: [
                .key: make(4) { synth(body: 900 + Double($0) * 60, bodyDecay: 0.015, noise: 0.9, noiseDecay: 0.006, brightness: 0.55, length: 0.07) },
                .space: [synth(body: 300, bodyDecay: 0.03, noise: 0.9, noiseDecay: 0.01, brightness: 0.4, length: 0.1)],
                .enter: [synth(body: 3_200, bodyDecay: 0.25, noise: 0.5, noiseDecay: 0.004, brightness: 0.6, length: 0.4)]
            ])
        }
    }

    // A struck key: a short noise burst for the contact and a decaying tone for the body.
    static func synth(body: Double, bodyDecay: Double, noise: Double, noiseDecay: Double, brightness: Double, length: Double) -> AVAudioPCMBuffer {
        let rate = format.sampleRate
        let frames = AVAudioFrameCount(length * rate)
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames)!
        buffer.frameLength = frames
        var generator = SystemRandomNumberGenerator()
        var low = 0.0
        let left = buffer.floatChannelData![0], right = buffer.floatChannelData![1]
        for i in 0..<Int(frames) {
            let t = Double(i) / rate
            let white = Double.random(in: -1...1, using: &generator)
            low += (white - low) * brightness
            let click = low * noise * exp(-t / noiseDecay)
            let tone = sin(2 * .pi * body * t) * exp(-t / bodyDecay) * 0.6
            let attack = min(1, t / 0.0008)
            let value = Float((click + tone) * attack * 0.5)
            left[i] = value; right[i] = value
        }
        return buffer
    }

    // macOS virtual key code → the scan code numbers Mechvibes packs use.
    static let macToScanCode: [UInt16: Int] = [
        53: 1, 18: 2, 19: 3, 20: 4, 21: 5, 23: 6, 22: 7, 26: 8, 28: 9, 25: 10, 29: 11, 27: 12, 24: 13, 51: 14,
        48: 15, 12: 16, 13: 17, 14: 18, 15: 19, 17: 20, 16: 21, 32: 22, 34: 23, 31: 24, 35: 25, 33: 26, 30: 27, 36: 28,
        0: 30, 1: 31, 2: 32, 3: 33, 5: 34, 4: 35, 38: 36, 40: 37, 37: 38, 41: 39, 39: 40, 50: 41, 42: 43,
        6: 44, 7: 45, 8: 46, 9: 47, 11: 48, 45: 49, 46: 50, 43: 51, 47: 52, 44: 53, 49: 57, 57: 58,
        122: 59, 120: 60, 99: 61, 118: 62, 96: 63, 97: 64, 98: 65, 100: 66, 101: 67, 109: 68, 103: 87, 111: 88,
        126: 57416, 123: 57419, 124: 57421, 125: 57424, 117: 3667, 115: 3655, 119: 3663, 116: 3657, 121: 3665,
        76: 3612, 56: 42, 60: 54, 59: 29, 58: 56
    ]
}

final class AshaKeyboardSounds {
    static let shared = AshaKeyboardSounds()
    static let changed = Notification.Name("AshaKeyboardSoundsChanged")
    private let enabledKey = "asha-browser-key-sounds"
    private let packKey = "asha-browser-key-sound-pack"
    private let volumeKey = "asha-browser-key-sound-volume"

    let folder: URL
    private let engine = AVAudioEngine()
    private var players: [(AVAudioPlayerNode, AVAudioUnitVarispeed)] = []
    private var next = 0
    private var pack: AshaSoundPack?
    private var monitor: Any?
    private var idleTimer: Timer?

    init(folder: URL? = nil) {
        self.folder = folder
            ?? ProcessInfo.processInfo.environment["ASHA_SUPPORT_DIR"].map { URL(fileURLWithPath: $0, isDirectory: true).appendingPathComponent("Sound Packs", isDirectory: true) }
            ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("Asha Browser/Sound Packs", isDirectory: true).resolvingSymlinksInPath()
    }

    // MARK: Settings

    var isEnabled: Bool {
        get { UserDefaults.standard.bool(forKey: enabledKey) }
        set { UserDefaults.standard.set(newValue, forKey: enabledKey); apply(); NotificationCenter.default.post(name: Self.changed, object: self) }
    }

    var volume: Float {
        get { UserDefaults.standard.object(forKey: volumeKey) as? Float ?? 0.6 }
        set { UserDefaults.standard.set(max(0, min(1, newValue)), forKey: volumeKey); engine.mainMixerNode.outputVolume = volume }
    }

    var selectedPackID: String {
        get { UserDefaults.standard.string(forKey: packKey) ?? AshaSoundPack.builtInPacks[0].id }
        set { UserDefaults.standard.set(newValue, forKey: packKey); pack = nil; apply(); NotificationCenter.default.post(name: Self.changed, object: self) }
    }

    var packs: [AshaSoundPackInfo] {
        let folders = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isDirectoryKey])) ?? []
        let installed = folders.filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true }
            .map { url -> AshaSoundPackInfo in
                let config = (try? Data(contentsOf: url.appendingPathComponent("config.json"))).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
                let name = (config?["name"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? url.lastPathComponent
                return AshaSoundPackInfo(id: "folder:" + url.lastPathComponent, name: name, folder: url)
            }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        return AshaSoundPack.builtInPacks + installed
    }

    // MARK: Installing

    enum InstallError: Error { case unreadable, noSounds }

    // A folder, a .zip, or loose audio files become one pack in the packs folder.
    @discardableResult
    func install(_ urls: [URL]) throws -> AshaSoundPackInfo {
        let manager = FileManager.default
        try manager.createDirectory(at: folder, withIntermediateDirectories: true)
        let staging = manager.temporaryDirectory.appendingPathComponent("asha-pack-\(UUID().uuidString)", isDirectory: true)
        try manager.createDirectory(at: staging, withIntermediateDirectories: true)
        defer { try? manager.removeItem(at: staging) }
        var name = urls.first?.deletingPathExtension().lastPathComponent ?? "Sounds"
        for url in urls {
            if url.pathExtension.lowercased() == "zip" {
                let unzip = Process()
                unzip.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
                unzip.arguments = ["-x", "-k", url.path, staging.path]
                try unzip.run(); unzip.waitUntilExit()
                guard unzip.terminationStatus == 0 else { throw InstallError.unreadable }
            } else {
                try manager.copyItem(at: url, to: staging.appendingPathComponent(url.lastPathComponent))
            }
        }
        // The pack is the shallowest folder holding config.json or audio files.
        func holdsSounds(_ dir: URL) -> Bool {
            let items = (try? manager.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil)) ?? []
            return items.contains { $0.lastPathComponent == "config.json" || AshaSoundPack.audioExtensions.contains($0.pathExtension.lowercased()) }
        }
        var root = staging
        var queue = [staging]
        var found: URL?
        while !queue.isEmpty, found == nil {
            let dir = queue.removeFirst()
            if holdsSounds(dir) { found = dir; break }
            let children = ((try? manager.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.isDirectoryKey])) ?? [])
                .filter { $0.lastPathComponent != "__MACOSX" && (try? $0.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true }
            queue += children
        }
        guard let found else { throw InstallError.noSounds }
        root = found
        if root != staging { name = root.lastPathComponent }
        if urls.count > 1 || (urls.first.map { AshaSoundPack.audioExtensions.contains($0.pathExtension.lowercased()) } ?? false) { name = "Sounds" }
        var target = folder.appendingPathComponent(AshaChromeStyles.cleanName(name).isEmpty ? "Sounds" : AshaChromeStyles.cleanName(name), isDirectory: true)
        var suffix = 2
        while manager.fileExists(atPath: target.path) { target = folder.appendingPathComponent("\(AshaChromeStyles.cleanName(name)) \(suffix)", isDirectory: true); suffix += 1 }
        try manager.copyItem(at: root, to: target)
        let info = AshaSoundPackInfo(id: "folder:" + target.lastPathComponent, name: target.lastPathComponent, folder: target)
        guard AshaSoundPack.load(info) != nil else {
            try? manager.removeItem(at: target)
            throw InstallError.noSounds
        }
        NotificationCenter.default.post(name: Self.changed, object: self)
        return packs.first { $0.id == info.id } ?? info
    }

    // MARK: Playing

    func start() {
        apply()
        // Starting the audio engine takes about 0.1 s, too late for a key. It
        // runs while Asha is the active app and stops when another app is.
        let center = NotificationCenter.default
        center.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in self?.warmUp() }
        center.addObserver(forName: NSApplication.didResignActiveNotification, object: nil, queue: .main) { [weak self] _ in self?.stopEngine() }
        if NSApp.isActive { warmUp() }
    }

    func warmUp() {
        guard isEnabled else { return }
        if pack == nil { preload() }
        if startEngine() { scheduleIdleStop() }
    }

    private func scheduleIdleStop() {
        idleTimer?.invalidate()
        idleTimer = Timer.scheduledTimer(withTimeInterval: 600, repeats: false) { [weak self] _ in self?.stopEngine() }
    }

    // Loads the chosen pack off the main thread, so the first key isn't late.
    private func preload() {
        let id = selectedPackID
        let info = packs.first { $0.id == id } ?? AshaSoundPack.builtInPacks[0]
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let loaded = AshaSoundPack.load(info) ?? AshaSoundPack.load(AshaSoundPack.builtInPacks[0])
            DispatchQueue.main.async {
                guard let self, self.selectedPackID == id, self.pack == nil else { return }
                self.pack = loaded
            }
        }
    }

    private func apply() {
        if isEnabled {
            if pack == nil { preload() }
            if NSApp?.isActive == true, startEngine() { scheduleIdleStop() }
            if monitor == nil {
                monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                    self?.keyDown(event)
                    return event
                }
            }
        } else {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
            stopEngine()
        }
    }

    private func keyDown(_ event: NSEvent) {
        let modifiers = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        // Shortcuts are not typing.
        guard !modifiers.contains(.command), !modifiers.contains(.control) else { return }
        play(keyCode: event.keyCode, repeated: event.isARepeat)
    }

    func play(keyCode: UInt16, repeated: Bool = false) {
        if pack == nil {
            let info = packs.first { $0.id == selectedPackID } ?? AshaSoundPack.builtInPacks[0]
            pack = AshaSoundPack.load(info) ?? AshaSoundPack.load(AshaSoundPack.builtInPacks[0])
        }
        guard let buffer = pack?.buffer(for: keyCode), startEngine() else { return }
        let (player, speed) = players[next]
        next = (next + 1) % players.count
        speed.rate = Float.random(in: 0.96...1.04)
        player.volume = repeated ? 0.55 : 1
        player.scheduleBuffer(buffer, at: nil, options: .interrupts)
        if !player.isPlaying { player.play() }
        // The audio device is let go after ten quiet minutes.
        if idleTimer?.fireDate.timeIntervalSinceNow ?? 0 < 590 { scheduleIdleStop() }
    }

    private func startEngine() -> Bool {
        if players.isEmpty {
            for _ in 0..<10 {
                let player = AVAudioPlayerNode(), speed = AVAudioUnitVarispeed()
                engine.attach(player); engine.attach(speed)
                engine.connect(player, to: speed, format: AshaSoundPack.format)
                engine.connect(speed, to: engine.mainMixerNode, format: AshaSoundPack.format)
                players.append((player, speed))
            }
        }
        engine.mainMixerNode.outputVolume = volume
        if engine.isRunning { return true }
        do { try engine.start(); return true } catch { return false }
    }

    private func stopEngine() {
        idleTimer?.invalidate()
        idleTimer = nil
        guard engine.isRunning else { return }
        players.forEach { $0.0.stop() }
        engine.stop()
    }

    static func role(for keyCode: UInt16) -> AshaKeyRole {
        switch keyCode {
        case 49: return .space
        case 36, 76: return .enter
        case 51, 117: return .backspace
        case 48: return .tab
        default: return .key
        }
    }
}
