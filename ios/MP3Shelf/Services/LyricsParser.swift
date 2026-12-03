import Foundation

struct LyricLine: Identifiable, Equatable {
    let id: Int
    let time: TimeInterval?
    let text: String
}

enum LyricsError: LocalizedError {
    case unsupported
    var errorDescription: String? { "Choose a UTF-8 .lrc or .txt lyric file smaller than 500 KB." }
}

/// LRC timestamps [mm:ss.xx] may occur multiple times on one line.
enum LyricsParser {
    static func parse(_ content: String) -> [LyricLine] {
        let regex = try! NSRegularExpression(pattern: #"\[(\d+):(\d{2})(?:[.:](\d+))?\]"#)
        let offsetRegex = try! NSRegularExpression(pattern: #"^\s*\[offset:\s*([+-]?[0-9]+)\s*\]\s*$"#,
                                                   options: .caseInsensitive)
        var offsets = Set<Int>()
        var items: [(TimeInterval?, String)] = []
        for rawLine in content.components(separatedBy: .newlines) {
            let original = rawLine.hasPrefix("\u{FEFF}") ? String(rawLine.dropFirst()) : rawLine
            let range = NSRange(original.startIndex..<original.endIndex, in: original)
            if let match = offsetRegex.firstMatch(in: original, range: range) {
                // A global offset must fit within the supported LRC time range.
                // Conflicting declarations are ambiguous; do not guess a shift.
                if let capture = Range(match.range(at: 1), in: original),
                   let milliseconds = Int(original[capture]),
                   (-60_000_000...60_000_000).contains(milliseconds) {
                    offsets.insert(milliseconds)
                }
                continue
            }
            // Only leading timestamps are timing tags; bracketed times in lyric text are literal.
            var matches: [NSTextCheckingResult] = []
            var cursor = original.startIndex
            for match in regex.matches(in: original, range: range) {
                guard let tag = Range(match.range, in: original),
                      original[cursor..<tag.lowerBound].allSatisfy({ $0.isWhitespace }) else { break }
                matches.append(match)
                cursor = tag.upperBound
            }
            let text = String(original[cursor...])
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { continue }
            if matches.isEmpty {
                // Skip standalone LRC metadata, not plain-text section labels or bracketed lyrics.
                let metadata = text.range(of: #"^\[[A-Za-z][A-Za-z0-9_-]*\s*:[^\]]*\]$"#, options: .regularExpression)
                guard metadata == nil else { continue }
                items.append((nil, text))
                continue
            }
            let itemCountBeforeTags = items.count
            var seenTimestamps = Set<TimeInterval>()
            for match in matches {
                func value(_ capture: Int) -> String? {
                    guard let range = Range(match.range(at: capture), in: original) else { return nil }
                    return String(original[range])
                }
                guard let minuteDigits = value(1), minuteDigits.count <= 3,
                      let minutes = Int(minuteDigits), let seconds = Int(value(2) ?? ""), seconds < 60 else { continue }
                let digits = value(3) ?? "0"
                guard digits.count <= 3, let fractionalValue = Double(digits) else { continue }
                let fraction = fractionalValue / pow(10, Double(digits.count))
                let timestamp = Double(minutes * 60 + seconds) + fraction
                // Duplicate timing tags on one physical line represent the same occurrence.
                if seenTimestamps.insert(timestamp).inserted {
                    items.append((timestamp, text))
                }
            }
            // Preserve lyric text even when every leading timing tag is invalid.
            if items.count == itemCountBeforeTags {
                items.append((nil, text))
            }
        }
        if items.contains(where: { $0.0 != nil }) {
            // Preserve source order explicitly for equal timestamps and untimed lines.
            items = items.enumerated().sorted { lhs, rhs in
                let left = lhs.element.0 ?? .infinity
                let right = rhs.element.0 ?? .infinity
                return left == right ? lhs.offset < rhs.offset : left < right
            }.map { $0.element }
        }
        // Positive LRC offsets advance lyrics; negative offsets delay them.
        // Apply after sorting so lines clamped to zero retain their chronology.
        let shift = offsets.count == 1 ? Double(offsets.first ?? 0) / 1_000 : 0
        return items.enumerated().map { index, item in
            LyricLine(id: index, time: item.0.map { max(0, $0 - shift) }, text: item.1)
        }
    }
}
