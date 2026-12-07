import Foundation

func verify(_ condition: @autoclosure () -> Bool, _ description: String) {
    guard condition() else { fatalError("FAIL: \(description)") }
    print("PASS: \(description)")
}

@main
enum AudioSourceFinderTests {
    static func main() async throws {
        let wish = PlaylistWish(title: "The Song", artist: "The Artist",
                                album: "The Album", spotifyURL: nil, durationSeconds: 212)
        let fallbackRequest = WebAudioSearch.searchRequest(
            query: "The Artist The Song", apiKey: "test-token", allowsCellular: false)
        verify(!fallbackRequest.allowsCellularAccess &&
               !fallbackRequest.allowsExpensiveNetworkAccess &&
               !fallbackRequest.allowsConstrainedNetworkAccess,
               "automatic web requests cannot switch from Wi-Fi to cellular")
        verify(fallbackRequest.url?.host == "api.search.brave.com" &&
               fallbackRequest.value(forHTTPHeaderField: "X-Subscription-Token") == "test-token" &&
               !(fallbackRequest.url?.absoluteString.contains("test-token") ?? true),
               "Brave credential is sent as a header only to the search endpoint")
        let exactWebFile = URL(string: "https://artist.example/The_Artist-The_Song.mp3")!
        verify(AutomaticWebAudioFinder.fileMatches(exactWebFile, wish: wish),
               "automatic fallback accepts an exact artist-title audio filename")
        verify(!AutomaticWebAudioFinder.fileMatches(
            URL(string: "https://artist.example/The_Song.mp3")!, wish: wish) &&
               !AutomaticWebAudioFinder.fileMatches(
            URL(string: "https://artist.example/The_Artist-The_Song_Live.mp3")!, wish: wish),
               "title-only links and alternate performances cannot enter automatic fallback")
        let structuredPage = #"<script type="application/ld+json">{"@type":"MusicRecording","name":"The Song","byArtist":{"@type":"MusicGroup","name":"The Artist"},"duration":"PT3M32S","audio":{"@type":"AudioObject","contentUrl":"/download?id=7"}}</script>"#
        let pageURL = URL(string: "https://artist.example/song")!
        let structuredMatches = AutomaticWebAudioFinder.matches(in: structuredPage,
            pageURL: pageURL, wish: wish)
        verify(structuredMatches.first?.downloadURL.absoluteString == "https://artist.example/download?id=7",
               "exact structured recording metadata can identify an extensionless audio download")
        verify(AutomaticWebAudioFinder.matches(in: structuredPage.replacingOccurrences(
            of: "The Artist", with: "Other Artist"), pageURL: pageURL, wish: wish).isEmpty,
               "page audio from another artist is not substituted")
        verify(AutomaticWebAudioFinder.matches(in: structuredPage.replacingOccurrences(
            of: "PT3M32S", with: "PT30S"), pageURL: pageURL, wish: wish).isEmpty,
               "structured preview duration cannot replace a full song")
        verify(AutomaticWebAudioFinder.matches(in: structuredPage.replacingOccurrences(
            of: "/download?id=7", with: "https://localhost/song.mp3"),
            pageURL: pageURL, wish: wish).isEmpty,
               "structured audio links still reject local network targets")
        verify(AutomaticWebAudioFinder.matches(in: structuredPage.replacingOccurrences(
            of: #""@type":"AudioObject","contentUrl""#,
            with: #""@type":"AudioObject","name":"Another Song","contentUrl""#),
            pageURL: pageURL, wish: wish).isEmpty,
               "contradictory child audio metadata cannot borrow the parent song identity")
        let liveWish = PlaylistWish(title: "The Song Live", artist: "The Artist",
                                    album: "The Album", spotifyURL: nil, durationSeconds: 212)
        let livePage = structuredPage.replacingOccurrences(of: #""name":"The Song""#,
                                                            with: #""name":"The Song Live""#)
        let matchingLiveChild = livePage.replacingOccurrences(
            of: #""@type":"AudioObject","contentUrl""#,
            with: #""@type":"AudioObject","name":"The Song Live","contentUrl""#)
        let conflictingLiveChild = matchingLiveChild.replacingOccurrences(
            of: #""name":"The Song Live","contentUrl""#,
            with: #""name":"The Songlive","contentUrl""#)
        verify(MusicMatching.key("The Song Live") == MusicMatching.key("The Songlive"),
               "fixture reproduces normalized title collision")
        verify(!AutomaticWebAudioFinder.matches(in: matchingLiveChild, pageURL: pageURL,
                                                wish: liveWish).isEmpty,
               "matching child edition remains eligible")
        verify(AutomaticWebAudioFinder.matches(in: conflictingLiveChild, pageURL: pageURL,
                                               wish: liveWish).isEmpty,
               "child metadata cannot hide an incompatible edition behind a normalized key")
        let duplicateURL = URL(string: "https://example.com/song.mp3")!
        let duplicateLanding = URL(string: "https://example.com/song")!
        let firstLicense = AudioCatalogMatch(downloadURL: duplicateURL, itemURL: duplicateLanding, licenseURL: URL(string: "https://creativecommons.org/licenses/by/4.0/"), sourceName: "Openverse: fixture")
        let otherLicense = AudioCatalogMatch(downloadURL: duplicateURL, itemURL: duplicateLanding, licenseURL: URL(string: "https://creativecommons.org/licenses/by-nc/4.0/"), sourceName: "Openverse: fixture")
        verify(AudioSourceFinder.consistentOpenverseDuplicate(firstLicense, firstLicense), "identical attribution can collapse")
        verify(!AudioSourceFinder.consistentOpenverseDuplicate(firstLicense, otherLicense), "conflicting licenses cannot collapse")
        verify(!AudioSourceFinder.openversePageConsistent(page: 2, pageCount: 3, returned: 1, expectedPageCount: 2), "changing page totals cannot authorize selection")
        verify(AudioSourceFinder.openversePageConsistent(page: 1, pageCount: 0, returned: 0, expectedPageCount: nil), "empty zero-page inventory is a healthy miss")
        verify(!AudioSourceFinder.openversePageConsistent(page: 1, pageCount: 0, returned: 1, expectedPageCount: nil), "zero-page inventory with results is contradictory")
        verify(!AudioSourceFinder.openversePageConsistent(page: 2, pageCount: 0, returned: 0, expectedPageCount: 2), "zero-page result cannot replace an in-progress inventory")
        verify(AutomaticWebAudioFinder.recordingDurationEvidenceMatches(recording: "212", audio: "PT3M32S", wish: wish), "consistent numeric and ISO duration evidence matches")
        verify(AutomaticWebAudioFinder.recordingDurationEvidenceMatches(recording: nil, audio: 212.0, wish: wish), "child duration alone can establish runtime")
        verify(!AutomaticWebAudioFinder.recordingDurationEvidenceMatches(recording: nil, audio: nil, wish: wish), "timed request requires duration evidence")
        verify(!AutomaticWebAudioFinder.recordingDurationEvidenceMatches(recording: "PT3M32S", audio: "PT30S", wish: wish), "contradictory child runtime fails closed")
        verify(!AutomaticWebAudioFinder.recordingDurationEvidenceMatches(recording: "PT2M92S", audio: nil, wish: wish), "invalid ISO clock fields cannot normalize into matching duration")
        verify(AutomaticWebAudioFinder.matches(in: structuredPage.replacingOccurrences(of: #""duration":"PT3M32S","#, with: ""), pageURL: pageURL, wish: wish).isEmpty, "structured audio without runtime cannot match a timed request")
        let graphPage = ##"<script type="application/ld+json">{"@graph":[{"@type":"MusicRecording","name":"The Song","byArtist":{"@id":"#artist"},"duration":"PT3M32S","audio":{"@id":"#file"}},{"@id":"#artist","@type":"MusicGroup","name":"The Artist"},{"@id":"#file","@type":"AudioObject","contentUrl":"/song.mp3"}]}</script>"##
        verify(AutomaticWebAudioFinder.matches(in: graphPage, pageURL: pageURL, wish: wish)
            .first?.downloadURL.absoluteString == "https://artist.example/song.mp3",
               "structured artist and audio references resolve within the same page graph")
        let testURL = URL(string: "https://api.audius.co/v1/tracks/search")!
        let wifiCatalogRequest = AudioSourceFinder.catalogRequest(for: testURL)
        verify(wifiCatalogRequest.allowsCellularAccess == false,
               "catalog lookups cannot silently switch to cellular")
        verify(wifiCatalogRequest.allowsExpensiveNetworkAccess == false,
               "Wi-Fi-only source lookup avoids metered hotspots")
        verify(wifiCatalogRequest.allowsConstrainedNetworkAccess == false,
               "automatic lookups respect constrained network connections")
        verify(wifiCatalogRequest.timeoutInterval == 18,
               "Wi-Fi-only catalog lookup keeps bounded request timeout")
        let manuallyApprovedRequest = AudioSourceFinder.catalogRequest(
            for: testURL, allowsCellular: true)
        verify(manuallyApprovedRequest.allowsCellularAccess == true &&
               manuallyApprovedRequest.allowsExpensiveNetworkAccess == true &&
               manuallyApprovedRequest.allowsConstrainedNetworkAccess == true,
               "manual cellular opt-in enables catalog requests for that playlist")
        verify(AudioSourceFinder.exactMetadataMatch(title: "The Song", creator: "The Artist",
                                                     wish: wish), "exact title and artist")
        verify(!AudioSourceFinder.exactMetadataMatch(title: "The Song (Live)",
                                                      creator: "The Artist", wish: wish),
               "no alternate live version")
        verify(!AudioSourceFinder.exactMetadataMatch(title: "The Song", creator: "Another Artist",
                                                      wish: wish), "no other artist")
        verify(AudioSourceFinder.licensedURL("https://creativecommons.org/licenses/by/4.0/") != nil,
               "Creative Commons license accepted")
        verify(AudioSourceFinder.licensedURL("https://creativecommons.org/publicdomain/zero/1.0/") != nil,
               "CC0 accepted")
        verify(AudioSourceFinder.licensedURL("https://creativecommons.org.evil.example/licenses/by/4.0/") == nil,
               "spoofed license host rejected")
        verify(AudioSourceFinder.licensedURL("https://example.com/free-download.mp3") == nil,
               "audio links are not misrepresented as Creative Commons licenses")
        let archiveSearch = URLComponents(
            url: AudioSourceFinder.archiveSearchURL(for: wish, page: 2),
            resolvingAgainstBaseURL: false)!
        verify(archiveSearch.url?.host == "archive.org" &&
               archiveSearch.queryItems?.first(where: { $0.name == "page" })?.value == "2" &&
               archiveSearch.queryItems?.first(where: { $0.name == "rows" })?.value == "20",
               "Internet Archive searches a bounded second batch of public recordings")
        verify(URLComponents(url: AudioSourceFinder.archiveSearchURL(
            for: wish, page: 99), resolvingAgainstBaseURL: false)?
                .queryItems?.first(where: { $0.name == "page" })?.value == "2",
               "Internet Archive pagination clamps to the documented 2-page budget")
        let archiveFields = archiveSearch.queryItems?.filter { $0.name == "fl[]" }
            .compactMap(\.value) ?? []
        verify(archiveFields.contains("title") && archiveFields.contains("creator"),
               "Archive search retrieves title and creator before expensive detail lookups")
        let budget = AudioSourceFinder.ArchiveLookupBudget.self
        let started = Date(timeIntervalSince1970: 1_700_000_000)
        verify(budget.maxDetailRequestsPerPage == 8 &&
               budget.maxElapsedSeconds == 45,
               "per-song Archive requests and wall-clock time are bounded")
        verify(budget.canRequestDetails(
            completed: 0, startedAt: started, now: started) &&
               budget.canRequestDetails(
            completed: 7, startedAt: started, now: started.addingTimeInterval(44)),
               "Archive details can still be queried while within both limits")
        verify(!budget.canRequestDetails(
            completed: 8, startedAt: started, now: started) &&
               !budget.canRequestDetails(
            completed: 1, startedAt: started, now: started.addingTimeInterval(45)),
               "Archive stops at eight detail lookups or a 45-second window")
        verify(!budget.stillWithinWindow(
            startedAt: started, now: started.addingTimeInterval(46)),
               "Archive page two cannot start after per-song deadline")
        verify(AudioSourceFinder.archiveIndexRelevance(
            title: "The Song", creator: "The Artist", for: wish) >
               AudioSourceFinder.archiveIndexRelevance(
            title: "Another Song", creator: "The Artist", for: wish),
               "exact Archive title and creator are inspected before album/index noise")
        verify(AudioSourceFinder.archiveIndexRelevance(
            title: "Another Song", creator: "The Artist", for: wish) >
               AudioSourceFinder.archiveIndexRelevance(
            title: "Another Song", creator: "Another Artist", for: wish),
               "artist attribution remains a ranking signal")
        let archiveMatch = AudioCatalogMatch(
            downloadURL: URL(string: "https://archive.org/download/a/song.mp3")!,
            itemURL: URL(string: "https://archive.org/details/a")!,
            licenseURL: URL(string: "https://creativecommons.org/licenses/by/4.0/")!,
            sourceName: "Internet Archive")
        let commonsMatch = AudioCatalogMatch(
            downloadURL: URL(string: "https://upload.wikimedia.org/audio/song.mp3")!,
            itemURL: URL(string: "https://commons.wikimedia.org/wiki/File:song.mp3")!,
            licenseURL: URL(string: "https://creativecommons.org/licenses/by/4.0/")!,
            sourceName: "Wikimedia Commons")
        let discovered = [archiveMatch, commonsMatch]
        let urlCases: [(String, Bool)] = [
            ("https://archive.org/download/a/song.mp3", true),
            ("https://api.audius.co/v1/tracks/123/download", true),
            ("https://upload.wikimedia.org:443/audio/song.ogg", true),
            ("http://archive.org/song.mp3", false),
            ("https://user:password@archive.org/song.mp3", false),
            ("https://archive.org:8080/song.mp3", false),
            ("https://archive.org/song.mp3#fragment", false),
            ("https://audio.spotify.com./song.mp3", false),
            ("https://spotifycdn.com/song.mp3", false),
            ("https://r1.googlevideo.com/videoplayback", false),
            ("https://youtu.be/example", false),
            ("https://jamendo.com/song.mp3", false),
            ("https://notspotify.com/song.mp3", true)
        ]
        for (url, expected) in urlCases {
            verify(CatalogURLPolicy.permits(URL(string: url)!) == expected,
                   "catalog URL admission: \(url)")
        }
        let blockedCandidate = AudioCatalogMatch(
            downloadURL: URL(string: "https://audio.spotify.com./song.mp3")!,
            itemURL: archiveMatch.itemURL, licenseURL: nil, sourceName: "Invalid provider")
        let guardedReport = try AudioSourceFinder.catalogReport(from: [
            .init(rank: 0, provider: "Invalid provider", candidate: blockedCandidate, failure: nil),
            .init(rank: 1, provider: "Archive", candidate: archiveMatch, failure: nil)
        ])
        verify(guardedReport.candidates == [archiveMatch] &&
               guardedReport.warnings == ["Invalid provider: Catalog returned an ineligible audio URL."],
               "ineligible provider result cannot enter automatic download queue")
        let providerReport = try await AudioSourceFinder.discover(for: wish, allowsCellular: false, providers: [
            .init(rank: 2, name: "Commons", lookup: { _, _ in commonsMatch }),
            .init(rank: 0, name: "Archive", lookup: { requested, cellular in
                precondition(requested.title == "The Song" && !cellular)
                try await Task.sleep(nanoseconds: 1_000_000)
                return archiveMatch
            }),
            .init(rank: 1, name: "Failure", lookup: { _, _ in
                throw NSError(domain: "secret-signed-url", code: 1)
            }),
            .init(rank: 3, name: "Duplicate", lookup: { _, _ in archiveMatch })
        ])
        verify(providerReport.candidates == discovered,
               "modular providers preserve priority and isolate failed and duplicate results")
        verify(providerReport.warnings == ["Failure: Catalog lookup failed."],
               "unexpected provider errors do not expose URL or request details")
        let emptyProvider = try await AudioSourceFinder.discover(for: wish, allowsCellular: true, providers: [
            .init(rank: 0, name: "Empty", lookup: { _, cellular in
                precondition(cellular)
                return nil
            })
        ])
        verify(emptyProvider.candidates.isEmpty && emptyProvider.warnings.isEmpty,
               "provider receives cellular consent and a healthy miss is not an error")
        do {
            _ = try await AudioSourceFinder.discover(for: wish, allowsCellular: false, providers: [
                .init(rank: 0, name: "Offline", lookup: { _, _ in throw URLError(.timedOut) })
            ])
            fatalError("FAIL: total provider outage must throw")
        } catch {
            verify(error.localizedDescription.contains("-1001"), "network failure preserves only its safe error code")
        }
        let cancelled = Task {
            try await AudioSourceFinder.discover(for: wish, allowsCellular: false, providers: [
                .init(rank: 0, name: "Slow", lookup: { _, _ in
                    try await Task.sleep(nanoseconds: 1_000_000_000)
                    return archiveMatch
                })
            ])
        }
        cancelled.cancel()
        do {
            _ = try await cancelled.value
            fatalError("FAIL: cancelled provider discovery returned a report")
        } catch is CancellationError {
            print("PASS: provider cancellation propagates")
        }
        let partial = try AudioSourceFinder.catalogReport(from: [
            .init(rank: 0, provider: "Audius", candidate: nil, failure: "HTTP 429"),
            .init(rank: 1, provider: "Internet Archive", candidate: nil, failure: nil)
        ])
        verify(partial.candidates.isEmpty && partial.warnings == ["Audius: HTTP 429"],
               "one provider outage preserves a healthy no-match result and its diagnostic")
        let surviving = try AudioSourceFinder.catalogReport(from: [
            .init(rank: 0, provider: "Audius", candidate: nil, failure: "HTTP 403"),
            .init(rank: 1, provider: "Internet Archive", candidate: archiveMatch, failure: nil)
        ])
        verify(surviving.candidates.first?.downloadURL == archiveMatch.downloadURL,
               "a failed provider never discards another catalog's downloadable recording")
        do {
            _ = try AudioSourceFinder.catalogReport(from: [
                .init(rank: 0, provider: "Audius", candidate: nil, failure: "HTTP 429"),
                .init(rank: 1, provider: "Internet Archive", candidate: nil, failure: "HTTP 503")
            ])
            fatalError("FAIL: total catalog outage must remain retryable")
        } catch {
            verify(error.localizedDescription.contains("Audius") &&
                   error.localizedDescription.contains("503"),
                   "total outage reports the providers and specific failures")
        }
        let archiveJSON = #"{"metadata":{"title":"The Song","creator":"The Artist"},"files":[{"name":"The Song.mp3","source":"original","length":"212.43","size":"8419768"}]}"#
        let archiveItem = try JSONDecoder().decode(AudioSourceFinder.ArchiveItem.self,
                                                   from: Data(archiveJSON.utf8))
        let publicMatch = AudioSourceFinder.archiveCandidate(archiveItem,
            identifier: "public-recording", for: wish)
        verify(publicMatch?.downloadURL.lastPathComponent == "The Song.mp3" &&
               publicMatch?.licenseURL == nil,
               "real Archive decimal duration and absent license do not reject matching MP3")
        verify(AudioSourceFinder.archiveDurationSeconds("3:32") == 212, "Archive clock duration parses")
        verify(AudioSourceFinder.archiveDurationSeconds("2:92") == nil, "invalid Archive clock duration is rejected")
        verify(AudioSourceFinder.archivePageComplete(page: 2, rows: 15, reportedTotal: 35), "complete final Archive page")
        verify(!AudioSourceFinder.archivePageComplete(page: 1, rows: 1, reportedTotal: 35), "truncated Archive page cannot prove uniqueness")
        let incompleteArchive = try JSONDecoder().decode(AudioSourceFinder.SearchResponse.self, from: Data(#"{"response":{"numFound":2,"docs":[{"identifier":"valid"},null]}}"#.utf8))
        verify(!AudioSourceFinder.archiveSearchRowsComplete(incompleteArchive.response), "malformed search rows prevent uniqueness proof")
        let missingLength = try JSONDecoder().decode(AudioSourceFinder.ArchiveItem.self, from: Data(archiveJSON.replacingOccurrences(of: #""length":"212.43","#, with: "").utf8))
        verify(AudioSourceFinder.archiveCandidate(missingLength, identifier: "public-recording", for: wish) == nil, "timed Archive wish requires independent runtime")
        let ambiguousArchive = try JSONDecoder().decode(AudioSourceFinder.ArchiveItem.self, from: Data(archiveJSON.replacingOccurrences(of: "}]} ", with: "}]}").replacingOccurrences(of: #""size":"8419768"}]"#, with: #""size":"8419768"},{"name":"The Song.flac","source":"original"}]"#).utf8))
        verify(AudioSourceFinder.archiveCandidate(ambiguousArchive, identifier: "public-recording", for: wish) == nil, "competing original format prevents MP3 auto-selection")
        let cc = URL(string: "https://creativecommons.org/licenses/by/4.0/")!
        for ext in ["m4a", "aac", "flac", "wav", "aiff", "aif"] {
            let licensedJSON = archiveJSON.replacingOccurrences(of: "The Song.mp3", with: "The Song." + ext)
                .replacingOccurrences(of: #""creator":"The Artist""#, with: #""creator":"The Artist","licenseurl":"https://creativecommons.org/licenses/by/4.0/""#)
            let licensedItem = try JSONDecoder().decode(AudioSourceFinder.ArchiveItem.self, from: Data(licensedJSON.utf8))
            verify(AudioSourceFinder.archiveCandidate(licensedItem, identifier: "licensed-recording", for: wish)?.downloadURL.pathExtension == ext,
                   "licensed original \(ext) recording is eligible")
            verify(!AudioSourceFinder.archiveOriginalFormatEligible(name: "The Song." + ext, source: "original", license: nil),
                   "new original format requires explicit license evidence")
            verify(!AudioSourceFinder.archiveOriginalFormatEligible(name: "The Song." + ext, source: "derivative", license: cc),
                   "new format cannot authorize derivative")
        }
        verify(!AudioSourceFinder.archiveOriginalFormatEligible(name: "../The Song.flac", source: "original", license: cc),
               "unsafe original filename rejected")
        verify(!AudioSourceFinder.archiveOriginalFormatEligible(name: "The Song.ogg", source: "original", license: cc),
               "unsupported original format remains ineligible")
        verify(!AudioSourceFinder.archiveOriginalFormatEligible(name: "The Song.flac", source: "original",
                license: URL(string: "https://creativecommons.org/licenses/not-a-license/")!),
               "generic CC path is not license evidence")
        let oversizedJSON = archiveJSON.replacingOccurrences(of: "8419768", with: "104857601")
        let oversizedItem = try JSONDecoder().decode(AudioSourceFinder.ArchiveItem.self,
                                                     from: Data(oversizedJSON.utf8))
        verify(AudioSourceFinder.archiveCandidate(oversizedItem,
                   identifier: "public-recording", for: wish) == nil,
               "Archive file.size still rejects media larger than 100 MiB")
        let legacyMatch = try JSONDecoder().decode(AudioCatalogMatch.self,
            from: JSONEncoder().encode(archiveMatch))
        verify(legacyMatch.licenseURL == archiveMatch.licenseURL,
               "saved sources with license metadata remain decodable")
        if let publicMatch {
            let restored = try JSONDecoder().decode(AudioCatalogMatch.self,
                from: JSONEncoder().encode(publicMatch))
            verify(restored.licenseURL == nil && restored.downloadURL == publicMatch.downloadURL,
                   "public sources without license metadata survive persisted alternate-source roundtrip")
        }
        verify(AudioSourceFinder.prioritize(
            discovered, successfulProviders: [], failedProviders: [])
                .first?.sourceName == "Internet Archive",
               "new sources have equal neutral reliability and preserve discovery order")
        verify(AudioSourceFinder.prioritize(
            discovered, successfulProviders: ["Wikimedia Commons"], failedProviders: [])
                .first?.sourceName == "Wikimedia Commons",
               "verified offline imports improve source priority")
        verify(AudioSourceFinder.prioritize(
            discovered, successfulProviders: [], failedProviders: ["Internet Archive"])
                .first?.sourceName == "Wikimedia Commons",
               "terminal failures lower provider priority")
        verify(AudioSourceFinder.prioritize(
            [archiveMatch, archiveMatch, commonsMatch],
            successfulProviders: [], failedProviders: []).count == 2,
               "source scoring still removes duplicate download URLs")
        let ccMixterURL = URLComponents(
            url: AudioSourceFinder.ccMixterSearchURL(for: wish),
            resolvingAgainstBaseURL: false)!
        verify(ccMixterURL.url?.host == "ccmixter.org" &&
               ccMixterURL.queryItems?.first(where: { $0.name == "f" })?.value == "rss" &&
               ccMixterURL.queryItems?.first(where: { $0.name == "search" })?.value == wish.title &&
               ccMixterURL.queryItems?.first(where: { $0.name == "limit" })?.value == "20",
               "official ccMixter search uses bounded public RSS API")
        let ccMixterFeed = """
            <?xml version="1.0"?>
            <rss version="2.0" xmlns:dc="http://purl.org/dc/elements/1.1/"
                               xmlns:cc="http://creativecommons.org/ns#">
              <channel><title>ccMixter matches</title>
                <item>
                  <title>The Song</title>
                  <dc:creator>The Artist</dc:creator>
                  <link>https://ccmixter.org/files/the_artist/1234</link>
                  <enclosure url="https://ccmixter.org/content/the_artist/the_song.mp3"
                             type="audio/mpeg" />
                  <cc:license>https://creativecommons.org/licenses/by/4.0/</cc:license>
                </item>
              </channel>
            </rss>
            """
        let ccMixterMatches = AudioSourceFinder.ccMixterCandidates(
            in: Data(ccMixterFeed.utf8), matching: wish)
        verify(ccMixterMatches?.count == 1 &&
               ccMixterMatches?.first?.sourceName == "ccMixter" &&
               ccMixterMatches?.first?.downloadURL.pathExtension == "mp3",
               "ccMixter RSS exact recording with declared CC license is eligible")
        verify(AudioSourceFinder.ccMixterCandidates(
            in: Data("not xml".utf8), matching: wish) == nil,
               "malformed publisher RSS cannot create any MP3 candidates")
        let completeRSS = try AudioSourceFinder.completeCCMixterCandidates(
            in: Data(ccMixterFeed.utf8), matching: wish)
        verify(completeRSS.count == 1, "complete ccMixter RSS remains eligible")
        let fullRSS = "<rss><channel>" + String(repeating:
            "<item><title>Unrelated</title><link>https://ccmixter.org/files/test/1</link></item>",
            count: 20) + "</channel></rss>"
        do {
            _ = try AudioSourceFinder.completeCCMixterCandidates(in: Data(fullRSS.utf8), matching: wish)
            fatalError("FAIL: a full ccMixter page cannot certify uniqueness")
        } catch AudioSourceFinder.SourceError.unavailable {
            verify(true, "full ccMixter RSS is treated as incomplete")
        }
        do {
            _ = try AudioSourceFinder.completeCCMixterCandidates(in: Data("<rss>".utf8), matching: wish)
            fatalError("FAIL: malformed RSS is not a healthy miss")
        } catch AudioSourceFinder.SourceError.invalidResponse {
            verify(true, "malformed ccMixter RSS reports invalid response")
        }
        let ccMixterWrongLicense = ccMixterFeed.replacingOccurrences(
            of: "https://creativecommons.org/licenses/by/4.0/",
            with: "https://example.com/terms")
        verify(AudioSourceFinder.ccMixterCandidates(
            in: Data(ccMixterWrongLicense.utf8), matching: wish)?.count == 1,
               "matching ccMixter file does not require a Creative Commons label")
        let ccMixterWrongVersion = ccMixterFeed.replacingOccurrences(
            of: "<title>The Song</title>", with: "<title>The Song (Live)</title>")
        verify(AudioSourceFinder.ccMixterCandidates(
            in: Data(ccMixterWrongVersion.utf8), matching: wish)?.isEmpty == true,
               "ccMixter live/remix recording does not silently replace Spotify version")
        let ccMixterWrongHost = ccMixterFeed.replacingOccurrences(
            of: "https://ccmixter.org/content/", with: "https://evil.example/content/")
        verify(AudioSourceFinder.ccMixterCandidates(
            in: Data(ccMixterWrongHost.utf8), matching: wish)?.isEmpty == true,
               "untrusted MP3 host is rejected even when RSS claims a valid license")
        verify(AudioSourceFinder.catalogFileTitle("File:The Song.MP3") == "The Song",
               "catalog file extension matching ignores capitalization")
        verify(AudioSourceFinder.catalogFileTitle("The.mp3 Song") == "The.mp3 Song",
               "catalog title cleanup preserves internal extension-like text")
        for title in ["File:The Song.MP3", "The Song.Mp3"] {
            verify(AudioSourceFinder.openverseCandidate(
                title: title, creator: "The Artist",
                download: "https://upload.wikimedia.org/file.mp3",
                landing: "https://commons.wikimedia.org/wiki/File:test",
                license: "https://creativecommons.org/licenses/by/4.0/",
                filetype: "mp3", duration: 212000,
                source: "wikimedia", filesize: nil, wish: wish) != nil,
                "Openverse accepts exact recording with mixed-case extension")
        }
        let openverse = AudioSourceFinder.openverseCandidate(
            title: "The Song", creator: "The Artist",
            download: "https://upload.wikimedia.org/wikipedia/commons/1/12/the-song.mp3",
            landing: "https://commons.wikimedia.org/wiki/File:The_Song.mp3",
            license: "https://creativecommons.org/licenses/by/4.0/",
            filetype: "mp3", duration: 212000,
            source: "wikimedia", filesize: 5_000_000, wish: wish)
        verify(openverse != nil, "Openverse Wikimedia MP3 exact match accepted")
        let focusedOpenverse = URLComponents(
            url: AudioSourceFinder.openverseSearchURL(
                for: wish, fieldSearch: true, page: 2),
            resolvingAgainstBaseURL: false)?.queryItems ?? []
        func parameter(_ name: String, in items: [URLQueryItem]) -> String? {
            items.first(where: { $0.name == name })?.value
        }
        verify(parameter("title", in: focusedOpenverse) == wish.title &&
               parameter("creator", in: focusedOpenverse) == wish.artist &&
               parameter("extension", in: focusedOpenverse) == "mp3" &&
               parameter("page", in: focusedOpenverse) == "2",
               "focused Openverse lookup searches second page with exact title/artist filters")
        let broadOpenverse = URLComponents(
            url: AudioSourceFinder.openverseSearchURL(
                for: wish, fieldSearch: false, page: 1),
            resolvingAgainstBaseURL: false)?.queryItems ?? []
        verify(parameter("q", in: broadOpenverse) == "\"The Song\" \"The Artist\"" &&
               parameter("creator", in: broadOpenverse) == nil &&
               parameter("page_size", in: broadOpenverse) == "50",
               "Openverse fallback retains quoted title and artist search")
        verify(AudioSourceFinder.shouldSearchNextOpenversePage(
            page: 1, pageCount: 3, returned: 50, eligible: 0) &&
               AudioSourceFinder.shouldSearchNextOpenversePage(
                   page: 1, pageCount: nil, returned: 50, eligible: 0),
               "a full unmatched catalog page searches for more matching MP3s")
        verify(!AudioSourceFinder.shouldSearchNextOpenversePage(
            page: 1, pageCount: 1, returned: 50, eligible: 0) &&
               !AudioSourceFinder.shouldSearchNextOpenversePage(
                   page: 1, pageCount: nil, returned: 20, eligible: 0),
               "catalog exhaustion stops unnecessary pagination")
        verify(!AudioSourceFinder.shouldSearchNextOpenversePage(
            page: 2, pageCount: 100, returned: 50, eligible: 0) &&
               !AudioSourceFinder.shouldSearchNextOpenversePage(
                   page: 1, pageCount: 100, returned: 50, eligible: 1),
               "Openverse requests stay bounded and stop after a verified candidate")
        verify(AudioSourceFinder.openverseCandidate(
            title: "The Song", creator: "The Artist",
            download: "https://mp3d.jamendo.com/song.mp3",
            landing: "https://jamendo.com/song",
            license: "https://creativecommons.org/licenses/by/4.0/",
            filetype: "mp3", duration: 212000,
            source: "jamendo", filesize: nil, wish: wish) == nil,
            "restrictive offline license provider excluded")
        verify(AudioSourceFinder.openverseCandidate(
            title: "The Song", creator: "The Artist",
            download: "https://upload.wikimedia.org/file.mp3",
            landing: "https://commons.wikimedia.org/wiki/File:test",
            license: "https://creativecommons.org/licenses/by/4.0/",
            filetype: "mp3", duration: 245000,
            source: "wikimedia", filesize: nil, wish: wish) == nil,
            "alternate duration rejected")
        verify(AudioSourceFinder.openverseCandidate(
            title: "The Song", creator: "The Artist",
            download: "https://upload.wikimedia.org/file.mp3",
            landing: "https://commons.wikimedia.org/wiki/File:test",
            license: nil, filetype: "mp3", duration: 212000,
            source: "wikimedia", filesize: nil, wish: wish) != nil,
            "matching public MP3 remains eligible without license metadata")
        for name in ["01 - The Song.mp3", "02. The Song.mp3", "003_The_Song.mp3"] {
            verify(AudioSourceFinder.archiveFileCandidate(
                name: name, source: "original", sizeBytes: "5421879",
                itemTitle: "The Album", itemCreator: wish.artist,
                audioFileCount: 3, wish: wish),
                "numbered album track matches: \(name)")
        }
        for name in ["01 - The Song (Live).mp3", "99 The Song.mp3", "01 - Other Song.mp3"] {
            verify(!AudioSourceFinder.archiveFileCandidate(
                name: name, source: "original", sizeBytes: "5421879",
                itemTitle: "The Album", itemCreator: wish.artist,
                audioFileCount: 3, wish: wish),
                "number stripping preserves recording identity: \(name)")
        }
        verify(AudioSourceFinder.archiveFileCandidate(
            name: "The Song.mp3", source: "original", sizeBytes: "5421879",
            itemTitle: "The Album", itemCreator: "The Artist",
            audioFileCount: 8, wish: wish),
            "exact individual MP3 is eligible inside an album")
        verify(!AudioSourceFinder.archiveFileCandidate(
            name: "The Song (Live).mp3", source: "original", sizeBytes: "5421879",
            itemTitle: "The Album", itemCreator: "The Artist",
            audioFileCount: 8, wish: wish),
            "do not substitute album live takes")
        verify(!AudioSourceFinder.archiveFileCandidate(
            name: "The Song.mp3", source: "derivative", sizeBytes: "5421879",
            itemTitle: "The Album", itemCreator: "The Artist",
            audioFileCount: 8, wish: wish),
            "generated derivatives never qualify in multiple-audio archives")
        verify(!AudioSourceFinder.archiveFileCandidate(
            name: "unrelated-file.mp3", source: "original", sizeBytes: "5421879",
            itemTitle: "The Song", itemCreator: "The Artist",
            audioFileCount: 1, wish: wish),
            "single-song item cannot authorize an unrelated physical filename")
        verify(!AudioSourceFinder.archiveFileCandidate(
            name: "The Song.mp3", source: "original", sizeBytes: "105000000",
            itemTitle: "The Song", itemCreator: "The Artist",
            audioFileCount: 1, wish: wish),
            "archive size interpreted as bytes and oversized media rejected")
        verify(!AudioSourceFinder.archiveFileCandidate(
            name: "The Song.mp3", source: "original", sizeBytes: "5400000",
            itemTitle: "The Album", itemCreator: "Wrong Artist",
            audioFileCount: 4, wish: wish),
            "album file with wrong credited artist never qualifies")
        verify(AudioSourceFinder.openverseCandidate(
            title: "The Song", creator: "The Artist",
            download: "https://upload.wikimedia.org/file.mp3",
            landing: "https://commons.wikimedia.org/wiki/File:test",
            license: "https://creativecommons.org/licenses/by/4.0/",
            filetype: "mp3", duration: 212000,
            source: "wikimedia", filesize: nil, wish: wish) != nil,
            "Openverse milliseconds decoded correctly for valid recording")
        verify(AudioSourceFinder.openverseCandidate(
            title: "The Song", creator: "The Artist",
            download: "https://upload.wikimedia.org/file.mp3",
            landing: "https://commons.wikimedia.org/wiki/File:test",
            license: "https://creativecommons.org/licenses/by/4.0/",
            filetype: "mp3", duration: 212,
            source: "wikimedia", filesize: nil, wish: wish) == nil,
            "do not mistake Openverse milliseconds for seconds")
        let shortOpenverseWish = PlaylistWish(title: "The Song", artist: "The Artist", album: "", spotifyURL: nil, durationSeconds: 15)
        func openverseTimed(_ duration: Double?, _ requested: PlaylistWish) -> AudioCatalogMatch? {
            AudioSourceFinder.openverseCandidate(title: "The Song", creator: "The Artist", download: "https://upload.wikimedia.org/file.mp3", landing: "https://commons.wikimedia.org/wiki/File:test", license: "https://creativecommons.org/licenses/by/4.0/", filetype: "mp3", duration: duration, source: "wikimedia", filesize: nil, wish: requested)
        }
        verify(openverseTimed(nil, wish) == nil, "timed Openverse wish requires catalog runtime")
        verify(openverseTimed(.infinity, wish) == nil, "non-finite Openverse runtime rejected")
        verify(openverseTimed(12000, shortOpenverseWish) == nil, "short preview cannot use full-track tolerance")
        verify(openverseTimed(15000, shortOpenverseWish) != nil, "exact short track duration accepted")
        verify(openverseTimed(214000, wish) != nil && openverseTimed(210000, wish) != nil,
               "catalog runtime exactly two seconds from expected is eligible")
        verify(openverseTimed(214010, wish) == nil && openverseTimed(209990, wish) == nil,
               "catalog runtime outside two seconds is rejected in either direction")
        verify(openverseTimed(15500, shortOpenverseWish) != nil && openverseTimed(15510, shortOpenverseWish) == nil,
               "short recording keeps tighter half-second tolerance")
        verify(!RecordingDurationPolicy.agrees(measured: .infinity, expected: 212) &&
               !RecordingDurationPolicy.agrees(measured: 212, expected: 0),
               "final media policy rejects invalid duration evidence")
        let catalogHTML = Data("<html>error</html>".utf8)
        let catalogResponse = HTTPURLResponse(url: URL(string: "https://api.openverse.org/v1/audio/")!, statusCode: 200, httpVersion: nil, headerFields: ["Content-Type": "application/json"])!
        verify((try? AudioSourceFinder.validatedCatalogBody(catalogHTML, response: catalogResponse, maximumBytes: 1000)) == nil, "HTML masquerading as catalog JSON rejected")
        verify((try? AudioSourceFinder.validatedCatalogBody(Data("{}".utf8), response: catalogResponse, maximumBytes: 1000)) != nil, "valid nonempty catalog payload accepted")
        let paddedHTML = Data((String(repeating: " ", count: 600) + "<HTML>error</HTML>").utf8)
        let bomHTML = Data([0xEF, 0xBB, 0xBF]) + paddedHTML
        let untypedCatalog = HTTPURLResponse(url: catalogResponse.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
        for response in [catalogResponse, untypedCatalog] {
            verify((try? AudioSourceFinder.validatedCatalogBody(paddedHTML, response: response, maximumBytes: 1000)) == nil,
                   "long whitespace cannot conceal HTML")
            verify((try? AudioSourceFinder.validatedCatalogBody(bomHTML, response: response, maximumBytes: 1000)) == nil,
                   "UTF-8 BOM cannot conceal HTML")
            verify((try? AudioSourceFinder.validatedCatalogBody(Data(" \r\n\t".utf8), response: response, maximumBytes: 1000)) == nil,
                   "whitespace-only catalog body is invalid")
            let paddedJSON = Data([0xEF, 0xBB, 0xBF]) + Data("  {}".utf8)
            verify((try? AudioSourceFinder.validatedCatalogBody(paddedJSON, response: response, maximumBytes: 1000)) == paddedJSON,
                   "valid catalog bytes are not rewritten")
        }
        let rss = Data("<?xml version=\"1.0\"?><rss version=\"2.0\"/>".utf8)
        verify((try? AudioSourceFinder.validatedCatalogBody(rss, response: untypedCatalog, maximumBytes: 1000)) == rss,
               "RSS provider remains supported")
        let commonsUntimedWish = PlaylistWish(title: "The Song", artist: "The Artist", album: "", spotifyURL: nil, durationSeconds: nil)
        verify(AudioSourceFinder.commonsSearchComplete(Data(#"{"query":{"pages":{}}}"#.utf8)), "complete Commons inventory is eligible for evaluation")
        verify(!AudioSourceFinder.commonsSearchComplete(Data(#"{"continue":{"gsroffset":20},"query":{"pages":{}}}"#.utf8)), "uninspected Commons continuation prevents automatic selection")
        verify(!AudioSourceFinder.commonsSearchComplete(Data(#"{"continue":{"gsroffset":20}}"#.utf8)), "missing Commons query cannot authorize a recording")
        verify(AudioSourceFinder.commonsCandidate(
            fileTitle: "File:The Song.mp3", artistCredit: "The Artist",
            download: "https://upload.wikimedia.org/file.mp3",
            landing: "https://commons.wikimedia.org/wiki/File:test",
            license: "https://creativecommons.org/licenses/by/4.0/",
            bytes: 4_000_000, wish: wish) == nil,
            "timed wishes cannot match Commons without duration evidence")
        let commons = AudioSourceFinder.commonsCandidate(
            fileTitle: "File:The Song.mp3", artistCredit: "The Artist",
            download: "https://upload.wikimedia.org/wikipedia/commons/1/12/The_Song.mp3",
            landing: "https://commons.wikimedia.org/wiki/File:The_Song.mp3",
            license: "https://creativecommons.org/licenses/by/4.0/",
            bytes: 4_000_000, wish: commonsUntimedWish)
        verify(commons?.sourceName == "Wikimedia Commons",
               "direct Commons file with exact credit and license accepted")
        let commonsWithoutLicense = AudioSourceFinder.commonsCandidate(
            fileTitle: "File:The Song.mp3", artistCredit: "The Artist",
            download: "https://upload.wikimedia.org/file.mp3",
            landing: "https://commons.wikimedia.org/wiki/File:test",
            license: nil, bytes: 8_000_000, wish: commonsUntimedWish)
        verify(commonsWithoutLicense != nil && commonsWithoutLicense?.licenseURL == nil,
               "Commons identity and direct-file checks do not require license metadata")
        verify(AudioSourceFinder.commonsCandidate(
            fileTitle: "File:The Song.mp3", artistCredit: "Different Performer",
            download: "https://upload.wikimedia.org/wikipedia/commons/1/12/The_Song.mp3",
            landing: "https://commons.wikimedia.org/wiki/File:The_Song.mp3",
            license: "https://creativecommons.org/licenses/by/4.0/",
            bytes: nil, wish: commonsUntimedWish) == nil,
            "Wikimedia version with different artist rejected")
        verify(AudioSourceFinder.commonsCandidate(
            fileTitle: "File:The Song.mp3", artistCredit: "The Artist",
            download: "https://malicious.invalid/wikipedia/commons/1/12/The_Song.mp3",
            landing: "https://commons.wikimedia.org/wiki/File:The_Song.mp3",
            license: "https://creativecommons.org/licenses/by/4.0/",
            bytes: nil, wish: commonsUntimedWish) == nil,
            "Commons download cannot redirect to untrusted upload hosts")
        verify(AudioSourceFinder.commonsCandidate(
            fileTitle: "File:The Song.mp3", artistCredit: "<a>Unverified Artist</a>",
            download: "https://upload.wikimedia.org/file.mp3",
            landing: "https://commons.wikimedia.org/wiki/File:The_Song.mp3",
            license: "https://creativecommons.org/licenses/by/4.0/",
            bytes: nil, wish: commonsUntimedWish) == nil,
            "HTML author credits are not mistaken for verified artists")
        // Web-wide search lists possible source pages; unlike catalog matches
        // these are never automatically treated as licensed MP3 recordings.
        let webQuery = WebAudioSearch.searchQuery(for: wish)
        verify(webQuery.contains("The Song") && webQuery.contains("The Artist"),
               "web query includes the requested title and artist")
        let browser = WebAudioSearch.browserURL(for: wish)
        verify(browser.scheme == "https" && browser.host == "search.brave.com",
               "web search browser fallback is HTTPS")
        verify(WebAudioSearch.sanitizedResultURL(
            "https://artist.bandcamp.com/track/the-song") != nil,
            "artist-hosted download pages are discoverable")
        verify(WebAudioSearch.sanitizedResultURL(
            "https://official.example/music/the-song.mp3") != nil,
            "direct HTTPS MP3 candidate can be surfaced for user review")
        verify(WebAudioSearchResult(title: "File", description: "",
            url: URL(string: "https://official.example/music/the-song.mp3")!).isDirectAudio,
            "direct audio links distinguished from landing pages")
        verify(WebAudioSearch.sanitizedResultURL("http://official.example/song.mp3") == nil,
               "insecure web results rejected")
        verify(WebAudioSearch.sanitizedResultURL(
            "https://user:pass@official.example/song.mp3") == nil,
            "credential-bearing web results rejected")
        verify(WebAudioSearch.sanitizedResultURL("https://localhost/song.mp3") == nil,
               "local-host web results rejected")
        verify(WebAudioSearch.sanitizedResultURL(
            "https://open.spotify.com/track/0123456789") == nil,
            "Spotify links are not presented as downloadable audio")
        let quickQueries = WebAudioSearch.searchQueries(for: wish, depth: .quick)
        let thoroughQueries = WebAudioSearch.searchQueries(for: wish, depth: .thorough)
        let extensiveQueries = WebAudioSearch.searchQueries(for: wish, depth: .extensive)
        verify(quickQueries.count == 1 && thoroughQueries.count == 3 &&
               extensiveQueries.count == 5, "selectable API request budget per song")
        verify(Set(extensiveQueries).count == 5, "search strategies use distinct queries")
        verify(extensiveQueries.contains(where: { $0.contains("filetype:mp3") }),
               "file-oriented search included in extensive mode")
        verify(extensiveQueries.contains(where: { $0.contains("bandcamp.com") }),
               "store and artist-site discovery included")
        verify(WebAudioSearch.BrowserProvider.allCases.count == 10,
               "ten browser search destinations available without an API key")
        for provider in WebAudioSearch.BrowserProvider.allCases {
            let link = WebAudioSearch.browserURL(for: wish, provider: provider)
            verify(link.scheme == "https" && link.host != nil &&
                   !link.absoluteString.contains(" "), "safe encoded search URL for \(provider.rawValue)")
        }
        verify(WebAudioSearch.browserURL(for: wish, provider: .bandcamp).host == "bandcamp.com",
               "artist store search link targets Bandcamp")
        verify(WebAudioSearch.browserURL(for: wish, provider: .archive).host == "archive.org",
               "archive search link targets Internet Archive")
        let ccMixterBrowseURL = WebAudioSearch.browserURL(
            for: wish, provider: .ccMixter)
        verify(ccMixterBrowseURL.host == "ccmixter.org" &&
               ccMixterBrowseURL.path == "/search" &&
               URLComponents(url: ccMixterBrowseURL, resolvingAgainstBaseURL: false)?
                    .queryItems?.first(where: { $0.name == "search_text" })?.value ==
                    "\(wish.artist) \(wish.title)",
               "publisher fallback opens ccMixter search directly")
        verify(WebAudioSearch.sanitizedResultURL("https://192.168.1.1/music/song.mp3") == nil,
               "search results pointing to private networks are discarded")
        verify(WebAudioSearch.sanitizedResultURL("https://router.internal/song.mp3") == nil,
               "internal network hostname excluded")
        let sourcePage = URL(string: "https://artist.example/releases/album")!
        let pageHTML = #"""
            <html><head>
              <meta property="og:audio:secure_url" content="/media/lead-track.mp3">
              <meta property="og:audio" content="https://artist.example/media/lead-track.mp3">
            </head>
            <body>
              <audio controls><source type="audio/mpeg" src="../audio/second-track.mp3"></audio>
              <a href="https://files.example/authorized%20track.mp3?download=1&amp;v=2" download>Download</a>
              <a href="http://unsecured.example/song.mp3">HTTP is rejected</a>
              <a href="https://localhost/internal.mp3">Local network is rejected</a>
              <a href="https://artist.example/stream.m3u8">Streaming manifests are rejected</a>
              <script type="application/ld+json">
                {"@context":"https://schema.org","@type":"AudioObject",
                 "contentUrl":"https://cdn.example.org/files/third-track.m4a"}
              </script>
              <script type="application/ld+json">
                {"@type":"VideoObject","contentUrl":"https://cdn.example.org/video.mp3"}
              </script>
            </body></html>
            """#
        let pageLinks = AudioLandingPageInspector.candidates(in: pageHTML, pageURL: sourcePage)
        verify(pageLinks.count == 4,
               "inspects audio/meta/anchor/JSON-LD links without unsafe duplicates")
        verify(pageLinks.contains { $0.absoluteString == "https://artist.example/media/lead-track.mp3" },
               "relative Open Graph audio metadata is resolved")
        verify(pageLinks.contains { $0.absoluteString == "https://artist.example/audio/second-track.mp3" },
               "relative HTML5 audio source is resolved")
        verify(pageLinks.contains { $0.absoluteString ==
               "https://files.example/authorized%20track.mp3?download=1&v=2" },
               "escaped ampersands retain direct file URL parameters")
        verify(pageLinks.contains { $0.absoluteString == "https://cdn.example.org/files/third-track.m4a" },
               "structured AudioObject metadata exposes direct M4A audio")
        verify(!pageLinks.contains { $0.absoluteString.hasSuffix("video.mp3") },
               "unrelated JSON-LD video files are not treated as audio")
        verify(AudioLandingPageInspector.candidateURL("javascript:alert(1)", relativeTo: sourcePage) == nil,
               "script URLs are never audio candidates")
        verify(AudioLandingPageInspector.candidateURL("https://localhost/song.mp3",
                relativeTo: sourcePage) == nil, "local-network audio URLs rejected")
        verify(AudioLandingPageInspector.candidateURL("https://127.0.0.2/song.mp3",
                relativeTo: sourcePage) == nil, "all literal loopback IPs rejected")
        verify(AudioLandingPageInspector.candidateURL("https://192.168.50.2/song.mp3",
                relativeTo: sourcePage) == nil, "private IP audio links rejected")
        verify(AudioLandingPageInspector.candidateURL("https://artist.example:8443/song.mp3",
                relativeTo: sourcePage) == nil, "nonstandard source ports rejected")
        verify(AudioLandingPageInspector.candidateURL("track.m3u8",
                relativeTo: sourcePage) == nil, "streaming playlists are not direct audio")
        verify(AudioLandingPageInspector.candidates(in: String(repeating: "a", count: 1_000_001),
                pageURL: sourcePage).isEmpty, "oversized HTML is never parsed")
        let aligned = WebAudioSearchResult(
            title: "The Artist — The Song MP3", description: "Official music download",
            url: URL(string: "https://publisher.example/the-song.mp3")!)
        let unrelated = WebAudioSearchResult(
            title: "Random artist audio", description: "A different song",
            url: URL(string: "https://publisher.example/random-page")!)
        let textOnly = WebAudioSearchResult(
            title: "The Artist - The Song", description: "Music store listing",
            url: URL(string: "https://publisher.example/album/song")!)
        verify(WebAudioSearch.resultScore(aligned, for: wish) >
               WebAudioSearch.resultScore(textOnly, for: wish),
               "matching downloadable audio files rank above matching pages")
        verify(WebAudioSearch.resultScore(textOnly, for: wish) >
               WebAudioSearch.resultScore(unrelated, for: wish),
               "artist/title evidence ranks ahead of unrelated web pages")
        verify(WebAudioSearch.resultScore(unrelated, for: wish) == 0,
               "unrelated links are not described as confirmed song matches")
        let downloadButtonHTML = #"""
            <a href="/download?track=123" download>Artist download</a>
            <a href="/download?track=321">Ordinary page link</a>
            <source src="/audio?file=554" type="audio/mpeg">
            <a href="/index.html" download>Not an audio file</a>
            <a href="/stream.m3u8" download>Never use streaming manifests</a>
            <a href="/actual-song.mp3">Normal MP3 file</a>
            """#
        let buttons = AudioLandingPageInspector.candidates(
            in: downloadButtonHTML, pageURL: sourcePage)
        verify(buttons.contains { $0.absoluteString == "https://artist.example/download?track=123" },
               "explicit download attribute discovers extensionless endpoint")
        verify(buttons.contains { $0.absoluteString == "https://artist.example/audio?file=554" },
               "audio MIME source tag discovers extensionless endpoint")
        verify(!buttons.contains { $0.absoluteString == "https://artist.example/download?track=321" },
               "an ordinary webpage link is not treated as audio")
        verify(!buttons.contains { $0.pathExtension == "html" },
               "HTML pages cannot masquerade as download buttons")
        verify(!buttons.contains { $0.pathExtension == "m3u8" },
               "streaming manifests cannot masquerade as audio downloads")
        verify(buttons.contains { $0.lastPathComponent == "actual-song.mp3" },
               "traditional direct MP3 links still supported")
        verify(AudioLandingPageInspector.candidateURL(
            "/download?id=1", relativeTo: sourcePage) == nil,
            "extensionless URL requires explicit page audio evidence")
        verify(AudioLandingPageInspector.candidateURL(
            "/download?id=1", relativeTo: sourcePage, explicitlyDownloadable: true) != nil,
            "explicit download button permits later HTTP HEAD validation")
        let validHead = HTTPURLResponse(url: sourcePage, statusCode: 200,
            httpVersion: nil, headerFields: [
                "Content-Type": "audio/mpeg",
                "Content-Length": "1000000"
            ])!
        let htmlHead = HTTPURLResponse(url: sourcePage, statusCode: 200,
            httpVersion: nil, headerFields: ["Content-Type": "text/html"])!
        let redirectHead = HTTPURLResponse(url: sourcePage, statusCode: 302,
            httpVersion: nil, headerFields: ["Content-Type": "audio/mpeg"])!
        let giantHead = HTTPURLResponse(url: sourcePage, statusCode: 200,
            httpVersion: nil, headerFields: [
                "Content-Type": "audio/mpeg",
                "Content-Length": "200000000"
            ])!
        verify(AudioLandingPageInspector.isVerifiedAudioResponse(validHead),
               "audio HEAD response passes MIME and size checks")
        verify(!AudioLandingPageInspector.isVerifiedAudioResponse(htmlHead),
               "HTML returned by an extensionless link is rejected")
        verify(!AudioLandingPageInspector.isVerifiedAudioResponse(redirectHead),
               "redirect response cannot be accepted as downloadable audio")
        verify(!AudioLandingPageInspector.isVerifiedAudioResponse(giantHead),
               "oversized audio content length is rejected")
        let publisherHTML = #"""
            <meta property="og:audio" content="/media?id=531">
            <audio src="/download/audio?file=23"></audio>
            <script type="application/ld+json">
            {"@type":"AudioObject","contentUrl":"/api/audio/recording?id=11"}
            </script>
            """#
        let declaredDownloads = AudioLandingPageInspector.candidates(
            in: publisherHTML, pageURL: sourcePage)
        verify(declaredDownloads.count == 3,
                    "Open Graph, HTML audio and AudioObject all support extensionless audio URLs")
        verify(declaredDownloads.contains {
            $0.absoluteString == "https://artist.example/media?id=531"
        }, "extensionless og:audio link is offered for HEAD verification")
        verify(declaredDownloads.contains {
            $0.absoluteString == "https://artist.example/download/audio?file=23"
        }, "extensionless <audio> source is offered for HEAD verification")
        verify(declaredDownloads.contains {
            $0.absoluteString == "https://artist.example/api/audio/recording?id=11"
        }, "extensionless Schema.org AudioObject contentUrl is offered for HEAD verification")
        let pageWithManyLinks = (0..<30).map {
            "<a href=\"/misc/loose-\($0).mp3\">Unrelated file</a>"
        }.joined() + #"<meta property="og:audio" content="/verified-track.mp3">"#
        let prioritizedLinks = AudioLandingPageInspector.candidates(
            in: pageWithManyLinks, pageURL: sourcePage)
        verify(prioritizedLinks.count == 25,
                    "source inspection remains bounded to 25 candidates")
        verify(prioritizedLinks.first?.lastPathComponent == "verified-track.mp3",
                    "explicit publisher audio beats first 25 generic anchors")
        let weakPage = WebAudioSearchResult(
            title: "The Song", description: "Unknown artist, unrelated store",
            url: URL(string: "https://elsewhere.example/the-song")!)
        let irrelevantPage = WebAudioSearchResult(
            title: "Shopping website", description: "Buy a hat",
            url: URL(string: "https://store.example/hats")!)
        let chosenPages = WebAudioSearch.pagesWorthInspecting(
            [irrelevantPage, weakPage, aligned, textOnly],
            for: wish, limit: 2)
        verify(chosenPages.map(\.url) == [textOnly.url, weakPage.url],
               "batch inspection prioritizes strong artist/title matches, excludes audio URLs")
        verify(WebAudioSearch.pagesWorthInspecting(
            [irrelevantPage], for: wish, limit: 3).isEmpty,
               "unrelated search pages are not visited automatically")
        verify(WebAudioSearch.pagesWorthInspecting(
            [textOnly], for: wish, limit: 0).isEmpty,
               "zero page-inspection budget makes no network candidates")

        verify(AudioSourceFinder.audiusPermalink("/the-artist/the-song")?.absoluteString ==
               "https://audius.co/the-artist/the-song",
               "relative Audius track permalink resolves to trusted origin")
        verify(AudioSourceFinder.audiusPermalink("https://audius.co/the-artist/the-song") != nil,
               "absolute Audius track permalink remains supported")
        for raw in ["//evil.example/song", "https://audius.co.evil.example/a/b",
                    "https://user@audius.co/a/b", "/artist", "/artist/../song",
                    "/artist/song?next=evil", "http://audius.co/a/b"] {
            verify(AudioSourceFinder.audiusPermalink(raw) == nil,
                   "untrusted or malformed Audius permalink rejected: \(raw)")
        }
        // Relevant fields captured from the public /v1/tracks/D7KyD response.
        // This real recording is NOT downloadable; never turn it into a candidate.
        let liveAudiusJSON = #"""
        {"id": "D7KyD", "title": "Paauer | Baauer B2B Party Favor | B&L Block Party LA (Live Set)", "permalink": "/TeamBandL/paauer-|-baauer-b2b-party-favor-|-bl-block-party-la-live-set-725", "duration": 5265, "is_downloadable": false, "download_conditions": null, "is_download_gated": false, "is_stream_gated": false, "is_unlisted": false, "user": {"name": "Brownies & Lemonade", "handle": "TeamBandL"}}
        """#
        let liveAudius = try? JSONDecoder().decode(
            AudioSourceFinder.AudiusTrack.self, from: Data(liveAudiusJSON.utf8))
        verify(liveAudius != nil, "real Audius response fields decode")
        verify(liveAudius.flatMap { AudioSourceFinder.audiusPermalink($0.permalink) }?.host == "audius.co",
               "real relative Audius permalink resolves to trusted host")
        if let liveAudius {
            let liveWish = PlaylistWish(title: liveAudius.title,
                artist: liveAudius.user?.name ?? "", album: "", spotifyURL: nil,
                durationSeconds: liveAudius.duration)
            verify(AudioSourceFinder.audiusCandidate(liveAudius, for: liveWish) == nil,
                   "real non-downloadable recording remains excluded")
        }
        // Relevant fields from a real ungated, download-enabled search result.
        let eligibleAudiusJSON = #"""
        {"id": "dloY13J", "title": "ohnoitsdoug x diskade - Sound System Check [FREE DOWNLOAD]", "permalink": "/diskadebass/ohnoitsdoug-x-diskade-sound-system-check-free-download", "duration": 192, "is_downloadable": true, "download_conditions": null, "is_download_gated": false, "is_stream_gated": false, "is_unlisted": false, "user": {"name": "DISKADE", "handle": "diskadebass"}}
        """#
        let eligibleAudius = try? JSONDecoder().decode(
            AudioSourceFinder.AudiusTrack.self, from: Data(eligibleAudiusJSON.utf8))
        verify(eligibleAudius != nil, "real downloadable Audius result decodes")
        if let track = eligibleAudius {
            let requested = PlaylistWish(title: track.title, artist: track.user?.name ?? "",
                album: "", spotifyURL: nil, durationSeconds: track.duration)
            let candidate = AudioSourceFinder.audiusCandidate(track, for: requested)
            verify(candidate?.downloadURL.absoluteString ==
                   "https://api.audius.co/v1/tracks/dloY13J/download",
                   "real downloadable relative permalink creates expected MP3 candidate")
            verify(candidate?.itemURL.host == "audius.co",
                   "real download candidate retains trusted attribution")
        }
        let audiusArtist = AudioSourceFinder.AudiusTrack.User(
            name: "The Artist", handle: "the-artist")
        let audiusOK = AudioSourceFinder.AudiusTrack(
            id: "D7KyD", title: "The Song", user: audiusArtist,
            duration: 212, is_downloadable: true, is_download_gated: false,
            is_stream_gated: false, is_unlisted: false,
            download_conditions: nil, permalink: "https://audius.co/the-artist/the-song",
            license: nil)
        var conflictingAudius = audiusOK
        conflictingAudius.downloadable = false
        verify(AudioSourceFinder.audiusCandidate(conflictingAudius, for: wish) == nil,
               "explicit false alternate Audius flag prevents automatic download")
        let fallbackAudius = AudioSourceFinder.AudiusTrack(
            id: "D7KyD", title: "The Song", user: audiusArtist,
            duration: 212, is_downloadable: nil, is_download_gated: false,
            is_stream_gated: false, is_unlisted: false,
            download_conditions: nil, permalink: "https://audius.co/the-artist/the-song",
            license: nil, downloadable: true)
        verify(AudioSourceFinder.audiusCandidate(fallbackAudius, for: wish) != nil,
               "alternate Audius download flag works when primary flag is absent")
        let audiusMatch = AudioSourceFinder.audiusCandidate(audiusOK, for: wish)
        verify(audiusMatch?.downloadURL.host == "api.audius.co",
               "Audius artist-enabled direct-download endpoint is recognized")
        verify(audiusMatch?.sourceName.contains("Audius") == true,
               "Audius attribution is retained")
        verify(audiusMatch?.downloadURL.absoluteString.contains("/download") == true,
               "Audius requires real download endpoint, not streaming playback")
        verify(AudioSourceFinder.audiusSearchURL(for: wish).absoluteString.contains(
            "only_downloadable=true"), "Audius search filters to downloadable tracks")
        let audiusNonDownload = AudioSourceFinder.AudiusTrack(
            id: "D7KyD", title: "The Song", user: audiusArtist,
            duration: 212, is_downloadable: false, is_download_gated: false,
            is_stream_gated: false, is_unlisted: false,
            download_conditions: nil, permalink: "https://audius.co/the-artist/the-song",
            license: nil)
        verify(AudioSourceFinder.audiusCandidate(audiusNonDownload, for: wish) == nil,
               "Audius stream-only recordings cannot auto-download")
        var conflictingPrimary = audiusNonDownload
        conflictingPrimary.downloadable = true
        verify(AudioSourceFinder.audiusCandidate(conflictingPrimary, for: wish) == nil,
               "alternate true cannot override explicit primary false")
        let audiusGated = AudioSourceFinder.AudiusTrack(
            id: "D7KyD", title: "The Song", user: audiusArtist,
            duration: 212, is_downloadable: true, is_download_gated: true,
            is_stream_gated: false, is_unlisted: false,
            download_conditions: nil, permalink: "https://audius.co/the-artist/the-song",
            license: nil)
        verify(AudioSourceFinder.audiusCandidate(audiusGated, for: wish) == nil,
               "Audius paid or gated downloads are rejected")
        let audiusWrongArtist = AudioSourceFinder.AudiusTrack(
            id: "D7KyD", title: "The Song",
            user: .init(name: "Another Artist", handle: "someone"),
            duration: 212, is_downloadable: true, is_download_gated: false,
            is_stream_gated: false, is_unlisted: false,
            download_conditions: nil, permalink: "https://audius.co/someone/the-song",
            license: nil)
        verify(AudioSourceFinder.audiusCandidate(audiusWrongArtist, for: wish) == nil,
               "a title match cannot replace the original Spotify artist")
        let audiusWrongDuration = AudioSourceFinder.AudiusTrack(
            id: "D7KyD", title: "The Song", user: audiusArtist,
            duration: 30, is_downloadable: true, is_download_gated: false,
            is_stream_gated: false, is_unlisted: false,
            download_conditions: nil, permalink: "https://audius.co/the-artist/the-song",
            license: nil)
        verify(AudioSourceFinder.audiusCandidate(audiusWrongDuration, for: wish) == nil,
               "preview-length recordings are rejected against Spotify duration")
        let audiusSpoof = AudioSourceFinder.AudiusTrack(
            id: "D7KyD", title: "The Song", user: audiusArtist,
            duration: 212, is_downloadable: true, is_download_gated: false,
            is_stream_gated: false, is_unlisted: false, download_conditions: nil,
            permalink: "https://audius.co.evil.example/the-song", license: nil)
        verify(AudioSourceFinder.audiusCandidate(audiusSpoof, for: wish) == nil,
               "Audius result landing URL must be the genuine Audius domain")
        // Audius' published TrackResponse can use "downloadable" instead
        // of the legacy "is_downloadable" key.
        let documentedTrackJSON = """
        {"id":"D7KyD","title":"The Song",
         "user":{"name":"The Artist","handle":"the-artist"},
         "duration":212,"downloadable":true,
         "permalink":"https://audius.co/the-artist/the-song",
         "is_unlisted":false,"is_stream_gated":false}
        """
        let documentedTrack = try? JSONDecoder().decode(
            AudioSourceFinder.AudiusTrack.self,
            from: Data(documentedTrackJSON.utf8))
        verify(documentedTrack != nil, "decode documented Audius API response")
        verify(documentedTrack.flatMap {
            AudioSourceFinder.audiusCandidate($0, for: wish)
        } != nil, "documented Audius downloadable=true yields a valid candidate")

        let deniedTrackJSON = documentedTrackJSON.replacingOccurrences(
            of: #""downloadable":true"#, with: #""downloadable":false"#)
        let deniedTrack = try? JSONDecoder().decode(
            AudioSourceFinder.AudiusTrack.self,
            from: Data(deniedTrackJSON.utf8))
        verify(deniedTrack.flatMap {
            AudioSourceFinder.audiusCandidate($0, for: wish)
        } == nil, "documented Audius downloadable=false cannot enter automatic queue")
        let gatedTrackJSON = documentedTrackJSON.replacingOccurrences(
            of: #""downloadable":true"#,
            with: #""downloadable":true,"download_conditions":{"follow_user_id":1}"#)
        let gatedTrack = try? JSONDecoder().decode(
            AudioSourceFinder.AudiusTrack.self, from: Data(gatedTrackJSON.utf8))
        verify(gatedTrack.flatMap {
            AudioSourceFinder.audiusCandidate($0, for: wish)
        } == nil, "an Audius gated download cannot enter the automatic queue")

        // Overlapping pages must retain all rows, including explicit denials.
        verify((try? AudioSourceFinder.audiusUniqueCandidate([audiusOK, audiusOK], for: wish)) != nil,
               "identical duplicate Audius rows collapse to one downloadable recording")
        verify((try? AudioSourceFinder.audiusUniqueCandidate([audiusOK, fallbackAudius], for: wish)) != nil,
               "equivalent documented download flag aliases agree across pages")
        for conflicting in [audiusNonDownload, audiusGated, audiusWrongArtist, audiusWrongDuration, audiusSpoof, conflictingAudius] {
            for rows in [[audiusOK, conflicting], [conflicting, audiusOK]] {
                do {
                    _ = try AudioSourceFinder.audiusUniqueCandidate(rows, for: wish)
                    fatalError("FAIL: contradictory Audius rows must not yield a candidate or a healthy miss")
                } catch AudioSourceFinder.SourceError.unavailable {
                    verify(true, "conflicting same-ID Audius evidence is retryable regardless of page order")
                }
            }
        }
        let shiftedAudius = AudioSourceFinder.AudiusTrack(
            id: "D7KyD", title: "The Song", user: audiusArtist,
            duration: 213, is_downloadable: true, is_download_gated: false,
            is_stream_gated: false, is_unlisted: false,
            download_conditions: nil, permalink: "https://audius.co/the-artist/the-song",
            license: nil)
        do {
            _ = try AudioSourceFinder.audiusUniqueCandidate([audiusOK, shiftedAudius], for: wish)
            fatalError("FAIL: different runtimes for the same Audius ID must not be ignored")
        } catch AudioSourceFinder.SourceError.unavailable {
            verify(true, "conflicting duration evidence is not hidden by the matching tolerance")
        }
        let distinctAudius = AudioSourceFinder.AudiusTrack(
            id: "OtherID", title: "The Song", user: audiusArtist,
            duration: 212, is_downloadable: true, is_download_gated: false,
            is_stream_gated: false, is_unlisted: false,
            download_conditions: nil, permalink: "https://audius.co/the-artist/other-song",
            license: nil)
        let ambiguousAudius = try AudioSourceFinder.audiusUniqueCandidate([audiusOK, distinctAudius], for: wish)
        verify(ambiguousAudius == nil, "distinct eligible Audius IDs remain ambiguous")
        let deniedAudius = try AudioSourceFinder.audiusUniqueCandidate([audiusNonDownload], for: wish)
        verify(deniedAudius == nil, "a single explicitly denied recording remains ineligible")
        let emptyAudius = try AudioSourceFinder.audiusUniqueCandidate([], for: wish)
        verify(emptyAudius == nil, "an empty completed Audius search is a healthy miss")

        let firstSource = AudioCatalogMatch(
            downloadURL: URL(string: "https://first.example/song.mp3")!,
            itemURL: URL(string: "https://first.example/song")!,
            licenseURL: URL(string: "https://creativecommons.org/licenses/by/4.0/")!,
            sourceName: "First verified provider")
        let secondSource = AudioCatalogMatch(
            downloadURL: URL(string: "https://second.example/song.mp3")!,
            itemURL: URL(string: "https://second.example/song")!,
            licenseURL: URL(string: "https://creativecommons.org/licenses/by/4.0/")!,
            sourceName: "Second verified provider")
        let duplicateFirst = AudioCatalogMatch(
            downloadURL: firstSource.downloadURL,
            itemURL: URL(string: "https://mirror.example/song")!,
            licenseURL: firstSource.licenseURL,
            sourceName: "Duplicate index")
        let deduped = AudioSourceFinder.uniqueDownloadSources(
            [firstSource, duplicateFirst, secondSource])
        verify(deduped.count == 2 &&
               deduped.map(\.sourceName) == ["First verified provider", "Second verified provider"],
               "download-source deduplication preserves provider precedence")
        let fallback = AudioSourceFinder.nextAlternative(
            to: firstSource.downloadURL, from: [duplicateFirst, secondSource])
        verify(fallback?.source.downloadURL == secondSource.downloadURL &&
               fallback?.remaining.isEmpty == true,
               "failed first source rotates to a distinct verified second source")
        verify(AudioSourceFinder.nextAlternative(
            to: secondSource.downloadURL, from: fallback?.remaining ?? []) == nil,
               "exhausted source alternatives cannot cause repeated download loops")
        let expiredAAC = AudioCatalogMatch(
            downloadURL: URL(string: "https://r1.googlevideo.com/videoplayback?mime=audio%2Fmp4&sig=fixture&expire=100")!,
            itemURL: firstSource.itemURL, licenseURL: nil, sourceName: "Expired AAC")
        let freshFallback = AudioSourceFinder.nextAlternative(
            to: firstSource.downloadURL, from: [expiredAAC, secondSource], at: Date(timeIntervalSince1970: 100))
        verify(freshFallback?.source == secondSource && freshFallback?.remaining.isEmpty == true,
               "a signed backup that expires by the scheduled start is skipped")
        let thirdSource = AudioCatalogMatch(
            downloadURL: URL(string: "https://third.example/song.mp3")!,
            itemURL: firstSource.itemURL, licenseURL: firstSource.licenseURL,
            sourceName: "Third verified provider")
        let insecureSource = AudioCatalogMatch(
            downloadURL: URL(string: "http://insecure.example/song.mp3")!,
            itemURL: firstSource.itemURL, licenseURL: nil, sourceName: "Insecure")
        let rejectedURLs = ["https://spotify.com./song.mp3", "https://youtu.be/audio",
            "https://name:password@first.example/song.mp3", "https://first.example:8080/song.mp3",
            "https://first.example/song.mp3#fragment"]
        let rejectedSources = rejectedURLs.map {
            AudioCatalogMatch(downloadURL: URL(string: $0)!, itemURL: firstSource.itemURL,
                              licenseURL: nil, sourceName: "Rejected persisted candidate")
        }
        verify(AudioSourceFinder.nextAlternative(to: firstSource.downloadURL,
            from: rejectedSources, at: Date(timeIntervalSince1970: 100)) == nil,
            "persisted sources cannot bypass catalog URL checks")
        let restoredFallback = AudioSourceFinder.nextAlternative(to: firstSource.downloadURL,
            from: [duplicateFirst, secondSource, duplicateFirst, secondSource, expiredAAC,
                   insecureSource, thirdSource, secondSource], at: Date(timeIntervalSince1970: 100))
        verify(restoredFallback?.source == secondSource && restoredFallback?.remaining == [thirdSource],
               "persisted duplicate, expired and insecure alternatives cannot reenter the fallback chain")
        let finalFallback = AudioSourceFinder.nextAlternative(to: secondSource.downloadURL,
            from: restoredFallback?.remaining ?? [])
        verify(finalFallback?.source == thirdSource && finalFallback?.remaining.isEmpty == true,
               "fallback advances exactly once per distinct usable URL")
        let serializedSources = try? JSONEncoder().encode(deduped)
        let restoredSources = serializedSources.flatMap {
            try? JSONDecoder().decode([AudioCatalogMatch].self, from: $0)
        }
        verify(restoredSources?.map(\.downloadURL) == deduped.map(\.downloadURL) &&
               restoredSources?.map(\.sourceName) == deduped.map(\.sourceName),
               "verified fallback source URLs and attribution survive app restart")
        print("Audio source discovery validation tests passed")
    }
}
