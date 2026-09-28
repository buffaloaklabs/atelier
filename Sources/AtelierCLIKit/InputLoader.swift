import AtelierCore
import Foundation

/// Loads the room and layout a command names: a fixture name, or a path to a JSON file.
///
/// An argument is a path when it ends in `.json` or contains a `/`; anything else is a fixture name. A layout named
/// by variant (`good`) is looked up among the fixture room's layouts, so it needs a fixture room.
struct InputLoader {
    /// Where fixture names are looked up; `nil` finds `Fixtures/` the usual way (`FixtureCatalog.init()`).
    var fixturesRoot: URL?

    func room(_ argument: String) throws(LoadError) -> Room {
        if InputLoader.isPath(argument) {
            let room: Room = try decode(argument)
            do {
                return try room.validated()
            } catch {
                throw LoadError("Room \(argument) is invalid, \(error)")
            }
        }
        let catalog = try catalog()
        do {
            return try catalog.room(argument)
        } catch {
            throw LoadError(error.description)
        }
    }

    func layout(_ argument: String, roomArgument: String, room: Room) throws(LoadError) -> Layout {
        if InputLoader.isPath(argument) {
            let layout: Layout = try decode(argument)
            do {
                return try layout.validated(in: room)
            } catch {
                throw LoadError("Layout \(argument) is invalid, \(error)")
            }
        }
        guard !InputLoader.isPath(roomArgument) else {
            throw LoadError("Layout '\(argument)' is not a file, and a variant name needs a fixture room.")
        }
        let catalog = try catalog()
        do {
            return try catalog.layout(room: roomArgument, variant: argument)
        } catch {
            throw LoadError(error.description)
        }
    }

    func catalog() throws(LoadError) -> FixtureCatalog {
        if let fixturesRoot { return FixtureCatalog(root: fixturesRoot) }
        do {
            return try FixtureCatalog()
        } catch {
            throw LoadError(error.description)
        }
    }

    static func isPath(_ argument: String) -> Bool {
        argument.hasSuffix(".json") || argument.contains("/")
    }

    private func decode<Value: Decodable>(_ path: String) throws(LoadError) -> Value {
        let url = URL(fileURLWithPath: path)
        guard let data = FileManager.default.contents(atPath: url.path) else {
            throw LoadError("No file at \(path).")
        }
        do {
            return try ContractCoding.decoder.decode(Value.self, from: data)
        } catch {
            throw LoadError("\(path) could not be decoded: \(error)")
        }
    }
}

/// A room or layout could not be found, read or validated. Commands exit with status 2.
struct LoadError: Error, CustomStringConvertible {
    var description: String

    init(_ description: String) {
        self.description = description
    }
}
