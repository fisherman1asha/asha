import AppKit
import AVFoundation
import CoreImage

// Finds the clips for a song and plays them behind its words. Clips come from the person's own folder,
// or from Pexels by the mood they typed; what is downloaded stays in the caches, so a cut is instant.
final class AshaVibeLibrary {
    static let shared = AshaVibeLibrary()
    private static let account = "pexels", bannedKey = "asha-vibe-banned", moodsKey = "asha-vibe-moods-2", lightsKey = "asha-vibe-lights", lastKey = "asha-vibe-last-mood"
    private let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 20
        configuration.httpCookieStorage = nil
        return URLSession(configuration: configuration)
    }()
    private var found: [String: [AshaVibe.Clip]] = [:], picked: [String: [AshaVibe.Clip]] = [:]

    enum Trouble { case key, limit, network, nothing }

    var key: String {
        get { AshaAPIKeychain.read(Self.account) ?? "" }
        set { AshaAPIKeychain.write(Self.account, newValue.trimmingCharacters(in: .whitespacesAndNewlines)); found = [:] }
    }
    var banned: Set<String> { Set(UserDefaults.standard.stringArray(forKey: Self.bannedKey) ?? []) }
    func ban(_ id: String) { UserDefaults.standard.set(Array(banned.union([id])).suffix(2000).map { $0 }, forKey: Self.bannedKey) }

    // A song keeps its mood; a new one takes the last.
    func mood(for song: String) -> String {
        (UserDefaults.standard.dictionary(forKey: Self.moodsKey) as? [String: String])?[song] ?? UserDefaults.standard.string(forKey: Self.lastKey) ?? ""
    }
    func hasMood(_ song: String) -> Bool { !((UserDefaults.standard.dictionary(forKey: Self.moodsKey) as? [String: String])?[song] ?? "").isEmpty }
    func setMood(_ mood: String, for song: String) {
        var all = UserDefaults.standard.dictionary(forKey: Self.moodsKey) as? [String: String] ?? [:]
        all[song] = mood
        picked[mood] = nil
        UserDefaults.standard.set(all, forKey: Self.moodsKey)
        UserDefaults.standard.set(mood, forKey: Self.lastKey)
    }

    // The pigeon looks at the song and says what to film. Asked once for a song; what he said is kept and can be changed with M.
    private var asking: [String: [(String?) -> Void]] = [:], models: [String: AshaQuietModel] = [:]
    func imagine(_ song: String, words: String, signs: String, done: @escaping (String?) -> Void) {
        if asking[song] != nil { asking[song]?.append(done); return }
        asking[song] = [done]
        func finish(_ mood: String?, _ light: AshaVibe.Light = .dark) {
            // The person may have typed their own meanwhile.
            if let mood, !hasMood(song) { setMood(mood, for: song); setLight(light, for: song) }
            models[song] = nil
            (asking.removeValue(forKey: song) ?? []).forEach { $0(hasMood(song) ? self.mood(for: song) : nil) }
        }
        AshaQuietModel.backend { backend in
            guard let backend else { finish(nil); return }
            let text = "Song: " + String(song.prefix(200)) + (words.isEmpty ? "" : "\n\nWords:\n" + String(words.prefix(1500))) + (signs.isEmpty ? "" : "\n\n" + String(signs.prefix(2200)))
            self.models[song] = AshaQuietModel(text, instructions: AshaVibe.instructions, backend: backend, patience: 40) { result in
                guard case let .success(answer) = result else { finish(nil); return }
                guard let seen = AshaVibe.reading(answer) else { finish(nil); return }
                finish(seen.mood, seen.light)
            }
        }
    }

    private var folder: URL {
        let url = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("AshaVibes", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    // The light of a song's chorus, as the pigeon saw it.
    func light(for song: String) -> AshaVibe.Light {
        (UserDefaults.standard.dictionary(forKey: Self.lightsKey) as? [String: String])?[song].flatMap(AshaVibe.Light.init) ?? .dark
    }
    private func setLight(_ light: AshaVibe.Light, for song: String) {
        var all = UserDefaults.standard.dictionary(forKey: Self.lightsKey) as? [String: String] ?? [:]
        all[song] = light.rawValue
        UserDefaults.standard.set(all, forKey: Self.lightsKey)
    }

    // Clips come one by one as they arrive; done says what went wrong, if nothing came.
    func load(mood: String, each: @escaping (AshaVibe.Clip) -> Void, done: @escaping (Trouble?) -> Void) {
        let scenes = AshaVibe.scenes(mood), moods = scenes.map(\.mood), key = key
        guard !moods.isEmpty else { done(.nothing); return }
        guard !key.isEmpty else { done(.key); return }
        let banned = banned, group = DispatchGroup()
        // The cover arrives a moment after the song and starts the scene over: the same clips then, not twelve new ones.
        if let again = picked[mood]?.filter({ !banned.contains($0.id) }), !again.isEmpty { fetch(again, each: each, done: done); return }
        var lists = [[AshaVibe.Clip]](repeating: [], count: moods.count), trouble: Trouble?
        for (i, mood) in moods.enumerated() {
            if let known = found[mood] { lists[i] = known.filter { !banned.contains($0.id) }; continue }
            guard let url = AshaVibe.search(mood) else { continue }
            var request = URLRequest(url: url)
            request.setValue(key, forHTTPHeaderField: "Authorization")
            group.enter()
            session.dataTask(with: request) { data, response, _ in
                let code = (response as? HTTPURLResponse)?.statusCode ?? 0
                DispatchQueue.main.async {
                    switch code {
                    case 200: lists[i] = AshaVibe.clips(from: data ?? Data(), without: banned); self.found[mood] = lists[i]
                    case 401, 403: trouble = .key
                    case 429: trouble = .limit
                    default: trouble = .network
                    }
                    group.leave()
                }
            }.resume()
        }
        group.notify(queue: .main) {
            // A few of each, and not the same first ones every time.
            let chosen = AshaVibe.woven(zip(lists, scenes).map { list, scene in list.shuffled().map { var clip = $0; clip.loud = scene.loud; return clip } }, limit: 14)
            guard !chosen.isEmpty else { done(trouble ?? .nothing); return }
            self.picked[mood] = chosen
            self.fetch(chosen, each: each, done: done)
        }
    }

    private func fetch(_ clips: [AshaVibe.Clip], each: @escaping (AshaVibe.Clip) -> Void, done: @escaping (Trouble?) -> Void) {
        var left = clips, came = 0
        func next() {
            guard !left.isEmpty else { return }
            let clip = left.removeFirst(), place = folder.appendingPathComponent(clip.id + ".mp4")
            func ready() { came += 1; var own = clip; own.file = place; each(own) }
            if FileManager.default.fileExists(atPath: place.path) { ready(); DispatchQueue.main.async { step() }; return }
            session.downloadTask(with: clip.file) { file, response, _ in
                let good = (response as? HTTPURLResponse)?.statusCode == 200 && file.map { (try? FileManager.default.moveItem(at: $0, to: place)) != nil } == true
                DispatchQueue.main.async { if good { ready() }; step() }
            }.resume()
        }
        var finished = 0
        func step() { finished += 1; if finished == clips.count { done(came == 0 ? .network : nil); tidy() } else { next() } }
        // Two at a time: the first are here soon, and the page still has a network.
        next(); next()
    }

    // The sixty used last are plenty.
    private func tidy() {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        func date(_ url: URL) -> Date { (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast }
        for old in files.sorted(by: { date($0) > date($1) }).dropFirst(60) { try? FileManager.default.removeItem(at: old) }
    }

    // The mood of a song, and the key when there is none yet.
    func ask(song: String, on window: NSWindow?, then: @escaping () -> Void) {
        guard let window else { return }
        let alert = NSAlert()
        alert.messageText = ashaText("What does this song look like?")
        alert.informativeText = ashaText("Scenes with commas; those after | are for the chorus: empty platform dawn | girl running, sea sunrise. Clear the field and the pigeon thinks again.")
        let mood = NSTextField(frame: NSRect(x: 0, y: 34, width: 380, height: 24))
        mood.stringValue = self.mood(for: song)
        mood.placeholderString = ashaText("empty platform dawn | girl running, sea sunrise")
        let secret = NSSecureTextField(frame: NSRect(x: 0, y: 2, width: 380, height: 24))
        secret.placeholderString = key.isEmpty ? ashaText("Your Pexels key") : ashaText("Pexels key is saved. Another one goes here.")
        let box = NSView(frame: NSRect(x: 0, y: 0, width: 380, height: 60))
        box.addSubview(mood); box.addSubview(secret)
        alert.accessoryView = box
        alert.addButton(withTitle: ashaText("Show"))
        alert.addButton(withTitle: ashaText("Cancel"))
        alert.addButton(withTitle: ashaText("Get a Key"))
        alert.window.initialFirstResponder = mood
        mood.nextKeyView = secret
        alert.beginSheetModal(for: window) { answer in
            if answer == .alertThirdButtonReturn { NSWorkspace.shared.open(URL(string: "https://www.pexels.com/api/")!); return }
            guard answer == .alertFirstButtonReturn else { return }
            if !secret.stringValue.isEmpty { self.key = secret.stringValue }
            self.setMood(mood.stringValue.trimmingCharacters(in: .whitespaces), for: song)
            then()
        }
    }
}

// Three players take turns: one is seen, the others wait at their first frame, so a cut falls on the beat.
final class AshaVibePlayer {
    let layer = CALayer()
    private final class Deck {
        let player = AVPlayer(), layer: AVPlayerLayer
        var clip: AshaVibe.Clip?, ready = false, ticket = UUID()
        init() {
            layer = AVPlayerLayer(player: player)
            layer.videoGravity = .resizeAspectFill
            layer.opacity = 0
            player.isMuted = true
            player.volume = 0
            player.allowsExternalPlayback = false
            player.preventsDisplaySleepDuringVideoPlayback = false
            player.automaticallyWaitsToMinimizeStalling = false
        }
    }
    private let decks = (0..<3).map { _ in Deck() }
    private(set) var clips: [AshaVibe.Clip] = []
    private var order: [AshaVibe.Clip] = [], seen: Int?, playing = true, rate: Float = 0.7, night = true, light = AshaVibe.Light.dark
    private var ended: NSObjectProtocol?
    var current: AshaVibe.Clip? { seen.flatMap { decks[$0].clip } }
    var onChange: ((AshaVibe.Clip) -> Void)?

    init() {
        layer.masksToBounds = true
        for deck in decks { layer.addSublayer(deck.layer) }
        // A clip that runs out starts again; the cut comes from the music.
        ended = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: nil, queue: .main) { [weak self] note in
            guard let self, let deck = self.decks.first(where: { $0.player.currentItem === note.object as AnyObject? }) else { return }
            deck.player.seek(to: .zero)
            if self.playing { deck.player.rate = self.rate }
        }
    }
    deinit { if let ended { NotificationCenter.default.removeObserver(ended) } }

    func layout(_ frame: CGRect) { layer.frame = frame; for deck in decks { deck.layer.frame = CGRect(origin: .zero, size: frame.size) } }

    func clear() {
        clips = []; order = []; seen = nil
        for deck in decks { deck.ticket = UUID(); deck.player.pause(); deck.player.replaceCurrentItem(with: nil); deck.clip = nil; deck.ready = false; deck.layer.opacity = 0 }
    }
    func setGrade(night: Bool, light: AshaVibe.Light) { self.night = night; self.light = light }

    func add(_ clip: AshaVibe.Clip) {
        guard !clips.contains(clip) else { return }
        clips.append(clip)
        order.append(clip)
        prepare()
    }
    func drop(_ id: String) {
        clips.removeAll { $0.id == id }
        order.removeAll { $0.id == id }
        for (i, deck) in decks.enumerated() where deck.clip?.id == id && i != seen { deck.ticket = UUID(); deck.clip = nil; deck.ready = false }
        prepare()
    }

    private func prepare() {
        for (i, deck) in decks.enumerated() where i != seen && deck.clip == nil {
            if order.isEmpty { order = clips.filter { clip in !decks.contains { $0.clip?.id == clip.id } }.shuffled() }
            guard !order.isEmpty else { return }
            // One waits for the quiet and one for the loud, so either way there is what to cut to.
            let waiting = decks.enumerated().filter { $0.offset != seen }.compactMap { $0.element.clip?.loud }
            var next = order.firstIndex { clip in clip.loud.map { !waiting.contains($0) } ?? true }
            if next == nil, let spare = clips.filter({ clip in clip.loud.map { !waiting.contains($0) } ?? true && !decks.contains { $0.clip?.id == clip.id } }).randomElement() { order.append(spare); next = order.count - 1 }
            load(order.remove(at: next ?? 0), on: i)
        }
    }

    private func load(_ clip: AshaVibe.Clip, on index: Int) {
        let deck = decks[index], ticket = UUID(), night = night, light = light
        deck.ticket = ticket; deck.clip = clip; deck.ready = false
        let asset = AVURLAsset(url: clip.file)
        Task { @MainActor [weak self] in
            // Clips from everywhere take on one colour, so they look like one night.
            let look = try? await AVVideoComposition.videoComposition(with: asset) { request in
                var image = request.sourceImage
                let colour: (Double, Double, Double)
                switch light {
                case .dark: colour = night ? (0.32, 1.16, -0.12) : (0.72, 1.08, -0.06)
                case .warm:
                    colour = night ? (0.62, 1.1, -0.07) : (0.85, 1.06, -0.04)
                    image = image.applyingFilter("CITemperatureAndTint", parameters: ["inputNeutral": CIVector(x: 6500, y: 0), "inputTargetNeutral": CIVector(x: 5200, y: 0)])
                case .bright: colour = night ? (0.7, 1.06, -0.04) : (0.9, 1.04, -0.02)
                }
                image = image.applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: colour.0, kCIInputContrastKey: colour.1, kCIInputBrightnessKey: colour.2])
                request.finish(with: image.cropped(to: request.sourceImage.extent), context: nil)
            }
            let length = (try? await asset.load(.duration))?.seconds ?? 0
            guard let self, deck.ticket == ticket else { return }
            guard length > 1 else { self.clips.removeAll { $0.id == clip.id }; deck.clip = nil; self.prepare(); return }
            let item = AVPlayerItem(asset: asset)
            item.videoComposition = look
            deck.player.replaceCurrentItem(with: item)
            // Not from the very start: the camera is already moving there.
            let from = Double.random(in: 0...max(0, min(length * 0.5, length - 4)))
            deck.player.seek(to: CMTime(seconds: from, preferredTimescale: 600), toleranceBefore: CMTime(seconds: 0.5, preferredTimescale: 600), toleranceAfter: CMTime(seconds: 0.5, preferredTimescale: 600)) { [weak self] _ in
                DispatchQueue.main.async {
                    guard let self, deck.ticket == ticket else { return }
                    deck.ready = true
                    if self.seen == nil, self.clips.count < 3 || clip.loud != true { self.cut(open: false) }
                }
            }
        }
    }

    // False when no next clip is ready yet: then the present one stays till a later beat.
    @discardableResult
    func cut(open: Bool? = nil) -> Bool {
        let set = decks.indices.filter { $0 != seen && decks[$0].ready && decks[$0].layer.isReadyForDisplay }
        guard let next = set.first(where: { open == nil || decks[$0].clip?.loud == open }) ?? set.first ?? (seen == nil ? decks.indices.first { decks[$0].ready } : nil) else { return false }
        let old = seen
        seen = next
        CATransaction.begin(); CATransaction.setDisableActions(true)
        decks[next].layer.opacity = 1
        if let old { decks[old].layer.opacity = 0 }
        CATransaction.commit()
        if playing { decks[next].player.rate = rate }
        if let old {
            decks[old].player.pause()
            decks[old].clip = nil
            decks[old].ready = false
        }
        if let clip = decks[next].clip { onChange?(clip) }
        prepare()
        return true
    }

    // Slow in the quiet parts, as things are remembered; at their own speed when the song opens up.
    func run(_ playing: Bool, open: Bool) {
        let next: Float = open ? 1 : 0.6
        guard playing != self.playing || next != rate else { return }
        self.playing = playing
        rate = next
        guard let seen else { return }
        if playing { decks[seen].player.rate = rate } else { decks[seen].player.pause() }
    }
}
