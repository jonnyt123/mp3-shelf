import Foundation

@main
enum DownloadedAudioSignatureTests {
    private static func check(_ condition: @autoclosure () -> Bool, _ message: String) {
        guard condition() else { fatalError("FAIL: \(message)") }
        print("PASS: \(message)")
    }

    static func main() throws {
        let scratchTest = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let fmScratch = FileManager.default
        try fmScratch.createDirectory(at: scratchTest, withIntermediateDirectories: false)
        defer { try? fmScratch.removeItem(at: scratchTest) }
        let unrelated = scratchTest.appendingPathComponent("existing-download.mp3")
        try Data("original".utf8).write(to: unrelated)
        let scratchRoot = try ConversionScratchWorkspace.prepare(in: scratchTest)
        let abandoned = try ConversionScratchWorkspace.create(in: scratchRoot)
        try Data("partial".utf8).write(to: abandoned.appendingPathComponent("encoded.mp3"))
        let other = scratchRoot.appendingPathComponent("unrecognized", isDirectory: true)
        try fmScratch.createDirectory(at: other, withIntermediateDirectories: false)
        let link = scratchRoot.appendingPathComponent(UUID().uuidString)
        try fmScratch.createSymbolicLink(at: link, withDestinationURL: scratchTest)
        let regular = scratchRoot.appendingPathComponent(UUID().uuidString)
        try Data("not a workspace".utf8).write(to: regular)
        _ = try ConversionScratchWorkspace.prepare(in: scratchTest)
        check(!fmScratch.fileExists(atPath: abandoned.path), "abandoned conversion outputs are removed")
        check(fmScratch.fileExists(atPath: unrelated.path), "downloaded original outside scratch is retained")
        check(fmScratch.fileExists(atPath: other.path), "unrecognized directory remains intact")
        check(fmScratch.fileExists(atPath: regular.path), "unrecognized regular file remains intact")
        check(fmScratch.fileExists(atPath: link.path), "UUID-named symlink is not followed or removed")
        let activeA = try ConversionScratchWorkspace.create(in: scratchRoot)
        let activeB = try ConversionScratchWorkspace.create(in: scratchRoot)
        check(activeA != activeB && fmScratch.fileExists(atPath: activeA.path), "concurrent jobs use independent workspaces")
        try fmScratch.removeItem(at: activeA)
        check(fmScratch.fileExists(atPath: activeB.path), "cleanup of one conversion does not remove another")
        let hostile = scratchTest.appendingPathComponent("hostile", isDirectory: true)
        try fmScratch.createDirectory(at: hostile, withIntermediateDirectories: false)
        try fmScratch.createSymbolicLink(at: hostile.appendingPathComponent(ConversionScratchWorkspace.directoryName),
                                        withDestinationURL: scratchRoot)
        var rejectedScratchLink = false
        do { _ = try ConversionScratchWorkspace.prepare(in: hostile) }
        catch { rejectedScratchLink = true }
        check(rejectedScratchLink, "symlink scratch root is rejected")
        let originalBytes = try Data(contentsOf: unrelated)
        check(originalBytes == Data("original".utf8), "original download bytes remain unchanged")
        try fmScratch.removeItem(at: scratchRoot)
        let restoredWorkspace = try ConversionScratchWorkspace.create(in: scratchRoot)
        check(fmScratch.fileExists(atPath: restoredWorkspace.path), "purged scratch root is recreated for the next conversion")
        for (total, position, expected) in [(8193, 0, 4096), (8193, 8192, 1), (8193, 8193, 0),
                                               (1, 0, 1), (4096, 0, 4096)] {
            check(FullAudioDecodePolicy.nextRead(total: Int64(total), position: Int64(position)) == Int64(expected),
                  "full-file validation bounds its final read")
        }
        for (total, position) in [(0, 0), (-1, 0), (100, -1), (100, 101)] {
            check(FullAudioDecodePolicy.nextRead(total: Int64(total), position: Int64(position)) == nil,
                  "invalid frame extent cannot be decoded")
        }
        let readCases: [(Int64, Int64, Int64, Int64, Bool)] = [
            (4096, 4096, 0, 4096, true), (4096, 5, 0, 5, true), (1, 1, 8192, 8193, true),
            (4096, 0, 0, 0, false), (4096, 4097, 0, 4097, false), (4096, 2, 0, 1, false),
            (0, 0, 10, 10, false), (4096, 2, 10, 9, false)
        ]
        for (requested, actual, before, after, expected) in readCases {
            check(FullAudioDecodePolicy.acceptsRead(requested: requested, actual: actual, before: before, after: after) == expected,
                  "decoder must advance by its actual positive frame count")
        }
        check(FullAudioDecodePolicy.duration(total: 88200, decoded: 88200, sampleRate: 44100) == 2, "complete recording duration")
        check(FullAudioDecodePolicy.duration(total: 88200, decoded: 88199, sampleRate: 44100) == nil, "early EOF")
        check(FullAudioDecodePolicy.duration(total: 88200, decoded: 88201, sampleRate: 44100) == nil, "frame overrun")
        check(FullAudioDecodePolicy.duration(total: 88200, decoded: 88200, sampleRate: 0) == nil, "invalid sample rate")
        check(FullAudioDecodePolicy.duration(total: 88200, decoded: 88200, sampleRate: .nan) == nil, "nonfinite sample rate")
        check(FullAudioDecodePolicy.duration(total: 0, decoded: 0, sampleRate: 44100) == nil, "empty recording")
        let progressCases: [(Float, Int64, Int64)] = [
            (0, 0, 0), (0.5, 0, 500), (0.25, 500, 500), (1, 0, 990),
            (2, 0, 990), (-1, 0, 0), (.nan, 500, 500), (.infinity, 500, 500),
            (0, 1000, 990), (0, -1, 0)
        ]
        for (fraction, previous, expected) in progressCases {
            check(NativeExportPolicy.progressUnits(fraction: fraction, previous: previous) == expected,
                  "measured export progress is bounded and monotonic")
        }
        check(NativeExportPolicy.text(" \0Été 夜 \n") == "Été 夜", "Unicode metadata survives normalization")
        check(NativeExportPolicy.text(" \0 \n") == nil, "empty metadata omitted")
        check(NativeExportPolicy.text(String(repeating: "a", count: 5000))?.count == 4096, "text limit")
        check(NativeExportPolicy.text(String(repeating: "a" + String(repeating: "\u{0301}", count: 20), count: 4096)) == nil, "encoded text byte limit")
        check(NativeExportPolicy.metadataMatches(expected: "Été 夜", actual: ["Été 夜"]), "metadata round trip")
        check(!NativeExportPolicy.metadataMatches(expected: "Été 夜", actual: []), "missing metadata rejected")
        check(!NativeExportPolicy.metadataMatches(expected: "Été 夜", actual: ["Été 夜", "Other"]), "contradictory output tags rejected")
        check(NativeExportPolicy.metadataMatches(expected: nil, actual: []), "optional empty metadata allowed")
        check(NativeExportPolicy.artworkKind(Data([255, 216, 255, 217])) == .jpeg, "JPEG magic")
        check(NativeExportPolicy.artworkKind(Data([137, 80, 78, 71, 13, 10, 26, 10])) == .png, "PNG magic")
        check(NativeExportPolicy.artworkKind(Data("GIF89a".utf8)) == nil, "unsupported original format requires normalization")
        check(NativeExportPolicy.artworkKind(Data([255, 216, 255]) + Data(repeating: 0, count: 5 * 1024 * 1024)) == nil, "artwork byte limit")
        let preferences: [(String?, Bool, NativeDownloadOutput)] = [
            (nil, false, .mp3), (nil, true, .preserveM4A), ("", true, .preserveM4A),
            ("unknown", false, .mp3), ("m4a", false, .m4a), ("mp3", true, .mp3),
            ("preserveM4A", false, .preserveM4A)
        ]
        for (raw, old, expected) in preferences {
            check(NativeDownloadOutput.preference(raw, legacyPreserveM4A: old) == expected,
                  "output preference respects legacy default and explicit selection")
        }
        let inputCodecs = [(true, false), (false, true), (false, false)]
        let expectedActions: [[NativeDownloadOutput.Action]] = [
            [.keepOriginal, .encodeMP3, .encodeMP3],
            [.keepOriginal, .keepOriginal, .encodeMP3],
            [.encodeM4A, .keepOriginal, .encodeM4A]
        ]
        for (i, preference) in NativeDownloadOutput.allCases.enumerated() {
            for (j, input) in inputCodecs.enumerated() {
                check(preference.action(isMP3: input.0, isAACInM4A: input.1) == expectedActions[i][j],
                      "output policy preserves matching codec and transcodes only when requested")
            }
        }
        let mp4: [UInt8] = [0, 0, 0, 24] + Array("ftypM4A ".utf8) + Array(repeating: 0, count: 16)
        check(DownloadedAudioSignature.identify(prefix: mp4, fileSize: 40) == .m4a, "MP4/AAC download is not mislabeled MP3")
        let mp3: [UInt8] = [0xFF, 0xFB, 0x90, 0x64] + Array(repeating: 0, count: 20)
        check(DownloadedAudioSignature.identify(prefix: mp3, fileSize: 512) == .mp3, "MPEG Layer III is MP3")
        check(DownloadedAudioSignature.identify(prefix: mp3, fileSize: 417) == .mp3, "complete MPEG1 frame accepted")
        check(DownloadedAudioSignature.identify(prefix: mp3, fileSize: 416) == nil, "truncated MPEG1 frame rejected")
        var freeBitrate = mp3
        freeBitrate[2] = 0
        check(DownloadedAudioSignature.identify(prefix: freeBitrate, fileSize: 512) == nil, "unverifiable free-bitrate frame rejected")
        let mpeg2: [UInt8] = [0xFF, 0xF3, 0x80, 0] + Array(repeating: 0, count: 20)
        check(DownloadedAudioSignature.identify(prefix: mpeg2, fileSize: 208) == .mp3, "complete MPEG2 frame accepted")
        check(DownloadedAudioSignature.identify(prefix: mpeg2, fileSize: 207) == nil, "truncated MPEG2 frame rejected")
        let id3: [UInt8] = Array("ID3".utf8) + [4, 0, 0, 0, 0, 0, 0] + mp3
        check(DownloadedAudioSignature.identify(prefix: id3, fileSize: 512) == .mp3, "ID3-prefixed MP3 is supported")
        let adts: [UInt8] = [0xFF, 0xF1, 0x50, 0x80, 0x10, 0x1F, 0xFC] + Array(repeating: 0, count: 20)
        check(DownloadedAudioSignature.identify(prefix: adts, fileSize: 128) == .aac, "AAC ADTS is detected")
        for frequency in 0...15 {
            var header = adts
            header[2] = (header[2] & 0xC3) | UInt8(frequency << 2)
            check((DownloadedAudioSignature.identify(prefix: header, fileSize: 128) == .aac) == (frequency <= 12), "ADTS sample rate index \(frequency)")
        }
        check(DownloadedAudioSignature.identify(prefix: adts, fileSize: 127) == nil, "ADTS frame cannot exceed completed file")
        var emptyFrame = adts
        emptyFrame[4] = 0
        emptyFrame[5] = 0xFF
        check(DownloadedAudioSignature.identify(prefix: emptyFrame, fileSize: 128) == nil, "ADTS header-only frame is rejected")
        var crcFrame = adts
        crcFrame[1] = 0xF0
        crcFrame[4] = 1
        crcFrame[5] = 0x3F
        check(DownloadedAudioSignature.identify(prefix: crcFrame, fileSize: 128) == nil, "ADTS CRC frame must exceed nine-byte header")
        crcFrame[5] = 0x5F
        check(DownloadedAudioSignature.identify(prefix: crcFrame, fileSize: 128) == .aac, "ADTS CRC frame with payload remains eligible")
        let riff = Array("RIFF".utf8) + [56, 0, 0, 0] + Array("WAVE".utf8)
        let form = Array("FORM".utf8) + [0, 0, 0, 56] + Array("AIFC".utf8)
        check(DownloadedAudioSignature.identify(prefix: riff, fileSize: 64) == .wav, "WAV is detected")
        check(DownloadedAudioSignature.identify(prefix: riff, fileSize: 63) == nil, "truncated WAV extent rejected")
        check(DownloadedAudioSignature.identify(prefix: form, fileSize: 64) == .aiff, "AIFF-C is detected")
        check(DownloadedAudioSignature.identify(prefix: form, fileSize: 63) == nil, "truncated AIFF extent rejected")
        var streamInfo = Array("fLaC".utf8) + [0x80, 0, 0, 34] + Array(repeating: UInt8(0), count: 34)
        streamInfo[18] = 0x0A
        streamInfo[19] = 0xC4
        streamInfo[20] = 0x40
        check(DownloadedAudioSignature.identify(prefix: streamInfo, fileSize: 128) == .flac, "FLAC STREAMINFO is detected")
        check(DownloadedAudioSignature.identify(prefix: streamInfo, fileSize: 42) == nil, "FLAC metadata alone is rejected")
        check(DownloadedAudioSignature.identify(prefix: Array(streamInfo.prefix(41)), fileSize: 128) == nil, "short STREAMINFO rejected")
        var badFLAC = streamInfo
        badFLAC[7] = 33
        check(DownloadedAudioSignature.identify(prefix: badFLAC, fileSize: 128) == nil, "incorrect STREAMINFO length rejected")
        badFLAC = streamInfo
        badFLAC[4] = 0x81
        check(DownloadedAudioSignature.identify(prefix: badFLAC, fileSize: 128) == nil, "missing first STREAMINFO rejected")
        badFLAC = streamInfo
        badFLAC[18] = 0
        badFLAC[19] = 0
        badFLAC[20] = 0
        check(DownloadedAudioSignature.identify(prefix: badFLAC, fileSize: 128) == nil, "invalid FLAC sample rate rejected")
        check(DownloadedAudioSignature.identify(prefix: Array("<html>not audio</html>".utf8), fileSize: 100) == nil, "HTML response is rejected")
        check(DownloadedAudioSignature.identify(prefix: Array("{\"error\":403}".utf8), fileSize: 100) == nil, "JSON response is rejected")
        check(DownloadedAudioSignature.identify(prefix: mp4, fileSize: 12) == nil, "Truncated audio is rejected")
        check(DownloadedAudioSignature.identify(prefix: [0, 0, 0, 90] + Array("ftypM4A ".utf8), fileSize: 40) == nil, "MP4 box larger than file is rejected")
        check(DownloadedAudioSignature.identify(prefix: Array("ID3".utf8) + [4, 0, 0, 0x7F, 0x7F, 0x7F, 0x7F] + mp3, fileSize: 512) == nil, "Oversized ID3 tag is rejected")
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let misleadingPath = folder.appendingPathComponent("download.mp3")
        try Data(mp4).write(to: misleadingPath)
        let detected = try DownloadedAudioSignature.identify(misleadingPath)
        check(detected == .m4a, "Detection ignores misleading staged filename")
        let alias = folder.appendingPathComponent("download.m4a")
        try FileManager.default.linkItem(at: misleadingPath, to: alias)
        let linkedData = try Data(contentsOf: alias)
        check(linkedData == Data(mp4), "Correctly suffixed hard link preserves audio bytes")
        try FileManager.default.removeItem(at: alias)
        check(FileManager.default.fileExists(atPath: misleadingPath.path), "Removing decode alias retains recoverable staged download")

        // Large ID3 tags must be skipped on disk, not accepted as MP3 by assumption.
        let largeTag = Data([73, 68, 51, 3, 0, 0, 0, 0, 8, 0]) + Data(repeating: 0, count: 1024)
        let paddedMP3 = Data(mp3) + Data(repeating: 0, count: 417 - mp3.count)
        let paddedAAC = Data(adts) + Data(repeating: 0, count: 128 - adts.count)
        let taggedFixture = folder.appendingPathComponent("large-tag.mp3")
        for (payload, expected) in [(paddedMP3, DownloadedAudioSignature.Container.mp3),
                                    (paddedAAC, .aac)] {
            try (largeTag + payload).write(to: taggedFixture)
            let detected = try DownloadedAudioSignature.identify(taggedFixture)
            check(detected == expected, "large ID3 prefix preserves actual payload codec")
        }
        try (largeTag + Data(repeating: 0, count: 512)).write(to: taggedFixture)
        let invalid = try DownloadedAudioSignature.identify(taggedFixture)
        check(invalid == nil, "ID3 followed by non-audio is rejected")
        try (largeTag + paddedMP3.prefix(416)).write(to: taggedFixture)
        let truncated = try DownloadedAudioSignature.identify(taggedFixture)
        check(truncated == nil, "ID3 cannot hide truncated MPEG frame")
        check(DownloadedAudioSignature.identify(prefix: Array(largeTag.prefix(64)), fileSize: 2000) == nil,
              "metadata-only prefix cannot prove codec identity")
        check(DownloadedAudioSignature.identify(prefix: Array(largeTag.prefix(64)), fileSize: Int64.min) == nil,
              "invalid negative size does not overflow ID3 arithmetic")

        let audio = folder.appendingPathComponent("untagged.mp3")
        try Data(mp3).write(to: audio)
        let tagged = folder.appendingPathComponent("tagged.mp3")
        let cover = Data([0xFF, 0xD8, 0xFF, 0xD9])
        let tag = MP3EmbeddedMetadata.tag(title: "Été 夜", artist: "Artist 🎵", album: "Album", artwork: cover)
        check(tag.prefix(6) == Data([73, 68, 51, 3, 0, 0]), "ID3v2.3 header")
        let length = tag[6...9].reduce(0) { ($0 << 7) | Int($1) }
        check(length == tag.count - 10, "ID3 tag length is syncsafe")
        check(tag.range(of: Data("APIC".utf8)) != nil, "JPEG cover frame is present")
        check(MP3EmbeddedMetadata.tag(title: "", artist: "", album: "", artwork: Data([1, 2, 3])).isEmpty,
              "invalid artwork is ignored")
        try MP3EmbeddedMetadata.write(tag: tag, audio: audio, to: tagged, progress: Progress(totalUnitCount: 1))
        let saved = try Data(contentsOf: tagged)
        check(saved == tag + Data(mp3), "tagged output preserves exact original MPEG bytes")
        do {
            try MP3EmbeddedMetadata.write(tag: tag, audio: audio, to: tagged, progress: Progress(totalUnitCount: 1))
            fatalError("Existing tagged output was overwritten")
        } catch {
            let preserved = try Data(contentsOf: tagged)
            check(preserved == saved, "existing output remains intact")
        }
        let cancelled = Progress(totalUnitCount: 1)
        cancelled.cancel()
        let cancelledURL = folder.appendingPathComponent("cancelled.mp3")
        do {
            try MP3EmbeddedMetadata.write(tag: tag, audio: audio, to: cancelledURL, progress: cancelled)
            fatalError("Cancelled tag write succeeded")
        } catch is CancellationError {
            check(!FileManager.default.fileExists(atPath: cancelledURL.path), "cancelled tag write leaves no output")
        }
    }
}
