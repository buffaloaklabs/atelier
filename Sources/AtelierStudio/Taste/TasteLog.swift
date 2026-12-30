import AtelierCore
import Foundation

/// The files under `ATELIER_DATA_DIR/taste/` (decisions 1243 and 1244): `choices.jsonl`, one `TasteEvent` a line,
/// `ratings.json`, `thumbs.json` (decision 2121) and `learned.json`.
///
/// Every write holds an exclusive `flock` on `taste/.lock`, so the studio and the CLI never lose each other's. An event
/// is one appended line, flushed to disk; the other files are written whole through a flushed temporary file and a
/// rename. The owner alone can read what is written.
/// A missing file reads as empty, and reading creates nothing.
public struct TasteLog: TasteRecording {
    private let directory: URL

    /// The files in `directory`, which the first write creates.
    public init(directory: URL) {
        self.directory = directory
    }

    /// The owner's own files, in `ATELIER_DATA_DIR/taste/`. Two places name it: `StudioAppSupport`, for the app, and
    /// `TasteCommand`, for the CLI. No test does; `TasteGuardTests` keeps both rules.
    public static func live(environment: [String: String] = ProcessInfo.processInfo.environment) -> TasteLog {
        TasteLog(directory: DataDirectory.url(environment: environment).appending(path: "taste"))
    }

    private var choicesFile: URL { directory.appending(path: "choices.jsonl") }
    private var ratingsFile: URL { directory.appending(path: "ratings.json") }
    private var thumbsFile: URL { directory.appending(path: "thumbs.json") }
    private var learnedFile: URL { directory.appending(path: "learned.json") }
    private var lockFile: URL { directory.appending(path: ".lock") }

    // MARK: - The log

    public func append(_ event: TasteEvent) throws(TasteStoreError) {
        if let refusal = event.refusal { throw .unwritable(path: choicesFile.path, reason: refusal) }
        let line: Data
        do {
            line = try JSONLines.compactEncoder.encode(event) + Data([0x0A])
        } catch {
            throw .unwritable(path: choicesFile.path, reason: error.localizedDescription)
        }
        try writing { () throws(TasteStoreError) in try appendLocked(line) }
    }

    /// Writes `line` after the last complete line. A last line without its newline, which under the lock can only be one
    /// a crash cut short, is dropped first, so the new line never joins it. A write that fails is taken back.
    private func appendLocked(_ line: Data) throws(TasteStoreError) {
        func failure(_ code: Int32) -> TasteStoreError {
            .unwritable(path: choicesFile.path, reason: String(cString: strerror(code)))
        }
        // `O_NONBLOCK` so that a pipe in the file's place is refused below rather than waited on.
        let flags = O_RDWR | O_APPEND | O_CREAT | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK
        let descriptor = open(choicesFile.path, flags, 0o600)
        guard descriptor >= 0 else { throw failure(errno) }
        defer { close(descriptor) }
        var status = stat()
        guard fstat(descriptor, &status) == 0 else { throw failure(errno) }
        guard status.st_mode & S_IFMT == S_IFREG else {
            throw .unwritable(path: choicesFile.path, reason: "it is not a regular file")
        }
        var size = status.st_size
        if size > 0 {
            var last: UInt8 = 0
            guard pread(descriptor, &last, 1, size - 1) == 1 else { throw failure(errno) }
            if last != 0x0A {
                let end = (try contents(of: choicesFile) ?? Data()).lastIndex(of: 0x0A).map { off_t($0 + 1) } ?? 0
                guard ftruncate(descriptor, end) == 0 else { throw failure(errno) }
                size = end
            }
        }
        var written = 0
        repeat {
            written = line.withUnsafeBytes { write(descriptor, $0.baseAddress, $0.count) }
        } while written < 0 && errno == EINTR
        guard written == line.count else {
            let code = written < 0 ? errno : ENOSPC
            _ = ftruncate(descriptor, size)
            throw failure(code)
        }
        guard fsync(descriptor) == 0 else {
            // The line may not be on disk: take it back, so a caller that tries again does not record it twice.
            let code = errno
            _ = ftruncate(descriptor, size)
            throw failure(code)
        }
    }

    /// Every event that can be read, oldest first. A line that does not decode, that has a `type` this build does not
    /// know or that a newer build wrote is skipped and counted, and so is a last line without its newline.
    public func events() throws(TasteStoreError) -> TasteEventsRead {
        guard let data = try reading({ () throws(TasteStoreError) in try contents(of: choicesFile) }) else {
            return TasteEventsRead(events: [], skipped: 0)
        }
        var lines = data.split(separator: 0x0A, omittingEmptySubsequences: true)
        var read = TasteEventsRead(events: [], skipped: 0)
        if !lines.isEmpty, data.last != 0x0A {
            lines.removeLast()
            read.skipped = 1
        }
        for line in lines {
            if let event = try? ContractCoding.decoder.decode(TasteEvent.self, from: Data(line)),
                event.schemaVersion <= TasteEvent.currentSchemaVersion
            {
                read.events.append(event)
            } else {
                read.skipped += 1
            }
        }
        return read
    }

    // MARK: - The ratings

    public func ratings() throws(TasteStoreError) -> TasteRatings {
        try reading { () throws(TasteStoreError) in try ratingsLocked() }
    }

    public func setRating(_ entry: TasteRatings.Entry?, forKey key: String) throws(TasteStoreError) {
        if let refusal = entry.flatMap({ TasteRatings.Entry.refusal(ofStars: $0.stars) }) {
            throw .unwritable(path: ratingsFile.path, reason: refusal)
        }
        try writing { () throws(TasteStoreError) in
            var ratings = try ratingsLocked()
            guard ratings.ratings[key] != entry else { return }
            ratings.ratings[key] = entry
            try replace(ratingsFile, with: ratings)
        }
    }

    private func ratingsLocked() throws(TasteStoreError) -> TasteRatings {
        guard let data = try contents(of: ratingsFile) else { return TasteRatings() }
        try refuseNewer(data, than: TasteRatings.currentSchemaVersion, at: ratingsFile)
        do {
            return try ContractCoding.decoder.decode(TasteRatings.self, from: data)
        } catch {
            throw .unreadable(path: ratingsFile.path, reason: error.localizedDescription)
        }
    }

    // MARK: - The thumbs

    public func thumbs() throws(TasteStoreError) -> TasteThumbs {
        try reading { () throws(TasteStoreError) in try thumbsLocked() }
    }

    public func setThumb(_ entry: TasteThumbs.Entry?, forKey key: String) throws(TasteStoreError) {
        try writing { () throws(TasteStoreError) in
            var thumbs = try thumbsLocked()
            guard thumbs.thumbs[key] != entry else { return }
            thumbs.thumbs[key] = entry
            try replace(thumbsFile, with: thumbs)
        }
    }

    private func thumbsLocked() throws(TasteStoreError) -> TasteThumbs {
        guard let data = try contents(of: thumbsFile) else { return TasteThumbs() }
        try refuseNewer(data, than: TasteThumbs.currentSchemaVersion, at: thumbsFile)
        do {
            return try ContractCoding.decoder.decode(TasteThumbs.self, from: data)
        } catch {
            throw .unreadable(path: thumbsFile.path, reason: error.localizedDescription)
        }
    }

    // MARK: - A renamed house

    /// The ratings are written first, then the log, each whole, and neither when it holds nothing of the house. Every
    /// other byte of the log stays, the lines this build cannot read among them.
    public func renameHouse(from old: String, to new: String, rooms: Set<String>) throws(TasteStoreError) {
        guard old != new, !rooms.isEmpty else { return }
        try writing { () throws(TasteStoreError) in
            let before = try ratingsLocked()
            var ratings = before
            ratings.renameHouse(from: old, to: new, rooms: rooms)
            let given = try thumbsLocked()
            var thumbs = given
            thumbs.renameHouse(from: old, to: new)
            let choices = try contents(of: choicesFile)
            if ratings != before { try replace(ratingsFile, with: ratings) }
            if thumbs != given { try replace(thumbsFile, with: thumbs) }
            guard let data = choices else { return }
            let lines = data.split(separator: 0x0A, omittingEmptySubsequences: false).map { line in
                Self.renamed(Data(line), from: old, to: new, rooms: rooms)
            }
            let renamed = Data(lines.joined(separator: [0x0A]))
            if renamed != data { try replace(choicesFile, withData: renamed) }
        }
    }

    private struct PlaceOnly: Decodable {
        var house: String
        var room: String
    }

    /// `line` with its house key `old` replaced, when it is of one of `rooms`; any other line as it is. A key is hex
    /// digits, and a quote inside a note is escaped, so the pair is found in the line's bytes only as the field itself.
    private static func renamed(_ line: Data, from old: String, to new: String, rooms: Set<String>) -> Data {
        guard let field = line.range(of: Data(#""house":"\#(old)""#.utf8)),
            let place = try? JSONDecoder().decode(PlaceOnly.self, from: line), place.house == old,
            rooms.contains(place.room)
        else { return line }
        var line = line
        line.replaceSubrange(field, with: Data(#""house":"\#(new)""#.utf8))
        return line
    }

    // MARK: - The learned targets

    public func learned() throws(TasteStoreError) -> LearnedTargets {
        try reading { () throws(TasteStoreError) in try learnedLocked() ?? LearnedTargets() }
    }

    /// Writes `targets` whole, validated first. A file that a newer build wrote or that cannot be read is left as it is
    /// and the error thrown, since it may hold other targets the owner accepted. The way out is to fix the file by hand
    /// or to delete it with `deleteHistory(includingLearned: true, at:)`.
    public func writeLearned(_ targets: LearnedTargets) throws(TasteStoreError) {
        do throws(ValidationError) {
            _ = try targets.validated()
        } catch {
            throw .unwritable(path: learnedFile.path, reason: error.description)
        }
        try writing { () throws(TasteStoreError) in
            _ = try learnedLocked()
            try replace(learnedFile, with: targets)
        }
    }

    /// The learned targets, `nil` with no file.
    private func learnedLocked() throws(TasteStoreError) -> LearnedTargets? {
        guard let data = try contents(of: learnedFile) else { return nil }
        try refuseNewer(data, than: LearnedTargets.currentSchemaVersion, at: learnedFile)
        do throws(ValidationError) {
            return try LearnedTargets.parse(data)
        } catch {
            throw .unreadable(path: learnedFile.path, reason: error.description)
        }
    }

    // MARK: - Deleting

    /// The log and the ratings are deleted even when `learned.json` cannot be read or written, and the error is thrown
    /// afterward. With `includingLearned` that file is deleted without being read, and written anew holding only `date`.
    public func deleteHistory(includingLearned: Bool, at date: Date) throws(TasteStoreError) {
        try writing { () throws(TasteStoreError) in
            try remove(choicesFile)
            try remove(ratingsFile)
            try remove(thumbsFile)
            if includingLearned { try remove(learnedFile) }
            let learned = try learnedLocked() ?? LearnedTargets()
            try replace(learnedFile, with: learned.afterDeletingHistory(at: date))
        }
    }

    // MARK: - Files and the lock

    /// Runs `body` holding the exclusive lock, creating the directory when it is missing. Not re-entrant.
    private func writing<Value>(_ body: () throws(TasteStoreError) -> Value) throws(TasteStoreError) -> Value {
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        } catch {
            throw .unwritable(path: directory.path, reason: error.localizedDescription)
        }
        let descriptor = open(lockFile.path, O_RDWR | O_CREAT | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard descriptor >= 0 else {
            throw .unwritable(path: lockFile.path, reason: String(cString: strerror(errno)))
        }
        defer { close(descriptor) }
        while flock(descriptor, LOCK_EX) != 0 {
            let code = errno
            guard code == EINTR else {
                throw .unwritable(path: lockFile.path, reason: String(cString: strerror(code)))
            }
        }
        defer { flock(descriptor, LOCK_UN) }
        return try body()
    }

    /// Runs `body` holding the shared lock, so it never sees half of another process's line. With no lock file nothing
    /// has been written through this store, and `body` runs without one.
    private func reading<Value>(_ body: () throws(TasteStoreError) -> Value) throws(TasteStoreError) -> Value {
        let descriptor = open(lockFile.path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
        guard descriptor >= 0 else {
            let code = errno
            if code == ENOENT { return try body() }
            throw .unreadable(path: lockFile.path, reason: String(cString: strerror(code)))
        }
        defer { close(descriptor) }
        while flock(descriptor, LOCK_SH) != 0 {
            let code = errno
            guard code == EINTR else {
                throw .unreadable(path: lockFile.path, reason: String(cString: strerror(code)))
            }
        }
        defer { flock(descriptor, LOCK_UN) }
        return try body()
    }

    /// The bytes of `file`, `nil` when it does not exist. A symbolic link or anything but a regular file is refused.
    private func contents(of file: URL) throws(TasteStoreError) -> Data? {
        let descriptor = open(file.path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
        guard descriptor >= 0 else {
            let code = errno
            if code == ENOENT { return nil }
            throw .unreadable(path: file.path, reason: String(cString: strerror(code)))
        }
        defer { close(descriptor) }
        var status = stat()
        guard fstat(descriptor, &status) == 0, status.st_mode & S_IFMT == S_IFREG else {
            throw .unreadable(path: file.path, reason: "it is not a regular file")
        }
        do {
            return try FileHandle(fileDescriptor: descriptor, closeOnDealloc: false).readToEnd() ?? Data()
        } catch {
            throw .unreadable(path: file.path, reason: error.localizedDescription)
        }
    }

    private struct VersionOnly: Decodable {
        var schemaVersion: Int
    }

    /// The version is read before the rest, so a newer file of another shape is refused as newer, not as unreadable.
    private func refuseNewer(_ data: Data, than current: Int, at file: URL) throws(TasteStoreError) {
        let version = try? JSONDecoder().decode(VersionOnly.self, from: data).schemaVersion
        if let version, version > current { throw .newer(path: file.path) }
    }

    private func replace(_ file: URL, with value: some Encodable) throws(TasteStoreError) {
        let data: Data
        do {
            data = try ContractCoding.encoder.encode(value) + Data([0x0A])
        } catch {
            throw .unwritable(path: file.path, reason: error.localizedDescription)
        }
        try replace(file, withData: data)
    }

    /// Writes `data` whole over `file` as `ProjectStore` writes its files: to a hidden temporary file beside it, flushed,
    /// renamed over it, and the directory flushed so the rename survives a crash. Only the owner can read it, as the log.
    private func replace(_ file: URL, withData data: Data) throws(TasteStoreError) {
        func failure(_ code: Int32) -> TasteStoreError {
            .unwritable(path: file.path, reason: String(cString: strerror(code)))
        }
        let temporary = directory.appending(path: ".\(file.lastPathComponent).\(UUID().uuidString).tmp")
        let descriptor = open(temporary.path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard descriptor >= 0 else { throw failure(errno) }
        var problem: TasteStoreError?
        var written = 0
        while problem == nil, written < data.count {
            let count = data.withUnsafeBytes { write(descriptor, $0.baseAddress! + written, $0.count - written) }
            if count < 0, errno == EINTR { continue }
            if count > 0 { written += count } else { problem = failure(count < 0 ? errno : ENOSPC) }
        }
        if problem == nil, fsync(descriptor) != 0 { problem = failure(errno) }
        close(descriptor)
        if problem == nil, rename(temporary.path, file.path) != 0 { problem = failure(errno) }
        if let problem {
            unlink(temporary.path)
            throw problem
        }
        let folder = open(directory.path, O_RDONLY | O_CLOEXEC)
        if folder >= 0 {
            _ = fsync(folder)
            close(folder)
        }
    }

    private func remove(_ file: URL) throws(TasteStoreError) {
        guard unlink(file.path) != 0, errno != ENOENT else { return }
        throw .unwritable(path: file.path, reason: String(cString: strerror(errno)))
    }
}
