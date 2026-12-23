import AtelierCore

/// What the newer plan and the import records say of a room's closets (decision 1457).
struct ClosetReading: Sendable, Equatable {
    /// The found room's `adjoining`, in its own frame and by its own opening IDs.
    var proposals: [ClosetProposal]
    /// The uid of each found room of the plan; one two rooms hold is in `sharedUIDs` too.
    var uids: Set<String>
    var sharedUIDs: Set<String>
    /// Whether the found parent has a uid, without which no closet is called gone.
    var tellsGone: Bool
    /// MagicPlan's closet at the newest earlier import that had it, by uid, in the house room's frame. Its doors are by
    /// that import's IDs.
    var previous: [String: Closet]
    /// The uids of the closets an earlier import offered this room.
    var offered: Set<String>
    /// The uids that are rooms of their own in the house, to the room's name.
    var ownRooms: [String: String]
    /// The IDs of the room's closets an import record attaches to a found room, and so says whether the ceiling of each
    /// was measured.
    var attached: Set<String> = []

    /// Nothing known: every closet stays as it is, or goes with its door.
    static let none = ClosetReading(
        proposals: [], uids: [], sharedUIDs: [], tellsGone: false, previous: [:], offered: [], ownRooms: [:])
}

/// Closet ID → variant → the IDs of the items standing in it, sorted.
typealias ClosetContents = [String: [String: [String]]]

extension ClosetReading {
    /// What the found room `foundIndex` of `record` says of the closets of `old`, the house room `slug` before the update,
    /// with what `records`, the house's imports newest first, said earlier (decision 1463). Only MagicPlan records that
    /// added or updated the room count as earlier ones: a plan never applied asked the owner nothing.
    static func make(
        record: ImportRecord, foundIndex: Int, old: Room, slug: String, house: House, records: [ImportRecord]
    ) -> ClosetReading {
        let found = record.rooms[foundIndex]
        let held = uids(in: record)
        var reading = ClosetReading.none
        reading.proposals = found.adjoining ?? []
        reading.uids = Set(held.keys)
        reading.sharedUIDs = Set(held.filter { $0.value > 1 }.keys)
        reading.tellsGone = found.room.sourceUID != nil
        var seen = Set<String>()
        for earlier in records where earlier.id != record.id && earlier.kind == .magicPlan {
            // A record from before closets has none, and so offered none.
            guard let room = earlier.rooms.first(where: { $0.status.slug == slug }), let adjoining = room.adjoining
            else { continue }
            let counts = uids(in: earlier)
            // The house room keeps the frame of its first import, and each plan has its own.
            let correspondence = RoomCorrespondence.make(old: old, new: room.magicPlanRoom)
            for proposal in adjoining {
                guard let uid = proposal.closet.sourceUID, counts[uid] == 1 else { continue }
                // One MagicPlan did not call a closet had no box to leave unchecked.
                if proposal.recognized { reading.offered.insert(uid) }
                guard seen.insert(uid).inserted, correspondence.alignment != .none else { continue }
                var closet = proposal.closet
                closet.outline = closet.outline.map { MagicPlanImporter.round($0 + correspondence.shift) }
                reading.previous[uid] = closet
            }
        }
        reading.attached = records.closetsAttached(toRoom: slug)
        reading.ownRooms = ownRooms(of: Set(reading.proposals.compactMap(\.closet.sourceUID)), but: slug, in: house)
        return reading
    }

    /// Each uid of the record's rooms, with how many of them hold it.
    private static func uids(in record: ImportRecord) -> [String: Int] {
        Dictionary(grouping: record.rooms.compactMap(\.room.sourceUID), by: { $0 }).mapValues(\.count)
    }

    /// Those of `uids` that are rooms of their own in the house, other than `slug`, to the room's name.
    private static func ownRooms(of uids: Set<String>, but slug: String, in house: House) -> [String: String] {
        guard !uids.isEmpty, let rooms = try? house.rooms() else { return [:] }
        var names: [String: String] = [:]
        for listed in rooms where listed.slug != slug {
            guard let uid = try? house.store(forRoom: listed.slug).room().sourceUID, uids.contains(uid),
                names[uid] == nil
            else { continue }
            names[uid] = listed.name
        }
        return names
    }
}
