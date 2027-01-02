import AppKit
import AudioToolbox
import CoreAudio
import os

// Listening modes for every site. WebKit plays streamed media (YouTube and
// most music services) silent through Web Audio, so instead the sound of
// Asha's own WebKit audio process is taken with a Core Audio process tap
// (macOS 14.2+), the original is muted while tapped, and a processed copy
// plays on the current output device. Only that one process is tapped:
// Safari and other apps are never touched. macOS asks once for permission
// to record system audio; without it nothing is tapped or muted.

struct AshaSoundSettings: Equatable {
    var lowShelf = 0.0      // dB at 110 Hz
    var presence = 0.0      // dB at 2.6 kHz
    var highPass = 10.0     // Hz
    var lowPass = 20_000.0  // Hz
    var drive = 0.0
    var threshold = 0.0     // dB
    var ratio = 1.0
    var width = 0.0         // circling pan depth
    var reverb = 0.0
    var dry = 1.0
    var gain = 1.0
    var muffle = 20_000.0   // Hz

    // Effects stack: boosts add up, the strictest filter wins, the biggest
    // room wins, and the level is kept within a sensible range.
    static func listening(_ listening: AshaListening, muffled: Bool, muffleCutoff: Double = 700) -> AshaSoundSettings {
        var s = AshaSoundSettings()
        func room(_ amount: Double, dry: Double = 1) { s.reverb = max(s.reverb, amount); s.dry = min(s.dry, dry) }
        switch listening.speed {
        case .slowed: s.lowPass = min(s.lowPass, 9_000)
        case .spedUp: s.presence += 2
        case .original: break
        }
        for effect in AshaEffect.allCases where listening.effects.contains(effect) {
            switch effect {
            case .reverb: room(0.4, dry: 0.85)
            case .bass: s.lowShelf += 9; s.gain *= 0.8
            case .vocal: s.presence += 5; s.highPass = max(s.highPass, 120); s.lowShelf -= 2
            case .muffled: s.lowPass = min(s.lowPass, 650); s.gain *= 1.2; room(0.12)
            case .spatial: s.width = max(s.width, 0.85); room(0.14)
            case .lofi: s.lowPass = min(s.lowPass, 3_400); s.highPass = max(s.highPass, 260); s.drive = max(s.drive, 2.2); s.gain *= 0.9; room(0.08)
            case .night: s.threshold = min(s.threshold, -34); s.ratio = max(s.ratio, 8); s.gain *= 1.7
            }
        }
        s.gain = min(max(s.gain, 0.5), 2)
        if muffled { s.muffle = muffleCutoff }
        return s
    }

    var isNeutral: Bool { self == AshaSoundSettings() }
}

// MARK: DSP

private struct Biquad {
    var b0 = 1.0, b1 = 0.0, b2 = 0.0, a1 = 0.0, a2 = 0.0
    var z1 = [0.0, 0.0], z2 = [0.0, 0.0]

    enum Kind { case lowPass, highPass, lowShelf, peaking }

    // RBJ audio EQ cookbook.
    mutating func set(_ kind: Kind, frequency: Double, q: Double = 0.707, gain: Double = 0, rate: Double) {
        let f = min(max(frequency, 10), rate * 0.45)
        let w = 2 * Double.pi * f / rate, cosw = cos(w), sinw = sin(w)
        let alpha = sinw / (2 * q), a = pow(10, gain / 40)
        var nb0 = 1.0, nb1 = 0.0, nb2 = 0.0, na0 = 1.0, na1 = 0.0, na2 = 0.0
        switch kind {
        case .lowPass: nb0 = (1 - cosw) / 2; nb1 = 1 - cosw; nb2 = nb0; na0 = 1 + alpha; na1 = -2 * cosw; na2 = 1 - alpha
        case .highPass: nb0 = (1 + cosw) / 2; nb1 = -(1 + cosw); nb2 = nb0; na0 = 1 + alpha; na1 = -2 * cosw; na2 = 1 - alpha
        case .peaking: nb0 = 1 + alpha * a; nb1 = -2 * cosw; nb2 = 1 - alpha * a; na0 = 1 + alpha / a; na1 = -2 * cosw; na2 = 1 - alpha / a
        case .lowShelf:
            let s = 2 * sqrt(a) * alpha
            nb0 = a * ((a + 1) - (a - 1) * cosw + s); nb1 = 2 * a * ((a - 1) - (a + 1) * cosw); nb2 = a * ((a + 1) - (a - 1) * cosw - s)
            na0 = (a + 1) + (a - 1) * cosw + s; na1 = -2 * ((a - 1) + (a + 1) * cosw); na2 = (a + 1) + (a - 1) * cosw - s
        }
        b0 = nb0 / na0; b1 = nb1 / na0; b2 = nb2 / na0; a1 = na1 / na0; a2 = na2 / na0
    }

    @inline(__always) mutating func process(_ x: Double, _ c: Int) -> Double {
        let y = b0 * x + z1[c]
        z1[c] = b1 * x - a1 * y + z2[c]
        z2[c] = b2 * x - a2 * y
        return y
    }
}

// A small Freeverb: four combs and two allpasses per channel.
private struct Reverb {
    var combs: [[Float]], combIndex: [Int], combStore: [Float]
    var passes: [[Float]], passIndex: [Int]
    init(rate: Double) {
        let scale = rate / 44_100
        let combLengths = [1116, 1188, 1277, 1356, 1139, 1211, 1300, 1379].map { Int(Double($0) * scale) }
        let passLengths = [556, 441, 579, 464].map { Int(Double($0) * scale) }
        combs = combLengths.map { [Float](repeating: 0, count: max($0, 1)) }
        combIndex = Array(repeating: 0, count: combs.count)
        combStore = Array(repeating: 0, count: combs.count)
        passes = passLengths.map { [Float](repeating: 0, count: max($0, 1)) }
        passIndex = Array(repeating: 0, count: passes.count)
    }
    @inline(__always) mutating func process(_ x: Float, _ channel: Int) -> Float {
        var out: Float = 0
        for k in 0..<4 {
            let i = channel * 4 + k
            let y = combs[i][combIndex[i]]
            combStore[i] = y * 0.8 + combStore[i] * 0.2
            combs[i][combIndex[i]] = x + combStore[i] * 0.84
            combIndex[i] = (combIndex[i] + 1) % combs[i].count
            out += y
        }
        for k in 0..<2 {
            let i = channel * 2 + k
            let buffered = passes[i][passIndex[i]]
            passes[i][passIndex[i]] = out + buffered * 0.5
            out = buffered - out
            passIndex[i] = (passIndex[i] + 1) % passes[i].count
        }
        return out * 0.06
    }
}

final class AshaSoundProcessor {
    let rate: Double
    private var target = AshaSoundSettings()
    private var current = AshaSoundSettings()
    private var shelf = Biquad(), peak = Biquad(), high = Biquad(), low = Biquad(), muffler = Biquad()
    private var reverb: Reverb
    private var envelope = 0.0
    private var phase = 0.0
    private var lock = os_unfair_lock()
    private var pending: AshaSoundSettings?

    init(rate: Double) {
        self.rate = rate
        reverb = Reverb(rate: rate)
        configure(current)
    }

    // From the main thread; picked up at the next audio block.
    func update(_ settings: AshaSoundSettings) {
        os_unfair_lock_lock(&lock); pending = settings; os_unfair_lock_unlock(&lock)
    }

    private func configure(_ s: AshaSoundSettings) {
        shelf.set(.lowShelf, frequency: 110, gain: s.lowShelf, rate: rate)
        peak.set(.peaking, frequency: 2_600, q: 0.9, gain: s.presence, rate: rate)
        high.set(.highPass, frequency: s.highPass, rate: rate)
        low.set(.lowPass, frequency: s.lowPass, rate: rate)
        muffler.set(.lowPass, frequency: s.muffle, q: 0.5, rate: rate)
    }

    // Settings glide over about a quarter second, so changes never click.
    private func glide(_ block: Int) {
        if os_unfair_lock_trylock(&lock) {
            if let next = pending { target = next; pending = nil }
            os_unfair_lock_unlock(&lock)
        }
        guard current != target else { return }
        let k = min(1, Double(block) / (rate * 0.12))
        func step(_ a: Double, _ b: Double, log: Bool = false) -> Double {
            if abs(a - b) < (log ? 1 : 0.001) { return b }
            return log ? exp(Foundation.log(a) + (Foundation.log(b) - Foundation.log(a)) * k) : a + (b - a) * k
        }
        current.lowShelf = step(current.lowShelf, target.lowShelf)
        current.presence = step(current.presence, target.presence)
        current.highPass = step(current.highPass, target.highPass, log: true)
        current.lowPass = step(current.lowPass, target.lowPass, log: true)
        current.muffle = step(current.muffle, target.muffle, log: true)
        current.drive = step(current.drive, target.drive)
        current.threshold = step(current.threshold, target.threshold)
        current.ratio = step(current.ratio, target.ratio)
        current.width = step(current.width, target.width)
        current.reverb = step(current.reverb, target.reverb)
        current.dry = step(current.dry, target.dry)
        current.gain = step(current.gain, target.gain)
        configure(current)
    }

    // Processes one stereo block in place, in slices of 32 samples so that
    // filters retune in small steps while settings glide.
    func process(left: UnsafeMutablePointer<Float>, right: UnsafeMutablePointer<Float>, frames: Int) {
        var start = 0
        while start < frames {
            let count = min(32, frames - start)
            glide(count)
            run(left: left + start, right: right + start, frames: count)
            start += count
        }
    }

    private func run(left: UnsafeMutablePointer<Float>, right: UnsafeMutablePointer<Float>, frames: Int) {
        let s = current
        let attack = exp(-1 / (rate * 0.005)), release = exp(-1 / (rate * 0.12))
        let lfoStep = 2 * Double.pi * 0.12 / rate
        let tanhDrive = s.drive > 0.01 ? tanh(s.drive) : 1
        for i in 0..<frames {
            var l = Double(left[i]), r = Double(right[i])
            l = shelf.process(l, 0); r = shelf.process(r, 1)
            l = peak.process(l, 0); r = peak.process(r, 1)
            l = high.process(l, 0); r = high.process(r, 1)
            l = low.process(l, 0); r = low.process(r, 1)
            if s.drive > 0.01 { l = tanh(l * s.drive) / tanhDrive; r = tanh(r * s.drive) / tanhDrive }
            if s.ratio > 1.01 {
                let level = max(abs(l), abs(r))
                envelope = level > envelope ? attack * envelope + (1 - attack) * level : release * envelope + (1 - release) * level
                let db = 20 * log10(max(envelope, 1e-6))
                if db > s.threshold {
                    let reduction = pow(10, ((s.threshold + (db - s.threshold) / s.ratio) - db) / 20)
                    l *= reduction; r *= reduction
                }
            }
            if s.width > 0.01 {
                phase += lfoStep; if phase > 2 * Double.pi { phase -= 2 * Double.pi }
                let pan = sin(phase) * s.width
                let mono = (l + r) / 2
                let angle = (pan + 1) * Double.pi / 4
                l = l * (1 - s.width) + mono * cos(angle) * s.width * 1.41
                r = r * (1 - s.width) + mono * sin(angle) * s.width * 1.41
            }
            if s.reverb > 0.005 {
                let input = Float((l + r) * 0.5)
                let wl = Double(reverb.process(input, 0)), wr = Double(reverb.process(input, 1))
                l = l * s.dry + wl * s.reverb * 3; r = r * s.dry + wr * s.reverb * 3
            }
            l = muffler.process(l, 0); r = muffler.process(r, 1)
            l *= s.gain; r *= s.gain
            left[i] = Float(max(-1, min(1, l)))
            right[i] = Float(max(-1, min(1, r)))
        }
    }
}

// MARK: Tap

final class AshaAudioTap {
    static let shared = AshaAudioTap()
    static let changed = Notification.Name("AshaAudioTapChanged")

    enum Permission { case unknown, granted, denied }
    enum State: Equatable { case off, running, unavailable(String) }

    private(set) var state: State = .off { didSet { if state != oldValue { NotificationCenter.default.post(name: Self.changed, object: self) } } }
    private(set) var processID: pid_t = 0
    private var tapID = AudioObjectID(kAudioObjectUnknown)
    private var aggregateID = AudioObjectID(kAudioObjectUnknown)
    private var ioProc: AudioDeviceIOProcID?
    private var processor: AshaSoundProcessor?
    private var settings = AshaSoundSettings()
    private var scratchLeft = [Float](repeating: 0, count: 8_192)
    private var scratchRight = [Float](repeating: 0, count: 8_192)
    private var deviceListener: AudioObjectPropertyListenerBlock?
    // For checks: how loud the tapped sound was, recently.
    private(set) var inputLevel: Float = 0
    private(set) var blocks = 0

    static var isSupported: Bool {
        if #available(macOS 14.2, *) { return true }
        return false
    }

    // MARK: Permission (TCC, the same check macOS's own capture tools make)

    private typealias Preflight = @convention(c) (CFString, CFDictionary?) -> Int
    private typealias Request = @convention(c) (CFString, CFDictionary?, @escaping @convention(block) (Bool) -> Void) -> Void
    private static let tcc = dlopen("/System/Library/PrivateFrameworks/TCC.framework/Versions/A/TCC", RTLD_NOW)
    private static let service = "kTCCServiceAudioCapture" as CFString

    static var permission: Permission {
        guard let tcc, let symbol = dlsym(tcc, "TCCAccessPreflight") else { return .unknown }
        switch unsafeBitCast(symbol, to: Preflight.self)(service, nil) {
        case 0: return .granted
        case 1: return .denied
        default: return .unknown
        }
    }

    static func requestPermission(_ completion: @escaping (Bool) -> Void) {
        guard let tcc, let symbol = dlsym(tcc, "TCCAccessRequest") else { completion(false); return }
        unsafeBitCast(symbol, to: Request.self)(service, nil) { granted in DispatchQueue.main.async { completion(granted) } }
    }

    // MARK: Control

    // Settings for the tapped sound. Neutral settings stop the tap, which
    // unmutes the original at once.
    func apply(_ next: AshaSoundSettings, process pid: pid_t) {
        settings = next
        processor?.update(next)
        if next.isNeutral { stop(); return }
        guard Self.isSupported else { state = .unavailable(ashaText("Needs macOS 14.2 or later.")); return }
        if state == .running, pid == processID { return }
        switch Self.permission {
        case .granted: start(pid)
        case .denied: state = .unavailable(ashaText("Allow Asha in System Settings → Privacy & Security → Screen & System Audio Recording."))
        case .unknown:
            Self.requestPermission { [weak self] granted in
                guard let self else { return }
                if granted, !self.settings.isNeutral { self.start(pid) }
                else if !granted { self.state = .unavailable(ashaText("Allow Asha in System Settings → Privacy & Security → Screen & System Audio Recording.")) }
            }
        }
    }

    func stop() {
        if aggregateID != kAudioObjectUnknown {
            if let ioProc {
                AudioDeviceStop(aggregateID, ioProc)
                AudioDeviceDestroyIOProcID(aggregateID, ioProc)
            }
            AudioHardwareDestroyAggregateDevice(aggregateID)
        }
        if tapID != kAudioObjectUnknown, #available(macOS 14.2, *) { AudioHardwareDestroyProcessTap(tapID) }
        ioProc = nil
        aggregateID = AudioObjectID(kAudioObjectUnknown)
        tapID = AudioObjectID(kAudioObjectUnknown)
        processor = nil
        processID = 0
        if case .unavailable = state {} else { state = .off }
    }

    private func fail(_ message: String) {
        stop()
        state = .unavailable(message)
    }

    private func start(_ pid: pid_t) {
        stop()
        guard #available(macOS 14.2, *) else { return }
        guard pid > 0, let object = Self.audioObject(for: pid) else { fail(ashaText("Play something first.")); return }
        let description = CATapDescription(stereoMixdownOfProcesses: [object])
        description.uuid = UUID()
        description.isPrivate = true
        description.muteBehavior = .mutedWhenTapped
        var tap = AudioObjectID(kAudioObjectUnknown)
        guard AudioHardwareCreateProcessTap(description, &tap) == noErr, tap != kAudioObjectUnknown else { fail(ashaText("macOS refused the audio tap.")); return }
        tapID = tap
        guard let output = Self.defaultOutputUID() else { fail(ashaText("No output device.")); return }
        let aggregate: [String: Any] = [
            kAudioAggregateDeviceNameKey: "Asha Listening Modes",
            kAudioAggregateDeviceUIDKey: "app.asha.browser.modes." + UUID().uuidString,
            kAudioAggregateDeviceMainSubDeviceKey: output,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceIsStackedKey: false,
            kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceSubDeviceListKey: [[kAudioSubDeviceUIDKey: output]],
            kAudioAggregateDeviceTapListKey: [[kAudioSubTapDriftCompensationKey: true, kAudioSubTapUIDKey: description.uuid.uuidString]]
        ]
        var device = AudioObjectID(kAudioObjectUnknown)
        guard AudioHardwareCreateAggregateDevice(aggregate as CFDictionary, &device) == noErr else { fail(ashaText("Couldn't route the sound.")); return }
        aggregateID = device
        let rate = Self.nominalRate(device) ?? 48_000
        let processor = AshaSoundProcessor(rate: rate)
        processor.update(settings)
        self.processor = processor
        var proc: AudioDeviceIOProcID?
        let status = AudioDeviceCreateIOProcIDWithBlock(&proc, device, nil) { [weak self] _, input, _, output, _ in
            self?.render(input: input, output: output)
        }
        guard status == noErr, let proc else { fail(ashaText("Couldn't route the sound.")); return }
        ioProc = proc
        guard AudioDeviceStart(device, proc) == noErr else { fail(ashaText("Couldn't route the sound.")); return }
        processID = pid
        state = .running
        watchOutputDevice()
    }

    // Copies the tapped stereo into the output, processed. Buffers may be
    // interleaved or one per channel, depending on the devices.
    private func render(input: UnsafePointer<AudioBufferList>, output: UnsafeMutablePointer<AudioBufferList>) {
        let inputs = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input))
        let outputs = UnsafeMutableAudioBufferListPointer(output)
        guard let first = outputs.first, first.mNumberChannels > 0 else { return }
        let frames = min(Int(first.mDataByteSize) / (4 * Int(first.mNumberChannels)), scratchLeft.count)
        guard frames > 0 else { return }
        // Gather the tap's left and right.
        var channel = 0
        for i in 0..<frames { scratchLeft[i] = 0; scratchRight[i] = 0 }
        for buffer in inputs {
            guard let data = buffer.mData?.assumingMemoryBound(to: Float.self) else { channel += Int(buffer.mNumberChannels); continue }
            let count = Int(buffer.mNumberChannels)
            let available = Int(buffer.mDataByteSize) / (4 * max(count, 1))
            for c in 0..<count {
                let target = channel + c
                guard target < 2 else { continue }
                for i in 0..<min(frames, available) {
                    let value = data[i * count + c]
                    if target == 0 { scratchLeft[i] = value } else { scratchRight[i] = value }
                }
            }
            channel += count
        }
        if channel == 1 { for i in 0..<frames { scratchRight[i] = scratchLeft[i] } }
        var peak: Float = 0
        for i in 0..<frames { peak = max(peak, abs(scratchLeft[i]), abs(scratchRight[i])) }
        inputLevel = max(peak, inputLevel * 0.95)
        blocks &+= 1
        AshaSongEar.shared.take(input, rate: processor?.rate ?? 48_000, from: .modes)
        AshaSpectrum.shared.take(input, rate: processor?.rate ?? 48_000, modes: true)
        scratchLeft.withUnsafeMutableBufferPointer { l in
            scratchRight.withUnsafeMutableBufferPointer { r in
                processor?.process(left: l.baseAddress!, right: r.baseAddress!, frames: frames)
            }
        }
        // Spread back over the output streams.
        var outChannel = 0
        for buffer in outputs {
            guard let data = buffer.mData?.assumingMemoryBound(to: Float.self) else { outChannel += Int(buffer.mNumberChannels); continue }
            let count = Int(buffer.mNumberChannels)
            for i in 0..<frames {
                for c in 0..<count {
                    let source = outChannel + c
                    data[i * count + c] = source == 0 ? scratchLeft[i] : source == 1 ? scratchRight[i] : 0
                }
            }
            outChannel += count
        }
    }

    // Headphones in or out: rebuild on the new device.
    private func watchOutputDevice() {
        guard deviceListener == nil else { return }
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        let listener: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            DispatchQueue.main.async {
                guard let self, self.state == .running else { return }
                self.start(self.processID)
            }
        }
        deviceListener = listener
        AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, .main, listener)
    }

    // MARK: Core Audio lookups

    static func audioObject(for pid: pid_t) -> AudioObjectID? {
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyTranslatePIDToProcessObject, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var pidValue = pid
        var object = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        let status = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, UInt32(MemoryLayout<pid_t>.size), &pidValue, &size, &object)
        return status == noErr && object != kAudioObjectUnknown ? object : nil
    }

    static func defaultOutputUID() -> String? {
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultOutputDevice, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var device = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device) == noErr else { return nil }
        address.mSelector = kAudioDevicePropertyDeviceUID
        var uid: CFString = "" as CFString
        size = UInt32(MemoryLayout<CFString>.size)
        guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, &uid) == noErr else { return nil }
        return uid as String
    }

    static func nominalRate(_ device: AudioObjectID) -> Double? {
        var address = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyNominalSampleRate, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var rate = Float64(0)
        var size = UInt32(MemoryLayout<Float64>.size)
        return AudioObjectGetPropertyData(device, &address, 0, nil, &size, &rate) == noErr && rate > 0 ? rate : nil
    }

    // The process that plays Asha's web audio: WebKit's GPU process.
    static func webAudioProcess(of view: AnyObject?) -> pid_t {
        guard let view, view.responds(to: NSSelectorFromString("_gpuProcessIdentifier")),
              let pid = (view as? NSObject)?.value(forKey: "_gpuProcessIdentifier") as? Int32 else { return 0 }
        return pid
    }
}
