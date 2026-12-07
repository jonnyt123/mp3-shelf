import Foundation

// Pure Foundation parser so the importer can be tested independently of iOS.
enum PlaylistCSVError: LocalizedError {
    case unreadable, missingTitleColumn, empty

    var errorDescription: String? {
        switch self {
        case .unreadable: return "This file is not valid UTF-8, UTF-16 or Latin-1 text."
        case .missingTitleColumn: return "No song title column was found. Expected Track Name, Name or Title."
        case .empty: return "No tracks were found in this playlist file."
        }
    }
}

enum PlaylistCSV {
    static func parse(_ data: Data) throws -> [PlaylistWish] {
        guard let raw = String(data: data, encoding: .utf8)
            ?? String(data: data, encoding: .utf16)
            ?? String(data: data, encoding: .isoLatin1) else {
            throw PlaylistCSVError.unreadable
        }
        // Strip only the file-leading byte order mark; preserve embedded metadata.
        let text = raw.hasPrefix("\u{FEFF}") ? String(raw.dropFirst()) : raw
        // Count parsed header fields, not separators inside quoted labels.
        func canonical(_ str: String) -> String {
            str.lowercased().unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }.map(String.init).joined()
        }
        let titleAliases = ["trackname", "track", "title", "song", "songtitle", "name"]
        // Spreadsheet exports in comma-decimal locales commonly use semicolons.
        // Prefer a header with a recognized title column, then field count;
        // keep comma before tab before semicolon on exact ties.
        let candidates: [Character] = [",", "\t", ";"]
        var delimiter: Character = ","
        var bestRecognized = false
        var bestCount = -1
        for candidate in candidates {
            let header = parseRows(text, delimiter: candidate, headerOnly: true).first ?? []
            let recognized = header.map(canonical).contains { titleAliases.contains($0) }
            if (recognized && !bestRecognized) || (recognized == bestRecognized && header.count > bestCount) {
                delimiter = candidate
                bestRecognized = recognized
                bestCount = header.count
            }
        }
        let rows = parseRows(text, delimiter: delimiter).filter { $0.contains(where: { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) }
        guard let header = rows.first else { throw PlaylistCSVError.empty }
        let fields = header.map(canonical)
        func column(_ aliases: [String]) -> Int? {
            fields.firstIndex(where: { aliases.contains($0) })
        }
        guard let titleColumn = column(titleAliases) else {
            throw PlaylistCSVError.missingTitleColumn
        }
        let artistColumn = column(["artistname", "artistnames", "artist", "artists", "artistss"])
        let albumColumn = column(["albumname", "album", "release"])
        let spotifyColumn = column(["trackuri", "spotifyuri", "trackurl", "spotifyurl", "url"])
        // Only explicit units are safe: a bare Duration column is ambiguous.
        let millisecondsColumn = column(["durationms", "trackdurationms", "durationmilliseconds"])
        let secondsColumn = column(["durationseconds", "trackdurationseconds", "durations"])
        func cell(_ row: [String], _ index: Int?) -> String {
            guard let index, row.indices.contains(index) else { return "" }
            return row[index].trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let items: [PlaylistWish] = rows.dropFirst().compactMap { row in
            let title = cell(row, titleColumn)
            guard !title.isEmpty else { return nil }
            let uri = cell(row, spotifyColumn)
            let link: String?
            if uri.hasPrefix("spotify:track:") {
                link = "https://open.spotify.com/track/" + String(uri.dropFirst("spotify:track:".count))
            } else if uri.hasPrefix("https://open.spotify.com/track/") {
                link = uri
            } else {
                link = nil
            }
            // Preserve duration evidence without guessing units or accepting
            // malformed values. Conflicting explicit claims stay unknown.
            func duration(_ index: Int?, divisor: Double) -> Double? {
                guard let raw = Double(cell(row, index)), raw.isFinite, raw > 0 else { return nil }
                let seconds = raw / divisor
                return seconds > 0 && seconds <= 86_400 ? seconds : nil
            }
            let milliseconds = duration(millisecondsColumn, divisor: 1_000)
            let seconds = duration(secondsColumn, divisor: 1)
            let length: Double?
            if let milliseconds, let seconds {
                length = abs(milliseconds - seconds) <= 0.5 ? milliseconds : nil
            } else if (!cell(row, millisecondsColumn).isEmpty && milliseconds == nil) ||
                        (!cell(row, secondsColumn).isEmpty && seconds == nil) {
                length = nil
            } else {
                length = milliseconds ?? seconds
            }
            return PlaylistWish(title: title, artist: cell(row, artistColumn),
                                album: cell(row, albumColumn), spotifyURL: link,
                                durationSeconds: length)
        }
        if items.isEmpty { throw PlaylistCSVError.empty }
        return items
    }

    static func parseRows(_ text: String, delimiter: Character, headerOnly: Bool = false) -> [[String]] {
        var rows: [[String]] = []
        var row: [String] = []
        var field = ""
        var quoted = false
        var characters = text.makeIterator()
        var next = characters.next()
        while let char = next {
            next = characters.next()
            if char == "\"" {
                if quoted && next == "\"" {
                    field.append("\"")
                    next = characters.next()
                } else { quoted.toggle() }
            } else if char == delimiter && !quoted {
                row.append(field)
                field = ""
            } else if (char == "\n" || char == "\r" || char == "\r\n") && !quoted {
                if char == "\r" && next == "\n" { next = characters.next() }
                row.append(field)
                if headerOnly {
                    if row.contains(where: { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) { return [row] }
                } else {
                    rows.append(row)
                }
                row = []
                field = ""
            } else {
                field.append(char)
            }
        }
        if !field.isEmpty || !row.isEmpty {
            row.append(field)
            if !headerOnly || row.contains(where: { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) {
                rows.append(row)
            }
        }
        return rows
    }
}


/// Sync an imported playlist without changing the identity
/// of unchanged entries. An identical track can occur more than once; consume
/// old occurrence IDs in sequence rather than collapsing duplicate entries.
enum SpotifyPlaylistSync {
    static func identity(_ wish: PlaylistWish) -> String {
        if let id = AppleMusicLibraryIdentity.canonical(wish.appleMusicItemID) {
            return "apple-music:\(id)"
        }
        if let raw = wish.spotifyURL,
           let url = URLComponents(string: raw),
           url.scheme?.lowercased() == "https",
           url.host?.lowercased() == "open.spotify.com",
           url.path.split(separator: "/").count == 2,
           url.path.hasPrefix("/track/"),
           let id = url.path.split(separator: "/").last,
           id.count == 22 && id.allSatisfy({ $0.isASCII && $0.isLetter || $0.isASCII && $0.isNumber }) {
            return "spotify:\(id)"
        }
        // Older CSV imports can lack an authentic Spotify track link.
        // Include the known duration so remixes and previews remain distinct.
        let length = wish.durationSeconds.flatMap { seconds -> String? in
            guard seconds.isFinite, seconds > 0, seconds <= 86_400 else { return nil }
            return String(Int(seconds.rounded()))
        } ?? "unknown"
        return "metadata:\(MusicMatching.key(wish.title)):\(MusicMatching.key(wish.artist)):\(length)"
    }

    static func merge(previous: [PlaylistWish], latest: [PlaylistWish]) -> [PlaylistWish] {
        let buckets = Dictionary(grouping: previous, by: identity)
        var offsets: [String: Int] = [:]
        return latest.map { updated in
            let key = identity(updated)
            let offset = offsets[key, default: 0]
            guard let old = buckets[key], old.indices.contains(offset) else { return updated }
            var stable = updated
            stable.id = old[offset].id
            offsets[key] = offset + 1
            return stable
        }
    }
}

enum MusicMatching {
    static func key(_ text: String) -> String {
        var base = text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
        if let range = base.range(of: #"\s*[\(\[]\s*(?:feat\.?|ft\.?|featuring)\b[^\)\]]*[\)\]]"#, options: .regularExpression) {
            base.removeSubrange(range)
        }
        return base.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }.map(String.init).joined()
    }

    /// Two Spotify wishes may share a title and artist but describe different
    /// recordings, such as a preview, radio edit or extended version. Never
    /// coalesce their background transfers without compatible duration data.
    static func sameRequestedRecording(_ lhs: PlaylistWish, _ rhs: PlaylistWish) -> Bool {
        guard key(lhs.title) == key(rhs.title), !key(lhs.title).isEmpty,
              key(lhs.artist) == key(rhs.artist), !key(lhs.artist).isEmpty else { return false }
        switch (lhs.durationSeconds, rhs.durationSeconds) {
        case (nil, nil): return true
        case let (a?, b?): return a <= 86_400 && b <= 86_400 &&
            RecordingDurationPolicy.agrees(measured: a, expected: b) &&
            RecordingDurationPolicy.agrees(measured: b, expected: a)
        default: return false
        }
    }

    /// Filter version/duration candidates before disambiguating by artist.
    /// Otherwise two same-name edits of different lengths are incorrectly
    /// treated as ambiguous, even when exactly one is the requested version.
    static func reusableOfflineTrack(for wish: PlaylistWish,
                                     in library: [MusicTrack]) -> MusicTrack? {
        let durationCompatible = library.filter { track in
            guard let expected = wish.durationSeconds else { return true }
            return expected.isFinite && track.duration.isFinite &&
                expected > 0 && expected <= 86_400 &&
                track.duration > 0 && track.duration <= 86_400 &&
                RecordingDurationPolicy.agrees(measured: track.duration, expected: expected)
        }
        return matchingTrack(for: wish, in: durationCompatible)
    }

    static func matchingTrack(for wish: PlaylistWish, in library: [MusicTrack]) -> MusicTrack? {
        let name = key(wish.title)
        guard !name.isEmpty else { return nil }
        let sameTitle = library.filter { key($0.title) == name }
        let artist = key(wish.artist)
        if !artist.isEmpty {
            let both = sameTitle.filter {
                let candidate = key($0.artist)
                guard !candidate.isEmpty,
                      !["unknown", "unknownartist", "untitled", "track"].contains(candidate) else { return false }
                return SourceAudioIdentity.conflictingField(title: nil, artist: $0.artist, requested: wish) == nil
            }
            // Don't guess if multiple recordings share this metadata.
            return both.count == 1 ? both[0] : nil
        }
        return sameTitle.count == 1 ? sameTitle[0] : nil
    }
}


/// Single-pass title index for very large imported Spotify playlists.
/// Matching delegates to the existing strict artist/duration policy, so
/// same-name remixes and ambiguous tracks are never silently substituted.
struct OfflineTrackIndex {
    private let tracksByTitle: [String: [MusicTrack]]

    init(tracks: [MusicTrack]) {
        var lookup: [String: [MusicTrack]] = [:]
        lookup.reserveCapacity(tracks.count)
        for track in tracks {
            let title = MusicMatching.key(track.title)
            if !title.isEmpty { lookup[title, default: []].append(track) }
        }
        tracksByTitle = lookup
    }

    func reusableTrack(for wish: PlaylistWish,
                       isAvailable: ((MusicTrack) -> Bool)? = nil) -> MusicTrack? {
        let key = MusicMatching.key(wish.title)
        guard !key.isEmpty, let candidates = tracksByTitle[key] else { return nil }
        let usable = isAvailable.map { candidates.filter($0) } ?? candidates
        return MusicMatching.reusableOfflineTrack(for: wish, in: usable)
    }
}

/// Verify identity evidence inside imported audio before assigning playlist
/// metadata. Missing tags are inconclusive; contradictory tags are a mismatch.
/// The caller separately validates playable media and Spotify's duration.
enum SourceAudioIdentity {
    enum Conflict: String {
        case title, artist
    }

    static func conflictingField(title: String?, artist: String?,
                                 requested: PlaylistWish) -> Conflict? {
        func normalized(_ value: String?) -> String? {
            guard let text = value?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !text.isEmpty else { return nil }
            let key = MusicMatching.key(text)
            guard !key.isEmpty,
                  !["unknown", "unknownartist", "untitled", "track"].contains(key)
            else { return nil }
            return key
        }

        let wantedTitle = MusicMatching.key(requested.title)
        if let embedded = normalized(title), !wantedTitle.isEmpty,
           embedded != wantedTitle {
            return .title
        }
        let wantedArtist = MusicMatching.key(requested.artist)
        if let artist, let embedded = normalized(artist), !wantedArtist.isEmpty {
            // Compare complete artist identities, not arbitrary substrings.
            // Explicit feature credits are allowed only after the lead artist.
            func leadCredit(_ value: String) -> String {
                let pattern = #"\s+(?:[\(\[]\s*)?(?:feat\.?|ft\.?|featuring)\s+"#
                if let range = value.range(of: pattern, options: [.regularExpression, .caseInsensitive]) {
                    return MusicMatching.key(String(value[..<range.lowerBound]))
                }
                return MusicMatching.key(value)
            }
            let primary = requested.artistNames?.first.flatMap(normalized) ?? leadCredit(requested.artist)
            if embedded != wantedArtist && (primary.isEmpty || leadCredit(artist) != primary) {
                return .artist
            }
        }
        return nil
    }

    static func conflictingField(titles: [String], artists: [String],
                                 requested: PlaylistWish) -> Conflict? {
        // A valid first tag must not mask a conflicting second tag.
        if titles.contains(where: { conflictingField(title: $0, artist: nil, requested: requested) != nil }) {
            return .title
        }
        if artists.contains(where: { conflictingField(title: nil, artist: $0, requested: requested) != nil }) {
            return .artist
        }
        return nil
    }
}
