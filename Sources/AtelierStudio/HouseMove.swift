import Foundation

/// Moving the house into another folder, such as one shared through iCloud Drive (decision 751): every file is copied
/// into a hidden folder beside the destination, compared byte for byte with its original, and only then renamed into
/// place, so a move that fails leaves no half house where the person asked for it. The old folder is left as it was,
/// for the person to delete once the new one has been opened.
public enum HouseMove {
    /// Copies `house` into `destination`, verifies the copy and returns the house opened there, with `house`'s
    /// coordinator. Refuses a destination
    /// that holds anything but `.DS_Store`, and one at or inside the house, changing nothing.
    public static func move(_ house: House, to destination: URL) throws(HouseMoveError) -> House {
        try move(house, to: destination) { try FileManager.default.moveItem(at: $0, to: $1) }
    }

    /// `move(_:to:)`, with `moveItem` moving each of the copy's items into a chosen folder that exists; for tests.
    static func move(
        _ house: House, to destination: URL, moveItem: (_ from: URL, _ to: URL) throws -> Void
    ) throws(HouseMoveError) -> House {
        do throws(HouseError) {
            try house.checkFolder()
        } catch {
            throw .copyFailed(path: destination.path, reason: error.description)
        }
        let manager = FileManager.default
        let source = house.url.standardizedFileURL.resolvingSymlinksInPath()
        let target = resolved(destination)
        guard !isInside(target, source) else { throw .insideHouse }
        var isDirectory: ObjCBool = false
        let exists = manager.fileExists(atPath: destination.path, isDirectory: &isDirectory)
        if exists {
            let entries = (try? manager.contentsOfDirectory(atPath: destination.path)) ?? [""]
            guard isDirectory.boolValue, entries.allSatisfy({ $0 == ".DS_Store" }) else {
                throw .destinationNotEmpty(path: destination.path)
            }
        }
        let parent = destination.deletingLastPathComponent()
        let staging = parent.appending(path: ".\(destination.lastPathComponent).moving-\(UUID().uuidString)")
        do {
            try manager.createDirectory(at: parent, withIntermediateDirectories: true)
            // The house's manifest lock is held while copying, so no room is added or renamed under the copy.
            try house.withManifestLock { () throws(HouseError) in
                do {
                    try manager.copyItem(at: house.url, to: staging)
                } catch {
                    throw .unwritable(path: staging.path, reason: error.localizedDescription)
                }
            }
        } catch {
            try? manager.removeItem(at: staging)
            throw .copyFailed(path: destination.path, reason: Self.reason(error))
        }
        if let different = firstDifference(from: house.url, to: staging) {
            try? manager.removeItem(at: staging)
            throw .verifyFailed(path: destination.appending(path: different).path)
        }
        var moved: [String] = []
        do {
            if exists {
                // The chosen folder is kept, so a share or tag on it stays: each item is moved into it, refused when
                // something of that name appeared there meanwhile. `house.json` goes last, so a folder left part way,
                // by a crash say, never opens as a house with rooms missing (decision 1568).
                // The house's `.DS_Store` stays behind: the folder may have its own, and Finder makes another.
                let names = try manager.contentsOfDirectory(atPath: staging.path).filter { $0 != ".DS_Store" }
                for name in names.filter({ $0 != House.manifestFile }) + names.filter({ $0 == House.manifestFile }) {
                    try moveItem(staging.appending(path: name), destination.appending(path: name))
                    moved.append(name)
                }
                try manager.removeItem(at: staging)
            } else {
                try manager.moveItem(at: staging, to: destination)
            }
        } catch {
            // What was moved in goes back out, so the folder is as empty as it was chosen and can be chosen again.
            for name in moved {
                let item = destination.appending(path: name)
                do {
                    try manager.moveItem(at: item, to: staging.appending(path: name))
                } catch {
                    try? manager.removeItem(at: item)
                }
            }
            try? manager.removeItem(at: staging)
            throw .copyFailed(path: destination.path, reason: error.localizedDescription)
        }
        do {
            return try House.open(at: destination, coordinator: house.coordinator)
        } catch {
            throw .verifyFailed(path: destination.path)
        }
    }

    /// `url` with its symbolic links resolved, as far as the part of it that exists.
    private static func resolved(_ url: URL) -> URL {
        var existing = url.standardizedFileURL
        var rest: [String] = []
        while !FileManager.default.fileExists(atPath: existing.path), existing.pathComponents.count > 1 {
            rest.insert(existing.lastPathComponent, at: 0)
            existing.deleteLastPathComponent()
        }
        return rest.reduce(existing.resolvingSymlinksInPath()) { $0.appending(path: $1) }
    }

    private static func isInside(_ url: URL, _ folder: URL) -> Bool {
        let inner = url.pathComponents
        let outer = folder.pathComponents
        return inner.count >= outer.count && Array(inner.prefix(outer.count)) == outer
    }

    /// The relative path of the first item under `original` whose copy under `copy` is missing or differs: a file's
    /// bytes, a link's destination, or a folder's being one. `nil` when the copy holds everything.
    private static func firstDifference(from original: URL, to copy: URL) -> String? {
        let manager = FileManager.default
        guard let paths = manager.subpaths(atPath: original.path) else { return "" }
        for path in paths.sorted() {
            let from = original.appending(path: path).path
            let to = copy.appending(path: path).path
            guard let attributes = try? manager.attributesOfItem(atPath: from),
                let copied = try? manager.attributesOfItem(atPath: to),
                attributes[.type] as? FileAttributeType == copied[.type] as? FileAttributeType
            else { return path }
            switch attributes[.type] as? FileAttributeType {
            case .typeRegular?:
                guard let bytes = manager.contents(atPath: from), bytes == manager.contents(atPath: to) else {
                    return path
                }
            case .typeSymbolicLink?:
                guard
                    (try? manager.destinationOfSymbolicLink(atPath: from))
                        == (try? manager.destinationOfSymbolicLink(atPath: to))
                else { return path }
            default: continue
            }
        }
        return nil
    }

    private static func reason(_ error: any Error) -> String {
        if let house = error as? HouseError { return house.description }
        return error.localizedDescription
    }
}

public enum HouseMoveError: Error, Sendable, Equatable, CustomStringConvertible {
    /// The chosen folder already holds something.
    case destinationNotEmpty(path: String)
    /// The chosen folder is the house's own folder or inside it.
    case insideHouse
    case copyFailed(path: String, reason: String)
    /// A file's copy did not match its original, or the copy did not open as a house.
    case verifyFailed(path: String)

    public var description: String {
        switch self {
        case .destinationNotEmpty(let path):
            "\(path) isn't empty. Choose an empty folder for the house."
        case .insideHouse:
            "The house can't move into its own folder. Choose a folder outside it."
        case .copyFailed(let path, let reason):
            "The house couldn't be copied to \(path): \(reason)"
        case .verifyFailed(let path):
            "The copy of the house at \(path) didn't match the original, so the house stayed where it was."
        }
    }
}
