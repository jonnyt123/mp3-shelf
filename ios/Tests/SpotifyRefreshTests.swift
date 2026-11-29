import Foundation

// Run from repository root: swift ios/Tests/SpotifyRefreshTests.swift
// Execute the production refresh orchestration with controlled token transport
// and persistence. No browser, Keychain, Spotify credentials or network calls.
let source = try String(contentsOfFile: "ios/MP3Shelf/Services/SpotifyService.swift", encoding: .utf8)
func section(_ start: String, _ end: String) -> String {
    guard let a = source.range(of: start),
          let b = source.range(of: end, range: a.upperBound..<source.endIndex) else {
        fatalError("Production refresh boundary changed; update the fixture explicitly")
    }
    return String(source[a.lowerBound..<b.lowerBound])
}
let method = section("    private func refreshAccessToken() async throws {", "    private func exchangeToken(")
    .replacingOccurrences(of: "private func refreshAccessToken", with: "func refreshAccessToken")
let types = section("private struct SpotifyTokens: Codable {", "/// Refuse any redirected")
    .replacingOccurrences(of: "private struct SpotifyTokens", with: "struct SpotifyTokens")
    .replacingOccurrences(of: "private enum SpotifyError", with: "enum SpotifyError")
let fixture = #"""
import Foundation
@MainActor final class RefreshHarness {
    var token: SpotifyTokens?
    var clientID = "fixture-client"
    var authorizationGeneration: UInt64 = 0
    var refreshTask: Task<SpotifyTokens, Error>?
    var exchangeCount = 0
    var storeCount = 0
    var failStore = false
    var exchange: (() async throws -> SpotifyTokens)!
    init(_ token: SpotifyTokens) { self.token = token }
    func store(tokens value: SpotifyTokens) throws {
        if failStore { throw SpotifyError.api("Fixture persistence failed") }
        storeCount += 1
        token = value
    }
    func exchangeToken(_ fields: [String: String], oldRefresh: String?) async throws -> SpotifyTokens {
        exchangeCount += 1
        return try await exchange()
    }
    func disconnect() {
        authorizationGeneration &+= 1
        refreshTask?.cancel()
        refreshTask = nil
        token = nil
    }
__METHOD__
}
@main enum RefreshTests {
    @MainActor static func main() async throws {
        func check(_ value: Bool, _ label: String) {
            precondition(value, "FAIL: " + label)
            print("PASS: " + label)
        }
        let old = SpotifyTokens(accessToken: "old-access", refreshToken: "old-refresh", expiresAt: .distantPast)
        let fresh = SpotifyTokens(accessToken: "fresh-access", refreshToken: "rotated-refresh", expiresAt: .distantFuture)
        // A waiter may durably store the shared result before the refresh
        // owner's continuation resumes. The owner must recognize that success.
        let first = RefreshHarness(old)
        first.exchange = {
            try first.store(tokens: fresh)
            return fresh
        }
        try await first.refreshAccessToken()
        check(first.token?.refreshToken == fresh.refreshToken && first.storeCount == 1 && first.refreshTask == nil,
              "owner accepts shared result already persisted by a waiter")

        // Providers may rotate the refresh credential without changing access.
        let sameAccess = SpotifyTokens(accessToken: old.accessToken, refreshToken: "rotated-only", expiresAt: .distantFuture)
        let waiter = RefreshHarness(old)
        waiter.refreshTask = Task { sameAccess }
        try await waiter.refreshAccessToken()
        check(waiter.token?.refreshToken == "rotated-only" && waiter.storeCount == 1,
              "waiter persists rotated refresh token even when access token is unchanged")

        let renewed = SpotifyTokens(accessToken: old.accessToken, refreshToken: old.refreshToken, expiresAt: .distantFuture)
        let renewal = RefreshHarness(old)
        renewal.exchange = { renewed }
        try await renewal.refreshAccessToken()
        check(renewal.token?.expiresAt == .distantFuture && renewal.storeCount == 1,
              "unchanged credential strings still persist renewed expiry")

        let concurrent = RefreshHarness(old)
        concurrent.exchange = {
            try await Task.sleep(nanoseconds: 20_000_000)
            return fresh
        }
        let a = Task { try await concurrent.refreshAccessToken() }
        await Task.yield()
        let b = Task { try await concurrent.refreshAccessToken() }
        try await a.value
        try await b.value
        check(concurrent.exchangeCount == 1 && concurrent.token?.refreshToken == fresh.refreshToken,
              "overlapping refreshes share one transport and retain rotated credentials")

        let disconnected = RefreshHarness(old)
        disconnected.exchange = {
            disconnected.disconnect()
            return fresh
        }
        do {
            try await disconnected.refreshAccessToken()
            preconditionFailure("Disconnected owner accepted stale token")
        } catch {}
        check(disconnected.token == nil && disconnected.storeCount == 0 && disconnected.refreshTask == nil,
              "disconnect during exchange cannot resurrect credentials")

        let switched = RefreshHarness(old)
        switched.exchange = {
            switched.authorizationGeneration &+= 1
            switched.token = SpotifyTokens(accessToken: "other-account", refreshToken: "other-refresh", expiresAt: .distantFuture)
            return fresh
        }
        do {
            try await switched.refreshAccessToken()
            preconditionFailure("Account switch accepted stale token")
        } catch {}
        check(switched.token?.accessToken == "other-account" && switched.storeCount == 0,
              "account switch preserves replacement account credentials")

        let storage = RefreshHarness(old)
        storage.failStore = true
        storage.exchange = { fresh }
        do {
            try await storage.refreshAccessToken()
            preconditionFailure("Persistence failure was hidden")
        } catch {}
        check(storage.token?.refreshToken == old.refreshToken && storage.refreshTask == nil,
              "failed persistence retains recoverable old credentials and releases shared task")
        storage.failStore = false
        try await storage.refreshAccessToken()
        check(storage.token?.refreshToken == fresh.refreshToken && storage.exchangeCount == 2,
              "refresh can be retried after a persistence failure")

        let cancelled = RefreshHarness(old)
        cancelled.exchange = {
            try await Task.sleep(nanoseconds: 20_000_000)
            return fresh
        }
        let cancelledCall = Task { try await cancelled.refreshAccessToken() }
        await Task.yield()
        cancelledCall.cancel()
        do {
            try await cancelledCall.value
            preconditionFailure("Cancelled refresh accepted credentials")
        } catch {}
        check(cancelled.storeCount == 0 && cancelled.refreshTask == nil,
              "cancelled caller does not persist a late refresh result")
    }
}
"""#
let directory = FileManager.default.temporaryDirectory.appendingPathComponent("spotify-refresh-\(UUID().uuidString)")
try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
defer { try? FileManager.default.removeItem(at: directory) }
let file = directory.appendingPathComponent("Refresh.swift")
try (types + "\n" + fixture.replacingOccurrences(of: "__METHOD__", with: method))
    .write(to: file, atomically: true, encoding: .utf8)
func run(_ arguments: [String]) throws {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
    process.arguments = arguments
    try process.run()
    process.waitUntilExit()
    guard process.terminationStatus == 0 else {
        throw NSError(domain: "SpotifyRefreshTests", code: Int(process.terminationStatus))
    }
}
try run(["swiftc", "-parse-as-library", file.path, "-o", directory.appendingPathComponent("tests").path])
try run([directory.appendingPathComponent("tests").path])

 // Extract the actual playlist method and exercise it with deterministic transport.
let playlistMethod = section("    func refreshPlaylists() async throws {", "    /// Resolve a pasted Spotify")
let paginationMethod = section("    private static func safeNext(", "\n}\n\nextension SpotifyService:")
    .replacingOccurrences(of: "private static func safeNext", with: "static func safeNext")
let playlistFixture = #"""
import Foundation
struct SpotifyPlaylist { let id: String; let name: String }
struct SpotifyPage<T> { let items: [T]; let next: String?; var rawItemCount: Int { items.count } }
enum SpotifyError: Error { case notConnected; case api(String) }
@MainActor final class PlaylistHarness {
    var token: Int? = 1
    var authorizationGeneration: UInt64 = 0
    var playlistRefreshGeneration: UInt64 = 0
    var playlists: [SpotifyPlaylist] = []
    var pending: [CheckedContinuation<SpotifyPage<SpotifyPlaylist>, Error>] = []
    func request(_ url: URL) async throws -> SpotifyPage<SpotifyPlaylist> {
        try await withCheckedThrowingContinuation { pending.append($0) }
    }
    static func isValidPlaylistID(_ id: String) -> Bool { !id.isEmpty }
__PAGINATION__
__METHOD__
}
@main enum PlaylistTests {
    @MainActor static func main() async throws {
        let current = URL(string: "https://api.spotify.com/v1/me/playlists?limit=50&offset=0")!
        let next = try PlaylistHarness.safeNext("?limit=50&offset=50", for: current, returnedItems: 0)
        precondition(next != nil, "Valid relative cursor rejected")
        do {
            _ = try PlaylistHarness.safeNext("https://api.spotify.com/v1/me%2Fplaylists?limit=50&offset=50", for: current, returnedItems: 0)
            preconditionFailure("Encoded slash changed the wire endpoint")
        } catch {}
        for cursor in ["?limit=%2B50&offset=50", "?limit=50&offset=%2B50", "https:?limit=50&offset=50", "https:/v1/me/playlists?limit=50&offset=50"] {
            do {
                _ = try PlaylistHarness.safeNext(cursor, for: current, returnedItems: 0)
                preconditionFailure("Signed pagination cursor accepted")
            } catch {}
        }
        let padded = try PlaylistHarness.safeNext("?limit=050&offset=050", for: current, returnedItems: 0)
        precondition(padded != nil, "Unsigned padded cursor rejected")
        let implicitOffset = URL(string: "https://api.spotify.com/v1/me/playlists?limit=50")!
        let implicitNext = try PlaylistHarness.safeNext("?limit=50&offset=50", for: implicitOffset, returnedItems: 0)
        precondition(implicitNext != nil, "Missing initial offset must default to zero")
        for invalid in ["bad", "", "%2B0", "999999999999999999999999"] {
            let malformed = URL(string: "https://api.spotify.com/v1/me/playlists?limit=50&offset=" + invalid)!
            do {
                _ = try PlaylistHarness.safeNext("?limit=50&offset=50", for: malformed, returnedItems: 0)
                preconditionFailure("Malformed previous offset treated as zero")
            } catch {}
        }
        for query in ["limit=%2B50", "limit=50&limit=50", "limit=50&offset=0&offset=0", "limit=50&offset=0&market=CA", "limit=50&fields=items"] {
            let ambiguous = URL(string: "https://api.spotify.com/v1/me/playlists?" + query)!
            do {
                _ = try PlaylistHarness.safeNext("?limit=50&offset=50", for: ambiguous, returnedItems: 0)
                preconditionFailure("Ambiguous previous pagination cursor accepted")
            } catch {}
        }
        for origin in ["http://api.spotify.com", "https://example.com", "https://user@api.spotify.com", "https://api.spotify.com:444"] {
            let invalidPrevious = URL(string: origin + "/v1/me/playlists?limit=50&offset=0")!
            do {
                _ = try PlaylistHarness.safeNext("https://api.spotify.com/v1/me/playlists?limit=50&offset=50", for: invalidPrevious, returnedItems: 0)
                preconditionFailure("Invalid previous origin accepted")
            } catch {}
        }
        let fragmentPrevious = URL(string: "https://api.spotify.com/v1/me/playlists?limit=50&offset=0#fragment")!
        do {
            _ = try PlaylistHarness.safeNext("https://api.spotify.com/v1/me/playlists?limit=50&offset=50", for: fragmentPrevious, returnedItems: 0)
            preconditionFailure("Previous fragment accepted")
        } catch {}
        let paddedPrevious = URL(string: "https://api.spotify.com/v1/me/playlists?limit=050&offset=000")!
        let paddedPreviousNext = try PlaylistHarness.safeNext("?limit=50&offset=50", for: paddedPrevious, returnedItems: 0)
        precondition(paddedPreviousNext != nil, "Valid padded previous cursor rejected")
        print("PASS: pagination preserves the exact encoded endpoint and validates previous offsets and limits")
        let h = PlaylistHarness()
        let a = Task { try await h.refreshPlaylists() }
        while h.pending.count < 1 { await Task.yield() }
        let b = Task { try await h.refreshPlaylists() }
        while h.pending.count < 2 { await Task.yield() }
        h.pending[1].resume(returning: .init(items: [.init(id: "new", name: "New")], next: nil))
        try await b.value
        h.pending[0].resume(returning: .init(items: [.init(id: "old", name: "Old")], next: nil))
        try await a.value
        precondition(h.playlists.map(\.id) == ["new"], "Stale reload overwrote current playlists")
        print("PASS: latest playlist reload wins")
        let c = Task { try await h.refreshPlaylists() }
        while h.pending.count < 3 { await Task.yield() }
        let d = Task { try await h.refreshPlaylists() }
        while h.pending.count < 4 { await Task.yield() }
        h.pending[3].resume(returning: .init(items: [.init(id: "latest", name: "Latest")], next: nil))
        try await d.value
        h.pending[2].resume(throwing: SpotifyError.api("stale failure"))
        try await c.value
        precondition(h.playlists.map(\.id) == ["latest"])
        print("PASS: superseded transport error is ignored")
        let generationBeforeCancellation = h.playlistRefreshGeneration
        let cancelledReload = Task { @MainActor in
            withUnsafeCurrentTask { $0?.cancel() }
            try await h.refreshPlaylists()
        }
        do {
            try await cancelledReload.value
            preconditionFailure("Already cancelled reload succeeded")
        } catch is CancellationError {}
        precondition(h.pending.count == 4, "Cancelled reload started a transport request")
        precondition(h.playlistRefreshGeneration == generationBeforeCancellation, "Cancelled reload superseded legitimate work")
        precondition(h.playlists.map(\.id) == ["latest"], "Cancelled reload changed playlists")
    }
}
"""#
let playlistFile = directory.appendingPathComponent("Playlist.swift")
try playlistFixture.replacingOccurrences(of: "__METHOD__", with: playlistMethod)
    .replacingOccurrences(of: "__PAGINATION__", with: paginationMethod)
    .write(to: playlistFile, atomically: true, encoding: .utf8)
let playlistBinary = directory.appendingPathComponent("playlist-tests").path
try run(["swiftc", "-parse-as-library", playlistFile.path, "-o", playlistBinary])
try run([playlistBinary])
