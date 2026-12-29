import AVFoundation
import Speech
import os

// Writes down a song's words by ear, for songs nobody has written them for.
// The page's sound is already tapped to measure how loud it is; here it also
// goes to macOS speech recognition. A slowed song is first brought back to its
// usual speed, because recognition knows people, not slowed people.
// No sound is kept, only the words and when they were sung.
final class AshaSongEar {
    static let shared = AshaSongEar()
    enum Source { case meter, modes }
    enum Trouble { case permission, language, silence }

    var onWords: (([AshaLyrics.Word]) -> Void)?
    var onTrouble: ((Trouble) -> Void)?
    private(set) var running = false

    // MARK: Sound, from the audio thread

    private static let room = 1 << 19
    private let ring = UnsafeMutablePointer<Float>.allocate(capacity: AshaSongEar.room)
    private var filled = 0
    private var ringRate = 48_000.0
    private var wanted: Source?
    private var lock = os_unfair_lock()

    // Never waits and never allocates; a block that can't get in is lost.
    func take(_ list: UnsafePointer<AudioBufferList>, rate: Double, from source: Source) {
        guard os_unfair_lock_trylock(&lock) else { return }
        defer { os_unfair_lock_unlock(&lock) }
        guard wanted == source else { return }
        let buffers = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: list))
        guard let first = buffers.first, first.mNumberChannels > 0 else { return }
        let frames = min(Int(first.mDataByteSize) / (4 * Int(first.mNumberChannels)), Self.room - filled)
        guard frames > 0 else { return }
        ringRate = rate
        for i in 0..<frames { ring[filled + i] = 0 }
        var channels = 0
        for buffer in buffers { channels += Int(buffer.mNumberChannels) }
        let share = 1 / Float(max(1, channels))
        for buffer in buffers {
            guard let data = buffer.mData?.assumingMemoryBound(to: Float.self) else { continue }
            let count = Int(buffer.mNumberChannels)
            let available = min(frames, Int(buffer.mDataByteSize) / (4 * max(count, 1)))
            for i in 0..<available { for c in 0..<count { ring[filled + i] += data[i * count + c] * share } }
        }
        filled += frames
    }

    private func drain() -> (samples: [Float], rate: Double) {
        os_unfair_lock_lock(&lock)
        defer { os_unfair_lock_unlock(&lock) }
        let samples = Array(UnsafeBufferPointer(start: ring, count: filled))
        filled = 0
        return (samples, ringRate)
    }

    private func want(_ source: Source?) {
        os_unfair_lock_lock(&lock)
        if source != wanted { wanted = source; filled = 0 }
        os_unfair_lock_unlock(&lock)
    }

    // MARK: Listening

    // One stretch of recognition: it knows where in the song it began.
    private final class Session {
        let start: Double
        let request = SFSpeechAudioBufferRecognitionRequest()
        var task: SFSpeechRecognitionTask?
        var fed = 0.0                               // seconds given, at the recogniser's speed
        var kept: [AshaLyrics.Word] = []            // said before recognition began its text anew
        var words: [AshaLyrics.Word] = []
        var changed = Date()
        let begun = Date()
        init(start: Double) { self.start = start }
        var all: [AshaLyrics.Word] { kept + words }
    }

    private var recognizer: SFSpeechRecognizer?
    private var session: Session?
    private var ending: [Session] = []
    private var settled: [AshaLyrics.Word] = []
    private var stretch = 1.0
    private var hints: [String] = []
    private var clock: () -> (time: Double, playing: Bool, rate: Double) = { (0, false, 1) }
    private var timer: Timer?
    private var position = 0.0                      // where the next sample is read, in input samples
    private var rest: [Float] = []
    private var smooth: Float = 0
    private var silentSince = Date()
    private var failures = 0
    private static let rate = 16_000.0
    private let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: AshaSongEar.rate, channels: 1, interleaved: false)!

    var words: [AshaLyrics.Word] {
        var all = settled
        for session in ending + [session].compactMap({ $0 }) { all = Self.merge(all, session.all) }
        return all
    }

    // A second listen to the same place replaces what was heard there.
    static func merge(_ old: [AshaLyrics.Word], _ new: [AshaLyrics.Word]) -> [AshaLyrics.Word] {
        guard let first = new.first?.time, let last = new.last?.time else { return old }
        let outside = old.filter { $0.time < first - 0.15 || $0.time > last + 0.15 }
        return (outside + new).sorted { $0.time < $1.time }
    }

    func start(locale: Locale, stretch: Double, hints: [String], heard: [AshaLyrics.Word], clock: @escaping () -> (time: Double, playing: Bool, rate: Double)) {
        stop()
        running = true
        settled = heard
        self.stretch = stretch
        self.hints = hints
        self.clock = clock
        failures = 0
        SFSpeechRecognizer.requestAuthorization { [weak self] status in
            DispatchQueue.main.async {
                guard let self, self.running else { return }
                guard status == .authorized else { self.fail(.permission); return }
                guard let recognizer = SFSpeechRecognizer(locale: locale), recognizer.isAvailable else { self.fail(.language); return }
                self.recognizer = recognizer
                self.silentSince = Date()
                self.timer?.invalidate()
                let timer = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in self?.feed() }
                RunLoop.main.add(timer, forMode: .common)
                self.timer = timer
            }
        }
    }

    // The words so far stay readable until the next start.
    func stop() {
        timer?.invalidate()
        timer = nil
        want(nil)
        settled = words
        for session in ending + [session].compactMap({ $0 }) { session.task?.cancel() }
        session = nil
        ending = []
        recognizer = nil
        running = false
    }

    private func fail(_ trouble: Trouble) {
        stop()
        onTrouble?(trouble)
    }

    private func feed() {
        let now = clock()
        want(AshaAudioTap.shared.state == .running ? .modes : .meter)
        let (samples, inputRate) = drain()
        guard now.playing else { silentSince = Date(); rest = []; position = 0; return }
        guard !samples.isEmpty else {
            if Date().timeIntervalSince(silentSince) > 6 { fail(.silence) }
            return
        }
        silentSince = Date()
        // A jump in the song starts a new stretch at the new place.
        if let session, abs(session.start + session.fed * stretch - now.time) > 1.5 { close(session) }
        if session == nil { open(at: now.time) }
        guard let session else { return }
        // Asha's own speed and the version's slowness are both undone.
        let step = max(0.25, inputRate / Self.rate * stretch / max(0.25, now.rate))
        let input = rest + samples
        var output: [Float] = []
        output.reserveCapacity(Int(Double(input.count) / step) + 1)
        while position + step < Double(input.count) {
            let from = Int(position), to = max(from + 1, Int(position + step))
            var sum: Float = 0
            for i in from..<min(to, input.count) { sum += input[i] }
            let value = sum / Float(to - from)
            // The bass goes: voices live above it.
            smooth += (value - smooth) * 0.055
            output.append(value - smooth)
            position += step
        }
        let used = min(Int(position), input.count)
        rest = Array(input[used...])
        position -= Double(used)
        guard !output.isEmpty, let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(output.count)), let channel = buffer.floatChannelData?[0] else { return }
        for i in output.indices { channel[i] = output[i] }
        buffer.frameLength = AVAudioFrameCount(output.count)
        session.request.append(buffer)
        session.fed += Double(output.count) / Self.rate
        // Recognition tires of long audio: change over between phrases.
        let age = session.fed, quiet = Date().timeIntervalSince(session.changed)
        if age > 50 || (age > 25 && quiet > 1.2) { close(session) }
    }

    private func open(at time: Double) {
        guard let recognizer else { return }
        let session = Session(start: time)
        session.request.shouldReportPartialResults = true
        session.request.addsPunctuation = false
        session.request.taskHint = .dictation
        session.request.contextualStrings = hints
        if recognizer.supportsOnDeviceRecognition { session.request.requiresOnDeviceRecognition = true }
        self.session = session
        session.task = recognizer.recognitionTask(with: session.request) { [weak self, weak session] result, error in
            DispatchQueue.main.async {
                guard let self, let session, self.running else { return }
                guard self.session === session || self.ending.contains(where: { $0 === session }) else { return }
                if let result { self.failures = 0; self.hear(result, in: session) }
                if error != nil || result?.isFinal == true { self.finished(session) }
            }
        }
    }

    // No more sound for it; its last, best text still comes.
    private func close(_ old: Session) {
        old.request.endAudio()
        if session === old { session = nil }
        ending.append(old)
        DispatchQueue.main.asyncAfter(deadline: .now() + 6) { [weak self, weak old] in
            guard let self, let old, self.ending.contains(where: { $0 === old }) else { return }
            old.task?.cancel()
            self.finished(old)
        }
    }

    private func finished(_ old: Session) {
        settled = Self.merge(settled, old.all)
        ending.removeAll { $0 === old }
        if session === old {
            session = nil
            // It also gives up on a long instrumental part; only quick refusals count.
            if Date().timeIntervalSince(old.begun) < 1.5 { failures += 1 }
            if failures >= 5 { fail(.language) }
        }
    }

    private func hear(_ result: SFSpeechRecognitionResult, in session: Session) {
        let segments = result.bestTranscription.segments
        guard !segments.isEmpty else { return }
        let timed = segments.contains { $0.timestamp > 0 }
        let before = session.words
        var next: [AshaLyrics.Word] = []
        for (i, segment) in segments.enumerated() {
            var time = session.start + segment.timestamp * stretch
            // Early results may come without times; then it's when the word was first seen.
            if !timed { time = before.indices.contains(i) ? before[i].time : max(before.last?.time ?? session.start, session.start + max(0, session.fed - 0.5) * stretch) }
            next.append(AshaLyrics.Word(time: time, text: segment.substring))
        }
        // After a pause the text may begin anew; what was there stays.
        if before.count >= 3, next.count * 2 < before.count, (next.first?.time ?? 0) > (before.last?.time ?? 0) - 0.3 || !timed {
            session.kept += before
        } else if let first = next.first?.time {
            session.kept.removeAll { $0.time >= first - 0.05 }
        }
        if next.map(\.text) != before.map(\.text) { session.changed = Date() }
        session.words = next
        onWords?(words)
    }
}
