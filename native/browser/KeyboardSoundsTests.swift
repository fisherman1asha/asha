import AppKit
import AVFoundation

// Run: swiftc -parse-as-library KeyboardSoundsTests.swift <every Asha*.swift in build.sh except AshaBrowser.swift> -o /tmp/keys && /tmp/keys
@main struct KeyboardSoundsTests {
    static func write(_ buffer: AVAudioPCMBuffer, to url: URL) {
        let file = try! AVAudioFile(forWriting: url, settings: buffer.format.settings)
        try! file.write(from: buffer)
    }
    static func tone(_ seconds: Double, _ frequency: Double) -> AVAudioPCMBuffer {
        AshaSoundPack.synth(body: frequency, bodyDecay: seconds / 2, noise: 0.2, noiseDecay: 0.003, brightness: 0.3, length: seconds)
    }
    static func peak(_ b: AVAudioPCMBuffer) -> Float { (0..<Int(b.frameLength)).map { abs(b.floatChannelData![0][$0]) }.max() ?? 0 }

    static func main() {
        NSApplication.shared.setActivationPolicy(.prohibited)
        let manager = FileManager.default
        let root = manager.temporaryDirectory.appendingPathComponent("asha-keys-\(UUID().uuidString)")
        defer { try? manager.removeItem(at: root) }
        try! manager.createDirectory(at: root, withIntermediateDirectories: true)

        // Built-in packs exist without any files and never clip.
        for info in AshaSoundPack.builtInPacks {
            let pack = AshaSoundPack.load(info)!
            for code: UInt16 in [0, 49, 36, 51, 48, 123] {
                let buffer = pack.buffer(for: code)!
                precondition(buffer.format == AshaSoundPack.format && buffer.frameLength > 500, "\(info.id) \(code)")
                precondition(peak(buffer) <= 1 && peak(buffer) > 0.05, "\(info.id) level \(peak(buffer))")
            }
        }

        // Plain folder: names choose keys, the rest are variations for every key.
        let plain = root.appendingPathComponent("plain"); try! manager.createDirectory(at: plain, withIntermediateDirectories: true)
        write(tone(0.05, 300), to: plain.appendingPathComponent("space.wav"))
        write(tone(0.05, 500), to: plain.appendingPathComponent("Enter 1.wav"))
        write(tone(0.04, 900), to: plain.appendingPathComponent("a.wav"))
        write(tone(0.04, 950), to: plain.appendingPathComponent("b.caf"))
        try! "not audio".write(to: plain.appendingPathComponent("readme.txt"), atomically: true, encoding: .utf8)
        write(tone(3, 200), to: plain.appendingPathComponent("too-long.wav"))
        let plainPack = AshaSoundPack.load(AshaSoundPackInfo(id: "folder:plain", name: "plain", folder: plain))!
        precondition(plainPack.byRole[.space]?.count == 1 && plainPack.byRole[.enter]?.count == 1)
        precondition(plainPack.byRole[.key]?.count == 2, "two variations, long file skipped: \(plainPack.byRole[.key]?.count ?? 0)")
        precondition(plainPack.buffer(for: 51) != nil, "backspace falls back to a key sound")

        // Mechvibes "single": one sprite cut by [start ms, length ms] per scan code.
        let single = root.appendingPathComponent("single"); try! manager.createDirectory(at: single, withIntermediateDirectories: true)
        let sprite = tone(1.0, 400)
        write(sprite, to: single.appendingPathComponent("sound.wav"))
        try! #"{"name":"Cherry Test","key_define_type":"single","sound":"sound.wav","defines":{"30":[0,50],"57":[200,120],"28":[500,80],"9999":[0,10],"31":null}}"#
            .write(to: single.appendingPathComponent("config.json"), atomically: true, encoding: .utf8)
        let singlePack = AshaSoundPack.load(AshaSoundPackInfo(id: "folder:single", name: "", folder: single))!
        precondition(singlePack.byKeyCode[0]?.frameLength == 2_205, "A = 50 ms: \(singlePack.byKeyCode[0]?.frameLength ?? 0)")
        precondition(singlePack.byKeyCode[49]?.frameLength == 5_292, "space = 120 ms")
        precondition(singlePack.buffer(for: 36)?.frameLength == 3_528, "enter = 80 ms")
        precondition(singlePack.buffer(for: 7) != nil, "undefined key borrows a defined sound")

        // Mechvibes "multi": a file per scan code.
        let multi = root.appendingPathComponent("multi"); try! manager.createDirectory(at: multi, withIntermediateDirectories: true)
        write(tone(0.03, 700), to: multi.appendingPathComponent("k.wav"))
        write(tone(0.06, 250), to: multi.appendingPathComponent("s.wav"))
        try! #"{"name":"Multi","key_define_type":"multi","defines":{"30":"k.wav","57":"s.wav","14":"../escape.wav","28":null}}"#
            .write(to: multi.appendingPathComponent("config.json"), atomically: true, encoding: .utf8)
        let multiPack = AshaSoundPack.load(AshaSoundPackInfo(id: "folder:multi", name: "", folder: multi))!
        precondition(multiPack.byKeyCode[0] != nil && multiPack.byKeyCode[49]?.frameLength == 2_646 && multiPack.byKeyCode[51] == nil, "paths outside the pack refused")

        // Every mapped key code has a unique scan code.
        precondition(Set(AshaSoundPack.macToScanCode.values).count == AshaSoundPack.macToScanCode.count)

        // Installing: a zip with a wrapper folder and __MACOSX, loose files, and junk.
        let sounds = AshaKeyboardSounds(folder: root.appendingPathComponent("Sound Packs"))
        let zipSource = root.appendingPathComponent("zipsrc/My Cool Pack"); try! manager.createDirectory(at: zipSource, withIntermediateDirectories: true)
        try! manager.copyItem(at: single.appendingPathComponent("config.json"), to: zipSource.appendingPathComponent("config.json"))
        try! manager.copyItem(at: single.appendingPathComponent("sound.wav"), to: zipSource.appendingPathComponent("sound.wav"))
        try! manager.createDirectory(at: root.appendingPathComponent("zipsrc/__MACOSX"), withIntermediateDirectories: true)
        let zip = root.appendingPathComponent("pack.zip")
        let ditto = Process(); ditto.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        ditto.arguments = ["-c", "-k", root.appendingPathComponent("zipsrc").path, zip.path]; try! ditto.run(); ditto.waitUntilExit()
        let installed = try! sounds.install([zip])
        precondition(installed.name == "Cherry Test" && installed.folder?.lastPathComponent == "My Cool Pack", "zip: \(installed)")
        let again = try! sounds.install([zip])
        precondition(again.folder?.lastPathComponent == "My Cool Pack 2", "no overwrite")
        let loose = try! sounds.install([plain.appendingPathComponent("space.wav"), plain.appendingPathComponent("a.wav")])
        precondition(loose.folder?.lastPathComponent == "Sounds")
        let junk = root.appendingPathComponent("junk"); try! manager.createDirectory(at: junk, withIntermediateDirectories: true)
        try! "x".write(to: junk.appendingPathComponent("notes.txt"), atomically: true, encoding: .utf8)
        precondition((try? sounds.install([junk])) == nil, "no sounds, no pack")
        precondition(sounds.packs.count == AshaSoundPack.builtInPacks.count + 3, "packs: \(sounds.packs.map(\.name))")

        // Playing: silent here, but the whole path runs, fast, with overlapping keys.
        UserDefaults.standard.set(Float(0), forKey: "asha-browser-key-sound-volume")
        sounds.start()
        UserDefaults.standard.set(true, forKey: "asha-browser-key-sounds")
        sounds.isEnabled = true
        sounds.warmUp()
        RunLoop.main.run(until: Date().addingTimeInterval(0.5))
        let coldStart = Date()
        sounds.play(keyCode: 0)
        let cold = Date().timeIntervalSince(coldStart)
        let started = Date()
        for i in 0..<40 { sounds.play(keyCode: UInt16([0, 49, 36, 51, 1][i % 5]), repeated: i % 7 == 0) }
        let elapsed = Date().timeIntervalSince(started)
        precondition(elapsed / 40 < 0.003, "a key takes \(elapsed / 40 * 1000) ms")
        precondition(cold < 0.02, "first key after warm-up took \(cold * 1000) ms")
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        sounds.isEnabled = false
        UserDefaults.standard.removeObject(forKey: "asha-browser-key-sound-volume")
        UserDefaults.standard.removeObject(forKey: "asha-browser-key-sounds")
        print(String(format: "KeyboardSoundsTests passed (first key %.0f ms, then %.2f ms per key)", cold * 1000, elapsed / 40 * 1000))
        exit(0)
    }
}
