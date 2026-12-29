import Foundation

/// The small models that travel inside the app: speech detection and language detection.
enum SpeechResources {
    static func url(_ name: String) -> URL? { Bundle.module.url(forResource: name, withExtension: nil, subdirectory: "Resources") }

    static func unpacked(_ name: String) throws -> Data {
        guard let url = url(name + ".gz") else { throw SpeechError.modelMissing(name) }
        return try Gzip.unpack(url)
    }
}

enum Gzip {
    /// Foundation unpacks a raw deflate stream; the gzip header around it has to be skipped by hand.
    static func unpack(_ url: URL) throws -> Data {
        let data = try Data(contentsOf: url, options: .mappedIfSafe)
        guard data.count > 18, data[0] == 0x1f, data[1] == 0x8b, data[2] == 8 else { throw CocoaError(.fileReadCorruptFile) }
        let flags = data[3]
        var start = 10
        if flags & 4 != 0 { start += 2 + Int(data[start]) + Int(data[start + 1]) << 8 }
        for flag: UInt8 in [8, 16] where flags & flag != 0 {
            guard let end = data[start...].firstIndex(of: 0) else { throw CocoaError(.fileReadCorruptFile) }
            start = end + 1
        }
        if flags & 2 != 0 { start += 2 }
        return try (data[start..<data.count - 8] as NSData).decompressed(using: .zlib) as Data
    }
}
