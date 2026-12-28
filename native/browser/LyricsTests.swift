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
        print("LyricsTests passed")
    }
}
