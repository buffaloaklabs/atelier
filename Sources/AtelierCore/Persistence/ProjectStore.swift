import Foundation

/// Reads and writes a project package (spec section 5): a directory `<Name>.atelier/` holding `project.json`,
/// `room.json`, `designs/<variant>.json`, `history.jsonl` (one applied edit per line) and `captures/`.
///
/// Every write goes to a temporary file in the same directory and is then renamed over the target, so a reader never
/// sees half a file. A file whose `schemaVersion` is newer than this code knows is refused, never guessed at.
public struct ProjectStore: Sendable {
    /// The package directory, such as `…/Living.atelier`.
    public let url: URL

    static let manifestFile = "project.json"
    static let roomFile = "room.json"
    static let historyFile = "history.jsonl"
    static let designsDirectory = "designs"
    static let capturesDirectory = "captures"
    static let firstVariant = "main"

    public init(url: URL) {
        self.url = url
    }

    /// Creates the package directory at `url` with the room, one empty variant named `main` (active), an empty
    /// history and an empty `captures/`. Fails if anything already exists at `url`.
    public static func create(at url: URL, name: String, room: Room) throws(ProjectStoreError) -> ProjectStore {
        guard !FileManager.default.fileExists(atPath: url.path) else { throw .alreadyExists(path: url.path) }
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

    public func manifest() throws(ProjectStoreError) -> ProjectManifest {
        try read(ProjectManifest.self, from: ProjectStore.manifestFile, supported: ProjectManifest.currentSchemaVersion)
    }

    public func room() throws(ProjectStoreError) -> Room {
        try read(Room.self, from: ProjectStore.roomFile, supported: Room.currentSchemaVersion)
    }

    /// The layout of the variant named `variant`.
    public func layout(variant: String) throws(ProjectStoreError) -> Layout {
        let info = try variantInfo(variant, in: manifest())
        return try read(Layout.self, from: info.file, supported: Layout.currentSchemaVersion)
    }

    /// Writes `layout` as the variant named `variant`, adding the variant when the project has none of that name.
    public func save(layout: Layout, variant: String) throws(ProjectStoreError) {
        var manifest = try manifest()
        let info: VariantInfo
        if let existing = manifest.variants.first(where: { $0.name == variant }) {
            info = existing
        } else {
            info = VariantInfo(name: variant, file: fileName(for: variant, in: manifest), createdAt: ProjectStore.now())
            manifest.variants.append(info)
        }
        try write(layout, to: info.file)
        manifest.modifiedAt = ProjectStore.now()
        try write(manifest, to: ProjectStore.manifestFile)
    }

    /// Adds a variant named `name`, starting as a copy of the variant named `copying`, or empty when that is `nil`.
    @discardableResult
    public func addVariant(named name: String, copying source: String?) throws(ProjectStoreError) -> VariantInfo {
        var manifest = try manifest()
        guard !manifest.variants.contains(where: { $0.name == name }) else { throw .variantExists(name: name) }
        var layout: Layout
        if let source {
            layout = try self.layout(variant: source)
        } else {
            let roomID = try room().id
            layout = Layout(
                id: "", roomID: roomID, name: name, items: [], zones: [],
                provenance: LayoutProvenance(path: .handAuthored, createdAt: ProjectStore.now()))
        }
        let file = fileName(for: name, in: manifest)
        layout.id = "\(layout.roomID)-\(URL(fileURLWithPath: file).deletingPathExtension().lastPathComponent)"
        layout.name = name
        let info = VariantInfo(name: name, file: file, createdAt: ProjectStore.now())
        try write(layout, to: file)
        manifest.variants.append(info)
        manifest.modifiedAt = ProjectStore.now()
        try write(manifest, to: ProjectStore.manifestFile)
        return info
    }

    public func setActiveVariant(_ name: String) throws(ProjectStoreError) {
        var manifest = try manifest()
        _ = try variantInfo(name, in: manifest)
        manifest.activeVariant = name
        manifest.modifiedAt = ProjectStore.now()
        try write(manifest, to: ProjectStore.manifestFile)
    }

    /// Adds `entry` as the last line of `history.jsonl`.
    public func append(_ entry: HistoryEntry) throws(ProjectStoreError) {
        let existing = try contents(of: ProjectStore.historyFile)
        let line: Data
        do {
            line = try ProjectStore.lineEncoder.encode(entry)
        } catch {
            throw .unwritable(path: path(ProjectStore.historyFile), reason: String(describing: error))
        }
        var data = existing
        if let last = data.last, last != UInt8(ascii: "\n") { data.append(UInt8(ascii: "\n")) }
        data.append(line)
        data.append(UInt8(ascii: "\n"))
        try writeAtomically(data, to: ProjectStore.historyFile)
    }

    /// Every entry of `history.jsonl`, oldest first.
    public func history() throws(ProjectStoreError) -> [HistoryEntry] {
        let data = try contents(of: ProjectStore.historyFile)
        var entries: [HistoryEntry] = []
        for (index, line) in data.split(separator: UInt8(ascii: "\n")).enumerated() {
            do {
                entries.append(try ContractCoding.decoder.decode(HistoryEntry.self, from: Data(line)))
            } catch {
                throw .unreadable(
                    file: "\(ProjectStore.historyFile) line \(index + 1)", reason: String(describing: error))
            }
        }
        return entries
    }

    // MARK: File names

    /// A file under `designs/` for a new variant: the name lowercased, with every run of other characters turned into
    /// one hyphen (`Cozy / v2` → `cozy-v2.json`), numbered when another variant already uses it.
    func fileName(for name: String, in manifest: ProjectManifest) -> String {
        var slug = ""
        for character in name.lowercased() {
            if character.isASCII && (character.isLetter || character.isNumber) {
                slug.append(character)
            } else if !slug.isEmpty && !slug.hasSuffix("-") {
                slug.append("-")
            }
        }
        while slug.hasSuffix("-") { slug.removeLast() }
        if slug.isEmpty { slug = "variant" }
        let taken = Set(manifest.variants.map { $0.file.lowercased() })
        var candidate = "\(ProjectStore.designsDirectory)/\(slug).json"
        var number = 2
        while taken.contains(candidate) || FileManager.default.fileExists(atPath: path(candidate)) {
            candidate = "\(ProjectStore.designsDirectory)/\(slug)-\(number).json"
            number += 1
        }
        return candidate
    }

    // MARK: Reading and writing

    private func variantInfo(_ name: String, in manifest: ProjectManifest) throws(ProjectStoreError) -> VariantInfo {
        guard let info = manifest.variants.first(where: { $0.name == name }) else { throw .unknownVariant(name: name) }
        return info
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
        let data = try contents(of: file)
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

    /// Writes `data` to a hidden temporary file beside `file`, then renames it over `file`.
    private func writeAtomically(_ data: Data, to file: String) throws(ProjectStoreError) {
        let target = url.appendingPathComponent(file)
        let temporary = target.deletingLastPathComponent()
            .appendingPathComponent(".\(target.lastPathComponent).\(UUID().uuidString).tmp")
        do {
            try data.write(to: temporary)
        } catch {
            throw .unwritable(path: target.path, reason: error.localizedDescription)
        }
        guard rename(temporary.path, target.path) == 0 else {
            let reason = String(cString: strerror(errno))
            try? FileManager.default.removeItem(at: temporary)
            throw .unwritable(path: target.path, reason: reason)
        }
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

public enum ProjectStoreError: Error, Sendable, Equatable, CustomStringConvertible {
    case alreadyExists(path: String)
    case missingFile(file: String, project: String)
    case unreadable(file: String, reason: String)
    case unwritable(path: String, reason: String)
    case newerSchemaVersion(file: String, found: Int, supported: Int)
    case unknownVariant(name: String)
    case variantExists(name: String)

    public var description: String {
        switch self {
        case .alreadyExists(let path):
            "Something already exists at \(path); a new project needs an empty spot."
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
        }
    }
}
