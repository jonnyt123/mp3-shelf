import Foundation

// Run with: swift ios/Tests/SpotifyPaginationSlotTests.swift
// Compiles the actual SpotifyPage decoder extracted from the production source.
// No Spotify credentials, network access, Xcode project edits or mock decoder.
enum SpotifyPaginationSlotTests {
    static func main() throws {
        let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
        let sourceURL = root.appendingPathComponent("ios/MP3Shelf/Services/SpotifyService.swift")
        let source = try String(contentsOf: sourceURL, encoding: .utf8)
        guard let start = source.range(of: "private struct SpotifyPage<T: Decodable>: Decodable {"),
              let end = source.range(of: "private struct SpotifyPlaylistItem: Decodable {"),
              start.lowerBound < end.lowerBound else {
            fatalError("Production SpotifyPage decoder not found")
        }
        guard let typesEnd = source.range(of: "private struct SpotifyTokenResponse: Decodable {"),
              end.lowerBound < typesEnd.lowerBound else {
            fatalError("Production Spotify track decoders not found")
        }
        guard let urlType = source.range(of: "struct SpotifyURLContainer: Decodable { let spotify: String? }") else {
            fatalError("Production Spotify URL container decoder not found")
        }
        guard let trackLinkStart = source.range(of: "enum SpotifyTrackLinks {"),
              let trackLinkEnd = source.range(of: "struct SpotifyPlaylist: Identifiable, Decodable {"),
              trackLinkStart.lowerBound < trackLinkEnd.lowerBound else {
            fatalError("Production Spotify track link guard not found")
        }
        let trackLinkGuard = String(source[trackLinkStart.lowerBound..<trackLinkEnd.lowerBound])
        guard let reportStart = source.range(of: "struct SpotifyTrackImportReport: Sendable {"),
              reportStart.lowerBound < urlType.lowerBound else {
            fatalError("Production Spotify import report not found")
        }
        let reportType = "struct PlaylistWish: Sendable { let id = UUID(); let title: String }\n" +
            String(source[reportStart.lowerBound..<urlType.lowerBound])
        let decoder = String(source[urlType]) + "\n" +
            String(source[start.lowerBound..<typesEnd.lowerBound])
            .replacingOccurrences(of: "private struct SpotifyPage", with: "struct SpotifyPage")
            .replacingOccurrences(of: "private struct SpotifyPlaylistItem", with: "struct SpotifyPlaylistItem")
            .replacingOccurrences(of: "private struct SpotifyTrack", with: "struct SpotifyTrack")
            .replacingOccurrences(of: "private struct SpotifyArtist", with: "struct SpotifyArtist")
            .replacingOccurrences(of: "private struct SpotifyAlbum", with: "struct SpotifyAlbum")
        // Extract the actual URL cursor guard so this fixture detects production regressions.
        guard let paginationStart = source.range(of: "static func safeNext(_ string: String?, for current: URL, returnedItems: Int) throws -> URL? {"),
              let paginationEnd = source.range(of: "\n}\n\nextension SpotifyService:"),
              paginationStart.lowerBound < paginationEnd.lowerBound else {
            fatalError("Production pagination guard not found")
        }
        let paginationGuard = "enum SpotifyError: Error { case api(String) }\nstruct PaginationGuard {\n" +
            String(source[paginationStart.lowerBound..<paginationEnd.lowerBound]) + "\n}\n"
        let fixture = #"""
        import Foundation
        struct FixtureTrack: Decodable { let name: String }
        func check(_ condition: Bool, _ description: String) {
            guard condition else { fatalError("FAIL: \(description)") }
            print("PASS: \(description)")
        }
        let trackID = "0123456789ABCDEFGHIJKL"
        check(SpotifyTrackLinks.canonicalURL("https://open.spotify.com/track/\(trackID)") ==
              "https://open.spotify.com/track/\(trackID)", "valid Spotify track URL preserved")
        let shareURL = "https://open.spotify.com/track/\(trackID)?si=0123456789ABCDEF"
        check(SpotifyTrackLinks.canonicalURL(shareURL) ==
              "https://open.spotify.com/track/\(trackID)",
              "valid Spotify share token stripped without changing recording identity")
        for bad in [
            "http://open.spotify.com/track/\(trackID)",
            "https://evil.example/track/\(trackID)",
            "https://open.spotify.com@evil.example/track/\(trackID)",
            "https://open.spotify.com/track/\(trackID)/extra",
            "https://open.spotify.com/playlist/\(trackID)",
            "https://open.spotify.com/track/\(trackID)#fragment",
            "https://open.spotify.com/track/\(trackID)?redirect=evil",
            "https://open.spotify.com/track/\(trackID)?si=0123456789ABCDEF&si=0123456789ABCDEF",
            "https://open.spotify.com/track/\(trackID)?si=invalid!",
            "https://open.spotify.com/track/\(trackID)?si=",
            "https://open.spotify.com/track/short"
        ] {
            check(SpotifyTrackLinks.canonicalURL(bad) == nil, "untrusted track URL rejected")
        }
        let data = #"{"items":[{"name":"first"},null,{"name":17},{"name":"last"}],"next":"?limit=4&offset=4"}"#.data(using: .utf8)!
        let page = try JSONDecoder().decode(SpotifyPage<FixtureTrack>.self, from: data)
        check(page.items.map(\.name) == ["first", "last"], "valid neighbors survive invalid slots")
        check(page.rawItemCount == 4, "pagination counts raw slots, not filtered entries")
        check(page.next == "?limit=4&offset=4", "next cursor preserved")
        let empty = try JSONDecoder().decode(SpotifyPage<FixtureTrack>.self,
            from: #"{"items":[null,{},7],"next":null}"#.data(using: .utf8)!)
        check(empty.items.isEmpty && empty.rawItemCount == 3, "all-invalid page still advances by raw slots")
        // A short decoded page must not be mistaken for an exhausted page.
        // All positions, including malformed ones, contribute to the cursor.
        let full = try JSONDecoder().decode(SpotifyPage<FixtureTrack>.self,
            from: #"{"items":[null,{"name":"second"},false,{},null],"next":"?limit=5&offset=5"}"#.data(using: .utf8)!)
        check(full.items.map(\.name) == ["second"] && full.rawItemCount == 5,
              "raw cursor retains all five slots when only one track is usable")
        let lastPage = try JSONDecoder().decode(SpotifyPage<FixtureTrack>.self,
            from: #"{"items":[{"name":"final"}],"next":null}"#.data(using: .utf8)!)
        check(lastPage.rawItemCount == 1 && lastPage.next == nil,
              "short final page terminates without inventing another cursor")
        let emptyPage = try JSONDecoder().decode(SpotifyPage<FixtureTrack>.self,
            from: #"{"items":[],"next":null}"#.data(using: .utf8)!)
        check(emptyPage.rawItemCount == 0 && emptyPage.items.isEmpty,
              "genuinely empty page retains zero raw slots")
        // A malicious or broken provider response must not decode more than
        // the requested 50 collection slots into an unbounded metadata array.
        let fifty = "{\"items\":[" + Array(repeating: "null", count: 50).joined(separator: ",") + "],\"next\":null}"
        let bounded = try JSONDecoder().decode(SpotifyPage<FixtureTrack>.self,
            from: fifty.data(using: .utf8)!)
        check(bounded.rawItemCount == 50, "maximum 50-slot page accepted")
        let fiftyOne = "{\"items\":[" + Array(repeating: "null", count: 51).joined(separator: ",") + "],\"next\":null}"
        do {
            _ = try JSONDecoder().decode(SpotifyPage<FixtureTrack>.self,
                from: fiftyOne.data(using: .utf8)!)
            fatalError("FAIL: oversized 51-slot page accepted")
        } catch DecodingError.dataCorrupted {
            print("PASS: oversized page rejected during decoding")
        }
        // Deeply malformed neighbors must not shift the pagination cursor.
        let nested = try JSONDecoder().decode(SpotifyPage<FixtureTrack>.self,
            from: #"{"items":[{"name":"before"},{"name":["wrong"]},{"unexpected":{"deep":[1,2,3]}},{"name":"after"}],"next":"?offset=4"}"#.data(using: .utf8)!)
        check(nested.items.map(\.name) == ["before", "after"] && nested.rawItemCount == 4,
              "nested malformed entries preserve neighbors and all raw slots")
        // An unavailable-only page must still advance by the raw slot count.
        let unavailable = try JSONDecoder().decode(SpotifyPage<FixtureTrack>.self,
            from: #"{"items":[null,null,null,null],"next":"?offset=4"}"#.data(using: .utf8)!)
        check(unavailable.items.isEmpty && unavailable.rawItemCount == 4 && unavailable.next != nil,
              "unavailable-only page retains the server cursor")
        // Decode nested envelopes using the actual production model types.
        let mixed = try JSONDecoder().decode(SpotifyPage<SpotifyPlaylistItem>.self,
            from: #"{"items":[{"item":{"name":"Episode","type":"episode","artists":[{"name":"Host"}]},"track":{"name":"Studio Song","type":"track","artists":[{"name":"Artist"}],"duration_ms":201000}},{"item":{"name":123,"artists":[]},"track":{"name":"Fallback","type":"track","artists":[{"name":"Second Artist"}]}},{"track":{"name":"Credits","type":"track","artists":[null,{"name":9},{"name":"Valid Artist"}],"album":{"name":42},"duration_ms":"unknown","external_urls":[]}},{"item":{"name":"Missing Artist","type":"track","artists":[null]}},null],"next":"?limit=5&offset=5"}"#.data(using: .utf8)!)
        check(mixed.rawItemCount == 5 && mixed.items.count == 4,
              "nested decoder retains raw positions and skips null entries")
        let selected = mixed.items.compactMap(\.usableRecording)
        check(selected.map(\.name) == ["Studio Song", "Fallback", "Credits"],
              "episode and malformed primary envelopes fall back to usable recordings")
        check(selected[2].artists?.map(\.name) == ["Valid Artist"] &&
              selected[2].album == nil && selected[2].duration_ms == nil &&
              selected[2].external_urls == nil,
              "malformed optional evidence does not erase valid credited artists")
        // Duration is evidence for exact-recording matching, never a reason
        // to auto-select a different version when the provider is malformed.
        let durationCases = try JSONDecoder().decode(SpotifyPage<SpotifyPlaylistItem>.self,
            from: #"{"items":[{"track":{"name":"Negative","type":"track","artists":[{"name":"A"}],"duration_ms":-1000}},{"track":{"name":"Zero","type":"track","artists":[{"name":"A"}],"duration_ms":0}},{"track":{"name":"Overflow","type":"track","artists":[{"name":"A"}],"duration_ms":90000000}},{"track":{"name":"Normal","type":"track","artists":[{"name":"A"}],"duration_ms":212345}}],"next":null}"#.data(using: .utf8)!)
        check(durationCases.rawItemCount == 4 && durationCases.items.count == 4,
              "invalid durations do not discard otherwise usable recordings")
        check(durationCases.items.compactMap(\.track).map(\.duration_ms) == [nil, nil, nil, 212345],
              "negative, zero and implausible durations are excluded from matching evidence")
        // A syntactically valid primary envelope can still be unusable for
        // matching. Selection must fall back to the legacy recording rather
        // than silently importing a title without a credible artist.
        let fallbackCases = try JSONDecoder().decode(SpotifyPage<SpotifyPlaylistItem>.self,
            from: #"{"items":[{"item":{"name":"Wrong Primary","type":"track","artists":[{"name":"  "}]},"track":{"name":"Correct Studio","type":"track","artists":[{"name":"Actual Artist"}],"duration_ms":203456}},{"item":{"name":"Podcast","type":"episode","artists":[{"name":"Host"}]},"track":{"name":"Actual Recording","type":"track","artists":[{"name":"Actual Artist"}]}},{"item":{"name":"Karaoke","type":"episode","artists":[{"name":"Host"}]}},{"track":{"name":"Missing Type","artists":[{"name":"Artist"}]}}],"next":"?limit=4&offset=4"}"#.data(using: .utf8)!)
        let recovered = fallbackCases.items.compactMap(\.usableRecording)
        check(recovered.map(\.name) == ["Correct Studio", "Actual Recording"],
              "unusable primary metadata falls back without accepting episodes or unknown types")
        check(recovered.first?.duration_ms == 203456 && fallbackCases.rawItemCount == 4 &&
              fallbackCases.next == "?limit=4&offset=4",
              "fallback retains recording duration and unfiltered pagination cursor")
        check(mixed.next == "?limit=5&offset=5",
              "nested metadata failures do not corrupt continuation cursor")
        // Local-file entries may carry ordinary-looking title and artist metadata.
        // The production selector must exclude them while preserving raw offsets.
        let localCases = try JSONDecoder().decode(SpotifyPage<SpotifyPlaylistItem>.self,
            from: Data(#"{"items":[{"is_local":true,"track":{"name":"Wrapper Local","type":"track","artists":[{"name":"Artist"}]}},{"item":{"name":"Track Local","type":"track","is_local":true,"artists":[{"name":"Artist"}]}},{"track":{"name":"URI Local","type":"track","uri":"spotify:local:Artist:Album:Title:200","artists":[{"name":"Artist"}]}},{"is_local":"false","track":{"name":"Malformed Wrapper","type":"track","artists":[{"name":"Artist"}]}},{"track":{"name":"Malformed Track","type":"track","is_local":null,"artists":[{"name":"Artist"}]}},{"is_local":false,"item":{"name":"Remote","type":"track","is_local":false,"artists":[{"name":"Artist"}]}},{"item":{"name":"Local Primary","type":"track","is_local":true,"artists":[{"name":"Artist"}]},"track":{"name":"Remote Fallback","type":"track","artists":[{"name":"Artist"}]}},{"track":{"name":"Remote","type":"track","artists":[{"name":"Artist"}]}}],"next":"?limit=8&offset=8"}"#.utf8))
        check(localCases.rawItemCount == 8 && localCases.items.count == 8,
              "unsupported local entries retain all server cursor slots")
        check(localCases.items.compactMap(\.usableRecording).map(\.name) == ["Remote", "Remote Fallback", "Remote"],
              "local flags and URIs fail closed; valid fallback and repeated remote entries survive in order")
        let importReport = SpotifyTrackImportReport(
            wishes: localCases.items.compactMap(\.usableRecording).map { PlaylistWish(title: $0.name) },
            rawEntryCount: localCases.rawItemCount)
        check(importReport.skippedEntryCount == 5 && importReport.wishes.count == 3,
              "import report counts skipped local/malformed slots without deduplicating repeated songs")
        let allSupported = SpotifyTrackImportReport(wishes: [PlaylistWish(title: "Remote")], rawEntryCount: 1)
        check(allSupported.skippedEntryCount == 0, "fully supported playlist has no skipped-entry warning")
        let occurrences = importReport.wishes
        check(importReport.selectedWishes(excluding: []).map(\.id) == occurrences.map(\.id),
              "selecting all retains source order")
        check(importReport.selectedWishes(excluding: [occurrences[0].id]).map(\.id) ==
              Array(occurrences.dropFirst()).map(\.id),
              "excluding one occurrence preserves a later repeated song")
        check(importReport.selectedWishes(excluding: Set(occurrences.map(\.id))).isEmpty,
              "deselecting every occurrence yields an empty selection")
        let currentPage = URL(string: "https://api.spotify.com/v1/playlists/123/items?limit=50")!
        let followingPage = "?limit=50&offset=50"
        // Cursor security and progress: never send a bearer token to another
        // host, resource, repeated page, or a cursor that silently skips tracks.
        let invalidCursors: [(String, String)] = [
            ("https://evil.example/v1/playlists/123/items?limit=50&offset=50", "foreign host"),
            ("http://api.spotify.com/v1/playlists/123/items?limit=50&offset=50", "insecure scheme"),
            ("//evil.example/v1/playlists/123/items?limit=50&offset=50", "scheme-relative host"),
            ("https://api.spotify.com/v1/me?limit=50&offset=50", "different API resource"),
            ("?limit=50&offset=0", "repeated page"),
            ("?limit=50&offset=100", "skipped page"),
            ("?limit=49&offset=50", "changed page size"),
            ("?limit=50&offset=50&offset=100", "duplicate cursor parameter"),
            ("?limit=50&offset=50#fragment", "cursor fragment"),
            ("?limit=50&offset=-1", "negative offset"),
            ("//api.spotify.com/v1/playlists/123/items?limit=50&offset=50", "same-host scheme-relative URL"),
            ("https://user@api.spotify.com/v1/playlists/123/items?limit=50&offset=50", "embedded credentials"),
            ("https://api.spotify.com:444/v1/playlists/123/items?limit=50&offset=50", "nonstandard port"),
            ("?limit=50&offset=50&redirect=evil", "extra query parameter"),
            ("/v1/playlists/another/items?limit=50&offset=50", "different playlist")
        ]
        let acceptedCursors = [
            "https://api.spotify.com/v1/playlists/123/items?limit=50&offset=50",
            "/v1/playlists/123/items?limit=50&offset=50",
            "items?limit=50&offset=50",
            "?offset=50&limit=50"
        ]
        for cursor in acceptedCursors {
            let next = try PaginationGuard.safeNext(cursor, for: currentPage, returnedItems: 50)
            check(next?.host == "api.spotify.com" && next?.path == currentPage.path,
                  "absolute, root-relative, path-relative and query-relative cursors preserve collection")
        }
        for (cursor, reason) in invalidCursors {
            do {
                _ = try PaginationGuard.safeNext(cursor, for: currentPage, returnedItems: 50)
                fatalError("FAIL: accepted \(reason)")
            } catch SpotifyError.api {
                print("PASS: rejected \(reason)")
            }
        }
        check(try PaginationGuard.safeNext(nil, for: currentPage, returnedItems: 0) == nil,
              "terminal empty page needs no continuation")
        do {
            _ = try PaginationGuard.safeNext(followingPage, for: currentPage, returnedItems: 51)
            fatalError("FAIL: oversized page accepted")
        } catch SpotifyError.api {
            print("PASS: oversized page rejected")
        }
        check(try PaginationGuard.safeNext(followingPage, for: currentPage, returnedItems: 50) != nil,
              "full page advances to next cursor")
        check(try PaginationGuard.safeNext(followingPage, for: currentPage, returnedItems: 1) != nil,
              "sparse page still advances by the server cursor")
        do {
            _ = try PaginationGuard.safeNext(followingPage, for: currentPage, returnedItems: 0)
            fatalError("FAIL: nonprogressing empty page accepted")
        } catch SpotifyError.api {
            print("PASS: empty nonterminal page rejected")
        }
        do {
            _ = try JSONDecoder().decode(SpotifyPage<FixtureTrack>.self,
                from: #"{"next":null}"#.data(using: .utf8)!)
            fatalError("FAIL: missing items array accepted")
        } catch DecodingError.keyNotFound {
            print("PASS: missing items array rejected")
        }
        do {
            _ = try JSONDecoder().decode(SpotifyPage<FixtureTrack>.self,
                from: #"{"items":[],"next":17}"#.data(using: .utf8)!)
            fatalError("FAIL: non-string pagination cursor accepted")
        } catch DecodingError.typeMismatch {
            print("PASS: non-string pagination cursor rejected")
        }
        do {
            _ = try JSONDecoder().decode(SpotifyPage<FixtureTrack>.self,
                from: #"{"items":{},"next":null}"#.data(using: .utf8)!)
            fatalError("FAIL: malformed items envelope accepted")
        } catch DecodingError.typeMismatch {
            print("PASS: malformed items envelope rejected")
        }
        """#
        let temp = FileManager.default.temporaryDirectory
            .appendingPathComponent("spotify-page-\(UUID().uuidString).swift")
        defer { try? FileManager.default.removeItem(at: temp) }
        try (decoder + "\n" + paginationGuard + "\n" + trackLinkGuard + "\n" + reportType + "\n" + fixture).write(to: temp, atomically: true, encoding: .utf8)
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        task.arguments = ["swift", temp.path]
        task.standardOutput = FileHandle.standardOutput
        task.standardError = FileHandle.standardError
        try task.run()
        task.waitUntilExit()
        guard task.terminationStatus == 0 else { throw NSError(domain: "SpotifyPaginationSlotTests", code: Int(task.terminationStatus)) }
    }
}

try SpotifyPaginationSlotTests.main()
