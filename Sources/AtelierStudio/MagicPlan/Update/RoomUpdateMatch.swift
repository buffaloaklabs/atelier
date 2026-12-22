import AtelierCore
import Foundation

/// A found room of a newer MagicPlan plan matched to the house room it updates (decision 1041).
public struct RoomUpdateMatch: Sendable, Equatable {
    /// How the match was made, which the review says: an automatic match is never a guess, and a chosen one is the
    /// owner's.
    public enum How: String, Sendable, Equatable, CaseIterable {
        /// The found room's MagicPlan uid is the house room's `sourceUID`.
        case sourceUID
        /// An earlier import added the house room from a found room of the same floor and name.
        case importRecord
        /// The owner chose the house room ("Update a Room…", or `--room`).
        case chosen
    }

    public var foundIndex: Int
    public var slug: String
    public var how: How

    public init(foundIndex: Int, slug: String, how: How) {
        self.foundIndex = foundIndex
        self.slug = slug
        self.how = how
    }
}

/// A house room an update may apply to: one imported from MagicPlan, with the floor its newest import names.
public struct UpdatableRoom: Sendable, Equatable {
    public var slug: String
    /// Validated.
    public var room: Room
    /// The floor of the newest import record that added or updated it, when one names a floor.
    public var floor: String?
    /// The found room's name in that record.
    public var foundName: String?

    public init(slug: String, room: Room, floor: String?, foundName: String?) {
        self.slug = slug
        self.room = room
        self.floor = floor
        self.foundName = foundName
    }
}

/// Matches a newer plan's found rooms to the house's MagicPlan rooms, in order, the first that applies (decision 1041):
/// the room's MagicPlan uid; else the import record that added the house room, when exactly one found room of the new
/// plan has its floor and name; else the owner's choice. Never a guess: a uid or record shared by two candidates
/// matches neither.
public enum RoomUpdateMatcher {
    /// The house's rooms imported from MagicPlan that read and validate, in house order, each with its newest import's
    /// floor and found room name. A room that came from a capture or by hand is never offered (the design's non-goal).
    public static func updatableRooms(house: House, records: [ImportRecord]) -> [UpdatableRoom] {
        guard let rooms = try? house.rooms() else { return [] }
        var origin: [String: (floor: String?, name: String)] = [:]
        for record in records.sorted(by: { ($0.importedAt, $0.id) > ($1.importedAt, $1.id) }) {
            for found in record.rooms {
                guard let slug = found.status.slug, origin[slug] == nil else { continue }
                origin[slug] = (found.floor, found.name)
            }
        }
        return rooms.compactMap { listed in
            guard listed.problem == nil, let store = try? house.store(forRoom: listed.slug),
                let room = try? store.room(), room.provenance.source == .magicPlan
            else { return nil }
            return UpdatableRoom(
                slug: listed.slug, room: room, floor: origin[listed.slug]?.floor, foundName: origin[listed.slug]?.name)
        }
    }

    /// The automatic matches of `record`'s found rooms not yet added or used, by uid, then by import record, each house
    /// room matched at most once. `records` are every import record of the house, `record` among them or not.
    public static func matches(record: ImportRecord, rooms: [UpdatableRoom], records: [ImportRecord])
        -> [RoomUpdateMatch]
    {
        guard record.kind == .magicPlan else { return [] }
        var matches: [RoomUpdateMatch] = []
        var claimed = Set<String>()
        let open = record.rooms.indices.filter { !record.rooms[$0].isAdded }
        // Rule 1: the room's MagicPlan uid, when no other found room of the plan has it too (decision 1055).
        let foundUIDs = Dictionary(grouping: record.rooms.compactMap(\.room.sourceUID), by: { $0 }).mapValues(\.count)
        for index in open {
            guard let uid = record.rooms[index].room.sourceUID, foundUIDs[uid] == 1 else { continue }
            let holders = rooms.filter { $0.room.sourceUID == uid }
            guard holders.count == 1, !claimed.contains(holders[0].slug) else { continue }
            claimed.insert(holders[0].slug)
            matches.append(RoomUpdateMatch(foundIndex: index, slug: holders[0].slug, how: .sourceUID))
        }
        // Rule 2: the floor and name of the newest import that added or updated the house room (decision 1055).
        let matchedIndices = Set(matches.map(\.foundIndex))
        for index in open where !matchedIndices.contains(index) {
            let found = record.rooms[index]
            let twins = record.rooms.filter { $0.floor == found.floor && $0.name == found.name }
            guard twins.count == 1 else { continue }
            let candidates = rooms.filter { candidate in
                candidate.floor == found.floor && candidate.foundName == found.name
                    && !claimed.contains(candidate.slug)
                    // A house room MagicPlan already names by another uid is another room.
                    && (candidate.room.sourceUID == nil || found.room.sourceUID == nil
                        || candidate.room.sourceUID == found.room.sourceUID)
            }
            guard candidates.count == 1 else { continue }
            claimed.insert(candidates[0].slug)
            matches.append(RoomUpdateMatch(foundIndex: index, slug: candidates[0].slug, how: .importRecord))
        }
        return matches.sorted { $0.foundIndex < $1.foundIndex }
    }

    /// The found rooms of `record` that are already a closet of one of `rooms`, by index, in the words to show in place of
    /// offering them as new rooms: "Closet of Made-up Hall" (decision 1324). A closet is known by its MagicPlan uid,
    /// which no other found room of the plan may share. One that is also a room of its own in the house is still matched
    /// by `matches`.
    public static func attachedClosets(record: ImportRecord, rooms: [UpdatableRoom]) -> [Int: String] {
        guard record.kind == .magicPlan else { return [:] }
        let foundUIDs = Dictionary(grouping: record.rooms.compactMap(\.room.sourceUID), by: { $0 }).mapValues(\.count)
        var marks: [Int: String] = [:]
        for index in record.rooms.indices where !record.rooms[index].isAdded {
            guard let uid = record.rooms[index].room.sourceUID, foundUIDs[uid] == 1 else { continue }
            let parents = rooms.filter { $0.room.closets?.contains { $0.sourceUID == uid } == true }
            guard !parents.isEmpty else { continue }
            marks[index] = ClosetText.closetOf(RoomUpdateText.list(parents.map(\.room.name)))
        }
        return marks
    }

    /// The house rooms the owner may choose for `found` (rule 3): MagicPlan rooms whose newest import names the found
    /// room's floor; every MagicPlan room when the found room has no floor or none names it.
    public static func candidates(for found: FoundRoom, rooms: [UpdatableRoom]) -> [UpdatableRoom] {
        let onFloor = rooms.filter { $0.floor != nil && $0.floor == found.floor }
        return onFloor.isEmpty ? rooms : onFloor
    }

    /// How many of `old`'s openings share a `sourceUID` with an opening of `new`, out of all of `old`'s openings: the
    /// check beside a match the review shows ("6 of 6 openings agree").
    public static func openingAgreement(old: Room, new: Room) -> (agree: Int, total: Int) {
        let uids = Set(new.openings.compactMap(\.sourceUID))
        return (old.openings.filter { $0.sourceUID.map(uids.contains) ?? false }.count, old.openings.count)
    }
}
