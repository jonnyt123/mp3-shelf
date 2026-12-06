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

    /// Reads at most 64 bytes; does not load a potentially 100 MB audio file.
    static func identify(_ url: URL) throws -> Container? {
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        guard let fileSize = (attributes[.size] as? NSNumber)?.int64Value,
              fileSize >= 16 else { return nil }
        let input = try FileHandle(forReadingFrom: url)
        defer { try? input.close() }
        let prefix = try input.read(upToCount: 64) ?? Data()
        return identify(prefix: Array(prefix), fileSize: fileSize)
    }

    /// Exposed to the isolated Swift regression tests without AVFoundation.
    static func identify(prefix bytes: [UInt8], fileSize: Int64) -> Container? {
        guard fileSize >= 16, bytes.count >= 12 else { return nil }
        func match(_ offset: Int, _ ascii: [UInt8]) -> Bool {
            bytes.count >= offset + ascii.count &&
                Array(bytes[offset..<(offset + ascii.count)]) == ascii
        }
        if match(0, Array("fLaC".utf8)) { return .flac }
        if match(0, Array("RIFF".utf8)) && match(8, Array("WAVE".utf8)) { return .wav }
        if match(0, Array("FORM".utf8)) &&
            (match(8, Array("AIFF".utf8)) || match(8, Array("AIFC".utf8))) { return .aiff }
        if match(4, Array("ftyp".utf8)) {
            let size = bytes.prefix(4).reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }
            if size >= 16 && Int64(size) <= fileSize { return .m4a }
            return nil
        }
        if match(0, Array("ID3".utf8)), bytes.count >= 10 {
            // A syntactically valid ID3v2 prefix may precede a large artwork
            // tag, so do not require the first MPEG frame within 64 bytes.
            guard (2...4).contains(bytes[3]), bytes[4] != 0xFF,
                  bytes[6...9].allSatisfy({ $0 < 0x80 }) else { return nil }
            let tagSize = bytes[6...9].reduce(Int64(0)) { ($0 << 7) | Int64($1) }
            let footer = bytes[3] == 4 && (bytes[5] & 0x10) != 0 ? Int64(10) : 0
            return tagSize + 10 + footer < fileSize ? .mp3 : nil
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
