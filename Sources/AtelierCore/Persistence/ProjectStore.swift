import Foundation

/// Reads and writes a project package (spec section 5): a directory `<Name>.atelier/` holding `project.json`,
/// `room.json`, `designs/<variant>.json`, `history.jsonl` (one applied edit per line) and `captures/`.
///
/// - Every file but the history is written to a temporary file in the same directory, flushed to disk, renamed over
///   the target, and the directory is flushed after, so a reader never sees half a file.
/// - A history entry is one `write` of one line to a descriptor opened for appending, so concurrent appends never
///   overwrite each other.
/// - A read-modify-write of the manifest (`save`, `addVariant`, `setActiveVariant`) holds an exclusive `flock` on
///   `<package>/.lock` for the duration of the operation, so concurrent writers in this or another process do not lose
///   each other's variants.
/// - A file whose `schemaVersion` is newer than this code knows is refused, never guessed at.
/// - A manifest may name only files `designs/<name>.json`, where `<name>` is 1 to 80 characters of `[a-z0-9-]`, and a
///   variant file that resolves outside `designs/` (through a symbolic link) is refused.
///
/// This does not make the package safe under a sync service. iCloud Drive and its kind can still produce conflict
/// copies of a file edited on two devices; this code neither detects nor resolves them.
public struct ProjectStore: Sendable {
    /// The package directory, such as `…/Living.atelier`.
    public let url: URL

    static let manifestFile = "project.json"
    static let roomFile = "room.json"
    static let historyFile = "history.jsonl"
    static let lockFile = ".lock"
    static let designsDirectory = "designs"
    static let capturesDirectory = "captures"
    static let firstVariant = "main"
    /// The longest variant file stem.
    static let maximumStemLength = 80

    public init(url: URL) {
        self.url = url
    }

    /// Creates the package directory at `url` with the room, one empty variant named `main` (active), an empty
    /// history and an empty `captures/`. The manifest is written last, so a package without one is an interrupted
    /// create, which this finishes; a package with one is refused.
    public static func create(at url: URL, name: String, room: Room) throws(ProjectStoreError) -> ProjectStore {
        var isDirectory: ObjCBool = false
        if FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) {
            let hasManifest = FileManager.default.fileExists(atPath: url.appendingPathComponent(manifestFile).path)
            guard isDirectory.boolValue, !hasManifest else { throw .alreadyExists(path: url.path) }
        }
        let store = ProjectStore(url: url)
        let now = ProjectStore.now()
        let file = "\(designsDirectory)/\(firstVariant).json"
        do {
            for directory in [designsDirectory, capturesDirectory] {
                try FileManager.default.createDirectory(
                    at: url.appendingPathComponent(directory), withIntermediateDirectories: true)
            }
        } catch {
            throw .unwritable(path: url.path, reason: error.localizedDescription)
        }
        let layout = Layout(
            id: "\(room.id)-\(firstVariant)", roomID: room.id, name: firstVariant, items: [], zones: [],
            provenance: LayoutProvenance(path: .handAuthored, createdAt: now))
        try store.write(room, to: roomFile)
        try store.write(layout, to: file)
        try store.writeAtomically(Data(), to: historyFile)
        try store.write(
            ProjectManifest(
                id: UUID().uuidString.lowercased(), name: name, createdAt: now, modifiedAt: now,
                activeVariant: firstVariant, variants: [VariantInfo(name: firstVariant, file: file, createdAt: now)]),
            to: manifestFile)
        return store
    }

    /// The manifest, with every variant's file checked to be a safe path under `designs/`.
    public func manifest() throws(ProjectStoreError) -> ProjectManifest {
        let manifest = try read(
            ProjectManifest.self, from: ProjectStore.manifestFile, supported: ProjectManifest.currentSchemaVersion)
        for variant in manifest.variants where !ProjectStore.isSafeVariantFile(variant.file) {
            throw .unsafeVariantFile(variant: variant.name, file: variant.file)
        }
        return manifest
    }

    /// The room, validated.
    public func room() throws(ProjectStoreError) -> Room {
        let room = try read(Room.self, from: ProjectStore.roomFile, supported: Room.currentSchemaVersion)
        do {
            return try room.validated()
        } catch {
            throw .invalid(file: ProjectStore.roomFile, reason: error.description)
        }
    }

    /// The layout of the variant named `variant`, validated against the room.
    public func layout(variant: String) throws(ProjectStoreError) -> Layout {
        let info = try variantInfo(variant, in: manifest())
        let file = try checkedFile(info)
        let layout = try read(Layout.self, from: file, supported: Layout.currentSchemaVersion)
        let room = try room()
        do {
            return try layout.validated(in: room)
        } catch {
            throw .invalid(file: file, reason: error.description)
        }
    }

    /// Writes `layout` as the variant named `variant`, adding the variant when the project has none of that name.
    /// Refuses a layout for another room.
    public func save(layout: Layout, variant: String) throws(ProjectStoreError) {
        let roomID = try room().id
        guard layout.roomID == roomID else { throw .wrongRoom(layoutRoom: layout.roomID, projectRoom: roomID) }
        try withManifestLock { () throws(ProjectStoreError) in
            var manifest = try manifest()
            let info: VariantInfo
            if let existing = manifest.variants.first(where: { $0.name == variant }) {
                info = existing
            } else {
                info = VariantInfo(
                    name: variant, file: fileName(for: variant, in: manifest), createdAt: ProjectStore.now())
                manifest.variants.append(info)
            }
            try write(layout, to: checkedFile(info))
            manifest.modifiedAt = ProjectStore.now()
            try write(manifest, to: ProjectStore.manifestFile)
        }
    }

    /// Adds a variant named `name`, starting as a copy of the variant named `copying`, or empty when that is `nil`.
    @discardableResult
    public func addVariant(named name: String, copying source: String?) throws(ProjectStoreError) -> VariantInfo {
        var layout: Layout
        if let source {
            layout = try self.layout(variant: source)
        } else {
            layout = Layout(
                id: "", roomID: try room().id, name: name, items: [], zones: [],
                provenance: LayoutProvenance(path: .handAuthored, createdAt: ProjectStore.now()))
        }
        return try withManifestLock { () throws(ProjectStoreError) -> VariantInfo in
            var manifest = try manifest()
            guard !manifest.variants.contains(where: { $0.name == name }) else { throw .variantExists(name: name) }
            let file = fileName(for: name, in: manifest)
            layout.id = "\(layout.roomID)-\(URL(fileURLWithPath: file).deletingPathExtension().lastPathComponent)"
            layout.name = name
            let info = VariantInfo(name: name, file: file, createdAt: ProjectStore.now())
            try write(layout, to: checkedFile(info))
            manifest.variants.append(info)
            manifest.modifiedAt = ProjectStore.now()
            try write(manifest, to: ProjectStore.manifestFile)
            return info
        }
    }

    public func setActiveVariant(_ name: String) throws(ProjectStoreError) {
        try withManifestLock { () throws(ProjectStoreError) in
            var manifest = try manifest()
            _ = try variantInfo(name, in: manifest)
            manifest.activeVariant = name
            manifest.modifiedAt = ProjectStore.now()
            try write(manifest, to: ProjectStore.manifestFile)
        }
    }

    /// Adds `entry` as the last line of `history.jsonl`, in one appending write.
    public func append(_ entry: HistoryEntry) throws(ProjectStoreError) {
        var line: Data
        do {
            line = try ProjectStore.lineEncoder.encode(entry)
        } catch {
            throw .unwritable(path: path(ProjectStore.historyFile), reason: String(describing: error))
        }
        line.append(UInt8(ascii: "\n"))
        let target = path(ProjectStore.historyFile)
        let descriptor = open(target, O_WRONLY | O_APPEND | O_CREAT, 0o644)
        guard descriptor >= 0 else { throw .unwritable(path: target, reason: String(cString: strerror(errno))) }
        defer { close(descriptor) }
        let written = line.withUnsafeBytes { posixWrite(descriptor, $0.baseAddress, $0.count) }
        guard written == line.count else {
            throw .unwritable(path: target, reason: written < 0 ? String(cString: strerror(errno)) : "short write")
        }
        guard fsync(descriptor) == 0 else {
            throw .unwritable(path: target, reason: String(cString: strerror(errno)))
        }
    }

    /// Every entry of `history.jsonl`, oldest first.
    public func history() throws(ProjectStoreError) -> [HistoryEntry] {
        let data = try contents(of: ProjectStore.historyFile)
        var entries: [HistoryEntry] = []
        for (index, line) in data.split(separator: UInt8(ascii: "\n")).enumerated() {
            let name = "\(ProjectStore.historyFile) line \(index + 1)"
            entries.append(
                try decode(
                    HistoryEntry.self, from: Data(line), file: name, supported: HistoryEntry.currentSchemaVersion))
        }
        return entries
    }

    // MARK: File names

    /// A file under `designs/` for a new variant: the name transliterated to Latin letters without diacritics where
    /// Foundation can, lowercased, with every run of other characters turned into one hyphen (`Cozy / v2` →
    /// `cozy-v2.json`), at most 80 characters, and numbered when another variant already uses it.
    func fileName(for name: String, in manifest: ProjectManifest) -> String {
        let latin = name.applyingTransform(.toLatin, reverse: false) ?? name
        let plain = latin.applyingTransform(.stripDiacritics, reverse: false) ?? latin
        var slug = ""
        for character in plain.lowercased() {
            if character.isASCII && (character.isLetter || character.isNumber) {
                slug.append(character)
            } else if !slug.isEmpty && !slug.hasSuffix("-") {
                slug.append("-")
            }
        }
        if slug.isEmpty { slug = "variant" }
        let taken = Set(manifest.variants.map { $0.file.lowercased() })
        var number = 1
        while true {
            let suffix = number == 1 ? "" : "-\(number)"
            var stem = String(slug.prefix(ProjectStore.maximumStemLength - suffix.count))
            while stem.hasSuffix("-") { stem.removeLast() }
            let candidate = "\(ProjectStore.designsDirectory)/\(stem)\(suffix).json"
            if !taken.contains(candidate) && !FileManager.default.fileExists(atPath: path(candidate)) {
                return candidate
            }
            number += 1
        }
    }

    /// Whether `file` is `designs/<stem>.json` with a stem of 1 to 80 characters of `[a-z0-9-]`.
    static func isSafeVariantFile(_ file: String) -> Bool {
        let prefix = "\(designsDirectory)/"
        let suffix = ".json"
        guard file.hasPrefix(prefix), file.hasSuffix(suffix) else { return false }
        let stem = file.dropFirst(prefix.count).dropLast(suffix.count)
        return (1...maximumStemLength).contains(stem.count)
            && stem.allSatisfy { $0.isASCII && ($0.isLowercase || $0.isNumber || $0 == "-") }
    }

    // MARK: Reading and writing

    private func variantInfo(_ name: String, in manifest: ProjectManifest) throws(ProjectStoreError) -> VariantInfo {
        guard let info = manifest.variants.first(where: { $0.name == name }) else { throw .unknownVariant(name: name) }
        return info
    }

    /// The variant's file, once it is known to be a safe path that does not resolve outside `designs/`.
    private func checkedFile(_ info: VariantInfo) throws(ProjectStoreError) -> String {
        guard ProjectStore.isSafeVariantFile(info.file) else {
            throw .unsafeVariantFile(variant: info.name, file: info.file)
        }
        let designs = url.appendingPathComponent(ProjectStore.designsDirectory).resolvingSymlinksInPath().path
        let resolved = url.appendingPathComponent(info.file).resolvingSymlinksInPath()
        guard resolved.deletingLastPathComponent().path == designs else {
            throw .unsafeVariantFile(variant: info.name, file: info.file)
        }
        return info.file
    }

    private func path(_ file: String) -> String {
        url.appendingPathComponent(file).path
    }

    private func contents(of file: String) throws(ProjectStoreError) -> Data {
        guard let data = FileManager.default.contents(atPath: path(file)) else {
            throw .missingFile(file: file, project: url.path)
        }
        return data
    }

    private func read<Value: Decodable>(
        _ type: Value.Type,
        from file: String,
        supported: Int
    ) throws(ProjectStoreError) -> Value {
        try decode(type, from: contents(of: file), file: file, supported: supported)
    }

    private func decode<Value: Decodable>(
        _ type: Value.Type,
        from data: Data,
        file: String,
        supported: Int
    ) throws(ProjectStoreError) -> Value {
        // Check the version before decoding the rest: a newer file may not decode at all.
        if let version = try? JSONDecoder().decode(VersionProbe.self, from: data).schemaVersion, version > supported {
            throw .newerSchemaVersion(file: file, found: version, supported: supported)
        }
        do {
            return try ContractCoding.decoder.decode(type, from: data)
        } catch {
            throw .unreadable(file: file, reason: String(describing: error))
        }
    }

    private func write<Value: Encodable>(_ value: Value, to file: String) throws(ProjectStoreError) {
        let data: Data
        do {
            data = try ContractCoding.encoder.encode(value)
        } catch {
            throw .unwritable(path: path(file), reason: String(describing: error))
        }
        try writeAtomically(data + Data("\n".utf8), to: file)
    }

    /// Writes `data` to a hidden temporary file beside `file`, flushes it, renames it over `file`, and flushes the
    /// directory so the rename survives a crash.
    private func writeAtomically(_ data: Data, to file: String) throws(ProjectStoreError) {
        let target = url.appendingPathComponent(file)
        let directory = target.deletingLastPathComponent()
        let temporary = directory.appendingPathComponent(".\(target.lastPathComponent).\(UUID().uuidString).tmp")
        func failure(_ reason: String? = nil) -> ProjectStoreError {
            .unwritable(path: target.path, reason: reason ?? String(cString: strerror(errno)))
        }
        let descriptor = open(temporary.path, O_WRONLY | O_CREAT | O_EXCL, 0o644)
        guard descriptor >= 0 else { throw failure() }
        let written = data.withUnsafeBytes { data.isEmpty ? 0 : posixWrite(descriptor, $0.baseAddress, $0.count) }
        let synced = fsync(descriptor) == 0
        close(descriptor)
        guard written == data.count, synced, rename(temporary.path, target.path) == 0 else {
            let error = failure(written == data.count ? nil : "short write")
            try? FileManager.default.removeItem(at: temporary)
            throw error
        }
        let directoryDescriptor = open(directory.path, O_RDONLY)
        if directoryDescriptor >= 0 {
            fsync(directoryDescriptor)
            close(directoryDescriptor)
        }
    }

    /// Runs `body` holding an exclusive `flock` on `<package>/.lock`.
    private func withManifestLock<Result>(
        _ body: () throws(ProjectStoreError) -> Result
    ) throws(ProjectStoreError) -> Result {
        let lockPath = path(ProjectStore.lockFile)
        let descriptor = open(lockPath, O_RDWR | O_CREAT, 0o644)
        guard descriptor >= 0 else { throw .unwritable(path: lockPath, reason: String(cString: strerror(errno))) }
        defer { close(descriptor) }
        guard flock(descriptor, LOCK_EX) == 0 else {
            throw .unwritable(path: lockPath, reason: String(cString: strerror(errno)))
        }
        defer { flock(descriptor, LOCK_UN) }
        return try body()
    }

    private struct VersionProbe: Decodable {
        var schemaVersion: Int
    }

    /// History lines: one compact JSON object each.
    private static var lineEncoder: JSONEncoder {
        let encoder = ContractCoding.encoder
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return encoder
    }

    /// Now, to the millisecond the files keep.
    static func now() -> Date {
        Date(timeIntervalSince1970: (Date().timeIntervalSince1970 * 1000).rounded() / 1000)
    }
}

/// POSIX `write(2)`, which `ProjectStore.write(_:to:)` would otherwise shadow.
private func posixWrite(_ descriptor: Int32, _ bytes: UnsafeRawPointer?, _ count: Int) -> Int {
    write(descriptor, bytes, count)
}

public enum ProjectStoreError: Error, Sendable, Equatable, CustomStringConvertible {
    case alreadyExists(path: String)
    case missingFile(file: String, project: String)
    case unreadable(file: String, reason: String)
    case unwritable(path: String, reason: String)
    case newerSchemaVersion(file: String, found: Int, supported: Int)
    case unknownVariant(name: String)
    case variantExists(name: String)
    /// A manifest names a variant file outside `designs/`, or one that is not a plain `<name>.json`.
    case unsafeVariantFile(variant: String, file: String)
    /// A file decodes but fails contract validation.
    case invalid(file: String, reason: String)
    case wrongRoom(layoutRoom: String, projectRoom: String)

    public var description: String {
        switch self {
        case .alreadyExists(let path):
            "A project already exists at \(path)."
        case .missingFile(let file, let project):
            "The project at \(project) has no \(file)."
        case .unreadable(let file, let reason):
            "\(file) could not be read: \(reason)"
        case .unwritable(let path, let reason):
            "\(path) could not be written: \(reason)"
        case .newerSchemaVersion(let file, let found, let supported):
            "\(file) has schema version \(found), newer than version \(supported) that this build reads; update Atelier."
        case .unknownVariant(let name):
            "The project has no variant named '\(name)'."
        case .variantExists(let name):
            "The project already has a variant named '\(name)'."
        case .unsafeVariantFile(let variant, let file):
            "Variant '\(variant)' names the file '\(file)', which is not a designs/<name>.json file inside the project."
        case .invalid(let file, let reason):
            "\(file) is invalid, \(reason)"
        case .wrongRoom(let layoutRoom, let projectRoom):
            "The layout is for room '\(layoutRoom)', but this project's room is '\(projectRoom)'."
        }
    }
}
