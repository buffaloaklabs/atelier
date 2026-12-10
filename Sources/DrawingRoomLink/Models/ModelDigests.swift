import CryptoKit
import Foundation

/// SHA-256 of model files, remembered by path, size and modification date, so an unchanged file is hashed once.
public actor ModelDigests {
    private struct Seen {
        var byteCount: Int
        var modified: Date?
        var digest: String
    }

    private let hash: @Sendable (URL) throws -> String
    private var seen: [String: Seen] = [:]

    public init(hash: @escaping @Sendable (URL) throws -> String = ModelDigests.sha256) {
        self.hash = hash
    }

    /// The file's digest and size, hashed again only when its size or modification date changed.
    public func digest(of file: URL) throws -> (digest: String, byteCount: Int) {
        let attributes = try FileManager.default.attributesOfItem(atPath: file.path)
        let byteCount = (attributes[.size] as? NSNumber)?.intValue ?? 0
        let modified = attributes[.modificationDate] as? Date
        let key = file.standardizedFileURL.path
        if let known = seen[key], known.byteCount == byteCount, known.modified == modified {
            return (known.digest, byteCount)
        }
        let digest = try hash(file)
        seen[key] = Seen(byteCount: byteCount, modified: modified, digest: digest)
        return (digest, byteCount)
    }

    /// The file's SHA-256 as 64 lowercase hex digits, read in 1 MiB chunks.
    public static func sha256(of file: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: file)
        defer { try? handle.close() }
        var hasher = SHA256()
        while let piece = try handle.read(upToCount: 1 << 20), !piece.isEmpty {
            hasher.update(data: piece)
        }
        return hex(hasher.finalize())
    }

    static func hex(_ digest: SHA256.Digest) -> String {
        digest.map { String(format: "%02x", $0) }.joined()
    }
}
