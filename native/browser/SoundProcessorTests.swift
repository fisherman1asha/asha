import Foundation

// Run: swiftc -parse-as-library SoundProcessorTests.swift <every Asha*.swift in build.sh except AshaBrowser.swift> -o /tmp/dsp && /tmp/dsp
@main struct SoundProcessorTests {
    static let rate = 48_000.0

    // Level of a sine after a processor settles (the last half second of two).
    static func level(_ settings: AshaSoundSettings, frequency: Double, amplitude: Float = 0.3) -> Float {
        let processor = AshaSoundProcessor(rate: rate)
        processor.update(settings)
        var left = [Float](repeating: 0, count: 512), right = left
        var t = 0.0, peak: Float = 0
        for block in 0..<(Int(rate * 2) / 512) {
            for i in 0..<512 { let v = Float(sin(2 * .pi * frequency * t)) * amplitude; left[i] = v; right[i] = v; t += 1 / rate }
            processor.process(left: &left, right: &right, frames: 512)
            precondition(left.allSatisfy { $0.isFinite && abs($0) <= 1 } && right.allSatisfy { $0.isFinite && abs($0) <= 1 })
            if block > Int(rate * 1.5) / 512 { peak = max(peak, left.map(abs).max()!, right.map(abs).max()!) }
        }
        return peak
    }

    static func main() {
        let neutral = AshaSoundSettings()
        precondition(neutral.isNeutral && AshaSoundSettings.listening(AshaListening.original, muffled: false).isNeutral)
        precondition(AshaSoundSettings.listening(AshaListening(speed: .slowed), muffled: false) != neutral, "slowed adds reverb")
        precondition(!AshaSoundSettings.listening(AshaListening.original, muffled: true).isNeutral, "muffle alone needs the tap")

        // Original passes through unchanged in level.
        for f in [100.0, 1_000, 8_000] { precondition(abs(level(neutral, frequency: f) - 0.3) < 0.02, "neutral at \(f)") }

        // Muffled: highs fall far more than lows.
        let muffled = AshaSoundSettings.listening(AshaListening(effects: [.muffled]), muffled: false)
        let mLow = level(muffled, frequency: 150), mHigh = level(muffled, frequency: 6_000)
        precondition(mLow > 0.2 && mHigh < 0.05, "muffled low \(mLow) high \(mHigh)")
        // Leaving the tab muffles any mode.
        let away = AshaSoundSettings.listening(AshaListening.original, muffled: true)
        precondition(level(away, frequency: 5_000) < 0.04 && level(away, frequency: 200) > 0.2, "auto muffle")

        // Bass Boost: lows up, highs about the same before the make-up gain.
        let bass = AshaSoundSettings.listening(AshaListening(effects: [.bass]), muffled: false)
        let bLow = level(bass, frequency: 60), bHigh = level(bass, frequency: 4_000)
        precondition(bLow > bHigh * 2, "bass low \(bLow) high \(bHigh)")

        // Clear Vocals: presence up, rumble cut.
        let vocal = AshaSoundSettings.listening(AshaListening(effects: [.vocal]), muffled: false)
        precondition(level(vocal, frequency: 2_600) > level(vocal, frequency: 50) * 3)

        // Night: loud and quiet end up closer together.
        let night = AshaSoundSettings.listening(AshaListening(effects: [.night]), muffled: false)
        let loud = level(night, frequency: 1_000, amplitude: 0.8), quiet = level(night, frequency: 1_000, amplitude: 0.05)
        precondition(loud / quiet < 0.8 / 0.05 / 2, "night compresses: \(loud) vs \(quiet)")

        // Lo-fi: a narrow band.
        let lofi = AshaSoundSettings.listening(AshaListening(effects: [.lofi]), muffled: false)
        precondition(level(lofi, frequency: 1_000) > level(lofi, frequency: 9_000) * 4 && level(lofi, frequency: 1_000) > level(lofi, frequency: 60) * 2)

        // Around the Head: left and right move apart over time.
        let processor = AshaSoundProcessor(rate: rate)
        processor.update(AshaSoundSettings.listening(AshaListening(effects: [.spatial]), muffled: false))
        var l = [Float](repeating: 0.3, count: 512), r = l
        var minBalance: Float = 1, maxBalance: Float = -1
        for _ in 0..<Int(rate * 9) / 512 {
            for i in 0..<512 { l[i] = 0.3; r[i] = 0.3 }
            processor.process(left: &l, right: &r, frames: 512)
            let balance = (abs(r[256]) - abs(l[256])) / max(abs(r[256]) + abs(l[256]), 0.0001)
            minBalance = min(minBalance, balance); maxBalance = max(maxBalance, balance)
        }
        precondition(maxBalance - minBalance > 0.8, "pan sweeps: \(minBalance)…\(maxBalance)")

        // Switching modes glides: no jump bigger than the signal allows.
        let glide = AshaSoundProcessor(rate: rate)
        var a = [Float](repeating: 0, count: 256), b = a, previous: Float = 0, biggest: Float = 0, t = 0.0
        for block in 0..<400 {
            if block == 200 { glide.update(AshaSoundSettings.listening(AshaListening(effects: [.muffled]), muffled: true)) }
            for i in 0..<256 { let v = Float(sin(2 * .pi * 220 * t)) * 0.3; a[i] = v; b[i] = v; t += 1 / rate }
            glide.process(left: &a, right: &b, frames: 256)
            for v in a { biggest = max(biggest, abs(v - previous)); previous = v }
        }
        precondition(biggest < 0.06, "no click on change: \(biggest)")

        // Effects stack: Bass Boost under Muffled keeps the lows strong and the highs gone.
        let both = AshaSoundSettings.listening(AshaListening(effects: [.bass, .muffled]), muffled: false)
        precondition(level(both, frequency: 60) > level(muffled, frequency: 60) * 1.5 && level(both, frequency: 6_000) < 0.05, "bass + muffled")
        precondition(both.lowPass == 650 && both.lowShelf == 9, "strictest filter, boosts add")
        // Slowed with Reverb keeps the bigger room, never doubles the level.
        let slowedReverb = AshaSoundSettings.listening(AshaListening(speed: .slowed, effects: [.reverb]), muffled: false)
        precondition(slowedReverb.reverb == 0.4 && slowedReverb.dry == 0.85)
        // Everything at once stays finite, within range and audible.
        let everything = AshaSoundSettings.listening(AshaListening(speed: .slowed, effects: Set(AshaEffect.allCases)), muffled: true)
        precondition(everything.gain >= 0.5 && everything.gain <= 2)
        precondition(level(everything, frequency: 300) > 0.01, "all effects: still sound")

        // Choices are saved as one key and read back; the old single mode carries over.
        let choice = AshaListening(speed: .spedUp, effects: [.spatial, .bass])
        precondition(AshaListening(key: choice.key) == choice && choice.key == "spedUp|bass,spatial", choice.key)
        precondition(AshaListening(key: "original|") == .original && AshaListening(key: "warp|x") == nil)
        let defaults = UserDefaults.standard
        let kept = (defaults.object(forKey: "asha-browser-listening"), defaults.object(forKey: "asha-browser-listening-mode"))
        defaults.removeObject(forKey: "asha-browser-listening")
        defaults.set("bass", forKey: "asha-browser-listening-mode")
        precondition(AshaListening.saved == AshaListening(effects: [.bass]), "old mode migrates")
        defaults.set("nightcore", forKey: "asha-browser-listening-mode")
        precondition(AshaListening.saved == AshaListening(speed: .spedUp))
        AshaListening.saved = choice
        precondition(AshaListening.saved == choice)
        for (key, value) in [("asha-browser-listening", kept.0), ("asha-browser-listening-mode", kept.1)] {
            if let value { defaults.set(value, forKey: key) } else { defaults.removeObject(forKey: key) }
        }

        // Speed: one second of stereo in well under real time.
        let fast = AshaSoundProcessor(rate: rate)
        fast.update(AshaSoundSettings.listening(AshaListening(speed: .slowed, effects: Set(AshaEffect.allCases)), muffled: true))
        var x = [Float](repeating: 0.1, count: 512), y = x
        let started = Date()
        for _ in 0..<Int(rate) / 512 { fast.process(left: &x, right: &y, frames: 512) }
        let cost = Date().timeIntervalSince(started)
        precondition(cost < 0.1, "one second took \(cost)s")
        print(String(format: "SoundProcessorTests passed (heaviest mode: %.1f%% of real time)", cost * 100))
    }
}
