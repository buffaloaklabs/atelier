import AtelierCore
import Foundation

/// Why a room's own plan cannot be read for its built-ins.
public enum BuiltInsFinderError: Error, Sendable, Equatable, CustomStringConvertible {
    case notFromMagicPlan(slug: String)
    /// `importID` is empty when no record says which plan it was.
    case planMissing(importID: String)
    case planUnreadable(importID: String)
    case update(RoomUpdateError)

    public var description: String {
        switch self {
        case .notFromMagicPlan: "This room did not come from a MagicPlan plan."
        case .planMissing: "The plan this room came from is not in the house's imports folder."
        case .planUnreadable: "The plan this room came from cannot be read."
        case .update(let error): error.description
        }
    }
}

/// Finds the built-ins of a house room in the plan it came from, for a room added before Drawing Room read them
/// (decision 1376): a room update from the room's own plan that offers what is not in the room yet and removes nothing.
public enum BuiltInsFinder {
    /// The newest MagicPlan record that added or updated `slug`, and the room's index in it; `nil` for a capture or a
    /// hand-authored room.
    public static func source(of slug: String, house: House) -> (record: ImportRecord, foundIndex: Int)? {
        source(of: slug, records: ImportLibrary(house: house).records().records)
    }

    /// The same among `records`, newest first.
    static func source(of slug: String, records: [ImportRecord]) -> (record: ImportRecord, foundIndex: Int)? {
        for record in records where record.kind == .magicPlan {
            if let index = record.rooms.firstIndex(where: { $0.status.slug == slug }) { return (record, index) }
        }
        return nil
    }

    /// Why the room `slug` has no stored plan to read, `nil` when it has one; the plan itself is not read.
    public static func problem(forRoom slug: String, house: House) -> BuiltInsFinderError? {
        let source = (try? house.store(forRoom: slug).room())?.provenance.source
        return problem(
            forRoom: slug, isMagicPlan: source == .magicPlan, records: ImportLibrary(house: house).records().records,
            house: house)
    }

    /// The same for a room already read, among `records`, newest first.
    public static func problem(
        forRoom slug: String, isMagicPlan: Bool, records: [ImportRecord], house: House
    ) -> BuiltInsFinderError? {
        guard let record = source(of: slug, records: records)?.record else {
            return isMagicPlan ? .planMissing(importID: "") : .notFromMagicPlan(slug: slug)
        }
        let file = ImportLibrary(house: house).url.appending(path: record.id).appending(path: "plan.xml")
        return FileManager.default.fileExists(atPath: file.path) ? nil : .planMissing(importID: record.id)
    }

    /// The review of bringing the built-ins `choices` names into the room `slug` from its stored plan. Writes nothing;
    /// `RoomUpdater.apply` applies it.
    public static func review(
        forRoom slug: String, house: House, choices: RoomUpdateChoices = .defaults
    ) throws(BuiltInsFinderError) -> RoomUpdateReview {
        if let problem = problem(forRoom: slug, house: house) { throw problem }
        guard let (record, index) = source(of: slug, house: house) else { throw .notFromMagicPlan(slug: slug) }
        guard let data = ImportLibrary(house: house).planXML(of: record.id), (try? MagicPlanPlanFile(data: data)) != nil
        else { throw .planUnreadable(importID: record.id) }
        do throws(RoomUpdateError) {
            return try RoomUpdater.review(
                record: record, match: RoomUpdateMatch(foundIndex: index, slug: slug, how: .importRecord), house: house,
                choices: choices, planXML: data, rereading: true)
        } catch {
            throw .update(error)
        }
    }
}
