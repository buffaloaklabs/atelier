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
    /// The IDs of the room's closets no record attaches whose ceiling is still a height some plan only guessed, applied
    /// or not: an update that could not save its record left them (decision 1521).
    var guessedCeilings: Set<String> = []
    /// The fixed objects of the found rooms that are closets of the found parent, by index, in the parent's frame
    /// (decision 1815).
    var features: [Int: FeatureReading] = [:]
    /// Whether the plan could not be read, so `features` says nothing.
    var isUnread = false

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
        reading.guessedCeilings = guessedCeilings(
            of: (old.closets ?? []).filter { !reading.attached.contains($0.id) }, in: records)
        reading.ownRooms = ownRooms(of: Set(reading.proposals.compactMap(\.closet.sourceUID)), but: slug, in: house)
        return reading
    }

    /// The IDs of those of `closets` whose ceiling is one MagicPlan took from the floor or a default in some record, and
    /// measured in none. One the owner gave it is no plan's, unless they gave it the guess itself.
    private static func guessedCeilings(of closets: [Closet], in records: [ImportRecord]) -> Set<String> {
        guard closets.contains(where: { $0.sourceUID != nil }) else { return [] }
        let proposals = records.filter { $0.kind == .magicPlan }.flatMap { record in
            let counts = uids(in: record)
            return record.rooms.flatMap { $0.adjoining ?? [] }.filter { proposal in
                proposal.closet.sourceUID.map { counts[$0] == 1 } ?? false
            }
        }
        let guessed = closets.filter { closet in
            guard let uid = closet.sourceUID else { return false }
            let same = proposals.filter {
                $0.closet.sourceUID == uid
                    && abs($0.closet.ceilingHeight - closet.ceilingHeight) <= RoomUpdatePlan.sameValue
            }
            return !same.isEmpty && same.allSatisfy(\.ceilingUnconfirmed)
        }
        return Set(guessed.map(\.id))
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
