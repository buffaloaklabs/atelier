import Foundation

/// Finds the checked-in fixture rooms, layouts and design intents by name.
///
/// Rooms live at `<root>/rooms/<name>.room.json`, layouts at `<root>/layouts/<room>/<variant>.layout.json` and intents
/// at `<root>/intents/<name>.intent.json`, one per eval case and named as the case; the made-up piece catalog at
/// `<root>/pieces/catalog.json`.
public struct FixtureCatalog: Sendable {
    public let root: URL

    public init(root: URL) {
        self.root = root
    }

    /// A catalog rooted at `ATELIER_FIXTURES_DIR`, or else at the first `Fixtures/` directory found by walking up from
    /// the current directory.
    public init() throws(FixtureCatalogError) {
        guard let root = FixtureCatalog.locateRoot() else { throw .rootNotFound }
        self.init(root: root)
    }

    /// `ATELIER_FIXTURES_DIR` when set, else the first `Fixtures/` directory in `start` or one of its ancestors.
    public static func locateRoot(
        environment: [String: String] = ProcessInfo.processInfo.environment,
        startingAt start: URL = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
    ) -> URL? {
        if let override = environment["ATELIER_FIXTURES_DIR"], !override.isEmpty {
            return URL(fileURLWithPath: override)
        }
        var directory = URL(fileURLWithPath: start.standardizedFileURL.path)
        while true {
            let candidate = directory.appendingPathComponent("Fixtures")
            var isDirectory: ObjCBool = false
            if FileManager.default.fileExists(atPath: candidate.path, isDirectory: &isDirectory), isDirectory.boolValue
            {
                return candidate
            }
            // At the root a directory URL's parent is `/..`, so compare standardized paths and stop at `/`.
            let parent = URL(fileURLWithPath: directory.deletingLastPathComponent().standardizedFileURL.path)
            if parent.path == directory.path || directory.path == "/" { return nil }
            directory = parent
        }
    }

    /// The names of every fixture room, sorted.
    public func rooms() -> [String] {
        names(in: root.appendingPathComponent("rooms"), suffix: ".room.json")
    }

    /// The variant names of every layout for `room`, sorted.
    public func layouts(forRoom room: String) -> [String] {
        names(in: root.appendingPathComponent("layouts").appendingPathComponent(room), suffix: ".layout.json")
    }

    public func roomURL(_ name: String) -> URL {
        root.appendingPathComponent("rooms").appendingPathComponent("\(name).room.json")
    }

    public func layoutURL(room: String, variant: String) -> URL {
        root.appendingPathComponent("layouts").appendingPathComponent(room)
            .appendingPathComponent("\(variant).layout.json")
    }

    /// The names of every fixture intent, sorted.
    public func intents() -> [String] {
        names(in: root.appendingPathComponent("intents"), suffix: ".intent.json")
    }

    public func intentURL(_ name: String) -> URL {
        root.appendingPathComponent("intents").appendingPathComponent("\(name).intent.json")
    }

    /// The named intent, decoded. It is not validated: that needs its room and kept items
    /// (`DesignIntent.validated(in:keptItems:)`).
    public func intent(_ name: String) throws(FixtureCatalogError) -> DesignIntent {
        try decode(DesignIntent.self, from: intentURL(name), fixture: "intents/\(name)")
    }

    /// The named room, decoded and validated.
    public func room(_ name: String) throws(FixtureCatalogError) -> Room {
        let room = try decode(Room.self, from: roomURL(name), fixture: name)
        do {
            return try room.validated()
        } catch {
            throw .invalid(fixture: name, error)
        }
    }

    /// The named layout, decoded and validated against its room.
    public func layout(room roomName: String, variant: String) throws(FixtureCatalogError) -> Layout {
        let room = try room(roomName)
        let fixture = "\(roomName)/\(variant)"
        let layout = try decode(Layout.self, from: layoutURL(room: roomName, variant: variant), fixture: fixture)
        do {
            return try layout.validated(in: room)
        } catch {
            throw .invalid(fixture: fixture, error)
        }
    }

    /// `<root>/pieces/catalog.json`: the made-up pieces (decision 305).
    public var piecesURL: URL {
        root.appendingPathComponent("pieces").appendingPathComponent("catalog.json")
    }

    /// The made-up piece catalog, decoded and validated.
    public func pieces() throws(FixtureCatalogError) -> PieceList {
        let list = try decode(PieceList.self, from: piecesURL, fixture: "pieces/catalog")
        do {
            return try list.validated()
        } catch {
            throw .invalid(fixture: "pieces/catalog", error)
        }
    }

    private func decode<Value: Decodable>(
        _ type: Value.Type,
        from url: URL,
        fixture: String
    ) throws(FixtureCatalogError) -> Value {
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw .notFound(fixture: fixture, path: url.path)
        }
        do {
            return try ContractCoding.decoder.decode(type, from: Data(contentsOf: url))
        } catch {
            throw .unreadable(fixture: fixture, reason: String(describing: error))
        }
    }

    private func names(in directory: URL, suffix: String) -> [String] {
        let files = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
        return files.filter { $0.hasSuffix(suffix) }.map { String($0.dropLast(suffix.count)) }.sorted()
    }
}

public enum FixtureCatalogError: Error, Sendable, Equatable, CustomStringConvertible {
    case rootNotFound
    case notFound(fixture: String, path: String)
    case unreadable(fixture: String, reason: String)
    case invalid(fixture: String, ValidationError)

    public var description: String {
        switch self {
        case .rootNotFound:
            "No fixtures directory: set ATELIER_FIXTURES_DIR or run from inside the repo."
        case .notFound(let fixture, let path):
            "No fixture named '\(fixture)' (looked for \(path))."
        case .unreadable(let fixture, let reason):
            "Fixture '\(fixture)' could not be decoded: \(reason)"
        case .invalid(let fixture, let error):
            "Fixture '\(fixture)' is invalid, \(error)"
        }
    }
}
