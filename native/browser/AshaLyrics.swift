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

    func stretched(by ratio: Double) -> AshaLyrics {
        var out = self
        for i in out.lines.indices {
            out.lines[i].time *= ratio
            for j in out.lines[i].words.indices { out.lines[i].words[j].time *= ratio }
        }
        return out
    }

    // Back to a file, word times included.
    var lrc: String {
        func stamp(_ time: Double) -> String {
            let hundredths = Int((max(0, time) * 100).rounded())
            return String(format: "%02d:%02d.%02d", hundredths / 6000, hundredths / 100 % 60, hundredths % 100)
        }
        var out = ""
        for line in lines {
            out += "[\(stamp(line.time))]"
            if line.words.isEmpty { out += line.text }
            for word in line.words { out += "<\(stamp(word.time))>\(word.text)" }
            out += "\n"
        }
        return out
    }

    // Enough of the words to tell two texts apart.
    var start: String { String(lines.map(\.text).joined(separator: " ").prefix(300)) }

    // Words as they were heard, put into lines at the pauses.
    static func heard(_ words: [Word]) -> AshaLyrics {
        var lines: [Line] = [], current: [Word] = []
        func close() {
            guard let first = current.first else { return }
            lines.append(Line(time: first.time, text: current.map(\.text).joined().trimmingCharacters(in: .whitespaces), words: current))
            current = []
        }
        for word in words.sorted(by: { $0.time < $1.time }) {
            if let last = current.last, word.time - last.time > 1.6 || current.count >= 9 || (current.count >= 5 && word.time - last.time > 0.8) { close() }
            current.append(Word(time: word.time, text: word.text.trimmingCharacters(in: .whitespaces) + " "))
        }
        close()
        return AshaLyrics(lines: lines, synced: !lines.isEmpty)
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

// Titles are written by whoever uploads: "BrooklynBloodPop (mega slowed)",
// "#SONG! (@someone insta}". This finds the song under all that, and fits the
// words of the original to a slowed or sped up copy.
enum AshaLyricsMatch {
    // About how long a second of the original lasts in this version; nil when the title names none.
    static func stretch(_ text: String) -> Double? {
        let text = text.lowercased()
        func has(_ words: [String]) -> Bool { words.contains { text.contains($0) } }
        if has(["sped up", "speed up", "spedup", "sped-up", "speedup", "speed-up", "nightcore", "ускорен"]) { return 0.8 }
        if has(["slowed", "slow version", "daycore", "замедлен"]) {
            return has(["mega", "ultra", "super", "extra", "hyper", "очень"]) ? 1.35 : 1.18
        }
        return nil
    }

    private static let versionWords = ["mega slowed", "ultra slowed", "super slowed", "extra slowed", "hyper slowed", "perfectly slowed", "slowed down", "slowed", "slow version",
                                       "sped-up", "sped up", "spedup", "speed-up", "speed up", "speedup", "nightcore", "daycore", "reverbed", "reverb", "bass boosted", "8d audio",
                                       "official music video", "official video", "official audio", "music video", "lyrics", "tiktok version", "full version"]
    private static let kinds = ["remix", "cover", "acoustic", "instrumental", "karaoke", "mashup", "ремикс", "кавер", "минус", "караоке"]

    static func kind(_ text: String) -> Set<String> {
        let text = text.lowercased()
        return Set(kinds.filter { text.contains($0) })
    }

    // The name alone, in small letters: no brackets, handles, versions or signs.
    static func core(_ text: String) -> String {
        let plain = text.lowercased()
        var outside = "", depth = 0
        for character in plain {
            if "([{【「".contains(character) { depth += 1; outside.append(" "); continue }
            // Uploaders close brackets with whatever is near.
            if ")]}】」".contains(character) { depth = max(0, depth - 1); continue }
            if depth == 0 { outside.append(character) }
        }
        let bare = words(outside)
        return bare.isEmpty ? words(plain) : bare
    }

    private static func words(_ text: String) -> String {
        var text = text.split(whereSeparator: \.isWhitespace).filter { !$0.hasPrefix("@") }.joined(separator: " ")
        for marker in [" feat. ", " ft. ", " feat ", " ft ", " prod. ", " prod by "] { if let range = text.range(of: marker) { text = String(text[..<range.lowerBound]) } }
        for word in versionWords { text = text.replacingOccurrences(of: word, with: " ") }
        // An apostrophe joins; every other sign parts the words.
        text = text.replacingOccurrences(of: "'", with: "").replacingOccurrences(of: "’", with: "")
        return String(text.map { $0.isLetter || $0.isNumber ? $0 : " " }).split(separator: " ").joined(separator: " ")
    }

    // For comparing: letters and digits, each repeat once, so "ssyyko" is "syko".
    static func squash(_ text: String) -> String {
        var out = ""
        for character in text.lowercased().folding(options: .diacriticInsensitive, locale: nil) where character.isLetter || character.isNumber {
            if out.last != character { out.append(character) }
        }
        return out
    }

    static func likeness(_ a: String, _ b: String) -> Double {
        let a = squash(a), b = squash(b)
        guard !a.isEmpty, !b.isEmpty else { return 0 }
        if a == b { return 1 }
        func pairs(_ text: String) -> [String: Int] {
            let letters = Array(text)
            var out: [String: Int] = [:]
            for i in 0..<max(0, letters.count - 1) { out[String(letters[i...i + 1]), default: 0] += 1 }
            return out
        }
        let first = pairs(a), second = pairs(b)
        var total = 0, shared = 0
        for (pair, count) in first { total += count; shared += min(count, second[pair] ?? 0) }
        for count in second.values { total += count }
        return total > 0 ? Double(2 * shared) / Double(total) : 0
    }

    // What to ask for, most exact first.
    static func searches(title: String, artist: String) -> [String] {
        let clean = AshaLyricsQuery.clean(title: title, artist: artist)
        let track = core(clean.track), name = core(clean.artist)
        var seen = Set<String>()
        return [(name + " " + track).trimmingCharacters(in: .whitespaces), track, core(title), name]
            .filter { squash($0).count > 1 && seen.insert(squash($0)).inserted }
    }

    struct Found: Equatable {
        var id = 0
        var lyrics: AshaLyrics
        var score = 0.0
        var ratio = 1.0             // how much the words were stretched
        var retimed: Bool { abs(ratio - 1) > 0.001 }
    }

    // Best first; only records that are this song by every sign there is.
    static func rank(_ records: [[String: Any]], title: String, artist: String, duration: Double) -> [Found] {
        struct Record { var id: Int, track: String, artist: String, length: Double, synced: String, plain: String, instrumental: Bool, version: Double?, kind: Set<String>, likeness: Double, known: Bool }
        let clean = AshaLyricsQuery.clean(title: title, artist: artist)
        let wanted = [core(clean.track), core(title), core(clean.artist)].filter { squash($0).count > 1 }
        let everything = squash(title + " " + artist)
        let version = stretch(title + " " + artist), kind = kind(title)
        func said(_ name: String) -> Bool {
            let short = squash(name)
            return short.count > 2 && everything.contains(short) || likeness(name, clean.artist) >= 0.8
        }
        var seen = Set<Int>()
        let close: [Record] = records.compactMap { (raw: [String: Any]) -> Record? in
            let id = (raw["id"] as? NSNumber)?.intValue ?? 0
            guard seen.insert(id).inserted else { return nil }
            var track: String = raw["trackName"] as? String ?? ""
            var by: String = raw["artistName"] as? String ?? ""
            func fit(_ name: String) -> Double {
                let name = core(name)
                // The last one is the artist's field: some sites have the song there.
                var best = 0.0
                for (i, want) in wanted.enumerated() {
                    let alike = Self.likeness(want, name)
                    best = max(best, i > 0 && i == wanted.count - 1 ? alike * 0.95 : alike)
                }
                return best
            }
            // Swapped in the database too, sometimes.
            if fit(by) > fit(track), Self.likeness(core(by), core(clean.track)) > 0.9 { swap(&track, &by) }
            let likeness = fit(track)
            guard likeness >= 0.75 else { return nil }
            let length = (raw["duration"] as? NSNumber)?.doubleValue ?? 0
            let synced = raw["syncedLyrics"] as? String ?? "", plain = raw["plainLyrics"] as? String ?? ""
            let instrumental = (raw["instrumental"] as? NSNumber)?.boolValue ?? false
            let album = raw["albumName"] as? String ?? ""
            return Record(id: id, track: track, artist: by, length: length, synced: synced, plain: plain, instrumental: instrumental,
                          version: stretch("\(track) \(by) \(album)"), kind: Self.kind(track), likeness: likeness, known: said(core(by)))
        }
        // An uploader's name isn't the artist's. If nearly every record of a rare
        // enough name is by one artist, it's that song.
        let exact = close.filter { $0.likeness >= 0.9 }
        let artists = Dictionary(grouping: exact) { squash(core($0.artist)) }
        let owner = artists.max { $0.value.count < $1.value.count }
        var agreed: String?
        if let owner, owner.value.count >= 3, owner.value.count * 10 >= exact.count * 6, squash(core(owner.value[0].track)).count >= 8 { agreed = owner.key }
        // The original's length is the one most records have.
        func support(_ record: Record) -> Double {
            let plain = close.filter { $0.version == nil && $0.length > 0 }
            let near = plain.filter { abs($0.length - record.length) <= 2 }
            return plain.isEmpty ? 0 : Double(near.count) / Double(plain.count)
        }
        var found: [Found] = []
        for record in close {
            let same = squash(core(record.artist)) == agreed
            let off = duration > 0 && record.length > 0 ? abs(duration - record.length) : 0
            guard record.known || same || (off <= 2 && duration > 0 && record.likeness >= 0.95 && squash(record.track).count >= 8) else { continue }
            var score = record.likeness
            if record.known { score += 0.6 } else if same { score += 0.45 }
            if kind != record.kind { score -= 0.4 }
            var lyrics: AshaLyrics, ratio = 1.0
            if record.instrumental {
                guard off <= 8 else { continue }
                lyrics = AshaLyrics(instrumental: true)
            } else if !record.synced.isEmpty {
                let parsed = AshaLyrics.parse(lrc: record.synced)
                guard !parsed.lines.isEmpty else { continue }
                lyrics = parsed
                let stretched = record.length > 0 && duration > 0 ? duration / record.length : 1
                if off <= 8 {
                    score += 1.1 - off * 0.05
                } else if let version, record.version == nil, version > 1 ? stretched > 1.03 && stretched < 2.2 : stretched > 0.45 && stretched < 0.97 {
                    ratio = stretched
                    lyrics = parsed.stretched(by: ratio)
                    score += 0.6 + 0.4 * support(record)
                } else {
                    // Another cut of the song: the words are right, their times aren't.
                    lyrics = .plain(parsed.lines.map(\.text).joined(separator: "\n"))
                    score += 0.1
                }
            } else if !record.plain.isEmpty {
                lyrics = .plain(record.plain)
                score += 0.05
            } else { continue }
            found.append(Found(id: record.id, lyrics: lyrics, score: score, ratio: ratio))
        }
        // The same words with the same times are one answer.
        var kept: [Found] = []
        func opening(_ lyrics: AshaLyrics) -> Double { lyrics.lines.first { !$0.text.isEmpty }?.time ?? 0 }
        let sorted = found.sorted { (a: Found, b: Found) -> Bool in a.score != b.score ? a.score > b.score : a.id < b.id }
        for next in sorted {
            let twin = kept.contains { (other: Found) -> Bool in
                guard other.lyrics.synced == next.lyrics.synced, other.lyrics.instrumental == next.lyrics.instrumental else { return false }
                guard abs(opening(other.lyrics) - opening(next.lyrics)) < 0.7 else { return false }
                return likeness(other.lyrics.start, next.lyrics.start) > 0.85
            }
            if !twin { kept.append(next) }
        }
        return Array(kept.prefix(6))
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

    struct Result {
        var lyrics: AshaLyrics?
        var ratio = 1.0
        var heard = false           // written down by ear, not found
    }

    // What the search gave for a song, for going to the next when the first is wrong.
    private var answers: (name: String, found: [AshaLyricsMatch.Found], at: Int)?

    func load(title: String, artist: String, duration: Double, completion: @escaping (Result) -> Void) {
        let query = AshaLyricsQuery.clean(title: title, artist: artist)
        guard !query.track.isEmpty else { completion(Result()); return }
        let name = Self.fileName(artist: query.artist, track: query.track)
        if let hit = cached(name) { completion(Result(lyrics: hit)); return }
        search(title: title, artist: artist, duration: duration) { [weak self] found in
            guard let self else { return }
            self.answers = (name, found, 0)
            if let first = found.first {
                self.save(first, name: name)
                completion(Result(lyrics: first.lyrics, ratio: first.ratio))
            } else if let text = try? String(contentsOf: self.heardFile(name), encoding: .utf8), case let lyrics = AshaLyrics.parse(lrc: text), !lyrics.lines.isEmpty {
                completion(Result(lyrics: lyrics, heard: true))
            } else { completion(Result()) }
        }
    }

    // Not this song: the next answer, or nil when there are no more.
    func another(title: String, artist: String, duration: Double, completion: @escaping (Result) -> Void) {
        let query = AshaLyricsQuery.clean(title: title, artist: artist)
        let name = Self.fileName(artist: query.artist, track: query.track)
        func step(_ found: [AshaLyricsMatch.Found], _ index: Int) {
            answers = (name, found, index)
            retire(name)
            guard found.indices.contains(index) else { completion(Result()); return }
            save(found[index], name: name)
            completion(Result(lyrics: found[index].lyrics, ratio: found[index].ratio))
        }
        if let answers, answers.name == name { step(answers.found, answers.at + 1); return }
        let shown = cached(name)
        search(title: title, artist: artist, duration: duration) { found in
            // The words on screen came from a file; the first that differs is next.
            step(found, found.firstIndex { AshaLyricsMatch.likeness($0.lyrics.start, shown?.start ?? "") < 0.85 } ?? found.count)
        }
    }

    // Asks one name after another until something fits well.
    private func search(title: String, artist: String, duration: Double, completion: @escaping ([AshaLyricsMatch.Found]) -> Void) {
        var left = AshaLyricsMatch.searches(title: title, artist: artist), records: [[String: Any]] = []
        func next() {
            guard !left.isEmpty else { completion(AshaLyricsMatch.rank(records, title: title, artist: artist, duration: duration)); return }
            var address = URLComponents(string: "https://lrclib.net/api/search")!
            address.queryItems = [URLQueryItem(name: "q", value: left.removeFirst())]
            fetchList(address.url!) { list in
                records += list
                let found = AshaLyricsMatch.rank(records, title: title, artist: artist, duration: duration)
                if let first = found.first, first.score >= 2 { completion(found) } else { next() }
            }
        }
        next()
    }

    private func save(_ found: AshaLyricsMatch.Found, name: String) {
        let synced = folder.appendingPathComponent(name + ".lrc"), plain = folder.appendingPathComponent(name + ".txt")
        if found.lyrics.instrumental { try? "[instrumental]\n".write(to: synced, atomically: true, encoding: .utf8) }
        else if found.lyrics.synced { try? found.lyrics.lrc.write(to: synced, atomically: true, encoding: .utf8) }
        else { try? found.lyrics.lines.map(\.text).joined(separator: "\n").write(to: plain, atomically: true, encoding: .utf8) }
    }

    // To the Trash, not gone: the file may have been put there by hand.
    private func retire(_ name: String) {
        for kind in [".lrc", ".txt"] {
            let file = folder.appendingPathComponent(name + kind)
            if FileManager.default.fileExists(atPath: file.path) { try? FileManager.default.trashItem(at: file, resultingItemURL: nil) }
        }
    }

    // Words Asha heard itself are kept apart, so real ones win once they appear.
    private func heardFile(_ name: String) -> URL { folder.appendingPathComponent(name + ".heard.lrc") }
    func saveHeard(_ lyrics: AshaLyrics, name: String) {
        guard !name.isEmpty, !lyrics.lines.isEmpty else { return }
        try? lyrics.lrc.write(to: heardFile(name), atomically: true, encoding: .utf8)
    }

    private func fetchList(_ url: URL, completion: @escaping ([[String: Any]]) -> Void) {
        session.dataTask(with: url) { data, response, _ in
            var list: [[String: Any]] = []
            if (response as? HTTPURLResponse)?.statusCode == 200, let data { list = (try? JSONSerialization.jsonObject(with: data) as? [[String: Any]]) ?? [] }
            DispatchQueue.main.async { completion(list) }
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
    private var rate = 48_000.0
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
        rate = AshaAudioTap.nominalRate(device) ?? 48_000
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
        AshaSongEar.shared.take(input, rate: rate, from: .meter)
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
    // For a wrong song, and for one nobody has written the words of.
    private let otherButton = NSButton(title: "", target: nil, action: nil)
    private let earButton = NSButton(title: "", target: nil, action: nil)
    private let languages = NSPopUpButton(frame: .zero, pullsDown: false)
    private var state = AshaMusicState()
    private var heard = false
    private static let byEarKey = "asha-lyrics-by-ear", earLanguageKey = "asha-lyrics-ear-language"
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
        for button in [otherButton, earButton] {
            button.bezelStyle = .rounded
            button.controlSize = .regular
            button.refusesFirstResponder = true
            button.target = self
        }
        otherButton.title = ashaText("Not This Song")
        otherButton.toolTip = ashaText("Look for other words. The present ones go to the Trash.")
        otherButton.action = #selector(showOther)
        earButton.action = #selector(toggleEar)
        earButton.toolTip = ashaText("Asha listens to the song and writes the words as it plays. It mishears some.")
        languages.refusesFirstResponder = true
        languages.target = self
        languages.action = #selector(changeLanguage)
        languages.toolTip = ashaText("The Song's Language")
        let tools = NSStackView(views: [languages, earButton, otherButton])
        tools.orientation = .horizontal
        tools.spacing = 8
        tools.translatesAutoresizingMaskIntoConstraints = false
        addSubview(tools)
        NSLayoutConstraint.activate([
            tools.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -14),
            tools.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -24)
        ])
        showTools(other: false, ear: false)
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
        stopEar()
        AshaLevelMeter.shared.stop()
    }

    func update(_ state: AshaMusicState, rate: Double) {
        anchor = (state.time, Date(), state.playing, rate)
        let key = state.title + "\u{1}" + state.artist
        // The words heard belong to the song before this one.
        if key != song { stopEar() }
        self.state = state
        duration = state.duration
        titleLabel.stringValue = [state.title, state.artist].filter { !$0.isEmpty }.joined(separator: " · ")
        guard key != song else { return }
        song = key
        lyrics = nil
        heard = false
        showTools(other: false, ear: false)
        build()
        guard !state.title.isEmpty else { show(ashaText("Play a song and its words show up here.")); return }
        show(ashaText("Looking for the words…"))
        let query = AshaLyricsQuery.clean(title: state.title, artist: state.artist)
        name = AshaLyricsStore.fileName(artist: query.artist, track: query.track)
        offset = AshaLyricsStore.offset(for: name)
        look(for: key, tries: 6)
    }

    // The length tells versions apart, and pages report it a moment after the title.
    private func look(for key: String, tries: Int) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
            guard let self, self.song == key, self.superview != nil else { return }
            if self.state.duration <= 0, tries > 0 { self.look(for: key, tries: tries - 1); return }
            AshaLyricsStore.shared.load(title: self.state.title, artist: self.state.artist, duration: self.state.duration) { [weak self] result in
                guard let self, self.song == key else { return }
                self.answer(result)
            }
        }
    }

    private func answer(_ result: AshaLyricsStore.Result) {
        heard = result.heard
        if let lyrics = result.lyrics, lyrics.instrumental {
            show(ashaText("No words: this one is instrumental."))
            showTools(other: true, ear: false)
            return
        }
        guard let found = result.lyrics, !found.lines.isEmpty else {
            show(String(format: ashaText("No words found for this song. You can add them as a .lrc or .txt file named “%@” in Lyrics in the Asha Folder."), name))
            offerEar()
            return
        }
        lyrics = found
        note.isHidden = true
        build()
        scroll = Double(found.index(at: now) ?? 0)
        if result.ratio != 1 { flash(String(format: ashaText("Words fitted to this version: ×%@"), String(format: "%.2f", result.ratio)), for: 3) }
        if heard { offerEar() } else { showTools(other: true, ear: false) }
    }

    private func showTools(other: Bool, ear: Bool) {
        otherButton.isHidden = !other
        earButton.isHidden = !ear
        languages.isHidden = !ear
        earButton.title = AshaSongEar.shared.running ? ashaText("Stop Listening") : ashaText("Write Down by Ear")
    }

    @objc private func showOther() {
        let key = song
        lyrics = nil
        build()
        show(ashaText("Looking for the words…"))
        showTools(other: false, ear: false)
        AshaLyricsStore.shared.another(title: state.title, artist: state.artist, duration: state.duration) { [weak self] result in
            guard let self, self.song == key else { return }
            self.answer(result)
        }
    }

    // MARK: By ear

    // Once asked for, it goes on by itself with every song that has no words.
    private func offerEar() {
        let choices = AshaVoice.choices(around: songLanguage())
        languages.removeAllItems()
        for locale in choices {
            let item = NSMenuItem(title: Locale.current.localizedString(forLanguageCode: locale.language.languageCode?.identifier ?? "en")?.capitalized ?? locale.identifier, action: nil, keyEquivalent: "")
            item.representedObject = locale.identifier
            languages.menu?.addItem(item)
        }
        languages.selectItem(at: 0)
        showTools(other: false, ear: true)
        if !choices.isEmpty, UserDefaults.standard.bool(forKey: Self.byEarKey) { startEar() }
    }

    // By the title's letters; for Latin ones, the language chosen last.
    private func songLanguage() -> Locale {
        let text = (state.title + state.artist).lowercased()
        var code = UserDefaults.standard.string(forKey: Self.earLanguageKey) ?? "en"
        if text.contains(where: { "іїєґ".contains($0) }) { code = "uk" }
        else if text.unicodeScalars.contains(where: { (0x0400...0x04FF).contains($0.value) }) { code = "ru" }
        return AshaVoice.supported(code) ?? Locale(identifier: "en_US")
    }

    @objc private func toggleEar() {
        let on = !AshaSongEar.shared.running
        UserDefaults.standard.set(on, forKey: Self.byEarKey)
        if on { startEar() } else { stopEar(); showTools(other: false, ear: true) }
    }

    @objc private func changeLanguage() {
        guard let id = languages.selectedItem?.representedObject as? String else { return }
        let code = String(id.prefix(2))
        if code != "ru", code != "uk" { UserDefaults.standard.set(code, forKey: Self.earLanguageKey) }
        guard AshaSongEar.shared.running else { return }
        // What was heard in the wrong language is no use.
        AshaSongEar.shared.stop()
        lyrics = nil
        build()
        startEar()
    }

    private func startEar() {
        guard let id = languages.selectedItem?.representedObject as? String else { return }
        let ear = AshaSongEar.shared, key = song
        ear.onWords = { [weak self] words in
            guard let self, self.song == key else { return }
            self.hear(words)
        }
        ear.onTrouble = { [weak self] trouble in
            guard let self, self.song == key else { return }
            if self.lyrics == nil {
                switch trouble {
                case .permission: self.show(ashaText("Speech recognition is off for Asha. Allow it in System Settings › Privacy & Security › Speech Recognition."))
                case .language: self.show(ashaText("Speech recognition isn't available for this language right now."))
                case .silence: self.show(ashaText("Asha can't hear this page. Allow it in System Settings → Privacy & Security → Screen & System Audio Recording."))
                }
            }
            self.showTools(other: false, ear: true)
        }
        AshaLevelMeter.shared.start(process: processID())
        let before = (lyrics?.lines ?? []).flatMap(\.words)
        ear.start(locale: Locale(identifier: id), stretch: AshaLyricsMatch.stretch(state.title + " " + state.artist) ?? 1,
                  hints: [AshaLyricsMatch.core(state.title)], heard: before) { [weak self] in
            guard let self else { return (0, false, 1) }
            return (self.now - self.offset, self.anchor.playing, self.anchor.rate)
        }
        if lyrics == nil { show(ashaText("Listening. Words appear here as they are sung.")) }
        showTools(other: false, ear: true)
    }

    private func stopEar() {
        guard AshaSongEar.shared.running else { return }
        AshaSongEar.shared.stop()
        let words = AshaSongEar.shared.words
        if words.count >= 6 { AshaLyricsStore.shared.saveHeard(.heard(words), name: name) }
    }

    // Lines change while they are still being heard; only those are redrawn.
    private func hear(_ words: [AshaLyrics.Word]) {
        let next = AshaLyrics.heard(words)
        guard !next.lines.isEmpty, next != lyrics else { return }
        let old = lyrics?.lines ?? []
        heard = true
        note.isHidden = true
        lyrics = next
        guard old.count == lineLayers.count, !old.isEmpty else { build(); return }
        while lineLayers.count > next.lines.count { lineLayers.removeLast().removeFromSuperlayer() }
        for i in next.lines.indices {
            if i >= lineLayers.count { addLine(next.lines[i]) }
            else if old[i].text != next.lines[i].text { lineLayers[i].setValue(false, forKey: "asha-plain") }
        }
        needsLayout = true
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
        for line in lyrics.lines { addLine(line) }
        needsLayout = true
    }

    private func addLine(_ line: AshaLyrics.Line) {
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
        flash(offset == 0 ? ashaText("Words in time with the song") : String(format: ashaText("Words moved by %@ s"), String(format: "%+.1f", -offset)), for: 1.6)
    }

    private func flash(_ text: String, for seconds: Double) {
        offsetLabel.stringValue = text
        offsetLabel.alphaValue = 1
        offsetHide?.cancel()
        let hide = DispatchWorkItem { [weak self] in
            NSAnimationContext.runAnimationGroup { _ in self?.offsetLabel.animator().alphaValue = 0 }
        }
        offsetHide = hide
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: hide)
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
