import AppKit
import AVFoundation
import NaturalLanguage
import Speech

// Talking with the chat: listens until the user pauses, sends what was said,
// and reads the answer aloud sentence by sentence while it is still being
// written, then listens again. Recognition stays on the Mac when it can.
//
// The answer is played through the same audio engine as the microphone, with
// the Mac's voice processing on, so its own voice is taken out of what the
// microphone hears. Speaking over it then stops the answer and listens.
final class AshaVoice: NSObject {
    enum State: Equatable { case idle, listening, thinking, speaking }

    var onState: ((State) -> Void)?
    // Loudness for the orb, 0…1: the microphone while listening, the answer while speaking.
    var onLevel: ((CGFloat) -> Void)?
    var onHeard: ((String) -> Void)?
    var onSend: ((String) -> Void)?
    // The user spoke over the answer; whatever is still writing it should stop.
    var onInterrupted: (() -> Void)?
    var onProblem: ((String) -> Void)?
    // Something may be wrong, but voice keeps listening.
    var onWarning: ((String) -> Void)?
    private var warned = false
    // What was said before recognition started over; it is never thrown away.
    private var kept = ""
    private var segment = ""

    private(set) var state = State.idle {
        didSet { if state != oldValue { onState?(state) } }
    }

    // What the model is told when its answer will be read aloud.
    static let hint = "This message was spoken and your answer will be read aloud: answer in a few plain sentences, without lists, tables, code or markdown."

    private let engine = AVAudioEngine()
    private let player = AVAudioPlayerNode()
    private var playerFormat: AVAudioFormat?
    private var running = false
    // The request the microphone feeds; read on the audio thread.
    private let lock = NSLock()
    private var feeding: SFSpeechAudioBufferRecognitionRequest?
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var heard = ""
    // Loud speech over the answer, in seconds, to tell it from a cough.
    private var loudFor: Double = 0
    // Echo cancellation is dropped if recognition hears nothing through it.
    private var voiceProcessing = true
    private var lastChange = Date()
    private var spokeSinceListen = false
    private var failures = 0
    private var watchdog: DispatchWorkItem?

    private let synthesizer = AVSpeechSynthesizer()
    private var queued = 0
    // Bumped on every interruption, so audio from before it is dropped.
    private var generation = 0
    // Characters of the current answer already given to the voice.
    private var spoken = 0
    private var answerOver = true
    // The language the user speaks in, which need not be the interface's.
    private(set) var locale: Locale

    init(locale: Locale) {
        self.locale = locale
        super.init()
    }

    // Switching language starts listening again in the new one.
    func setLocale(_ locale: Locale) {
        self.locale = locale
        if state == .listening { listen(fresh: false) }
    }

    static let savedKey = "asha-voice-language"
    // A language chosen in the chat wins; else the one the user writes to the
    // chat in; else the first of the Mac's languages that can be recognised.
    static func guessLocale(from messages: [String]) -> Locale {
        if let saved = UserDefaults.standard.string(forKey: savedKey) { return Locale(identifier: saved) }
        let recognizer = NLLanguageRecognizer()
        // Only languages the Mac can recognise speech in: short chat lines can read as a
        // close neighbour (Russian slang as Bulgarian, say) that has no recogniser.
        let speech = Set(SFSpeechRecognizer.supportedLocales().compactMap { $0.language.languageCode?.identifier })
        if !speech.isEmpty { recognizer.languageConstraints = speech.map(NLLanguage.init(rawValue:)) }
        recognizer.processString(messages.suffix(20).joined(separator: "\n"))
        if let code = recognizer.dominantLanguage?.rawValue, !messages.isEmpty, let locale = supported(code) { return locale }
        for code in Locale.preferredLanguages {
            if let locale = supported(String(code.prefix(2))) { return locale }
        }
        return Locale(identifier: "en_US")
    }

    // The recognisable locale for a language, in the Mac's own region when it has one.
    static func supported(_ code: String) -> Locale? {
        let all = SFSpeechRecognizer.supportedLocales().filter { $0.language.languageCode?.identifier == code }
        let region = Locale.current.region?.identifier
        let defaults = ["ru": "RU", "en": "US", "uk": "UA", "de": "DE", "fr": "FR", "es": "ES"]
        return all.first { $0.region?.identifier == region } ?? all.first { $0.region?.identifier == defaults[code] } ?? all.first
    }

    // The languages offered for switching: the current one first.
    static func choices(around locale: Locale) -> [Locale] {
        var codes = [locale.language.languageCode?.identifier ?? "en", "ru", "en"]
        codes += Locale.preferredLanguages.map { String($0.prefix(2)) }
        var seen = Set<String>()
        return codes.filter { seen.insert($0).inserted }.compactMap(supported)
    }

    // MARK: Starting and stopping

    func start() {
        guard state == .idle else { return }
        state = .thinking
        SFSpeechRecognizer.requestAuthorization { status in
            DispatchQueue.main.async {
                guard status == .authorized else {
                    self.fail(ashaText("Speech recognition is off for Asha. Allow it in System Settings › Privacy & Security › Speech Recognition."))
                    return
                }
                AVCaptureDevice.requestAccess(for: .audio) { granted in
                    DispatchQueue.main.async {
                        guard granted else {
                            self.fail(ashaText("Asha needs the microphone for voice. Allow it in System Settings › Privacy & Security › Microphone."))
                            return
                        }
                        guard self.state != .idle, self.startEngine() else { return }
                        self.listen(fresh: false)
                    }
                }
            }
        }
    }

    func stop() {
        generation += 1
        stopListening()
        synthesizer.stopSpeaking(at: .immediate)
        queued = 0
        stopEngine()
        state = .idle
    }

    // Sends what was heard so far without waiting for the pause.
    func sendNow() {
        guard state == .listening else { return }
        commit()
    }

    // Stops reading the answer and listens again.
    func interrupt() {
        generation += 1
        answerOver = true
        queued = 0
        synthesizer.stopSpeaking(at: .immediate)
        player.stop()
        onLevel?(0)
        listen()
    }

    private func startEngine() -> Bool {
        guard !running else { return true }
        let input = engine.inputNode
        // Echo cancellation: the answer's own voice is taken out of the microphone.
        if (try? input.setVoiceProcessingEnabled(voiceProcessing)) == nil { voiceProcessing = false }
        if voiceProcessing, #available(macOS 14.0, *) {
            // Music in Asha keeps its volume while the chat talks.
            input.voiceProcessingOtherAudioDuckingConfiguration = .init(enableAdvancedDucking: false, duckingLevel: .min)
        }
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else {
            fail(ashaText("There is no microphone to listen with."))
            return false
        }
        engine.attach(player)
        input.installTap(onBus: 0, bufferSize: 1024, format: format) { [weak self] buffer, _ in
            guard let self else { return }
            self.lock.lock()
            let request = self.feeding
            self.lock.unlock()
            // Recognition takes one channel; voice processing can give several.
            if let request, let mono = Self.mono(buffer) { request.append(mono) }
            let level = Self.level(of: buffer)
            let seconds = Double(buffer.frameLength) / format.sampleRate
            DispatchQueue.main.async { self.heardLevel(level, seconds: seconds) }
        }
        engine.prepare()
        do { try engine.start() } catch {
            input.removeTap(onBus: 0)
            fail(ashaText("The microphone didn't start: %@", error.localizedDescription))
            return false
        }
        running = true
        return true
    }

    private func stopEngine() {
        guard running else { return }
        engine.inputNode.removeTap(onBus: 0)
        player.stop()
        player.removeTap(onBus: 0)
        engine.stop()
        if playerFormat != nil { engine.disconnectNodeOutput(player); playerFormat = nil }
        engine.detach(player)
        running = false
    }

    static func mono(_ buffer: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
        guard buffer.format.channelCount > 1 else { return buffer }
        guard let source = buffer.floatChannelData?[0],
              let format = AVAudioFormat(standardFormatWithSampleRate: buffer.format.sampleRate, channels: 1),
              let mono = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: buffer.frameLength),
              let target = mono.floatChannelData?[0] else { return nil }
        mono.frameLength = buffer.frameLength
        target.update(from: source, count: Int(buffer.frameLength))
        return mono
    }

    private func heardLevel(_ level: CGFloat, seconds: Double) {
        switch state {
        case .listening:
            onLevel?(level)
            if level > 0.4 { spokeSinceListen = true }
            // The message goes once the words have stopped changing for the pause.
            if !heard.isEmpty, Date().timeIntervalSince(lastChange) >= Self.pause(after: heard) { commit() }
        case .speaking:
            // Clear speech for a fifth of a second interrupts; a short noise does not.
            loudFor = level > 0.55 ? loudFor + seconds : 0
            if loudFor > 0.2 {
                loudFor = 0
                onInterrupted?()
                interrupt()
            }
        default:
            loudFor = 0
        }
    }

    // MARK: Listening

    // A restart in the middle of speech keeps what was heard; a new message starts empty.
    private func listen(fresh: Bool = true) {
        guard state != .idle, running else { return }
        stopListening()
        kept = fresh ? "" : heard
        heard = kept
        segment = ""
        loudFor = 0
        spokeSinceListen = false
        lastChange = Date()
        onHeard?(heard)
        guard let recognizer = SFSpeechRecognizer(locale: locale), recognizer.isAvailable else {
            fail(ashaText("Speech recognition isn't available for this language right now."))
            return
        }
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        request.addsPunctuation = true
        if recognizer.supportsOnDeviceRecognition, !serverRecognition { request.requiresOnDeviceRecognition = true }
        self.request = request
        lock.lock()
        feeding = request
        lock.unlock()
        state = .listening
        watchForSilence(recognizer)
        task = recognizer.recognitionTask(with: request) { [weak self] result, error in
            DispatchQueue.main.async {
                guard let self, self.request === request, self.state == .listening else { return }
                if let result {
                    self.failures = 0
                    let text = result.bestTranscription.formattedString
                    // After a pause recognition may begin a new phrase from nothing: the old one stays.
                    if !self.segment.isEmpty, text.count < self.segment.count / 2 || !text.lowercased().hasPrefix(String(self.segment.lowercased().prefix(2))) {
                        self.kept = self.joined(self.kept, self.segment)
                    }
                    self.segment = text
                    let all = self.joined(self.kept, text)
                    if all != self.heard { self.heard = all; self.lastChange = Date(); self.onHeard?(all) }
                    if result.isFinal { self.commit() }
                } else if let error {
                    if !self.heard.isEmpty { self.commit(); return }
                    // Recognition gives up after a long quiet; listen again, and say so once if it keeps failing.
                    self.failures += 1
                    if self.failures >= 3 { self.warn(ashaText("Speech recognition stopped: %@", error.localizedDescription)) }
                    self.listen(fresh: false)
                }
            }
        }
    }

    // The user spoke but nothing came back: listen again without echo
    // cancellation, then without recognition on this Mac, then say so.
    private func watchForSilence(_ recognizer: SFSpeechRecognizer) {
        watchdog?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.state == .listening, self.heard.isEmpty, self.spokeSinceListen else { return }
            if self.voiceProcessing {
                self.voiceProcessing = false
                self.stopListening()
                self.stopEngine()
                if self.startEngine() { self.listen(fresh: false) }
            } else if !self.serverRecognition, recognizer.supportsOnDeviceRecognition {
                self.serverRecognition = true
                self.listen(fresh: false)
            } else {
                self.warn(ashaText("Asha hears you, but speech recognition returns no words. Check Keyboard › Dictation in System Settings."))
                self.listen(fresh: false)
            }
        }
        watchdog = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 6, execute: work)
    }
    private var serverRecognition = false

    // How long a silence ends the message: short after a finished sentence,
    // long when the words so far stop on "and", "that", a comma and the like.
    static func pause(after text: String) -> TimeInterval {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard let last = trimmed.last else { return 2.2 }
        if ".!?…".contains(last) { return 1.5 }
        if ",:;—-".contains(last) { return 3.2 }
        let word = trimmed.split(whereSeparator: { $0.isWhitespace }).last.map(String.init) ?? ""
        let unfinished: Set<String> = ["и", "а", "но", "или", "что", "чтобы", "потому", "если", "когда", "как", "в", "на", "с", "к", "по", "для", "про", "это", "ну", "вот",
                                       "and", "or", "but", "that", "so", "because", "if", "when", "the", "a", "to", "of", "with", "for", "like", "um", "uh"]
        return unfinished.contains(word) ? 3.2 : 2.2
    }

    private func commit() {
        guard state == .listening else { return }
        let text = heard.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        stopListening()
        state = .thinking
        spoken = 0
        answerOver = false
        onLevel?(0)
        onSend?(text)
    }

    private func stopListening() {
        watchdog?.cancel()
        watchdog = nil
        lock.lock()
        feeding = nil
        lock.unlock()
        request?.endAudio()
        request = nil
        task?.cancel()
        task = nil
    }

    private func joined(_ a: String, _ b: String) -> String {
        a.isEmpty ? b : b.isEmpty ? a : a + " " + b
    }

    private func warn(_ message: String) {
        guard !warned else { return }
        warned = true
        onWarning?(message)
    }

    private func fail(_ message: String) {
        stop()
        onProblem?(message)
    }

    static func level(of buffer: AVAudioPCMBuffer) -> CGFloat {
        guard let samples = buffer.floatChannelData?[0], buffer.frameLength > 0 else { return 0 }
        var sum: Float = 0
        for index in 0..<Int(buffer.frameLength) { sum += samples[index] * samples[index] }
        let rms = sqrt(sum / Float(buffer.frameLength))
        // About -50 dB to -10 dB, mapped onto 0…1.
        let decibels = 20 * log10(max(rms, 0.000_01))
        return CGFloat(min(max((decibels + 50) / 40, 0), 1))
    }

    // MARK: Speaking

    // The answer as written so far; finished sentences are read at once.
    func answer(_ text: String) {
        guard state == .thinking || state == .speaking, !answerOver else { return }
        let characters = Array(text)
        guard spoken < characters.count else { return }
        let rest = characters[spoken...]
        guard let end = Self.sentenceEnd(in: String(rest)) else { return }
        say(String(rest.prefix(end)))
        spoken += end
    }

    // A tool call or the end of the run closes the text before it.
    func answerBreak(_ text: String) {
        let characters = Array(text)
        if spoken < characters.count, !answerOver { say(String(characters[spoken...])) }
        spoken = 0
    }

    func runFinished(_ text: String) {
        guard state == .thinking || state == .speaking else { return }
        answerBreak(text)
        answerOver = true
        if queued == 0 { listen() }
    }

    // Where the last finished sentence ends, counted in characters.
    static func sentenceEnd(in text: String) -> Int? {
        let characters = Array(text)
        var end: Int?
        for index in characters.indices where ".!?…\n".contains(characters[index]) {
            let next = index + 1
            // A full stop inside a number or address isn't the end of a sentence.
            if next < characters.count, !characters[next].isWhitespace, !characters[next].isNewline { continue }
            if next >= characters.count, characters[index] != "\n" { continue }
            end = next
        }
        return end
    }

    // Markdown and links read badly; what is left is plain speech.
    static func speakable(_ text: String) -> String {
        var text = text
        text = text.replacingOccurrences(of: #"\[([^\]]+)\]\([^)]+\)"#, with: "$1", options: .regularExpression)
        text = text.replacingOccurrences(of: #"https?://\S+"#, with: "", options: .regularExpression)
        text = text.replacingOccurrences(of: #"```[\s\S]*?```"#, with: "", options: .regularExpression)
        text = text.replacingOccurrences(of: #"[*_#`>|~]"#, with: "", options: .regularExpression)
        text = text.replacingOccurrences(of: #"(?m)^\s*[-•]\s+"#, with: "", options: .regularExpression)
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // The voice is rendered to audio and played by the engine, so the echo
    // canceller knows it and the microphone keeps listening for the user.
    private func say(_ raw: String) {
        let text = Self.speakable(raw)
        guard !text.isEmpty, running else { return }
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = Self.voice(for: text, fallback: locale)
        queued += 1
        state = .speaking
        let generation = generation
        var held: AVAudioPCMBuffer?
        synthesizer.write(utterance) { [weak self] buffer in
            guard let pcm = buffer as? AVAudioPCMBuffer else { return }
            DispatchQueue.main.async {
                guard let self, self.generation == generation else { return }
                // The last buffer is known only when an empty one follows it.
                if pcm.frameLength == 0 {
                    if let last = held { self.play(last, generation: generation, last: true) } else { self.utteranceEnded(generation) }
                    held = nil
                } else {
                    if let previous = held { self.play(previous, generation: generation, last: false) }
                    held = pcm
                }
            }
        }
    }

    // The mixer takes float samples; the voice may come as 16-bit integers.
    static func floats(_ buffer: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
        guard buffer.format.commonFormat != .pcmFormatFloat32 else { return buffer }
        guard let format = AVAudioFormat(standardFormatWithSampleRate: buffer.format.sampleRate, channels: buffer.format.channelCount),
              let converter = AVAudioConverter(from: buffer.format, to: format),
              let output = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: buffer.frameLength) else { return nil }
        var given = false
        var error: NSError?
        converter.convert(to: output, error: &error) { _, status in
            if given { status.pointee = .noDataNow; return nil }
            given = true
            status.pointee = .haveData
            return buffer
        }
        return error == nil ? output : nil
    }

    private func play(_ raw: AVAudioPCMBuffer, generation: Int, last: Bool) {
        guard let buffer = Self.floats(raw) else {
            if last { utteranceEnded(generation) }
            return
        }
        if playerFormat != buffer.format {
            player.stop()
            player.removeTap(onBus: 0)
            engine.disconnectNodeOutput(player)
            engine.connect(player, to: engine.mainMixerNode, format: buffer.format)
            playerFormat = buffer.format
            player.installTap(onBus: 0, bufferSize: 1024, format: buffer.format) { [weak self] tapped, _ in
                let level = Self.level(of: tapped)
                DispatchQueue.main.async { if self?.state == .speaking { self?.onLevel?(level) } }
            }
        }
        player.scheduleBuffer(buffer, completionCallbackType: .dataPlayedBack) { [weak self] _ in
            guard last else { return }
            DispatchQueue.main.async { self?.utteranceEnded(generation) }
        }
        if !player.isPlaying { player.play() }
    }

    private func utteranceEnded(_ generation: Int) {
        guard generation == self.generation, state == .speaking else { return }
        queued = max(0, queued - 1)
        guard queued == 0 else { return }
        onLevel?(0)
        if answerOver { listen() } else { state = .thinking }
    }

    // The best installed voice for the language the text is written in.
    static func voice(for text: String, fallback: Locale) -> AVSpeechSynthesisVoice? {
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(text)
        let code = recognizer.dominantLanguage?.rawValue ?? fallback.language.languageCode?.identifier ?? "en"
        let voices = AVSpeechSynthesisVoice.speechVoices().filter { $0.language.hasPrefix(code) }
        let preferred = fallback.region?.identifier
        return voices.max { a, b in
            if a.quality != b.quality { return a.quality.rawValue < b.quality.rawValue }
            return !a.language.hasSuffix(preferred ?? "") && b.language.hasSuffix(preferred ?? "")
        } ?? AVSpeechSynthesisVoice(language: code)
    }
}
