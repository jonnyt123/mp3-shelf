import Foundation

// Run from repository root: swift ios/Tests/SpotifyUnavailableRecordingTests.swift
// Network-independent regression: verify the production decoding and
// auto-discovery gate remain connected. This is not an iPhone integration test.
let source = try String(contentsOfFile: "ios/MP3Shelf/Services/SpotifyService.swift", encoding: .utf8)
func check(_ condition: Bool, _ description: String) {
    precondition(condition, "FAIL: " + description)
    print("PASS: " + description)
}
guard let start = source.range(of: "private struct SpotifyTrack: Decodable"),
      let end = source.range(of: "private struct SpotifyArtist:", range: start.upperBound..<source.endIndex),
      let gateStart = source.range(of: "    var usableTrack: SpotifyTrack? {"),
      let gateEnd = source.range(of: "    init(from decoder: Decoder)", range: gateStart.upperBound..<source.endIndex) else {
    fatalError("Spotify metadata decoder or matching gate was moved")
}
let decoder = String(source[start.lowerBound..<end.lowerBound])
let gate = String(source[gateStart.lowerBound..<gateEnd.lowerBound])
for key in ["is_local", "is_playable"] {
    check(decoder.contains("case name, type, artists, album, external_urls, duration_ms, is_local, is_playable"), "decode recording availability flags: " + key)
    check(decoder.contains("decode(Bool.self, forKey: ." + key + ")"), "read optional provider flag: " + key)
}
check(gate.contains("candidate.is_local != true"), "local-only entries cannot auto-match")
check(gate.contains("candidate.is_playable != false"), "explicitly unavailable entries cannot auto-match")
check(gate.contains("candidate.type == \"track\""), "podcasts remain excluded")
// Both availability vetoes must run before either valid-envelope fallback.
for envelope in ["item", "track"] {
    let veto = "if let \(envelope), \(envelope).type == \"track\", \(envelope).is_local == true || \(envelope).is_playable == false { return nil }"
    guard let vetoRange = gate.range(of: veto),
          let fallbackRange = gate.range(of: "guard let primary else { return legacy }") else {
        fatalError("Missing availability veto or fallback for " + envelope)
    }
    check(vetoRange.lowerBound < fallbackRange.lowerBound, "explicitly blocked \(envelope) cannot be bypassed by alternate track")
}
// Compile and run the actual production decoder and selection policy.
func extract(_ start: String, _ end: String) -> String {
    guard let a = source.range(of: start),
          let b = source.range(of: end, range: a.upperBound..<source.endIndex) else {
        fatalError("Missing production declaration: " + start)
    }
    return String(source[a.lowerBound..<b.lowerBound])
}
let url = extract("struct SpotifyURLContainer:", "private struct SpotifyPage")
let links = extract("enum SpotifyTrackLinks {", "struct SpotifyPlaylist:")
let decoderBlock = extract("private struct SpotifyPlaylistItem:", "private struct SpotifyTokenResponse:")
let fixture = "import Foundation\n" + links + url + decoderBlock + "\n" + #"""
func check(_ condition: Bool, _ label: String) {
    precondition(condition, "FAIL: " + label)
    print("PASS: " + label)
}
func track(_ extras: [String: Any] = [:]) -> [String: Any] {
    ["name": "Song", "type": "track", "artists": [["name": "Artist"]],
     "is_local": false, "is_playable": true].merging(extras) { _, new in new }
}
func verify(_ label: String, _ item: Any?, _ legacy: Any?, _ expected: Bool) throws {
    var entry: [String: Any] = [:]
    if let item { entry["item"] = item }
    if let legacy { entry["track"] = legacy }
    let data = try JSONSerialization.data(withJSONObject: entry)
    let decoded = try JSONDecoder().decode(SpotifyPlaylistItem.self, from: data)
    check((decoded.usableTrack != nil) == expected, label)
}
let valid = track()
try verify("modern track", valid, nil, true)
try verify("legacy track", nil, valid, true)
try verify("agreeing tracks", valid, valid, true)
try verify("absent entries", nil, nil, false)
try verify("podcast fallback", track(["type":"episode", "is_playable":false]), valid, true)
try verify("malformed envelope fallback", "invalid", valid, true)
try verify("missing flags", ["name":"Song", "type":"track", "artists":[["name":"Artist"]]], nil, true)
try verify("different titles", valid, track(["name":"Other"]), false)
try verify("different recording IDs", track(["external_urls":["spotify":"https://open.spotify.com/track/AAAAAAAAAAAAAAAAAAAAAA"]]), track(["external_urls":["spotify":"https://open.spotify.com/track/BBBBBBBBBBBBBBBBBBBBBB"]]), false)
let idA = "AAAAAAAAAAAAAAAAAAAAAA"
let idB = "BBBBBBBBBBBBBBBBBBBBBB"
try verify("same direct track ID", track(["id":idA]), track(["id":idA]), true)
try verify("conflicting direct track IDs", track(["id":idA]), track(["id":idB]), false)
try verify("direct ID agrees with alternate URL", track(["id":idA]), track(["external_urls":["spotify":"https://open.spotify.com/track/" + idA]]), true)
try verify("direct ID conflicts with alternate URL", track(["id":idA]), track(["external_urls":["spotify":"https://open.spotify.com/track/" + idB]]), false)
try verify("malformed direct ID is not agreement", track(["id":"bad"]), valid, false)
try verify("single direct ID", track(["id":idA]), nil, true)
try verify("single malformed direct ID", nil, track(["id":"bad"]), false)
try verify("single matching ID and URL", track(["id":idA, "external_urls":["spotify":"https://open.spotify.com/track/" + idA]]), nil, true)
try verify("single conflicting ID and URL", nil, track(["id":idA, "external_urls":["spotify":"https://open.spotify.com/track/" + idB]]), false)
try verify("single ID with malformed URL", track(["id":idA, "external_urls":["spotify":"https://example.org/track/" + idA]]), nil, false)
try verify("redacted contradictory alternate identity", valid, track(["name":"", "id":idA, "external_urls":["spotify":"https://open.spotify.com/track/" + idB]]), false)
let blocked: [(String, [String: Any])] = [
    ("explicitly unplayable", ["is_playable":false]),
    ("local-only", ["is_local":true]),
    ("malformed playable", ["is_playable":"true"]),
    ("null playable", ["is_playable":NSNull()]),
    ("malformed local", ["is_local":1]),
    ("null local", ["is_local":NSNull()])
]
for (label, fields) in blocked {
    try verify("blocked modern: " + label, track(fields), valid, false)
    try verify("blocked legacy: " + label, valid, track(fields), false)
}
"""#
let temp = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".swift")
try fixture.write(to: temp, atomically: true, encoding: .utf8)
defer { try? FileManager.default.removeItem(at: temp) }
let process = Process()
process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
process.arguments = ["swift", temp.path]
try process.run()
process.waitUntilExit()
precondition(process.terminationReason == .exit && process.terminationStatus == 0, "Spotify availability regression failed")
