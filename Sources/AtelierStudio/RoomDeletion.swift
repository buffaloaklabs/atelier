import AtelierCore
import Foundation

/// Moves a file or folder to the Trash, so a deleted room or layout can be got back from Finder (decisions 720 and 2093). The studio sets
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
        // Numbered as the Trash numbers a second item of a name.
        var destination = folder.appending(path: url.lastPathComponent)
        var number = 1
        while (try? destination.checkResourceIsReachable()) == true {
            number += 1
            let name = "\(url.deletingPathExtension().lastPathComponent) \(number)"
            destination = folder.appending(path: name).appendingPathExtension(url.pathExtension)
        }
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

extension House {
    /// The rooms a person may add back (decision 726): each `<slug>.atelier` package in the house folder, a real
    /// folder whose slug is valid, that `house.json` does not list and that holds a valid room, as Finder's Put Back
    /// leaves a deleted room. In order by slug; `[]` when the house cannot be read.
    public func unlistedRooms() -> [HouseRoom] {
        guard let listed = try? Set(manifest().rooms),
            let names = try? FileManager.default.contentsOfDirectory(atPath: url.path)
        else { return [] }
        return names.sorted().compactMap { name -> HouseRoom? in
            guard name.hasSuffix(".\(House.packageExtension)") else { return nil }
            let slug = String(name.dropLast(House.packageExtension.count + 1))
            guard HouseManifest.isValidSlug(slug), !listed.contains(slug) else { return nil }
            let package = packageURL(slug)
            guard
                let type = try? FileManager.default.attributesOfItem(atPath: package.path)[.type] as? FileAttributeType,
                type == .typeDirectory
            else { return nil }
            let store = ProjectStore(url: package, coordinator: coordinator)
            guard let manifest = try? store.manifest(), (try? store.room()) != nil else { return nil }
            return HouseRoom(slug: slug, name: manifest.name, url: package, problem: nil)
        }
    }

    /// Lists the unlisted room `slug` again, at the end of `house.json` (decision 726): under the lock, and only while
    /// `unlistedRooms()` still offers it; otherwise `unknownRoom`.
    @discardableResult
    public func addBack(_ slug: String) throws(HouseError) -> HouseRoom {
        try withManifestLock { () throws(HouseError) -> HouseRoom in
            guard let room = unlistedRooms().first(where: { $0.slug == slug }) else { throw .unknownRoom(slug: slug) }
            var manifest = try manifest()
            manifest.rooms.append(slug)
            try write(manifest)
            return room
        }
    }
}

extension ImportLibrary {
    /// Marks every found room added as the house room `slug` pending again, after that room was deleted, so IMPORTS
    /// offers it again (decision 725), and drops every closet attachment to it, which went with the room (decision
    /// 1322). Returns how many were marked.
    @discardableResult
    public func release(_ slug: String) throws(ImportLibraryError) -> Int {
        var count = 0
        for var record in records().records {
            var changed = false
            for index in record.rooms.indices where record.rooms[index].status.slug == slug {
                record.rooms[index].status = .pending
                // Back to the importer's own ID space, beside its own room (decision 1080).
                record.rooms[index].houseUnconfirmed = nil
                record.rooms[index].houseProposals = nil
                changed = true
                count += 1
            }
            for index in record.rooms.indices
            where record.rooms[index].dropAttachments(where: { $0.slug == slug }) { changed = true }
            if changed { try save(record) }
        }
        return count
    }
}

/// The words of Delete Room…'s confirmation (decision 722).
public enum RoomDeletionText {
    /// "Delete the room “Living room”?"
    public static func question(roomName: String) -> String {
        "Delete the room “\(roomName)”?"
    }

    /// How many layouts the room holds, that it moves to the Trash with them, and how to get it back: Put Back, then
    /// Add Back in the sidebar, and, when an import added it, the import (decision 727). `layoutCount` is `nil` when
    /// the room's files cannot be read.
    public static func message(layoutCount: Int?, fromImport: Bool = false) -> String {
        let holds: String
        switch layoutCount {
        case nil: holds = "Its files can't be read, so its layouts can't be counted."
        case 0: holds = "It holds no layouts."
        case 1: holds = "It holds 1 layout."
        case let count?: holds = "It holds \(count) layouts."
        }
        let back =
            fromImport
            ? " To get it back, put it back from the Trash and choose Add Back in the sidebar, or add it again from its"
                + " import."
            : " To get it back, put it back from the Trash and choose Add Back in the sidebar."
        return holds + " The room, with its layouts and history, moves to the Trash." + back
    }
}
