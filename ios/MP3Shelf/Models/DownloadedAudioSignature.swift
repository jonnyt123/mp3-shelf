import Foundation

/// Identifies a completed download from its bytes, not its URL, MIME label or
/// temporary filename. The final AVFoundation decoder still verifies the codec.
/// This cheap check keeps HTML/JSON and obvious container mismatches away from
/// AVAudioFile, which otherwise tries to parse every staged file as an MP3.
enum DownloadedAudioSignature {
    enum Container: String {
        case mp3, m4a, aac, wav, aiff, flac

        var fileExtension: String { rawValue }
    }

    enum Error: LocalizedError {
        case unsupportedOrInvalidAudio

        var errorDescription: String? {
            "The source did not return a recognizable complete audio file. Try another source."
        }
    }

    /// Read at most two 64-byte prefixes, seeking over a leading ID3 tag.
    /// An ID3 header alone is not evidence of an MPEG recording.
    static func identify(_ url: URL) throws -> Container? {
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        guard let fileSize = (attributes[.size] as? NSNumber)?.int64Value,
              fileSize >= 16 else { return nil }
        let input = try FileHandle(forReadingFrom: url)
        defer { try? input.close() }
        let prefix = try input.read(upToCount: 64) ?? Data()
        let bytes = Array(prefix)
        if bytes.starts(with: [0x49, 0x44, 0x33]) {
            guard let offset = id3PayloadOffset(bytes, fileSize: fileSize) else { return nil }
            try input.seek(toOffset: UInt64(offset))
            let payload = try input.read(upToCount: 64) ?? Data()
            return identifyUntagged(prefix: Array(payload), fileSize: fileSize - offset)
        }
        return identifyUntagged(prefix: bytes, fileSize: fileSize)
    }

    private static func id3PayloadOffset(_ bytes: [UInt8], fileSize: Int64) -> Int64? {
        guard fileSize >= 16, bytes.count >= 10, (2...4).contains(bytes[3]), bytes[4] != 0xFF,
              bytes[6...9].allSatisfy({ $0 < 0x80 }) else { return nil }
        let tagSize = bytes[6...9].reduce(Int64(0)) { ($0 << 7) | Int64($1) }
        let footer = bytes[3] == 4 && (bytes[5] & 0x10) != 0 ? Int64(10) : 0
        let offset = tagSize + 10 + footer
        return fileSize - offset >= 16 ? offset : nil
    }

    /// Prefix-only callers must supply bytes after the tag to establish codec identity.
    static func identify(prefix bytes: [UInt8], fileSize: Int64) -> Container? {
        if bytes.starts(with: [0x49, 0x44, 0x33]) {
            guard let offset = id3PayloadOffset(bytes, fileSize: fileSize),
                  offset < Int64(bytes.count) else { return nil }
            return identifyUntagged(prefix: Array(bytes.dropFirst(Int(offset))), fileSize: fileSize - offset)
        }
        return identifyUntagged(prefix: bytes, fileSize: fileSize)
    }

    private static func identifyUntagged(prefix bytes: [UInt8], fileSize: Int64) -> Container? {
        guard fileSize >= 16, bytes.count >= 12 else { return nil }
        func match(_ offset: Int, _ ascii: [UInt8]) -> Bool {
            bytes.count >= offset + ascii.count &&
                Array(bytes[offset..<(offset + ascii.count)]) == ascii
        }
        if match(0, Array("fLaC".utf8)) {
            // STREAMINFO must be the first FLAC metadata block and is exactly
            // 34 bytes. The marker by itself is not a complete recording.
            guard bytes.count >= 42, fileSize > 42,
                  bytes[4] & 0x7F == 0,
                  bytes[5] == 0, bytes[6] == 0, bytes[7] == 34 else { return nil }
            let rate = (Int(bytes[18]) << 12) | (Int(bytes[19]) << 4) | Int(bytes[20] >> 4)
            guard rate > 0 else { return nil }
            return .flac
        }
        if match(0, Array("RIFF".utf8)) && match(8, Array("WAVE".utf8)) {
            let extent = bytes[4...7].reversed().reduce(Int64(0)) { ($0 << 8) | Int64($1) }
            // The RIFF length excludes its first eight bytes.
            return extent >= 12 && extent + 8 <= fileSize ? .wav : nil
        }
        if match(0, Array("FORM".utf8)) &&
            (match(8, Array("AIFF".utf8)) || match(8, Array("AIFC".utf8))) {
            let extent = bytes[4...7].reduce(Int64(0)) { ($0 << 8) | Int64($1) }
            return extent >= 12 && extent + 8 <= fileSize ? .aiff : nil
        }
        if match(4, Array("ftyp".utf8)) {
            let size = bytes.prefix(4).reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }
            if size >= 16 && Int64(size) <= fileSize { return .m4a }
            return nil
        }
        if bytes[0] == 0xFF {
            // ADTS AAC: validate the sample-rate index and first complete frame.
            // The 13-bit frame length includes the 7-byte header (9 with CRC).
            if bytes[1] & 0xF6 == 0xF0 {
                let frequencyIndex = (bytes[2] & 0x3C) >> 2
                let headerLength = bytes[1] & 0x01 == 0 ? 9 : 7
                let frameLength = (Int(bytes[3] & 0x03) << 11) |
                    (Int(bytes[4]) << 3) | (Int(bytes[5]) >> 5)
                guard frequencyIndex <= 12, frameLength > headerLength,
                      Int64(frameLength) <= fileSize else { return nil }
                return .aac
            }
            // MPEG Layer III: validate version, bitrate, sample rate and first frame extent.
            if bytes[1] & 0xE6 == 0xE2 {
                let version = (bytes[1] >> 3) & 0x03
                let bitrateIndex = Int(bytes[2] >> 4)
                let rateIndex = Int((bytes[2] >> 2) & 0x03)
                guard version != 1, (1...14).contains(bitrateIndex), rateIndex < 3 else { return nil }
                let rates = [44100, 48000, 32000]
                let divisor = version == 3 ? 1 : version == 2 ? 2 : 4
                let bitrates = version == 3 ? [0,32,40,48,56,64,80,96,112,128,160,192,224,256,320] : [0,8,16,24,32,40,48,56,64,80,96,112,128,144,160]
                let sampleRate = rates[rateIndex] / divisor
                let padding = Int((bytes[2] >> 1) & 1)
                let frameLength = (version == 3 ? 144000 : 72000) * bitrates[bitrateIndex] / sampleRate + padding
                guard frameLength > 4, Int64(frameLength) <= fileSize else { return nil }
                return .mp3
            }
        }
        return nil
    }
}

/// ID3v2.3 tags for newly converted MP3s. The original recording is never edited.
/// Text frames use UTF-16LE with a BOM for international song and artist names.
enum MP3EmbeddedMetadata {
    static func tag(title: String, artist: String, album: String, artwork: Data?) -> Data {
        var frames = Data()
        func appendFrame(_ id: String, _ payload: Data) {
            let length = UInt32(payload.count)
            frames.append(contentsOf: id.utf8)
            frames.append(contentsOf: [UInt8(truncatingIfNeeded: length >> 24),
                UInt8(truncatingIfNeeded: length >> 16), UInt8(truncatingIfNeeded: length >> 8),
                UInt8(truncatingIfNeeded: length), 0, 0])
            frames.append(payload)
        }
        func textFrame(_ id: String, _ value: String) {
            // Bound untrusted metadata and strip embedded string terminators.
            let clean = String(value.prefix(4096)).replacingOccurrences(of: "\0", with: "")
            guard !clean.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  let encoded = clean.data(using: .utf16LittleEndian), encoded.count <= 32768 else { return }
            var payload = Data([1, 0xFF, 0xFE])
            payload.append(encoded)
            appendFrame(id, payload)
        }
        textFrame("TIT2", title)
        textFrame("TPE1", artist)
        textFrame("TALB", album)
        if let artwork, artwork.count <= 5 * 1024 * 1024 {
            let mime: String?
            if artwork.starts(with: [0xFF, 0xD8, 0xFF]) { mime = "image/jpeg" }
            else if artwork.starts(with: [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]) { mime = "image/png" }
            else { mime = nil }
            if let mime {
                // ISO-8859-1 empty description, picture type 3 (front cover).
                var payload = Data([0])
                payload.append(contentsOf: mime.utf8)
                payload.append(contentsOf: [0, 3, 0])
                payload.append(artwork)
                appendFrame("APIC", payload)
            }
        }
        guard !frames.isEmpty else { return Data() }
        // ID3v2.3 tag sizes are syncsafe; frame sizes are ordinary big-endian.
        let size = frames.count
        var result = Data([0x49, 0x44, 0x33, 3, 0, 0,
            UInt8((size >> 21) & 127), UInt8((size >> 14) & 127),
            UInt8((size >> 7) & 127), UInt8(size & 127)])
        result.append(frames)
        return result
    }

    /// Write only to an exclusively created temporary destination, streaming the
    /// encoded audio in bounded chunks. A failed or cancelled write removes only
    /// its own destination; the source and pre-existing files remain intact.
    static func write(tag: Data, audio source: URL, to destination: URL, progress: Progress) throws {
        guard !progress.isCancelled else { throw CancellationError() }
        let input = try FileHandle(forReadingFrom: source)
        defer { try? input.close() }
        try tag.write(to: destination, options: .withoutOverwriting)
        do {
            let output = try FileHandle(forWritingTo: destination)
            defer { try? output.close() }
            try output.seekToEnd()
            while let chunk = try input.read(upToCount: 256 * 1024), !chunk.isEmpty {
                guard !progress.isCancelled else { throw CancellationError() }
                try output.write(contentsOf: chunk)
            }
            guard !progress.isCancelled else { throw CancellationError() }
            try output.synchronize()
            try output.close()
        } catch {
            try? FileManager.default.removeItem(at: destination)
            throw error
        }
    }
}

enum NativeDownloadOutput: String, CaseIterable, Sendable {
    case mp3, preserveM4A, m4a

    enum Action: Equatable { case keepOriginal, encodeMP3, encodeM4A }

    static func preference(_ raw: String?, legacyPreserveM4A: Bool) -> Self {
        raw.flatMap(Self.init(rawValue:)) ?? (legacyPreserveM4A ? .preserveM4A : .mp3)
    }

    func action(isMP3: Bool, isAACInM4A: Bool) -> Action {
        switch self {
        case .mp3: return isMP3 ? .keepOriginal : .encodeMP3
        case .preserveM4A: return isMP3 || isAACInM4A ? .keepOriginal : .encodeMP3
        case .m4a: return isAACInM4A ? .keepOriginal : .encodeM4A
        }
    }
}

/// Pure policies shared by the native exporter and its portable regressions.
enum NativeExportPolicy {
    static let progressTotal: Int64 = 1000

    static func progressUnits(fraction: Float, previous: Int64) -> Int64 {
        // Completion belongs to validation, not to the encoder's last report.
        let last = min(990, max(0, previous))
        guard fraction.isFinite else { return last }
        let measured = Int64((min(1, max(0, Double(fraction))) * Double(progressTotal)).rounded(.down))
        return max(last, min(990, measured))
    }

    static func text(_ value: String) -> String? {
        let clean = String(value.prefix(4096)).replacingOccurrences(of: "\0", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, clean.utf8.count <= 32768 else { return nil }
        return clean
    }

    static func metadataMatches(expected: String?, actual: [String]) -> Bool {
        guard let expected else { return true }
        let values = actual.compactMap(text)
        return !values.isEmpty && values.allSatisfy { $0 == expected }
    }

    enum ArtworkKind: Equatable { case jpeg, png }

    static func artworkKind(_ data: Data) -> ArtworkKind? {
        guard data.count <= 5 * 1024 * 1024 else { return nil }
        if data.starts(with: [0xFF, 0xD8, 0xFF]) { return .jpeg }
        if data.starts(with: [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]) { return .png }
        return nil
    }
}

/// Read only the remaining frames and require forward progress on every read.
/// These checks deliberately accept silence: silence is not evidence of damage.
enum FullAudioDecodePolicy {
    static let chunkFrames: Int64 = 4096

    static func nextRead(total: Int64, position: Int64) -> Int64? {
        guard total > 0, position >= 0, position <= total else { return nil }
        return min(chunkFrames, total - position)
    }

    static func acceptsRead(requested: Int64, actual: Int64, before: Int64, after: Int64) -> Bool {
        guard requested > 0, requested <= chunkFrames,
              actual > 0, actual <= requested, before >= 0, after >= before else { return false }
        return after - before == actual
    }

    static func duration(total: Int64, decoded: Int64, sampleRate: Double) -> Double? {
        guard total > 0, decoded == total, sampleRate.isFinite, sampleRate > 0 else { return nil }
        let seconds = Double(decoded) / sampleRate
        return seconds.isFinite && seconds > 0 ? seconds : nil
    }
}

/// Scratch files are disposable conversion outputs, never downloaded originals.
/// Only this dedicated app-owned root and canonical UUID child directories
/// are eligible for relaunch cleanup. Do not follow symbolic links.
enum ConversionScratchWorkspace {
    static let directoryName = "MP3Shelf-ConversionScratch-v1"

    private static func isDirectory(_ url: URL, manager: FileManager) throws -> Bool {
        try manager.attributesOfItem(atPath: url.path)[.type] as? FileAttributeType == .typeDirectory
    }

    static func prepare(in temporaryDirectory: URL, manager: FileManager = .default) throws -> URL {
        let root = temporaryDirectory.appendingPathComponent(directoryName, isDirectory: true)
        if !manager.fileExists(atPath: root.path) {
            try manager.createDirectory(at: root, withIntermediateDirectories: false)
        }
        guard try isDirectory(root, manager: manager) else {
            throw CocoaError(.fileWriteNoPermission)
        }
        for child in try manager.contentsOfDirectory(at: root, includingPropertiesForKeys: nil) {
            let name = child.lastPathComponent
            guard UUID(uuidString: name)?.uuidString == name,
                  (try? isDirectory(child, manager: manager)) == true else { continue }
            // Best effort: a failed cleanup should not prevent a new import.
            try? manager.removeItem(at: child)
        }
        return root
    }

    static func create(in root: URL, manager: FileManager = .default) throws -> URL {
        guard root.lastPathComponent == directoryName else {
            throw CocoaError(.fileWriteNoPermission)
        }
        // The OS can purge the root between conversions. Recreate it only
        // when absent; never sweep workspaces that may still be in use.
        if !manager.fileExists(atPath: root.path) {
            try manager.createDirectory(at: root, withIntermediateDirectories: false)
        }
        guard try isDirectory(root, manager: manager) else {
            throw CocoaError(.fileWriteNoPermission)
        }
        let child = root.appendingPathComponent(UUID().uuidString, isDirectory: true)
        guard !manager.fileExists(atPath: child.path) else {
            throw CocoaError(.fileWriteFileExists)
        }
        try manager.createDirectory(at: child, withIntermediateDirectories: false)
        return child
    }
}
