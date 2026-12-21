import AtelierCore
import Foundation

/// Why the suggestion index could not be read or written.
public enum SuggestionStoreError: Error, Equatable, CustomStringConvertible {
    case unreadable(path: String, reason: String)
    case unwritable(path: String, reason: String)
    /// A file or line written by a newer build.
    case newerVersion(path: String, version: Int)

    public var description: String {
        switch self {
        case .unreadable(let path, let reason): "\(path) could not be read: \(reason)"
        case .unwritable(let path, let reason): "\(path) could not be written: \(reason)"
        case .newerVersion(let path, let version):
            "\(path) holds version \(version), written by a newer Drawing Room; update this one to read it."
        }
    }
}

/// The suggestion index's files under `ATELIER_DATA_DIR/suggestions/` (the suggestions design, 5.4): the studio's own
/// files, with no schema in `schemas/`. `products.json` is rewritten whole through a temporary file and a rename;
/// `judgments.jsonl` and `feedback.jsonl` are appended a line at a time, each line carrying its `schemaVersion`.
public struct SuggestionStore: Sendable {
    public let root: URL

    public init(dataDirectory: URL) {
        self.root = dataDirectory.appending(path: "suggestions", directoryHint: .isDirectory)
    }

    public var productsFile: URL { root.appending(path: "products.json") }
    public var judgmentsFile: URL { root.appending(path: "judgments.jsonl") }
    public var feedbackFile: URL { root.appending(path: "feedback.jsonl") }
    public var budgetsFile: URL { root.appending(path: "budgets.json") }
    /// The products pinned to layouts' items (decision 1221).
    public var pinsFile: URL { root.appending(path: "plans.json") }
    public var photos: URL { root.appending(path: "photos", directoryHint: .isDirectory) }
    public var passes: URL { root.appending(path: "passes", directoryHint: .isDirectory) }

    /// `sources/<source>/`, where the owner puts a source's downloaded feed files.
    public func sourceFolder(_ source: String) -> URL {
        root.appending(path: "sources/\(source)", directoryHint: .isDirectory)
    }

    /// Whether an index has been written.
    public var hasIndex: Bool { FileManager.default.fileExists(atPath: productsFile.path) }

    /// Every product; none when no index is written.
    public func products() throws(SuggestionStoreError) -> [SuggestionProduct] {
        guard hasIndex else { return [] }
        let file: SuggestionProductsFile
        do {
            let data = try Data(contentsOf: productsFile)
            let version = try JSONDecoder().decode(VersionOnly.self, from: data).schemaVersion
            if version > SuggestionProductsFile.currentSchemaVersion {
                throw SuggestionStoreError.newerVersion(path: productsFile.path, version: version)
            }
            file = try ContractCoding.decoder.decode(SuggestionProductsFile.self, from: data)
        } catch let error as SuggestionStoreError {
            throw error
        } catch {
            throw .unreadable(path: productsFile.path, reason: error.localizedDescription)
        }
        return file.products
    }

    /// Writes `products` whole, through a temporary file and a rename.
    public func write(products: [SuggestionProduct]) throws(SuggestionStoreError) {
        do {
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            let data = try ContractCoding.encoder.encode(SuggestionProductsFile(products: products))
            try (data + Data("\n".utf8)).write(to: productsFile, options: .atomic)
        } catch {
            throw .unwritable(path: productsFile.path, reason: error.localizedDescription)
        }
    }

    /// The index's lock, `suggestions/.lock`: every read-modify-write of `products.json` holds it, so two writers (a
    /// pass, a run's indexing, a purge, a removal) never lose each other's products (decision 958).
    var lockFile: URL { root.appending(path: ".lock") }

    /// Runs `body` holding an exclusive `flock` on `lockFile`. Not re-entrant: `body` must not call another locked
    /// operation.
    func locked<Result>(_ body: () throws(SuggestionStoreError) -> Result) throws(SuggestionStoreError) -> Result {
        do { try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true) } catch {
            throw .unwritable(path: root.path, reason: error.localizedDescription)
        }
        let descriptor = open(lockFile.path, O_CREAT | O_RDWR | O_NOFOLLOW, 0o644)
        guard descriptor >= 0 else { throw .unwritable(path: lockFile.path, reason: "could not open the lock") }
        defer { close(descriptor) }
        while flock(descriptor, LOCK_EX) != 0 {
            if errno != EINTR { throw .unwritable(path: lockFile.path, reason: "could not take the lock") }
        }
        defer { flock(descriptor, LOCK_UN) }
        return try body()
    }

    /// Reads the products, applies `change` and writes the result, all under the lock, and returns what it wrote. A size
    /// read from a page whose source entry no product lists any more is dropped with it (decision 988); a page-size
    /// file that cannot be read or written is left as it is and never fails the change.
    @discardableResult
    public func updateProducts(
        _ change: ([SuggestionProduct]) -> [SuggestionProduct]
    ) throws(SuggestionStoreError) -> [SuggestionProduct] {
        try locked { () throws(SuggestionStoreError) -> [SuggestionProduct] in
            let next = change(try products())
            try write(products: next)
            let listed = Set(next.flatMap { $0.sources.map(PageSizeKey.init) })
            _ = try? removePageSizesLocked { !listed.contains($0.key) }
            return next
        }
    }

    /// Appends one judgment.
    public func appendJudgment(_ line: SuggestionJudgmentLine) throws(SuggestionStoreError) {
        try JSONLines.append(line, to: judgmentsFile)
    }

    /// The latest judgment of each product, by product ID.
    public func judgments() throws(SuggestionStoreError) -> [String: SuggestionJudgmentLine] {
        var latest: [String: SuggestionJudgmentLine] = [:]
        for line in try JSONLines.read(SuggestionJudgmentLine.self, from: judgmentsFile) {
            latest[line.productID] = line
        }
        return latest
    }

    private struct VersionOnly: Decodable {
        var schemaVersion: Int
    }
}

/// A file of JSON lines, each with a `schemaVersion`: appended a line at a time, a line cut short by a crash dropped
/// before the next append and skipped when read.
enum JSONLines {
    private struct VersionOnly: Decodable {
        var schemaVersion: Int
    }

    static func append<Line: Encodable>(_ line: Line, to url: URL) throws(SuggestionStoreError) {
        do {
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            if !FileManager.default.fileExists(atPath: url.path) {
                FileManager.default.createFile(atPath: url.path, contents: nil)
            }
            var data = try compactEncoder.encode(line)
            data.append(0x0A)
            let handle = try FileHandle(forUpdating: url)
            defer { try? handle.close() }
            let end = try handle.seekToEnd()
            if end > 0 {
                // A last line without its newline was cut short: drop it before appending.
                let existing = try Data(contentsOf: url)
                if existing.last != 0x0A {
                    let keep = existing.lastIndex(of: 0x0A).map { UInt64($0 + 1) } ?? 0
                    try handle.truncate(atOffset: keep)
                    try handle.seek(toOffset: keep)
                }
            }
            try handle.write(contentsOf: data)
            try handle.synchronize()
        } catch let error as SuggestionStoreError {
            throw error
        } catch {
            throw .unwritable(path: url.path, reason: error.localizedDescription)
        }
    }

    /// Every complete line of `url` decoded, oldest first; none when the file does not exist. A last line without
    /// its newline is skipped; a line of a newer version is refused.
    static func read<Line: Decodable>(_ type: Line.Type, from url: URL, currentVersion: Int = 1)
        throws(SuggestionStoreError) -> [Line]
    {
        guard FileManager.default.fileExists(atPath: url.path) else { return [] }
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch {
            throw .unreadable(path: url.path, reason: error.localizedDescription)
        }
        var lines = data.split(separator: 0x0A, omittingEmptySubsequences: true)
        if data.last != 0x0A, !lines.isEmpty { lines.removeLast() }
        var result: [Line] = []
        for (index, line) in lines.enumerated() {
            let bytes = Data(line)
            if let version = try? JSONDecoder().decode(VersionOnly.self, from: bytes).schemaVersion,
                version > currentVersion
            {
                throw .newerVersion(path: url.path, version: version)
            }
            do {
                result.append(try ContractCoding.decoder.decode(Line.self, from: bytes))
            } catch {
                throw .unreadable(path: url.path, reason: "line \(index + 1): \(error.localizedDescription)")
            }
        }
        return result
    }

    static let compactEncoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = ContractCoding.encoder.dateEncodingStrategy
        return encoder
    }()
}
