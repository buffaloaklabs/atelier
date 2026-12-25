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
/// The headset keeps a second one over its own folder for a scene's images (decision 843), each file under its own
/// extension.
public actor ModelCache {
    /// 2 GiB.
    public static let standardCapacity: Int64 = 2 * 1024 * 1024 * 1024
    /// The images' cache: 512 MiB (decision 843).
    public static let imageCapacity: Int64 = 512 * 1024 * 1024

    struct Entry: Codable, Equatable {
        var digest: String
        var bytes: Int64
        var lastUsed: Date
        /// The file's extension; absent means `usdz`, so an index written before images reads as it did.
        var fileExtension: String?

        var fileName: String { "\(digest).\(fileExtension ?? "usdz")" }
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

    /// `digest`'s entry while its file is there. The system may empty the folder, which is in Caches, while the app
    /// runs, so an entry whose file is gone is dropped (decision 1636).
    private func held(_ digest: String) -> Entry? {
        guard let entry = entries[digest] else { return nil }
        if FileManager.default.fileExists(atPath: folder.appending(path: entry.fileName).path) { return entry }
        entries[digest] = nil
        return nil
    }

    /// The model's file, or nil; a hit marks it used.
    public func url(for digest: String) -> URL? {
        guard let entry = held(digest) else { return nil }
        entries[digest]?.lastUsed = clock()
        try? save()
        return folder.appending(path: entry.fileName)
    }

    /// The digests not in the cache, in order, each once.
    public func missing(_ digests: [String]) -> [String] {
        var seen: Set<String> = []
        return digests.filter { held($0) == nil && seen.insert($0).inserted }
    }

    /// Moves `file` in as `<digest>.<fileExtension>`, after checking its bytes hash to it, making room by dropping the
    /// files used longest ago that are not in `pinned`.
    public func store(
        _ file: URL, digest: String, fileExtension: String = "usdz", pinned: Set<String>
    ) throws(ModelCacheError) -> URL {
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
        guard Self.isExtension(fileExtension) else { throw .io("the extension \(fileExtension) is not a file's") }
        let stored = Entry(
            digest: digest, bytes: bytes, lastUsed: clock(),
            fileExtension: fileExtension == "usdz" ? nil : fileExtension)
        // Files gone meanwhile take no room.
        for key in Array(entries.keys) { _ = held(key) }
        if let existing = entries[digest], existing.fileName == stored.fileName {
            try? FileManager.default.removeItem(at: file)
            entries[digest]?.lastUsed = clock()
            try save()
            return folder.appending(path: existing.fileName)
        }
        if let existing = entries[digest] {
            try? FileManager.default.removeItem(at: folder.appending(path: existing.fileName))
            entries[digest] = nil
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
            try? FileManager.default.removeItem(at: folder.appending(path: entry.fileName))
            entries[entry.digest] = nil
        }
        let destination = folder.appending(path: stored.fileName)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try? FileManager.default.removeItem(at: destination)
            try FileManager.default.moveItem(at: file, to: destination)
        } catch {
            try? save()
            throw .io(error.localizedDescription)
        }
        entries[digest] = stored
        try save()
        return destination
    }

    public var totalBytes: Int64 {
        entries.values.reduce(0) { $0 + $1.bytes }
    }

    /// Whether `text` is a plain file extension: one to eight lowercase letters or digits.
    static func isExtension(_ text: String) -> Bool {
        (1...8).contains(text.utf8.count) && text.utf8.allSatisfy { (48...57).contains($0) || (97...122).contains($0) }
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

    /// The index's entries whose files are there; a missing or corrupt index gives none. Every file the index does
    /// not name, whatever its extension, is deleted, `index.json` excepted.
    private static func load(_ folder: URL) -> [String: Entry] {
        var entries: [String: Entry] = [:]
        if let data = try? Data(contentsOf: folder.appending(path: "index.json")),
            let index = try? ContractCoding.decoder.decode(Index.self, from: data), index.version == 1
        {
            for entry in index.entries where LinkFrame.isDigest(entry.digest) && entry.bytes >= 0 {
                guard entry.fileExtension.map(isExtension) ?? true else { continue }
                if FileManager.default.fileExists(atPath: folder.appending(path: entry.fileName).path) {
                    entries[entry.digest] = entry
                }
            }
        }
        let named = Set(entries.values.map(\.fileName))
        let files = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        for name in files where name != "index.json" && !named.contains(name) {
            try? FileManager.default.removeItem(at: folder.appending(path: name))
        }
        return entries
    }
}
