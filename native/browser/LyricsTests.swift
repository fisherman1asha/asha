import AppKit

// Run: sed "/^final class AshaLyricsStore/,$d" AshaLyrics.swift > /tmp/m.swift; swiftc -parse-as-library LyricsTests.swift /tmp/m.swift -o /tmp/lyrics && /tmp/lyrics
@main struct LyricsTests {
    static func main() {
        let lrc = "[ar:Someone]\n[00:01.50] First line\n[00:04.00][01:00.00] Twice (echo)\n[00:08.00]\n[00:12.00] <00:12.00> one <00:12.50> two\n"
        let lyrics = AshaLyrics.parse(lrc: lrc)
        precondition(lyrics.synced && lyrics.lines.count == 5, "\(lyrics.lines)")
        precondition(lyrics.lines[1].main == "Twice" && lyrics.lines[1].backing == "echo")
        precondition(lyrics.lines[2].text.isEmpty)
        precondition(lyrics.lines[3].words.map(\.text) == [" one ", " two"] && lyrics.lines[3].text == "one two", "\(lyrics.lines[3])")
        precondition(lyrics.lines[4].time == 60)
        precondition(lyrics.index(at: 1) == nil && lyrics.index(at: 1.5) == 0 && lyrics.index(at: 9) == 2 && lyrics.index(at: 99) == 4)
        precondition(AshaLyrics.Line.split("(ooh ooh)").main == "ooh ooh")

        func check(_ title: String, _ artist: String, _ expected: (String, String)) {
            let got = AshaLyricsQuery.clean(title: title, artist: artist)
            precondition(got.artist == expected.0 && got.track == expected.1, "\(title) / \(artist) → \(got)")
        }
        check("Rick Astley - Never Gonna Give You Up (Official Music Video)", "Rick Astley", ("Rick Astley", "Never Gonna Give You Up"))
        check("Blinding Lights", "The Weeknd - Topic", ("The Weeknd", "Blinding Lights"))
        check("Stay [Lyrics]", "The Kid LAROI, Justin Bieber", ("The Kid LAROI", "Stay"))
        check("Song Name (Remix)", "DJ", ("DJ", "Song Name (Remix)"))
        check("Daft Punk - Get Lucky ft. Pharrell Williams (Official Audio)", "DaftPunkVEVO", ("Daft Punk", "Get Lucky"))
        check("Numb - Linkin Park", "Linkin Park", ("Linkin Park", "Numb"))
        // Uploads named by whoever, against records like the ones LRCLIB has.
        func record(_ id: Int, _ track: String, _ artist: String, _ length: Double, _ first: Double = 10) -> [String: Any] {
            ["id": NSNumber(value: id), "trackName": track, "artistName": artist, "duration": NSNumber(value: length), "instrumental": NSNumber(value: false),
             "syncedLyrics": "[00:\(String(format: "%05.2f", first))] some words here \(id / 100)\n[00:40.00] and the rest"]
        }
        let pop = [record(1, "Syko", "#BrooklynBloodPop!", 146), record(2, "Slowed & Reverb Edit", "#BrooklynBloodPop!", 195, 13), record(3, "#BrooklynBloodPop!", "SyKo", 146), record(4, "#BrooklynBloodPop!", "SyKo", 180, 12),
                   record(5, "#BrooklynBloodPop!", "SyKo", 223, 15), record(6, "Brooklynbloodpop", "Syko", 194.8, 13), record(7, "brooklynbloodpop", "syko", 153), record(8, "BrooklynBloodPop", "Syko", 189.1, 12.5), record(9, "#BrooklynBloodPop!", "SyKo", 119, 8)]
        for (title, artist) in [("BrooklynBloodPop (mega slowed)", "some uploader"), ("#BROOKLYNBLOODPOP! (@ssyyko insta}", "x"), ("mega slowed", "BrooklynBloodPop"), ("syko - brooklynbloodpop! // ultra slowed + reverb", "vibes")] {
            print(title, "|", AshaLyricsMatch.searches(title: title, artist: artist))
            for length in [146.0, 210, 260] {
                let found = AshaLyricsMatch.rank(pop, title: title, artist: artist, duration: length)
                print("  ", length, found.map { "\($0.id) \(String(format: "%.2f", $0.score)) ×\(String(format: "%.2f", $0.ratio)) \($0.lyrics.synced)" })
                precondition(!found.isEmpty)
            }
        }
        let slowed = AshaLyricsMatch.rank(pop, title: "BrooklynBloodPop (mega slowed)", artist: "some uploader", duration: 292)[0]
        precondition(slowed.id == 1 || slowed.id == 3); precondition(abs(slowed.ratio - 2) < 0.01 && abs(slowed.lyrics.lines[0].time - 20) < 0.01)
        // A common name by an unknown uploader is nobody's in particular.
        let stay = [record(1, "Stay", "Rihanna", 240), record(2, "Stay", "The Kid LAROI", 141), record(3, "Stay", "Zedd", 210), record(4, "Stay", "Zedd", 211)]
        precondition(AshaLyricsMatch.rank(stay, title: "stay (slowed)", artist: "uploader", duration: 160).isEmpty)
        precondition(AshaLyricsMatch.rank(stay, title: "Zedd - Stay (slowed + reverb)", artist: "uploader", duration: 250).first?.id == 3)
        precondition(AshaLyricsMatch.rank(stay, title: "Stay", artist: "Rihanna", duration: 241).first?.ratio == 1)
        precondition(AshaLyrics.parse(lrc: lyrics.lrc) == lyrics, "\(AshaLyrics.parse(lrc: lyrics.lrc).lines)")
        let ear = AshaLyrics.heard([.init(time: 1, text: "one"), .init(time: 1.4, text: "two"), .init(time: 4, text: "three")])
        precondition(ear.lines.map(\.text) == ["one two", "three"] && AshaLyrics.parse(lrc: ear.lrc).lines.map(\.text) == ["one two", "three"])
        print("LyricsTests passed")
    }
}
