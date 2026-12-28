import AVFoundation
import Speech

// "Аша" or "Asha" said aloud starts voice mode, with no key. Off until the
// user turns it on in Settings; recognition stays on this Mac, and listening
// stops whenever voice mode has the microphone.
final class AshaWakeWord {
    static let shared = AshaWakeWord()
    static let voiceStarted = Notification.Name("AshaVoiceStarted")
    static let voiceEnded = Notification.Name("AshaVoiceEnded")
    static let key = "asha-wake-word"
    var onWake: (() -> Void)?

    private let engine = AVAudioEngine()
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var restart: Timer?
    private var paused = false
    private var running = false

    static var isEnabled: Bool {
        get { UserDefaults.standard.bool(forKey: key) }
        set { UserDefaults.standard.set(newValue, forKey: key); shared.update() }
    }

    func start() {
        NotificationCenter.default.addObserver(forName: Self.voiceStarted, object: nil, queue: .main) { [weak self] _ in self?.paused = true; self?.stop() }
        NotificationCenter.default.addObserver(forName: Self.voiceEnded, object: nil, queue: .main) { [weak self] _ in
            self?.paused = false
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { self?.update() }
        }
        update()
    }

    func update() {
        if Self.isEnabled, !paused { begin() } else { stop() }
    }

    private func begin() {
        guard !running else { return }
        SFSpeechRecognizer.requestAuthorization { [weak self] status in
            DispatchQueue.main.async {
                guard status == .authorized, let self, Self.isEnabled, !self.paused else { return }
                self.listen()
            }
        }
    }

    private func listen() {
        stop()
        let saved = UserDefaults.standard.string(forKey: AshaVoice.savedKey)
        let locale = Locale(identifier: saved ?? "ru-RU")
        // Only on this Mac: what's said never leaves it while Asha waits for its name.
        guard let recognizer = SFSpeechRecognizer(locale: locale), recognizer.isAvailable, recognizer.supportsOnDeviceRecognition else { return }
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        request.requiresOnDeviceRecognition = true
        if #available(macOS 13, *) { request.addsPunctuation = false }
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.channelCount > 0, format.sampleRate > 0 else { return }
        input.removeTap(onBus: 0)
        input.installTap(onBus: 0, bufferSize: 2048, format: format) { buffer, _ in request.append(buffer) }
        engine.prepare()
        guard (try? engine.start()) != nil else { input.removeTap(onBus: 0); return }
        self.request = request
        running = true
        task = recognizer.recognitionTask(with: request) { [weak self] result, error in
            DispatchQueue.main.async {
                guard let self, self.request === request else { return }
                if let text = result?.bestTranscription.formattedString, Self.heardName(text) {
                    self.stop()
                    self.onWake?()
                } else if error != nil || result?.isFinal == true {
                    self.scheduleRestart(after: 0.5)
                }
            }
        }
        // Recognition ends after about a minute; begin again before that.
        scheduleRestart(after: 50)
    }

    private func scheduleRestart(after seconds: TimeInterval) {
        restart?.invalidate()
        restart = Timer.scheduledTimer(withTimeInterval: seconds, repeats: false) { [weak self] _ in
            guard let self, Self.isEnabled, !self.paused else { return }
            self.listen()
        }
    }

    func stop() {
        restart?.invalidate()
        restart = nil
        task?.cancel()
        task = nil
        request?.endAudio()
        request = nil
        // The microphone is touched only if it was listening: asking for the
        // input node opens audio, which can block the app while it starts.
        if running {
            if engine.isRunning { engine.stop() }
            engine.inputNode.removeTap(onBus: 0)
        }
        running = false
    }

    // The name as a word of its own, so "Саша" or "Наташа" don't wake it.
    static func heardName(_ text: String) -> Bool {
        text.lowercased().split(whereSeparator: { !$0.isLetter }).contains { ["аша", "asha"].contains(String($0)) }
    }
}
