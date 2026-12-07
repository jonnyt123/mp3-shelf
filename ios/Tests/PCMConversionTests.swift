import Foundation

// Run from the repository root after building the encoder for Simulator:
// swift ios/Tests/PCMConversionTests.swift <Debug-iphonesimulator products> <Simulator UUID>
// Compiles the actual production converter, links the built encoder objects,
// and executes real AAC/WAV -> MP3 conversions on the selected Simulator.
// No Spotify credentials, network calls, project edits or Apple signing account.
guard CommandLine.arguments.count == 3 else {
    fatalError("Usage: swift ios/Tests/PCMConversionTests.swift <Simulator-products> <Simulator-UUID>")
}
let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
let products = URL(fileURLWithPath: CommandLine.arguments[1])
let device = CommandLine.arguments[2]
let source = try String(contentsOf: root.appendingPathComponent("ios/MP3Shelf/Services/MusicLibrary.swift"), encoding: .utf8)
guard let start = source.range(of: "private final class ShelfPCMConversion {") else {
    fatalError("Production converter boundary changed; update the fixture explicitly")
}
let converter = String(source[start.lowerBound...])
guard let m4aStart = source.range(of: "private enum ShelfM4AConversion {"),
      let m4aEnd = source.range(of: "/// C callbacks run synchronously", range: m4aStart.upperBound..<source.endIndex) else {
    fatalError("Native M4A converter boundary changed")
}
let m4aConverter = String(source[m4aStart.lowerBound..<m4aEnd.lowerBound])
guard let validatorStart = source.range(of: "private enum ShelfFullAudioValidation {"),
      let validatorEnd = source.range(of: "/// Native AAC/M4A export.", range: validatorStart.upperBound..<source.endIndex) else {
    fatalError("Full-file validator boundary changed")
}
let fullValidator = String(source[validatorStart.lowerBound..<validatorEnd.lowerBound])
let models = try String(contentsOf: root.appendingPathComponent("ios/MP3Shelf/Models/MusicModels.swift"), encoding: .utf8)
guard let durationStart = models.range(of: "enum RecordingDurationPolicy {"),
      let durationEnd = models.range(of: "struct PlaylistWish:", range: durationStart.upperBound..<models.endIndex) else {
    fatalError("Production duration policy not found")
}
let durationPolicy = String(models[durationStart.lowerBound..<durationEnd.lowerBound])
let exportModels = try String(contentsOf: root.appendingPathComponent("ios/MP3Shelf/Models/DownloadedAudioSignature.swift"), encoding: .utf8)
guard let exportPolicyStart = exportModels.range(of: "enum NativeExportPolicy {") else {
    fatalError("Production export policy not found")
}
let exportPolicy = String(exportModels[exportPolicyStart.lowerBound...])
let proof = try String(contentsOf: root.appendingPathComponent("ios/MP3Shelf/Services/DownloadPathProof.swift"), encoding: .utf8)
guard let decodeStart = proof.range(of: "let decoded = try await Task.detached(priority: .utility) {"),
      let decodeEnd = proof.range(of: "\n            }.value", range: decodeStart.upperBound..<proof.endIndex) else {
    fatalError("Production full-decode boundary changed; update the fixture explicitly")
}
let proofDecode = String(proof[decodeStart.upperBound..<decodeEnd.lowerBound])
guard let probeStart = proof.range(of: "    private static func writeStorageFailureProbe(to url: URL) throws {"),
      let probeEnd = proof.range(of: "    private static func verifyRejectedSave(", range: probeStart.upperBound..<proof.endIndex) else {
    fatalError("Production storage-probe boundary changed; update the fixture explicitly")
}
let storageProbe = "enum StorageProbe {\n" + String(proof[probeStart.lowerBound..<probeEnd.lowerBound])
    .replacingOccurrences(of: "private static func", with: "static func") + "\n}\n"


let fixture = #"""
import Foundation
import AVFoundation
import CoreMedia
import ShelfEncoder
// Only error identities are required by the extracted production converter.
enum MusicLibraryError: Error {
    case downloadFailed, conversionUnsupportedFormat, conversionTooLong, recordingDurationMismatch
}
__CONVERTER__
__M4A_CONVERTER__
__FULL_VALIDATOR__
__DURATION_POLICY__
__EXPORT_POLICY__
__STORAGE_PROBE__
@main enum PCMConversionTests {
    static func main() async throws {
        func check(_ value: Bool, _ name: String) {
            precondition(value, "FAIL: " + name)
            print("PASS: " + name)
        }
        let fm = FileManager.default
        let folder = fm.temporaryDirectory.appendingPathComponent("pcm-conversion-\(UUID().uuidString)")
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: folder) }
        let original = URL(fileURLWithPath: CommandLine.arguments[1])
        let originalBytes = try Data(contentsOf: original)
        let staged = folder.appendingPathComponent("download.mp3")
        let alias = folder.appendingPathComponent("download.m4a")
        try fm.copyItem(at: original, to: staged)
        try fm.linkItem(at: staged, to: alias)
        func verifyMP3(_ url: URL, duration: Double, channels: AVAudioChannelCount) throws {
            let audio = try AVAudioFile(forReading: url)
            check(audio.fileFormat.streamDescription.pointee.mFormatID == kAudioFormatMPEGLayer3,
                  "output is actual MPEG Layer III")
            check(audio.processingFormat.channelCount == channels,
                  "output retains channel count")
            let seconds = Double(audio.length) / audio.processingFormat.sampleRate
            check(abs(seconds - duration) < 0.2, "output retains complete recording duration")
            let buffer = AVAudioPCMBuffer(pcmFormat: audio.processingFormat, frameCapacity: 4096)!
            var decoded: AVAudioFramePosition = 0
            var hasSignal = false
            while audio.framePosition < audio.length {
                let frames = AVAudioFrameCount(min(4096, audio.length - audio.framePosition))
                try audio.read(into: buffer, frameCount: frames)
                check(buffer.frameLength > 0, "MP3 decoder advances")
                decoded += AVAudioFramePosition(buffer.frameLength)
                if let pcm = buffer.floatChannelData {
                    hasSignal = hasSignal || (0..<Int(buffer.frameLength)).contains { abs(pcm[0][$0]) > 0.001 }
                }
            }
            check(decoded == audio.length && hasSignal, "entire saved MP3 decodes with real audio")
        }
        func verifyProofDecode(_ file: URL) throws {
            func decode() throws -> (Int64, Bool, Double) {
                __PROOF_DECODE__
            }
            let decoded = try decode()
            check(decoded.0 > 0 && decoded.1, "production proof decodes complete MP3 without reading past EOF")
        }
        // An entirely decoded file must also start a local AVAudioPlayer and
        // advance its real playback clock, without any streaming URL.
        @MainActor func verifyLocalPlayback(_ file: URL) async throws {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .default)
            try session.setActive(true)
            defer { try? session.setActive(false) }
            let player = try AVAudioPlayer(contentsOf: file)
            player.volume = 0
            defer { player.stop() }
            check(player.url?.isFileURL == true && player.prepareToPlay() && player.play(),
                  "native local playback starts for \(file.lastPathComponent)")
            let minimum = min(0.25, player.duration / 4)
            let deadline = ProcessInfo.processInfo.systemUptime + 5
            while player.currentTime <= minimum && ProcessInfo.processInfo.systemUptime < deadline {
                try await Task.sleep(nanoseconds: 20_000_000)
            }
            check(player.currentTime > minimum, "local playback clock advances for \(file.lastPathComponent)")
            player.pause()
            check(!player.isPlaying, "local playback pauses for \(file.lastPathComponent)")
            player.currentTime = min(0.5, player.duration / 2)
            check(player.play(), "local playback resumes after seek for \(file.lastPathComponent)")
        }
        let converted = folder.appendingPathComponent("mono.mp3")
        try ShelfPCMConversion.encode(alias, to: converted, expectedDuration: 2, progress: Progress())
        try verifyMP3(converted, duration: 2, channels: 1)
        var previousSize = 0
        for bitrate in [128, 192, 256, 320] {
            let output = folder.appendingPathComponent("rate-\(bitrate).mp3")
            try ShelfPCMConversion.encode(alias, to: output, expectedDuration: 2,
                                          progress: Progress(), bitrate: bitrate)
            try verifyMP3(output, duration: 2, channels: 1)
            let size = try Data(contentsOf: output).count
            check(size > previousSize, "higher configured bitrate produces a larger complete MP3")
            previousSize = size
        }
        try verifyProofDecode(converted)
        print("PASS: complete AAC recording converts through final partial block and EOF")

        let nativeM4A = folder.appendingPathComponent("native.m4a")
        let cover = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAABAAAAAQCAIAAACQkWg2AAAAGUlEQVR4nGNUaDjBQApgIkn1qIZRDUNKAwB/VAGIltbA0QAAAABJRU5ErkJggg==")!
        let exportProgress = Progress()
        try await ShelfM4AConversion.encode(converted, to: nativeM4A, expectedDuration: 2,
            title: "Été 夜", artist: "Artist", album: "Album", artwork: cover,
            progress: exportProgress)
        check(exportProgress.completedUnitCount == NativeExportPolicy.progressTotal &&
              exportProgress.fractionCompleted == 1, "M4A reaches 100 percent only after validation")
        let aac = try AVAudioFile(forReading: nativeM4A)
        check(aac.fileFormat.streamDescription.pointee.mFormatID == kAudioFormatMPEG4AAC,
              "native output is actual AAC")
        let m4aMetadata = try await AVURLAsset(url: nativeM4A).load(.commonMetadata)
        for (key, expected) in [(AVMetadataKey.commonKeyTitle, "Été 夜"),
                                (.commonKeyArtist, "Artist"), (.commonKeyAlbumName, "Album")] {
            check(AVMetadataItem.metadataItems(from: m4aMetadata, withKey: key, keySpace: .common)
                .first?.stringValue == expected, "native M4A contains requested embedded metadata")
        }
        check(AVMetadataItem.metadataItems(from: m4aMetadata, withKey: AVMetadataKey.commonKeyArtwork,
              keySpace: .common).first?.dataValue != nil, "native M4A contains source artwork")
        try verifyProofDecode(nativeM4A)
        try await verifyLocalPlayback(converted)
        try await verifyLocalPlayback(nativeM4A)
        for candidate in [converted, nativeM4A, alias] {
            try ShelfFullAudioValidation.verify(candidate, expectedDuration: 2, progress: Progress())
            print("PASS: production full-file validator accepts \(candidate.lastPathComponent)")
            do {
                try ShelfFullAudioValidation.verify(candidate, expectedDuration: 30, progress: Progress())
                preconditionFailure("Full-file validator accepted wrong duration")
            } catch MusicLibraryError.recordingDurationMismatch {}
        }
        let stopped = Progress(totalUnitCount: 1)
        stopped.cancel()
        do {
            try ShelfFullAudioValidation.verify(nativeM4A, expectedDuration: 2, progress: stopped)
            preconditionFailure("Cancelled full-file validation succeeded")
        } catch is CancellationError {}
        let invalidAudio = folder.appendingPathComponent("invalid.m4a")
        try Data("not an audio recording".utf8).write(to: invalidAudio)
        var rejectedInvalid = false
        do {
            try ShelfFullAudioValidation.verify(invalidAudio, expectedDuration: nil, progress: Progress())
        } catch { rejectedInvalid = true }
        check(rejectedInvalid, "production full-file validator rejects invalid audio")
        let cancelledM4A = folder.appendingPathComponent("cancelled.m4a")
        let m4aCancellation = Progress(totalUnitCount: 1)
        m4aCancellation.cancel()
        do {
            try await ShelfM4AConversion.encode(converted, to: cancelledM4A, expectedDuration: 2,
                title: "Title", artist: "Artist", album: "", artwork: nil, progress: m4aCancellation)
            preconditionFailure("Cancelled M4A conversion succeeded")
        } catch is CancellationError {}
        check(!fm.fileExists(atPath: cancelledM4A.path), "pre-cancelled M4A export creates no output")
        let savedM4A = try Data(contentsOf: nativeM4A)
        do {
            try await ShelfM4AConversion.encode(converted, to: nativeM4A, expectedDuration: 2,
                title: "Different", artist: "Artist", album: "", artwork: nil, progress: Progress())
            preconditionFailure("M4A export overwrote an existing destination")
        } catch let error as CocoaError where error.code == .fileWriteFileExists {}
        let retainedM4A = try Data(contentsOf: nativeM4A)
        check(retainedM4A == savedM4A, "M4A export protects existing audio")
        let mismatchM4A = folder.appendingPathComponent("mismatch.m4a")
        do {
            try await ShelfM4AConversion.encode(converted, to: mismatchM4A, expectedDuration: 30,
                title: "Title", artist: "Artist", album: "", artwork: nil, progress: Progress())
            preconditionFailure("M4A export accepted a different recording duration")
        } catch MusicLibraryError.recordingDurationMismatch {}
        check(!fm.fileExists(atPath: mismatchM4A.path), "M4A duration rejection leaves no output")
        let storageInput = folder.appendingPathComponent("distinct-storage-probe.wav")
        try StorageProbe.writeStorageFailureProbe(to: storageInput)
        let storageAudio = try AVAudioFile(forReading: storageInput)
        check(storageAudio.length == 4096 && storageAudio.processingFormat.sampleRate == 44100,
              "production storage probe is complete valid audio")
        check(storageAudio.fileFormat.streamDescription.pointee.mFormatID == kAudioFormatLinearPCM,
              "storage probe uses independently generated PCM")
        let storageBytes = try Data(contentsOf: storageInput)
        let convertedBytes = try Data(contentsOf: converted)
        check(storageBytes != convertedBytes, "storage-failure probe cannot be skipped as byte-identical MP3")


        let stereo = folder.appendingPathComponent("stereo.wav")
        let format = AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 2)!
        let tone = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 8192)!
        tone.frameLength = 8192
        for channel in 0..<2 {
            for frame in 0..<8192 {
                tone.floatChannelData![channel][frame] = Float(sin(Double(frame) * 2 * .pi * 440 / 44100)) * 0.2
            }
        }
        do {
            let writer = try AVAudioFile(forWriting: stereo, settings: format.settings)
            try writer.write(from: tone)
        }
        let stereoMP3 = folder.appendingPathComponent("stereo.mp3")
        try ShelfPCMConversion.encode(stereo, to: stereoMP3, expectedDuration: nil, progress: Progress())
        try verifyMP3(stereoMP3, duration: 8192.0 / 44100.0, channels: 2)
        try verifyProofDecode(stereoMP3)
        print("PASS: exact block-boundary stereo conversion flushes successfully")

        let sentinel = Data("existing user audio must remain intact".utf8)
        let occupied = folder.appendingPathComponent("occupied.mp3")
        try sentinel.write(to: occupied)
        do {
            try ShelfPCMConversion.encode(alias, to: occupied, expectedDuration: 2, progress: Progress())
            preconditionFailure("Existing output was accepted")
        } catch {}
        let occupiedBytes = try Data(contentsOf: occupied)
        check(occupiedBytes == sentinel, "existing destination bytes are preserved")

        let cancelledOutput = folder.appendingPathComponent("cancelled.mp3")
        let cancellation = Progress(totalUnitCount: 1)
        cancellation.cancel()
        do {
            try ShelfPCMConversion.encode(alias, to: cancelledOutput, expectedDuration: 2, progress: cancellation)
            preconditionFailure("Cancelled conversion succeeded")
        } catch is CancellationError {}
        check(!fm.fileExists(atPath: cancelledOutput.path), "cancelled conversion creates no output")

        let mismatched = folder.appendingPathComponent("mismatch.mp3")
        do {
            try ShelfPCMConversion.encode(alias, to: mismatched, expectedDuration: 30, progress: Progress())
            preconditionFailure("Mismatched recording duration accepted")
        } catch MusicLibraryError.recordingDurationMismatch {}
        check(!fm.fileExists(atPath: mismatched.path), "duration mismatch creates no output")
        let stagedBytes = try Data(contentsOf: staged)
        check(stagedBytes == originalBytes, "conversion and failures preserve original staged audio")
    }
}
"""#
let temporary = FileManager.default.temporaryDirectory.appendingPathComponent("pcm-conversion-tests-\(UUID().uuidString)")
try FileManager.default.createDirectory(at: temporary, withIntermediateDirectories: true)
defer { try? FileManager.default.removeItem(at: temporary) }
let file = temporary.appendingPathComponent("Tests.swift")
try fixture.replacingOccurrences(of: "__CONVERTER__", with: converter)
    .replacingOccurrences(of: "__M4A_CONVERTER__", with: m4aConverter)
    .replacingOccurrences(of: "__FULL_VALIDATOR__", with: fullValidator)
    .replacingOccurrences(of: "__DURATION_POLICY__", with: durationPolicy)
    .replacingOccurrences(of: "__EXPORT_POLICY__", with: exportPolicy)
    .replacingOccurrences(of: "__PROOF_DECODE__", with: proofDecode)
    .replacingOccurrences(of: "__STORAGE_PROBE__", with: storageProbe)
    .write(to: file, atomically: true, encoding: .utf8)
let header = root.appendingPathComponent("ios/Packages/ShelfMP3Encoder/Adapter/include/ShelfEncoder.h")
try "module ShelfEncoder { header \"\(header.path)\" export * }\n"
    .write(to: temporary.appendingPathComponent("module.modulemap"), atomically: true, encoding: .utf8)
func run(_ arguments: [String]) throws {
    let process = Process()
    process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
    process.arguments = arguments
    try process.run()
    process.waitUntilExit()
    guard process.terminationStatus == 0 else {
        throw NSError(domain: "PCMConversionTests", code: Int(process.terminationStatus))
    }
}
// Resolve the selected Simulator SDK explicitly, rather than relying on
// swiftc inferring it from the target or the host's default SDK.
let sdkQuery = Process()
sdkQuery.executableURL = URL(fileURLWithPath: "/usr/bin/xcrun")
sdkQuery.arguments = ["--sdk", "iphonesimulator", "--show-sdk-path"]
let sdkOutput = Pipe()
sdkQuery.standardOutput = sdkOutput
try sdkQuery.run()
let sdkBytes = sdkOutput.fileHandleForReading.readDataToEndOfFile()
sdkQuery.waitUntilExit()
let sdkPath = String(decoding: sdkBytes, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
guard sdkQuery.terminationStatus == 0, !sdkPath.isEmpty,
      FileManager.default.fileExists(atPath: sdkPath) else {
    fatalError("Selected Xcode does not provide a readable iPhone Simulator SDK")
}
let executable = temporary.appendingPathComponent("tests")
let encoderObjects = ["ShelfEncoder.o", "LAME.o"].map { products.appendingPathComponent($0) }
for object in encoderObjects {
    guard FileManager.default.fileExists(atPath: object.path) else {
        fatalError("Missing built native encoder object: \(object.path)")
    }
}
#if arch(arm64)
let simulatorTarget = "arm64-apple-ios17.0-simulator"
#elseif arch(x86_64)
let simulatorTarget = "x86_64-apple-ios17.0-simulator"
#else
fatalError("Unsupported host architecture for the iPhone Simulator regression")
#endif
try run(["xcrun", "--sdk", "iphonesimulator", "swiftc", "-parse-as-library",
         "-sdk", sdkPath, "-target", simulatorTarget, "-I", temporary.path, file.path,
         encoderObjects[0].path, encoderObjects[1].path, "-o", executable.path])
try run(["xcrun", "simctl", "spawn", device, executable.path,
         root.appendingPathComponent("ios/Tests/Fixtures/transfer-tone.m4a").path])
