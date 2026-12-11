import Foundation

/// Moves a file or folder to the Trash, so a deleted room can be got back from Finder (decision 720). The studio sets
/// `SystemTrash`; tests use `StandInTrash`, so no test touches the real Trash (`noTestTouchesTheRealTrash`).
public protocol Trashing: Sendable {
    /// Moves the item at `url` to the Trash and returns where it went, when the system says.
    func trash(_ url: URL) throws -> URL?
}

/// The macOS Trash, through `FileManager.trashItem`.
public struct SystemTrash: Trashing {
    public init() {}

    public func trash(_ url: URL) throws -> URL? {
        var resulting: NSURL?
        try FileManager.default.trashItem(at: url, resultingItemURL: &resulting)
        return resulting as URL?
    }
}

/// A Trash for tests: moves each item into `folder`, or refuses every one with `refusal`.
public struct StandInTrash: Trashing {
    public let folder: URL
    public let refusal: String?

    public init(folder: URL, refusal: String? = nil) {
        self.folder = folder
        self.refusal = refusal
    }

    public struct Refused: Error, LocalizedError {
        public var errorDescription: String?
    }

    public func trash(_ url: URL) throws -> URL? {
        if let refusal { throw Refused(errorDescription: refusal) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let destination = folder.appending(path: url.lastPathComponent)
        try FileManager.default.moveItem(at: url, to: destination)
        return destination
    }
}

extension House {
    /// Takes the room `slug` out of the house (decisions 720 and 721): under `<house>/.lock`, `house.json` is written
    /// without it, and then its `<slug>.atelier` package goes to the Trash through `trash`; nothing is deleted
    /// outright. A package that is not there is only unlisted. When the manifest cannot be written the package stays
    /// where it is; when the move to the Trash fails, `house.json` is written back with the room where it stood, and
    /// `trashFailed` says the room is still in the house. Should that write fail too, `trashFailedUnlisted` names
    /// where the package still is. Returns where the package went, when the Trash says.
    @discardableResult
    public func removeRoom(_ slug: String, trash: any Trashing) throws(HouseError) -> URL? {
        try withManifestLock { () throws(HouseError) -> URL? in
            let original = try manifest()
            guard let index = original.rooms.firstIndex(of: slug) else { throw .unknownRoom(slug: slug) }
            var manifest = original
            manifest.rooms.remove(at: index)
            try write(manifest)
            let package = packageURL(slug)
            // Not followed: a link put there goes to the Trash as a link.
            guard (try? FileManager.default.attributesOfItem(atPath: package.path)) != nil else { return nil }
            do {
                return try trash.trash(package)
            } catch {
                let reason = error.localizedDescription
                do throws(HouseError) {
                    try write(original)
                } catch {
                    throw .trashFailedUnlisted(slug: slug, path: package.path, reason: reason)
                }
                throw .trashFailed(slug: slug, reason: reason)
            }
        }
    }
}

/// The words of Delete Room…'s confirmation (decision 722).
public enum RoomDeletionText {
    /// "Delete the room “Living room”?"
    public static func question(roomName: String) -> String {
        "Delete the room “\(roomName)”?"
    }

    /// How many layouts the room holds, that it moves to the Trash with them, and that Drawing Room cannot undo it.
    /// `layoutCount` is `nil` when the room's files cannot be read.
    public static func message(layoutCount: Int?) -> String {
        let holds: String
        switch layoutCount {
        case nil: holds = "Its files can't be read, so its layouts can't be counted."
        case 0: holds = "It holds no layouts."
        case 1: holds = "It holds 1 layout."
        case let count?: holds = "It holds \(count) layouts."
        }
        return holds
            + " The room, with its layouts and history, moves to the Trash. This can't be undone in Drawing Room."
    }
}
