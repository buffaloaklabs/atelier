import AtelierCore
import Foundation

public enum ModelCacheError: Error, Sendable, Equatable {
    /// The model is larger than the whole cache.
    case tooLarge(bytes: Int64)
    /// Every model that would have to go to make room is pinned.
    case full
    /// The file's bytes do not hash to the digest given.
    case digestMismatch
    case io(String)
}

/// The headset's models by digest (decision 525): `<digest>.usdz` files and `index.json` (each digest's size and
/// when it was last used) in one folder, capped at `capacity` bytes. To make room the model used longest ago goes
/// first, the digest breaking ties, never a pinned one. A corrupt index starts the cache empty, deleting its files.
public actor ModelCache {
    /// 2 GiB.
    public static let standardCapacity: Int64 = 2 * 1024 * 1024 * 1024

    struct Entry: Codable, Equatable {
        var digest: String
        var bytes: Int64
        var lastUsed: Date
    }

    struct Index: Codable {
        var version: Int
        var entries: [Entry]
    }

    private let folder: URL
    private let capacity: Int64
    private let clock: @Sendable () -> Date
    private var entries: [String: Entry]

    public init(
        folder: URL, capacity: Int64 = ModelCache.standardCapacity, clock: @escaping @Sendable () -> Date = Date.init
    ) {
        self.folder = folder
        self.capacity = capacity
        self.clock = clock
        entries = Self.load(folder)
    }

    /// The model's file, or nil; a hit marks it used.
    public func url(for digest: String) -> URL? {
        guard entries[digest] != nil else { return nil }
        entries[digest]?.lastUsed = clock()
        try? save()
        return file(for: digest)
    }

    /// The digests not in the cache, in order, each once.
    public func missing(_ digests: [String]) -> [String] {
        var seen: Set<String> = []
        return digests.filter { entries[$0] == nil && seen.insert($0).inserted }
    }

    /// Moves `file` in under `digest`, after checking its bytes hash to it, making room by dropping the models used
    /// longest ago that are not in `pinned`.
    public func store(_ file: URL, digest: String, pinned: Set<String>) throws(ModelCacheError) -> URL {
        let bytes: Int64
        let actual: String
        do {
            let size = try FileManager.default.attributesOfItem(atPath: file.path)[.size] as? NSNumber
            bytes = size?.int64Value ?? 0
        } catch {
            throw .io(error.localizedDescription)
        }
        guard bytes <= capacity else { throw .tooLarge(bytes: bytes) }
        do {
            actual = try ModelDigests.sha256(of: file)
        } catch {
            throw .io(error.localizedDescription)
        }
        guard LinkFrame.isDigest(digest), actual == digest else { throw .digestMismatch }
        if entries[digest] != nil {
            try? FileManager.default.removeItem(at: file)
            entries[digest]?.lastUsed = clock()
            try save()
            return self.file(for: digest)
        }
        var dropping: [Entry] = []
        var total = totalBytes
        let candidates = entries.values.filter { !pinned.contains($0.digest) }
            .sorted { ($0.lastUsed, $0.digest) < ($1.lastUsed, $1.digest) }
        for candidate in candidates where total + bytes > capacity {
            dropping.append(candidate)
            total -= candidate.bytes
        }
        guard total + bytes <= capacity else { throw .full }
        for entry in dropping {
            try? FileManager.default.removeItem(at: self.file(for: entry.digest))
            entries[entry.digest] = nil
        }
        let destination = self.file(for: digest)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try? FileManager.default.removeItem(at: destination)
            try FileManager.default.moveItem(at: file, to: destination)
        } catch {
            try? save()
            throw .io(error.localizedDescription)
        }
        entries[digest] = Entry(digest: digest, bytes: bytes, lastUsed: clock())
        try save()
        return destination
    }

    public var totalBytes: Int64 {
        entries.values.reduce(0) { $0 + $1.bytes }
    }

    private func file(for digest: String) -> URL {
        folder.appending(path: "\(digest).usdz")
    }

    private func save() throws(ModelCacheError) {
        let index = Index(version: 1, entries: entries.values.sorted { $0.digest < $1.digest })
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try ContractCoding.encoder.encode(index).write(to: folder.appending(path: "index.json"), options: .atomic)
        } catch {
            throw .io(error.localizedDescription)
        }
    }

    /// The index's entries whose files are there; a missing or corrupt index gives none. Model files the index does
    /// not name are deleted.
    private static func load(_ folder: URL) -> [String: Entry] {
        var entries: [String: Entry] = [:]
        if let data = try? Data(contentsOf: folder.appending(path: "index.json")),
            let index = try? ContractCoding.decoder.decode(Index.self, from: data), index.version == 1
        {
            for entry in index.entries where LinkFrame.isDigest(entry.digest) && entry.bytes >= 0 {
                if FileManager.default.fileExists(atPath: folder.appending(path: "\(entry.digest).usdz").path) {
                    entries[entry.digest] = entry
                }
            }
        }
        let files = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        for name in files where name.hasSuffix(".usdz") && entries[String(name.dropLast(5))] == nil {
            try? FileManager.default.removeItem(at: folder.appending(path: name))
        }
        return entries
    }
}
