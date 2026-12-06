import Foundation

// Run from repository root: swift ios/Tests/SpotifyTokenRateLimitTests.swift
// Network-independent contract test: inspect the actual token-exchange branch
// rather than an unrelated copy of the retry policy.
let source = try String(contentsOfFile: "ios/MP3Shelf/Services/SpotifyService.swift", encoding: .utf8)
guard let start = source.range(of: "    private func exchangeToken("),
      let end = source.range(of: "    private func store(", range: start.upperBound..<source.endIndex) else {
    fatalError("Spotify token exchange boundaries changed; update this fixture")
}
let exchange = String(source[start.lowerBound..<end.lowerBound])
guard let rateLimit = exchange.range(of: "if http.statusCode == 429 {"),
      let serverError = exchange.range(of: "} else if (500...599).contains(http.statusCode)", range: rateLimit.upperBound..<exchange.endIndex) else {
    fatalError("Token rate-limit retry branch is missing")
}
let branch = String(exchange[rateLimit.lowerBound..<serverError.lowerBound])
func check(_ condition: Bool, _ message: String) {
    precondition(condition, "FAIL: " + message)
    print("PASS: " + message)
}
// Validate source-bound policy so a future edit cannot silently regress to
// rejecting a legitimate Retry-After: 0 while playlist API accepts it.
check(branch.contains("(0...10).contains(seconds)"), "token endpoint accepts zero through ten seconds")
check(branch.contains("delay = max(1, seconds)"), "zero hint uses minimum one-second delay")
check(exchange.contains("retryCount < 2"), "token retries remain bounded")
check(exchange.contains("try Task.checkCancellation()"), "token retries remain cancellable")
for (hint, expected) in [(0, true), (1, true), (10, true), (-1, false), (11, false)] {
    let accepted = (0...10).contains(hint)
    check(accepted == expected, "Retry-After boundary \(hint)")
}


// Compile the actual two production helpers in a platform-neutral fixture.
guard let helperStart = source.range(of: "    static func validatePlaylistResponse("),
      let helperEnd = source.range(of: "    private static func isValidPlaylistID", range: helperStart.upperBound..<source.endIndex) else {
    fatalError("Spotify import helper boundaries changed")
}
check(exchange.contains("request.httpBody = Self.tokenFormBody(fields)"), "token exchange uses tested form encoder")
check(source.contains("try Self.validatePlaylistResponse(playlist, requestedID: identifier)"), "pasted playlist link uses tested identity guard")
let helpers = String(source[helperStart.lowerBound..<helperEnd.lowerBound])
let fixture = #"""
import Foundation
struct SpotifyPlaylist: Decodable { let id: String; let name: String }
enum SpotifyError: Error { case api(String) }
struct Harness {
__HELPERS__
}
let expected = "0123456789ABCDEFGHIJKL"
try Harness.validatePlaylistResponse(SpotifyPlaylist(id: expected, name: "My playlist"), requestedID: expected)
for p in [SpotifyPlaylist(id: "1123456789ABCDEFGHIJKL", name: "Wrong playlist"), SpotifyPlaylist(id: expected, name: " \n ")] {
    do { try Harness.validatePlaylistResponse(p, requestedID: expected); fatalError("Accepted invalid playlist") } catch SpotifyError.api {}
}
let fields = ["refresh_token": "A+B &=%é", "client_id": "hello world", "grant_type": "refresh_token"]
let body = String(data: Harness.tokenFormBody(fields)!, encoding: .utf8)!
precondition(body == "client_id=hello%20world&grant_type=refresh_token&refresh_token=A%2BB%20%26%3D%25%C3%A9", body)
let parsed = URLComponents(string: "https://example.test/?" + body)!.queryItems!
precondition(Dictionary(uniqueKeysWithValues: parsed.map { ($0.name, $0.value!) }) == fields)
print("PASS: playlist response identity and OAuth form round trip")
"""#
let directory = FileManager.default.temporaryDirectory.appendingPathComponent("spotify-import-\(UUID().uuidString)")
try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
defer { try? FileManager.default.removeItem(at: directory) }
let file = directory.appendingPathComponent("Fixture.swift")
try fixture.replacingOccurrences(of: "__HELPERS__", with: helpers).write(to: file, atomically: true, encoding: .utf8)
let process = Process()
process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
process.arguments = ["swift", file.path]
try process.run()
process.waitUntilExit()
check(process.terminationReason == .exit && process.terminationStatus == 0, "production helper fixture passed")
