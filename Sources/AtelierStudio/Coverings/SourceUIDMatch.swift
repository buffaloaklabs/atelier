import AtelierCore
import Foundation

/// The one-time match of an older MagicPlan room's openings to the plan's own IDs (decision 896): the room was added
/// before `Opening.sourceUID` existed, so its stored `plan.xml` is read again, and each opening is paired with the
/// plan's opening at the same place on the same wall. Only a pair with no rival on either side is proposed, and
/// nothing is applied until the person confirms it as `RoomAnswer.sourceUIDs`.
public struct SourceUIDProposal: Sendable, Equatable {
    public struct Pair: Sendable, Equatable {
        public var openingID: String
        public var sourceUID: String
        /// How far apart the two openings' centers are, in meters.
        public var distance: Double
    }

    /// The openings found a partner, in the room's opening order.
    public var pairs: [Pair]
    /// Openings without an ID that found none or more than one partner, in the room's opening order; the person fixes
    /// these by hand, or leaves them.
    public var unmatched: [String]
    /// The import the plan was read from.
    public var importID: String?
    /// Why no match was attempted, in words, when the room has no stored plan to read.
    public var unavailable: String?

    public var isEmpty: Bool { pairs.isEmpty }

    /// The answer that applies every pair, or `nil` with none.
    public var answer: RoomAnswer? {
        pairs.isEmpty
            ? nil : .sourceUIDs(pairs.map { OpeningSourceUID(openingID: $0.openingID, sourceUID: $0.sourceUID) })
    }
}

public enum SourceUIDMatcher {
    /// The farthest two openings' centers may be apart and still be one opening: a confirmed opening may have been
    /// corrected by a few centimeters. Changeable.
    public static let centerTolerance = 0.15

    /// `room`'s openings without a `sourceUID`, paired with `reference`'s (the room as the importer reads it now) by
    /// kind class (a window with a window, anything else with anything else) and the distance between centers.
    public static func match(room: Room, reference: Room) -> SourceUIDProposal {
        let needing = room.openings.filter { $0.sourceUID == nil }
        let candidates = reference.openings.filter { $0.sourceUID != nil }
        func center(_ opening: Opening, in room: Room) -> Vec2? {
            opening.segment(in: room).map { ($0.a + $0.b) * 0.5 }
        }
        var near: [String: [(uid: String, distance: Double)]] = [:]
        var rivals: [String: Int] = [:]
        for opening in needing {
            guard let here = center(opening, in: room) else { continue }
            for other in candidates where (other.kind == .window) == (opening.kind == .window) {
                guard let there = center(other, in: reference), let uid = other.sourceUID else { continue }
                let distance = here.distance(to: there)
                guard distance <= centerTolerance else { continue }
                near[opening.id, default: []].append((uid, distance))
                rivals[other.id, default: 0] += 1
            }
        }
        var pairs: [SourceUIDProposal.Pair] = []
        var unmatched: [String] = []
        for opening in needing {
            let found = near[opening.id] ?? []
            // One partner, which no other opening of the room claims too.
            if found.count == 1, let only = found.first,
                candidates.filter({ $0.sourceUID == only.uid }).allSatisfy({ rivals[$0.id] == 1 })
            {
                pairs.append(.init(openingID: opening.id, sourceUID: only.uid, distance: only.distance))
            } else {
                unmatched.append(opening.id)
            }
        }
        return SourceUIDProposal(pairs: pairs, unmatched: unmatched, importID: nil, unavailable: nil)
    }

    /// The match for the house room `slug`: its import's stored `plan.xml` read again by the current importer. Only a
    /// room added from a MagicPlan import has one. Reads nothing outside the house.
    public static func proposal(for room: Room, slug: String, library: ImportLibrary) -> SourceUIDProposal {
        func none(_ why: String) -> SourceUIDProposal {
            SourceUIDProposal(pairs: [], unmatched: [], importID: nil, unavailable: why)
        }
        guard room.openings.contains(where: { $0.sourceUID == nil }) else {
            return none("Every opening already has its ID from the plan.")
        }
        let records = library.records().records.filter { $0.kind == .magicPlan }
        for record in records {
            guard let found = record.rooms.first(where: { $0.status == .added(slug: slug) }),
                let data = library.planXML(of: record.id),
                let plan = try? MagicPlanImporter(capturedAt: record.importedAt).importPlan(planXML: data),
                let reference = plan.rooms.first(where: {
                    $0.floor == found.floor && $0.extracted.room.name == found.name
                })
            else { continue }
            var proposal = match(room: room, reference: reference.extracted.room)
            proposal.importID = record.id
            return proposal
        }
        return none("This room has no MagicPlan import with its plan kept in the house.")
    }
}
