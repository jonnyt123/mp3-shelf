import Foundation

@main
struct LyricsParserTests {
    static func main() {
        func expect(_ condition: @autoclosure () -> Bool, _ label: String) {
            precondition(condition(), "Failed: \(label)")
            print("PASS: \(label)")
        }
        let lines = LyricsParser.parse("""
        [ar:Someone]
        [01:02.45]One lyric
        [00:10.5]Earlier lyric
        [01:02.450][01:03.00]Repeated lyric
        """)
        expect(lines.count == 4, "metadata headers skipped and multi-timestamp lyric kept")
        expect(lines.first?.text == "Earlier lyric", "lyrics sorted by timestamp")
        expect(abs((lines.first?.time ?? 0) - 10.5) < 0.001, "centisecond timestamp")
        expect(abs((lines.last?.time ?? 0) - 63) < 0.001, "later timestamp")
        let plain = LyricsParser.parse("First line\nSecond line")
        expect(plain.count == 2 && plain[0].time == nil, "plain text lyrics")
        let early = LyricsParser.parse("[00:01.25]First\n[00:03.00]Second\n[offset:+500]")
        expect(early.map(\.time) == [0.75, 2.5], "positive global offset advances every timestamp even when declared last")
        let late = LyricsParser.parse("\u{FEFF}[OFFSET:-250]\r\n[00:01.25]First\r\n[00:03.00]Second")
        expect(late.map(\.time) == [1.5, 3.25], "negative offset delays lyrics and accepts BOM and CRLF")
        let clamped = LyricsParser.parse("[offset:2000]\n[00:01.50]Second\n[00:00.50]First\n[00:01.50]Translation")
        expect(clamped.map(\.time) == [0, 0, 0], "advanced timestamps never seek before track start")
        expect(clamped.map(\.text) == ["First", "Second", "Translation"], "clamped timestamps preserve chronological and translation order")
        let ambiguous = LyricsParser.parse("[offset:500]\n[offset:-250]\n[00:03.00]Line")
        expect(ambiguous.first?.time == 3, "conflicting offsets leave original timing intact")
        let badOffset = LyricsParser.parse("[offset:999999999999999999999999]\n[00:03.00]Line")
        expect(badOffset.first?.time == 3, "overflowing offset is ignored")
        let repeated = LyricsParser.parse("[offset:500]\n[offset:500]\n[00:03.00]Line\nPlain lyric")
        expect(repeated.map(\.time) == [2.5, nil], "duplicate identical tags apply once and untimed lyrics stay untimed")
        let bracketed = LyricsParser.parse("[ar:Someone]\n[00:01.00][Chorus] We sing\n[00:02.00][Spoken]\n[unknown:metadata]")
        expect(bracketed.map(\.text) == ["[Chorus] We sing", "[Spoken]"], "timestamped bracketed lyrics are preserved without importing metadata")
        expect(bracketed.map(\.time) == [1, 2], "bracketed lyrics retain their timing")
        let literalTimes = LyricsParser.parse("[00:01.00][00:02.00]Meet me at [12:30]\nPlain [03:15] lyric")
        expect(literalTimes.map(\.text) == ["Meet me at [12:30]", "Meet me at [12:30]", "Plain [03:15] lyric"], "only leading timestamps are timing tags")
        expect(literalTimes.map(\.time) == [1, 2, nil], "inline bracketed times do not create timed occurrences")
        let sections = LyricsParser.parse("[Chorus]\n[ar:Someone]\n[Spoken] We sing\n[unknown:metadata]")
        expect(sections.map(\.text) == ["[Chorus]", "[Spoken] We sing"], "plain bracketed lyrics survive while standalone metadata is skipped")
        expect(sections.allSatisfy { $0.time == nil }, "plain section labels remain untimed")
        let duplicateTags = LyricsParser.parse("[00:01.0][00:01.000][00:02.00]Repeat\n[00:01.00]Translation")
        expect(duplicateTags.map(\.time) == [1, 1, 2], "equivalent duplicate tags on one line collapse")
        expect(duplicateTags.map(\.text) == ["Repeat", "Translation", "Repeat"], "separate lyric lines at the same time remain distinct")
        let invalidTags = LyricsParser.parse("[00:99]Untimed words\n[00:61][00:02]Timed words")
        expect(invalidTags.map(\.text) == ["Timed words", "Untimed words"], "invalid timing tags do not discard lyric text")
        expect(invalidTags.map(\.time) == [2, nil], "valid tags still take precedence over invalid tags")
        let tied = LyricsParser.parse("Plain first\n[00:02]Second\n[00:01]First\n[00:02]Translation\nPlain last")
        expect(tied.map(\.text) == ["First", "Second", "Translation", "Plain first", "Plain last"], "equal timestamps and untimed lines retain source order")
        let colonFractions = LyricsParser.parse("[00:01:25]First\n[00:02:125]Second\n[00:03.5]Third")
        expect(colonFractions.map(\.time) == [1.25, 2.125, 3.5], "colon fractional timestamps interoperate with dot timestamps")
        let invalidFraction = LyricsParser.parse("[00:01.٢٥]Untimed words\n[00:02.٢٥][00:03.5]Timed words")
        expect(invalidFraction.map(\.time) == [3.5, nil], "unparseable fractional digits never become zero fractions")
        expect(invalidFraction.map(\.text) == ["Timed words", "Untimed words"], "invalid fractional tags preserve lyric text")
        let oversized = LyricsParser.parse("[00:01.1234]Untimed words\n[00:02.1234][00:03.5]Timed words")
        expect(oversized.map(\.time) == [3.5, nil], "oversized fractions do not hide subsequent valid tags")
        expect(oversized.map(\.text) == ["Timed words", "Untimed words"], "oversized fractions preserve lyric text")
        let oversizedMinutes = LyricsParser.parse("[999999999999999999999:01]Untimed words\n[1234:02][00:03.5]Timed words")
        expect(oversizedMinutes.map(\.time) == [3.5, nil], "oversized minutes do not hide subsequent valid tags")
        expect(oversizedMinutes.map(\.text) == ["Timed words", "Untimed words"], "oversized minutes preserve lyric text")
        let concatenated = LyricsParser.parse("[00:01]First\n\u{FEFF}[ar:Someone]\n\u{FEFF}[00:02]Second")
        expect(concatenated.map(\.text) == ["First", "Second"], "line-leading BOM does not expose metadata")
        expect(concatenated.map(\.time) == [1, 2], "line-leading BOM preserves synchronized timestamps")
        let cues = LyricsParser.parse("[Chorus : Everyone]\n[ar:Someone]\n[unknown:metadata]")
        expect(cues.map(\.text) == ["[Chorus : Everyone]"], "spaced-colon section cues survive conventional metadata filtering")
        print("Lyrics parsing tests passed")
    }
}
