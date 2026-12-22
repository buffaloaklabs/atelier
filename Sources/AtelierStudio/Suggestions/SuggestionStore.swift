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

    /// The latest judgment of each product, by product ID. A line that cannot be read is skipped;
    /// `readJudgments()` counts them.
    public func judgments() throws(SuggestionStoreError) -> [String: SuggestionJudgmentLine] {
        try readJudgments().latest
    }

    /// The latest judgment of each product, one made with its photo kept over a later one made on its text alone under
    /// the same prompt (`SuggestionJudgmentLine.outweighs(_:)`, decision 1417), and how many complete lines were skipped because they were not a
    /// judgment: a line torn by two writers before appends were locked (decision 1350). A skipped product has no
    /// judgment, so the next pass judges it again. A line of a newer version is refused.
    public func readJudgments() throws(SuggestionStoreError)
        -> (latest: [String: SuggestionJudgmentLine], skippedLines: Int)
    {
        let reading = try JSONLines.reading(SuggestionJudgmentLine.self, from: judgmentsFile)
        var latest: [String: SuggestionJudgmentLine] = [:]
        for line in reading.lines {
            if let kept = latest[line.productID], kept.outweighs(line) { continue }
            latest[line.productID] = line
        }
        return (latest, reading.skippedLines)
    }

    private struct VersionOnly: Decodable {
        var schemaVersion: Int
    }
}

/// A file of JSON lines, each with a `schemaVersion`: appended a line at a time under the file's own lock, a line cut
/// short by a crash dropped before the next append and skipped when read, as is any other line that cannot be read
/// (decision 1350).
enum JSONLines {
    private struct VersionOnly: Decodable {
        var schemaVersion: Int
    }

    /// Appends `line` holding an exclusive `flock` on the file itself, so two processes appending at once (two
    /// sources' passes, the studio and the CLI) never overwrite each other or cut off each other's line (decision
    /// 1350). The file is opened with `O_APPEND`, and a last line without its newline, which under the lock can only
    /// be one a crash cut short, is dropped before the write. The lock is the file's own, not `suggestions/.lock`, so
    /// a caller may hold that one.
    static func append<Line: Encodable>(_ line: Line, to url: URL) throws(SuggestionStoreError) {
        var data: Data
        do {
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            data = try compactEncoder.encode(line)
        } catch {
            throw .unwritable(path: url.path, reason: error.localizedDescription)
        }
        data.append(0x0A)
        try withFileLock(url, create: true) { descriptor throws(SuggestionStoreError) in
            try appendLocked(data, descriptor: descriptor, url: url)
        }
    }

    /// Runs `body` holding an exclusive `flock` on `url` itself, opened for reading and appending, after making sure
    /// the descriptor locked is still the file at `url`: a rewrite through a rename (`removeJudgments(of:)`) may
    /// replace it while this waits, and a line appended to the replaced file would be lost. Returns `nil` without
    /// running `body` when `create` is false and there is no file.
    @discardableResult
    static func withFileLock<Value>(
        _ url: URL, create: Bool, _ body: (Int32) throws(SuggestionStoreError) -> Value
    ) throws(SuggestionStoreError) -> Value? {
        func failure(_ what: String, _ code: Int32) -> SuggestionStoreError {
            .unwritable(path: url.path, reason: "\(what): \(String(cString: strerror(code)))")
        }
        while true {
            let flags = O_RDWR | O_APPEND | O_NOFOLLOW | O_CLOEXEC | (create ? O_CREAT : 0)
            let descriptor = open(url.path, flags, 0o644)
            guard descriptor >= 0 else {
                let code = errno
                if code == ENOENT, !create { return nil }
                throw failure("could not open it", code)
            }
            defer { close(descriptor) }
            while flock(descriptor, LOCK_EX) != 0 {
                let code = errno
                guard code == EINTR else { throw failure("could not lock it", code) }
            }
            defer { flock(descriptor, LOCK_UN) }
            var locked = stat()
            var named = stat()
            guard fstat(descriptor, &locked) == 0 else { throw failure("could not read it", errno) }
            if lstat(url.path, &named) != 0 {
                let code = errno
                guard code == ENOENT else { throw failure("could not read it", code) }
                continue
            }
            guard locked.st_dev == named.st_dev, locked.st_ino == named.st_ino else { continue }
            return try body(descriptor)
        }
    }

    private static func appendLocked(_ data: Data, descriptor: Int32, url: URL) throws(SuggestionStoreError) {
        func failure(_ what: String, _ code: Int32) -> SuggestionStoreError {
            .unwritable(path: url.path, reason: "\(what): \(String(cString: strerror(code)))")
        }
        var status = stat()
        guard fstat(descriptor, &status) == 0 else { throw failure("could not read its size", errno) }
        if status.st_size > 0 {
            let existing: Data
            do { existing = try Data(contentsOf: url) } catch {
                throw .unwritable(path: url.path, reason: error.localizedDescription)
            }
            if existing.last != 0x0A {
                // A last line without its newline was cut short: drop it before appending.
                let keep = existing.lastIndex(of: 0x0A).map { off_t($0 + 1) } ?? 0
                guard ftruncate(descriptor, keep) == 0 else { throw failure("could not drop a cut-short line", errno) }
            }
        }
        var written = 0
        while written < data.count {
            let count = data.withUnsafeBytes { write(descriptor, $0.baseAddress! + written, $0.count - written) }
            if count < 0 {
                let code = errno
                if code == EINTR { continue }
                throw failure("could not write", code)
            }
            written += count
        }
        guard fsync(descriptor) == 0 else { throw failure("could not flush", errno) }
    }

    /// Every complete line of `url` decoded, oldest first; none when the file does not exist. A last line without
    /// its newline is skipped; so is a complete line that is not valid JSON or does not decode (decision 1350); a line
    /// of a newer version is refused.
    static func read<Line: Decodable>(_ type: Line.Type, from url: URL, currentVersion: Int = 1)
        throws(SuggestionStoreError) -> [Line]
    {
        try reading(type, from: url, currentVersion: currentVersion).lines
    }

    /// `read`'s lines, and how many complete lines it skipped because they could not be read. A last line without
    /// its newline, an append still being written or one a crash cut short, is not counted.
    static func reading<Line: Decodable>(_ type: Line.Type, from url: URL, currentVersion: Int = 1)
        throws(SuggestionStoreError) -> (lines: [Line], skippedLines: Int)
    {
        guard FileManager.default.fileExists(atPath: url.path) else { return ([], 0) }
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch {
            throw .unreadable(path: url.path, reason: error.localizedDescription)
        }
        var lines = data.split(separator: 0x0A, omittingEmptySubsequences: true)
        if data.last != 0x0A, !lines.isEmpty { lines.removeLast() }
        var result: [Line] = []
        var skipped = 0
        for line in lines {
            let bytes = Data(line)
            if let version = try? JSONDecoder().decode(VersionOnly.self, from: bytes).schemaVersion,
                version > currentVersion
            {
                throw .newerVersion(path: url.path, version: version)
            }
            if let decoded = try? ContractCoding.decoder.decode(Line.self, from: bytes) {
                result.append(decoded)
            } else {
                skipped += 1
            }
        }
        return (result, skipped)
    }

    static let compactEncoder: JSONEncoder = {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = ContractCoding.encoder.dateEncodingStrategy
        return encoder
    }()
}
