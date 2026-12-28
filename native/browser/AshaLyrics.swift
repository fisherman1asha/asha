import AppKit
import AudioToolbox
import CoreAudio

// Lyrics for whatever is playing, timed to the song. Texts come from LRCLIB
// (lrclib.net, free and open, no account) and are kept in the User Folder's
// Lyrics/, so a song heard once works offline and can be corrected by hand.

struct AshaLyrics: Equatable {
    struct Word: Equatable { var time: Double; var text: String }
    struct Line: Equatable {
        var time: Double
        var text: String
        var words: [Word] = []          // word timings, when the file has them
        // Backing vocals: the parts in brackets, echoed under the line.
        var main: String { Self.split(text).main }
        var backing: String { Self.split(text).backing }

        static func split(_ text: String) -> (main: String, backing: String) {
            var main = "", backing: [String] = [], depth = 0, current = ""
            for character in text {
                if character == "(" { if depth == 0 { current = "" } else { current.append(character) }; depth += 1; continue }
                if character == ")", depth > 0 {
                    depth -= 1
                    if depth == 0 { let part = current.trimmingCharacters(in: .whitespaces); if !part.isEmpty { backing.append(part) } } else { current.append(character) }
                    continue
                }
                if depth > 0 { current.append(character) } else { main.append(character) }
            }
            main = main.split(separator: " ", omittingEmptySubsequences: true).joined(separator: " ")
            // A line that is all brackets is sung as backing, but shown as the line.
            if main.isEmpty, !backing.isEmpty { return (backing.joined(separator: " "), "") }
            return (main, backing.joined(separator: " "))
        }
    }

    var lines: [Line] = []
    var synced = false
    var instrumental = false

    static func parse(lrc: String) -> AshaLyrics {
        var lines: [Line] = []
        for raw in lrc.components(separatedBy: .newlines) {
            var rest = Substring(raw)
            var times: [Double] = []
            while rest.hasPrefix("["), let close = rest.firstIndex(of: "]") {
                let tag = rest[rest.index(after: rest.startIndex)..<close]
                guard let time = Self.time(tag) else { break }
                times.append(time)
                rest = rest[rest.index(after: close)...]
            }
            guard !times.isEmpty else { continue }
            let (text, words) = Self.words(String(rest))
            for time in times { lines.append(Line(time: time, text: text, words: words)) }
        }
        lines.sort { $0.time < $1.time }
        return AshaLyrics(lines: lines, synced: !lines.isEmpty)
    }

    static func plain(_ text: String) -> AshaLyrics {
        let lines = text.components(separatedBy: .newlines).map { Line(time: 0, text: $0.trimmingCharacters(in: .whitespaces)) }
        return AshaLyrics(lines: lines, synced: false)
    }

    // "mm:ss.xx" or "mm:ss".
    static func time<S: StringProtocol>(_ tag: S) -> Double? {
        let parts = tag.split(separator: ":")
        guard parts.count == 2, let minutes = Double(parts[0]), let seconds = Double(parts[1]) else { return nil }
        return minutes * 60 + seconds
    }

    // Enhanced LRC: "<00:12.10> word <00:12.60> word".
    static func words(_ text: String) -> (String, [Word]) {
        guard text.contains("<") else { return (text.trimmingCharacters(in: .whitespaces), []) }
        var words: [Word] = [], plain = "", rest = Substring(text)
        while let open = rest.firstIndex(of: "<"), let close = rest[open...].firstIndex(of: ">"), let time = Self.time(rest[rest.index(after: open)..<close]) {
            plain += rest[..<open]
            rest = rest[rest.index(after: close)...]
            let end = rest.firstIndex(of: "<") ?? rest.endIndex
            let word = String(rest[..<end])
            if !word.trimmingCharacters(in: .whitespaces).isEmpty { words.append(Word(time: time, text: word)) }
            plain += word
            rest = rest[end...]
        }
        plain += rest
        return (plain.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "  ", with: " "), words)
    }

    // The line sung at a time, or nil before the first.
    func index(at time: Double) -> Int? {
        guard synced, let first = lines.first, time >= first.time else { return nil }
        var low = 0, high = lines.count - 1
        while low < high { let mid = (low + high + 1) / 2; if lines[mid].time <= time { low = mid } else { high = mid - 1 } }
        return low
    }
}

// What to search for. Video sites put "Artist - Song (Official Video)" in the
// title and the channel in the artist.
enum AshaLyricsQuery {
    static func clean(title: String, artist: String) -> (artist: String, track: String) {
        var track = title, artist = artist
        artist = artist.replacingOccurrences(of: " - Topic", with: "").replacingOccurrences(of: "VEVO", with: "")
        for separator in [" - ", " – ", " — ", " | "] where track.contains(separator) {
            let parts = track.components(separatedBy: separator)
            let head = parts[0].trimmingCharacters(in: .whitespaces)
            let tail = parts[1...].joined(separator: separator)
            // "Song - Artist" happens too; trust the side that matches the channel.
            if !artist.isEmpty, tail.localizedCaseInsensitiveContains(artist), !head.localizedCaseInsensitiveContains(artist) { track = head }
            else { artist = head; track = tail }
            break
        }
        track = strip(track)
        for marker in [" feat. ", " ft. ", " feat ", " ft ", " Feat. ", " Ft. "] {
            if let range = track.range(of: marker) { track = String(track[..<range.lowerBound]) }
            if let range = artist.range(of: marker) { artist = String(artist[..<range.lowerBound]) }
        }
        if let range = artist.range(of: ", ") { artist = String(artist[..<range.lowerBound]) }
        if let range = artist.range(of: " & ") { artist = String(artist[..<range.lowerBound]) }
        return (artist.trimmingCharacters(in: .whitespaces), track.trimmingCharacters(in: CharacterSet(charactersIn: " \"'«»“”")))
    }

    // Drops "(Official Video)", "[Lyrics]", "(Remastered 2011)" and the like,
    // but keeps "(Remix)" and other brackets that name a different recording.
    private static func strip(_ text: String) -> String {
        let noise = ["official", "video", "audio", "lyric", "visualizer", "music video", "remaster", "hd", "4k", "mv", "clip", "live", "explicit", "prod"]
        var result = text
        for (open, close) in [("(", ")"), ("[", "]"), ("【", "】")] {
            while let start = result.range(of: open), let end = result.range(of: close, range: start.upperBound..<result.endIndex) {
                let inner = result[start.upperBound..<end.lowerBound].lowercased()
                let isNoise = noise.contains { inner.contains($0) } && !inner.contains("remix")
                if !isNoise, open == "(" { break }
                result.removeSubrange(start.lowerBound..<end.upperBound)
            }
        }
        return result.split(separator: " ", omittingEmptySubsequences: true).joined(separator: " ")
    }
}

final class AshaLyricsStore {
    static let shared = AshaLyricsStore()
    private let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 12
        configuration.httpCookieStorage = nil
        configuration.httpAdditionalHeaders = ["User-Agent": "Asha Browser (https://github.com/fisherman-mcv/asha)"]
        return URLSession(configuration: configuration)
    }()

    var folder: URL { AshaUserFolder.lyrics }

    static func fileName(artist: String, track: String) -> String {
        let name = (artist.isEmpty ? track : artist + " - " + track)
            .components(separatedBy: CharacterSet(charactersIn: "/\\:?%*|\"<>")).joined(separator: " ")
        return String(name.prefix(150)).trimmingCharacters(in: .whitespaces)
    }

    // A file the user put or fixed in Lyrics/ always wins.
    func cached(_ name: String) -> AshaLyrics? {
        let synced = folder.appendingPathComponent(name + ".lrc"), plain = folder.appendingPathComponent(name + ".txt")
        if let text = try? String(contentsOf: synced, encoding: .utf8) {
            if text.trimmingCharacters(in: .whitespacesAndNewlines) == "[instrumental]" { return AshaLyrics(instrumental: true) }
            let lyrics = AshaLyrics.parse(lrc: text)
            return lyrics.lines.isEmpty ? .plain(text) : lyrics
        }
        if let text = try? String(contentsOf: plain, encoding: .utf8) { return .plain(text) }
        return nil
    }

    func load(title: String, artist: String, album: String, duration: Double, completion: @escaping (AshaLyrics?) -> Void) {
        let query = AshaLyricsQuery.clean(title: title, artist: artist)
        guard !query.track.isEmpty else { completion(nil); return }
        let name = Self.fileName(artist: query.artist, track: query.track)
        if let hit = cached(name) { completion(hit); return }
        var get = URLComponents(string: "https://lrclib.net/api/get")!
        get.queryItems = [URLQueryItem(name: "artist_name", value: query.artist), URLQueryItem(name: "track_name", value: query.track)]
        if !album.isEmpty { get.queryItems?.append(URLQueryItem(name: "album_name", value: album)) }
        if duration > 0 { get.queryItems?.append(URLQueryItem(name: "duration", value: String(Int(duration.rounded())))) }
        var search = URLComponents(string: "https://lrclib.net/api/search")!
        search.queryItems = [URLQueryItem(name: "q", value: (query.artist + " " + query.track).trimmingCharacters(in: .whitespaces))]
        fetch(get.url!) { [weak self] record in
            if let record { self?.finish(record, name: name, completion: completion); return }
            self?.fetchList(search.url!, duration: duration) { record in
                guard let record else { DispatchQueue.main.async { completion(nil) }; return }
                self?.finish(record, name: name, completion: completion)
            }
        }
    }

    private func finish(_ record: [String: Any], name: String, completion: @escaping (AshaLyrics?) -> Void) {
        var lyrics: AshaLyrics?
        if record["instrumental"] as? Bool == true {
            lyrics = AshaLyrics(instrumental: true)
            try? "[instrumental]\n".write(to: folder.appendingPathComponent(name + ".lrc"), atomically: true, encoding: .utf8)
        } else if let synced = record["syncedLyrics"] as? String, !synced.isEmpty {
            lyrics = AshaLyrics.parse(lrc: synced)
            try? synced.write(to: folder.appendingPathComponent(name + ".lrc"), atomically: true, encoding: .utf8)
        } else if let plain = record["plainLyrics"] as? String, !plain.isEmpty {
            lyrics = .plain(plain)
            try? plain.write(to: folder.appendingPathComponent(name + ".txt"), atomically: true, encoding: .utf8)
        }
        DispatchQueue.main.async { completion(lyrics) }
    }

    private func fetch(_ url: URL, completion: @escaping ([String: Any]?) -> Void) {
        session.dataTask(with: url) { data, response, _ in
            guard (response as? HTTPURLResponse)?.statusCode == 200, let data,
                  let record = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { completion(nil); return }
            completion(record)
        }.resume()
    }

    // The closest length wins, synced texts first.
    private func fetchList(_ url: URL, duration: Double, completion: @escaping ([String: Any]?) -> Void) {
        session.dataTask(with: url) { data, response, _ in
            guard (response as? HTTPURLResponse)?.statusCode == 200, let data,
                  let list = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { completion(nil); return }
            func score(_ record: [String: Any]) -> Double {
                let length = (record["duration"] as? NSNumber)?.doubleValue ?? 0
                let off = duration > 0 && length > 0 ? abs(length - duration) : 0
                let synced = (record["syncedLyrics"] as? String).map { !$0.isEmpty } ?? false
                return off + (synced ? 0 : 30)
            }
            let usable = list.filter { record in
                guard duration > 0, let length = (record["duration"] as? NSNumber)?.doubleValue else { return true }
                return abs(length - duration) < 8
            }
            completion(usable.min { score($0) < score($1) })
        }.resume()
    }

    // How far the user moved a song's text, in seconds.
    static func offset(for name: String) -> Double { UserDefaults.standard.double(forKey: "asha-lyrics-offset." + name) }
    static func setOffset(_ value: Double, for name: String) {
        UserDefaults.standard.set(abs(value) < 0.05 ? nil : value, forKey: "asha-lyrics-offset." + name)
    }
}

// How loud the song is right now, for the text to breathe with it. When the
// listening modes already tap the sound their level is used; otherwise a
// silent tap listens without changing what you hear.
final class AshaLevelMeter {
    static let shared = AshaLevelMeter()
    private(set) var level: Float = 0
    private var tapID = AudioObjectID(kAudioObjectUnknown)
    private var aggregateID = AudioObjectID(kAudioObjectUnknown)
    private var ioProc: AudioDeviceIOProcID?
    private var pid: pid_t = 0
    private(set) var running = false

    var current: Float {
        if AshaAudioTap.shared.state == .running { return AshaAudioTap.shared.inputLevel }
        return running ? level : 0
    }
    var available: Bool { AshaAudioTap.shared.state == .running || running }

    func start(process: pid_t) {
        guard AshaAudioTap.isSupported, process > 0 else { return }
        if running, process == pid { return }
        switch AshaAudioTap.permission {
        case .granted: begin(process)
        case .denied: return
        case .unknown: AshaAudioTap.requestPermission { [weak self] granted in if granted { self?.begin(process) } }
        }
    }

    func stop() {
        if aggregateID != kAudioObjectUnknown {
            if let ioProc { AudioDeviceStop(aggregateID, ioProc); AudioDeviceDestroyIOProcID(aggregateID, ioProc) }
            AudioHardwareDestroyAggregateDevice(aggregateID)
        }
        if tapID != kAudioObjectUnknown, #available(macOS 14.2, *) { AudioHardwareDestroyProcessTap(tapID) }
        ioProc = nil
        aggregateID = AudioObjectID(kAudioObjectUnknown)
        tapID = AudioObjectID(kAudioObjectUnknown)
        running = false
        pid = 0
        level = 0
    }

    private func begin(_ process: pid_t) {
        stop()
        guard #available(macOS 14.2, *), let object = AshaAudioTap.audioObject(for: process), let output = AshaAudioTap.defaultOutputUID() else { return }
        let description = CATapDescription(stereoMixdownOfProcesses: [object])
        description.uuid = UUID()
        description.isPrivate = true
        description.muteBehavior = .unmuted
        var tap = AudioObjectID(kAudioObjectUnknown)
        guard AudioHardwareCreateProcessTap(description, &tap) == noErr, tap != kAudioObjectUnknown else { return }
        tapID = tap
        let aggregate: [String: Any] = [
            kAudioAggregateDeviceNameKey: "Asha Lyrics Level",
            kAudioAggregateDeviceUIDKey: "app.asha.browser.level." + UUID().uuidString,
            kAudioAggregateDeviceMainSubDeviceKey: output,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceIsStackedKey: false,
            kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceSubDeviceListKey: [[kAudioSubDeviceUIDKey: output]],
            kAudioAggregateDeviceTapListKey: [[kAudioSubTapDriftCompensationKey: true, kAudioSubTapUIDKey: description.uuid.uuidString]]
        ]
        var device = AudioObjectID(kAudioObjectUnknown)
        guard AudioHardwareCreateAggregateDevice(aggregate as CFDictionary, &device) == noErr else { stop(); return }
        aggregateID = device
        var proc: AudioDeviceIOProcID?
        let status = AudioDeviceCreateIOProcIDWithBlock(&proc, device, nil) { [weak self] _, input, _, output, _ in
            self?.measure(input, output)
        }
        guard status == noErr, let proc else { stop(); return }
        ioProc = proc
        guard AudioDeviceStart(device, proc) == noErr else { stop(); return }
        pid = process
        running = true
    }

    // The original keeps playing; this writes silence and only measures.
    private func measure(_ input: UnsafePointer<AudioBufferList>, _ output: UnsafeMutablePointer<AudioBufferList>) {
        var sum: Float = 0, count = 0
        for buffer in UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input)) {
            guard let data = buffer.mData?.assumingMemoryBound(to: Float.self) else { continue }
            let n = Int(buffer.mDataByteSize) / 4
            for i in 0..<n { sum += data[i] * data[i] }
            count += n
        }
        for buffer in UnsafeMutableAudioBufferListPointer(output) { if let data = buffer.mData { memset(data, 0, Int(buffer.mDataByteSize)) } }
        guard count > 0 else { return }
        let rms = (sum / Float(count)).squareRoot()
        level = max(rms * 2.2, level * 0.93)
    }
}

// MARK: The view

final class AshaFlippedView: NSView { override var isFlipped: Bool { true } }

// The text fills the page area. The sung line is large and sharp; the others
// get smaller, fainter and softer the further they are, as if going away.
// The sung line fills in with the voice, its weight follows how loud the
// song is, the bracketed backing vocals echo under it, pauses show three dots
// that pulse with the music, and a faint trace of the sound runs behind.
final class AshaLyricsView: NSView {
    var onSeek: ((Double) -> Void)?
    var onToggle: (() -> Void)?
    var onClose: (() -> Void)?

    private let backdrop = NSVisualEffectView()
    private let stage = CALayer()
    private let wave = CAShapeLayer()
    private let dots = CALayer()
    private let titleLabel = NSTextField(labelWithString: "")
    private let note = NSTextField(wrappingLabelWithString: "")
    private let offsetLabel = NSTextField(labelWithString: "")
    private var lineLayers: [CATextLayer] = []
    private var backingLayer = CATextLayer()
    private var lyrics: AshaLyrics?
    private var song = ""
    private var name = ""
    private var offset = 0.0
    private var anchor = (time: 0.0, at: Date(), playing: false, rate: 1.0)
    private var duration = 0.0
    private var scroll = 0.0
    private var weight = 0.0
    private var levels = [CGFloat](repeating: 0, count: 180)
    private var timer: Timer?
    private var offsetHide: DispatchWorkItem?
    private var palette = AshaThemeStore.shared.selected.palette
    private var processID: () -> pid_t = { 0 }

    override init(frame: NSRect) {
        super.init(frame: frame)
        translatesAutoresizingMaskIntoConstraints = false
        backdrop.material = .sidebar
        backdrop.blendingMode = .withinWindow
        backdrop.state = .active
        backdrop.autoresizingMask = [.width, .height]
        addSubview(backdrop)
        wantsLayer = true
        layerUsesCoreImageFilters = true
        let host = AshaFlippedView()
        host.wantsLayer = true
        host.layerUsesCoreImageFilters = true
        host.autoresizingMask = [.width, .height]
        addSubview(host)
        host.layer?.addSublayer(wave)
        host.layer?.addSublayer(stage)
        host.layer?.addSublayer(dots)
        stage.masksToBounds = false
        wave.fillColor = nil
        wave.lineWidth = 1.2
        wave.lineJoin = .round
        for i in 0..<3 {
            let dot = CALayer()
            dot.bounds = CGRect(x: 0, y: 0, width: 12, height: 12)
            dot.cornerRadius = 6
            dot.position = CGPoint(x: CGFloat(i) * 24, y: 0)
            dots.addSublayer(dot)
        }
        backingLayer.contentsScale = 2
        backingLayer.isWrapped = true
        backingLayer.alignmentMode = .left
        stage.addSublayer(backingLayer)
        titleLabel.font = .systemFont(ofSize: 13, weight: .medium)
        titleLabel.lineBreakMode = .byTruncatingTail
        note.font = .systemFont(ofSize: 15)
        offsetLabel.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        offsetLabel.alphaValue = 0
        for label in [titleLabel, note, offsetLabel] { label.translatesAutoresizingMaskIntoConstraints = false; addSubview(label) }
        NSLayoutConstraint.activate([
            titleLabel.topAnchor.constraint(equalTo: topAnchor, constant: 18),
            titleLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 48),
            titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -48),
            note.centerYAnchor.constraint(equalTo: centerYAnchor),
            note.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 48),
            note.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -48),
            offsetLabel.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -18),
            offsetLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 48)
        ])
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel(ashaText("Lyrics"))
        apply(palette)
    }
    required init?(coder: NSCoder) { fatalError() }

    override var acceptsFirstResponder: Bool { true }
    override var isFlipped: Bool { true }

    func apply(_ palette: AshaPalette) {
        self.palette = palette
        titleLabel.textColor = palette.secondary
        note.textColor = palette.secondary
        offsetLabel.textColor = palette.secondary
        wave.strokeColor = palette.text.withAlphaComponent(0.08).cgColor
        dots.sublayers?.forEach { $0.backgroundColor = palette.text.cgColor }
        lineLayers.forEach { $0.foregroundColor = palette.text.cgColor }
        backingLayer.foregroundColor = palette.secondary.cgColor
    }

    // MARK: Showing

    func start(process: @escaping () -> pid_t) {
        processID = process
        timer?.invalidate()
        let timer = Timer(timeInterval: 1 / 60, repeats: true) { [weak self] _ in self?.frame() }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        AshaLevelMeter.shared.start(process: process())
        window?.makeFirstResponder(self)
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        AshaLevelMeter.shared.stop()
    }

    func update(_ state: AshaMusicState, rate: Double) {
        anchor = (state.time, Date(), state.playing, rate)
        duration = state.duration
        titleLabel.stringValue = [state.title, state.artist].filter { !$0.isEmpty }.joined(separator: " · ")
        let key = state.title + "\u{1}" + state.artist
        guard key != song else { return }
        song = key
        lyrics = nil
        build()
        guard !state.title.isEmpty else { show(ashaText("Play a song and its words show up here.")); return }
        show(ashaText("Looking for the words…"))
        let query = AshaLyricsQuery.clean(title: state.title, artist: state.artist)
        name = AshaLyricsStore.fileName(artist: query.artist, track: query.track)
        offset = AshaLyricsStore.offset(for: name)
        AshaLyricsStore.shared.load(title: state.title, artist: state.artist, album: state.album, duration: state.duration) { [weak self] lyrics in
            guard let self, self.song == key else { return }
            if let lyrics, lyrics.instrumental { self.show(ashaText("No words: this one is instrumental.")); return }
            guard let lyrics, !lyrics.lines.isEmpty else {
                self.show(String(format: ashaText("No words found for this song. You can add them as a .lrc or .txt file named “%@” in Lyrics in the Asha Folder."), self.name))
                return
            }
            self.lyrics = lyrics
            self.note.isHidden = true
            self.build()
            self.scroll = Double(lyrics.index(at: self.now) ?? 0)
        }
    }

    private func show(_ text: String) {
        note.stringValue = text
        note.isHidden = false
    }

    private var now: Double {
        guard anchor.playing else { return anchor.time + offset }
        return anchor.time + Date().timeIntervalSince(anchor.at) * anchor.rate + offset
    }

    private func font(_ size: CGFloat, weight: CGFloat) -> NSFont { .systemFont(ofSize: size, weight: NSFont.Weight(rawValue: weight)) }
    private var size: CGFloat { max(26, min(44, bounds.width / 22)) }
    private var textWidth: CGFloat { max(200, min(bounds.width - 96, 900)) }

    private func build() {
        lineLayers.forEach { $0.removeFromSuperlayer() }
        lineLayers = []
        guard let lyrics else { backingLayer.string = nil; return }
        for line in lyrics.lines {
            let layer = CATextLayer()
            layer.contentsScale = window?.backingScaleFactor ?? 2
            layer.isWrapped = true
            layer.alignmentMode = .left
            layer.anchorPoint = CGPoint(x: 0, y: 0.5)
            layer.string = NSAttributedString(string: line.main.isEmpty ? " " : line.main,
                                              attributes: [.font: font(size, weight: NSFont.Weight.bold.rawValue), .foregroundColor: palette.text])
            stage.addSublayer(layer)
            lineLayers.append(layer)
        }
        needsLayout = true
    }

    override func layout() {
        super.layout()
        backdrop.frame = bounds
        subviews.first { $0 !== backdrop && !($0 is NSTextField) }?.frame = bounds
        stage.frame = bounds
        wave.frame = bounds
        // Each line's height for the width, at the size the sung line has.
        let width = textWidth
        for (layer, line) in zip(lineLayers, lyrics?.lines ?? []) {
            let text = NSAttributedString(string: line.main.isEmpty ? " " : line.main, attributes: [.font: font(size, weight: NSFont.Weight.heavy.rawValue)])
            let height = ceil(text.boundingRect(with: NSSize(width: width, height: 10_000), options: [.usesLineFragmentOrigin]).height) + 6
            layer.bounds = CGRect(x: 0, y: 0, width: width, height: line.main.isEmpty ? size * 0.6 : height)
        }
    }

    // MARK: Every frame

    private func frame() {
        let level = CGFloat(AshaLevelMeter.shared.current)
        levels.removeFirst()
        levels.append(anchor.playing ? min(1, level) : 0)
        drawWave()
        guard let lyrics, !lineLayers.isEmpty else { dots.opacity = 0; return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let reduce = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let time = now
        let current = lyrics.synced ? (lyrics.index(at: time) ?? -1) : -1
        if lyrics.synced { scroll += (Double(max(current, 0)) - scroll) * (reduce ? 1 : 0.12) }
        // Loud parts are heavier: semibold in quiet verses, black in a loud chorus.
        let loud = AshaLevelMeter.shared.available ? Double(min(1, level * 1.6)) : 0.5
        weight += ((NSFont.Weight.semibold.rawValue + (NSFont.Weight.black.rawValue - NSFont.Weight.semibold.rawValue) * loud) - weight) * 0.15
        let left = (bounds.width - textWidth) / 2
        let focusY = bounds.height * 0.42
        // Lines above and below, measured from the line being sung.
        func scale(_ i: Int) -> CGFloat { lyrics.synced ? max(0.62, 1 - CGFloat(abs(Double(i) - scroll)) * 0.09) : 0.8 }
        var y = focusY
        let base = Int(scroll.rounded(.down))
        let fraction = scroll - Double(base)
        var positions = [CGFloat](repeating: 0, count: lineLayers.count)
        if lineLayers.indices.contains(base) {
            positions[base] = focusY - CGFloat(fraction) * (lineLayers[base].bounds.height + 18)
            y = positions[base]
            for i in stride(from: base + 1, to: lineLayers.count, by: 1) {
                y += lineLayers[i - 1].bounds.height / 2 * scale(i - 1) + 18 + lineLayers[i].bounds.height / 2 * scale(i)
                positions[i] = y
            }
            y = positions[base]
            for i in stride(from: base - 1, through: 0, by: -1) {
                y -= lineLayers[i + 1].bounds.height / 2 * scale(i + 1) + 18 + lineLayers[i].bounds.height / 2 * scale(i)
                positions[i] = y
            }
        }
        for (i, layer) in lineLayers.enumerated() {
            let distance = lyrics.synced ? abs(Double(i) - scroll) : 0
            let visible = positions[i] > -200 && positions[i] < bounds.height + 200
            layer.isHidden = !visible
            guard visible else { continue }
            let s = scale(i)
            layer.position = CGPoint(x: left, y: positions[i])
            layer.transform = CATransform3DMakeScale(s, s, 1)
            if !lyrics.synced {
                layer.opacity = 0.85
            } else if i == current {
                layer.opacity = 1
            } else {
                layer.opacity = Float(max(0.08, (i < current ? 0.32 : 0.5) - distance * 0.07))
            }
            let blur = reduce || !lyrics.synced ? 0 : min(7, max(0, distance - 0.4) * 1.8)
            // Blur in steps, so filters aren't rebuilt every frame.
            let stepped = (blur * 2).rounded() / 2
            if (layer.value(forKey: "asha-blur") as? Double) != stepped {
                layer.setValue(stepped, forKey: "asha-blur")
                if stepped < 0.5 { layer.filters = nil } else {
                    let filter = CIFilter(name: "CIGaussianBlur")!
                    filter.setValue(stepped, forKey: kCIInputRadiusKey)
                    layer.filters = [filter]
                }
            }
            if i == current { layer.string = sung(lyrics.lines[i], at: time, next: lyrics.lines.indices.contains(i + 1) ? lyrics.lines[i + 1].time : duration) }
            else if layer.value(forKey: "asha-plain") as? Bool != true || i == current - 1 || i == current + 1 {
                layer.string = NSAttributedString(string: lyrics.lines[i].main.isEmpty ? " " : lyrics.lines[i].main,
                                                  attributes: [.font: font(size, weight: NSFont.Weight.bold.rawValue), .foregroundColor: palette.text])
                layer.setValue(true, forKey: "asha-plain")
            }
            if i == current { layer.setValue(false, forKey: "asha-plain") }
        }
        placeBacking(lyrics, current: current, time: time, positions: positions, left: left)
        placeDots(lyrics, current: current, time: time, positions: positions, left: left, level: level)
        CATransaction.commit()
    }

    // The sung line fills with the voice: word by word when the file has
    // word timings, otherwise evenly over the line, letter by letter.
    private func sung(_ line: AshaLyrics.Line, at time: Double, next: Double) -> NSAttributedString {
        let text = line.main.isEmpty ? " " : line.main
        let attributed = NSMutableAttributedString(string: text, attributes: [.font: font(size, weight: weight), .foregroundColor: palette.text.withAlphaComponent(0.38)])
        let length = Double((text as NSString).length)
        var filled: Double
        if !line.words.isEmpty {
            filled = 0
            var position = 0.0
            for (index, word) in line.words.enumerated() {
                let wordLength = Double((word.text as NSString).length)
                let end = index + 1 < line.words.count ? line.words[index + 1].time : min(next, word.time + 1.2)
                if time >= end { filled = position + wordLength }
                else if time >= word.time { filled = position + wordLength * (time - word.time) / max(0.05, end - word.time) }
                position += wordLength
            }
        } else {
            // Most lines are sung in their first 85%, then held.
            let span = max(0.4, min(next - line.time, 12) * 0.85)
            filled = length * min(1, max(0, (time - line.time) / span))
        }
        let whole = Int(filled)
        if whole > 0 { attributed.addAttribute(.foregroundColor, value: palette.text, range: NSRange(location: 0, length: min(whole, Int(length)))) }
        if whole < Int(length) {
            let part = filled - Double(whole)
            attributed.addAttribute(.foregroundColor, value: palette.text.withAlphaComponent(0.38 + 0.62 * part), range: NSRange(location: whole, length: 1))
        }
        return attributed
    }

    // Backing vocals come in a moment after the line, smaller and to the side.
    private func placeBacking(_ lyrics: AshaLyrics, current: Int, time: Double, positions: [CGFloat], left: CGFloat) {
        guard lyrics.synced, lyrics.lines.indices.contains(current), !lyrics.lines[current].backing.isEmpty else { backingLayer.opacity = 0; return }
        let line = lyrics.lines[current]
        let layer = lineLayers[current]
        backingLayer.string = NSAttributedString(string: line.backing, attributes: [.font: font(size * 0.5, weight: NSFont.Weight.semibold.rawValue), .foregroundColor: palette.secondary])
        backingLayer.bounds = CGRect(x: 0, y: 0, width: textWidth - 40, height: size)
        backingLayer.anchorPoint = CGPoint(x: 0, y: 0)
        let delay = 0.35
        let appear = CGFloat(min(1, max(0, (time - line.time - delay) / 0.4)))
        backingLayer.position = CGPoint(x: left + 40 + 8 * (1 - appear), y: positions[current] + layer.bounds.height / 2 - 2)
        backingLayer.opacity = Float(appear * 0.75)
    }

    // In a pause of more than four seconds three dots pulse with the music,
    // and draw together into the next line as it comes.
    private func placeDots(_ lyrics: AshaLyrics, current: Int, time: Double, positions: [CGFloat], left: CGFloat, level: CGFloat) {
        let nextIndex = current + 1
        guard lyrics.synced, lyrics.lines.indices.contains(nextIndex) else { dots.opacity = 0; return }
        let next = lyrics.lines[nextIndex].time
        let empty = current < 0 || lyrics.lines[current].main.isEmpty
        let start = current < 0 ? 0 : lyrics.lines[current].time
        guard empty, next - start > 4, time < next else { dots.opacity = 0; return }
        let remaining = next - time
        let gather = CGFloat(min(1, max(0, 1 - remaining / 0.8)))
        dots.opacity = Float(1 - gather)
        let y = current < 0 ? positions[0] - 70 : positions[current]
        dots.position = CGPoint(x: left + 6, y: y)
        let beat = AshaLevelMeter.shared.available ? level : CGFloat(0.5 + 0.5 * sin(time * 3))
        for (i, dot) in (dots.sublayers ?? []).enumerated() {
            // Each dot fills in over its third of the pause, and pulses.
            let progress = CGFloat(min(1, max(0, (time - start) / max(1, next - start - 0.8) * 3 - Double(i))))
            let pulse = 0.75 + 0.45 * beat
            dot.opacity = Float(0.25 + 0.75 * progress)
            dot.position = CGPoint(x: CGFloat(i) * 24 * (1 - gather), y: 0)
            dot.transform = CATransform3DMakeScale(pulse, pulse, 1)
        }
    }

    private func drawWave() {
        let path = CGMutablePath()
        let mid = bounds.height * 0.82, height = bounds.height * 0.12
        let step = bounds.width / CGFloat(levels.count - 1)
        for (i, value) in levels.enumerated() {
            let wobble = sin(CGFloat(i) * 0.35 + CGFloat(Date().timeIntervalSinceReferenceDate) * 2.4)
            let point = CGPoint(x: CGFloat(i) * step, y: mid + wobble * value * height)
            if i == 0 { path.move(to: point) } else { path.addLine(to: point) }
        }
        wave.path = path
        wave.isHidden = !AshaLevelMeter.shared.available
    }

    // MARK: Keys and clicks

    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 53: onClose?()                         // Esc
        case 49: onToggle?()                        // Space
        case 123: shift(-0.1)                       // ←: words earlier
        case 124: shift(0.1)                        // →: words later
        default: super.keyDown(with: event)
        }
    }

    // ← and → move the words against the song; Asha keeps it for this song.
    private func shift(_ delta: Double) {
        guard lyrics?.synced == true else { NSSound.beep(); return }
        offset = ((offset - delta) * 10).rounded() / 10
        AshaLyricsStore.setOffset(offset, for: name)
        offsetLabel.stringValue = offset == 0 ? ashaText("Words in time with the song") : String(format: ashaText("Words moved by %@ s"), String(format: "%+.1f", -offset))
        offsetLabel.alphaValue = 1
        offsetHide?.cancel()
        let hide = DispatchWorkItem { [weak self] in
            NSAnimationContext.runAnimationGroup { _ in self?.offsetLabel.animator().alphaValue = 0 }
        }
        offsetHide = hide
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.6, execute: hide)
    }

    // Words without timings scroll by hand.
    override func scrollWheel(with event: NSEvent) {
        guard let lyrics, !lyrics.synced else { return }
        scroll = min(Double(max(0, lyrics.lines.count - 1)), max(0, scroll - Double(event.scrollingDeltaY) / 30))
    }

    // A click on a line plays the song from there.
    override func mouseUp(with event: NSEvent) {
        guard let lyrics, lyrics.synced else { return }
        let point = convert(event.locationInWindow, from: nil)
        if let index = lineLayers.firstIndex(where: { !$0.isHidden && $0.frame.contains(point) }) {
            onSeek?(max(0, lyrics.lines[index].time - offset))
            scroll = Double(index)
        }
    }
}
