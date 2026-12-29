import AtelierCore
import Foundation

/// A plan's rooms that update a room of the house by an automatic match, reviewed one after another (decision 2090): where the turn is,
/// what became of each room, and what is said at its end. It decides nothing about a room: each is applied by its own
/// review and click.
public struct RoomUpdateTurn: Sendable, Equatable {
    /// A found room of the plan and the house room it updates.
    public struct Entry: Sendable, Equatable {
        public var foundIndex: Int
        /// Its name in the plan, which with its index says the import still holds the same room.
        public var foundName: String
        public var slug: String
        /// The house room's name when the turn began.
        public var name: String
        /// MagicPlan's ID, or the floor and name of an earlier import; never the owner's choice.
        public var how: RoomUpdateMatch.How
    }

    public enum Outcome: Sendable, Equatable {
        case updated
        /// The room is already as the plan has it (`RoomUpdateReview.changesNothing`).
        case unchanged
        case skipped
        /// It no longer matches: the house room or the found room was changed, removed or updated meanwhile.
        case noLongerMatches
    }

    public var recordID: String
    public private(set) var entries: [Entry]
    /// What became of each entry so far, in order; the next one is being reviewed.
    public private(set) var outcomes: [Outcome] = []
    /// The names of the rooms whose found room has a problem to fix first.
    public private(set) var withProblems: [String]
    /// Those the owner marked Skip in the import's list.
    public private(set) var markedSkip: [String]
    /// What a room's update said besides that it was updated, each with the room's name.
    public private(set) var notes: [String] = []

    /// The turn through `record`'s rooms with `matches`, the automatic ones: those by MagicPlan's ID, then those by floor
    /// and name, each in the plan's order. `nil` with fewer than two rooms to review.
    public init?(record: ImportRecord, matches: [RoomUpdateMatch], rooms: [UpdatableRoom]) {
        recordID = record.id
        entries = []
        withProblems = []
        markedSkip = []
        for match in matches where match.how != .chosen {
            guard record.rooms.indices.contains(match.foundIndex), !record.rooms[match.foundIndex].isAdded,
                let name = rooms.first(where: { $0.slug == match.slug })?.room.name
            else { continue }
            let found = record.rooms[match.foundIndex]
            if found.status == .skipped {
                markedSkip.append(name)
            } else if !found.canAdd {
                withProblems.append(name)
            } else {
                entries.append(
                    Entry(
                        foundIndex: match.foundIndex, foundName: found.name, slug: match.slug, name: name,
                        how: match.how))
            }
        }
        entries = entries.filter { $0.how == .sourceUID } + entries.filter { $0.how != .sourceUID }
        guard entries.count > 1 else { return nil }
    }

    /// The room being reviewed; `nil` at the end.
    public var current: Entry? {
        entries.indices.contains(outcomes.count) ? entries[outcomes.count] : nil
    }

    /// Settles the room being reviewed and goes to the next.
    public mutating func settle(_ outcome: Outcome) {
        guard current != nil else { return }
        outcomes.append(outcome)
    }

    /// Keeps `words` about the room being reviewed for the end.
    public mutating func note(_ words: String) {
        guard let current else { return }
        notes.append("\(current.name): \(words)")
    }

    /// Whether `current` is still to be reviewed: `record` holds the same found room, still open, and `matches` still
    /// matches it to the same house room in the same way.
    public func currentStillMatches(record: ImportRecord, matches: [RoomUpdateMatch]) -> Bool {
        guard let current, record.id == recordID, record.rooms.indices.contains(current.foundIndex) else {
            return false
        }
        let found = record.rooms[current.foundIndex]
        return found.name == current.foundName && found.canAdd
            && matches.contains(
                RoomUpdateMatch(foundIndex: current.foundIndex, slug: current.slug, how: current.how))
    }

    // MARK: Words

    /// The import view's button: "Update 5 Rooms…".
    public var buttonTitle: String { "Update \(entries.count) Rooms…" }

    public static let buttonHelp =
        "Review the update of each room of this plan that is already in the house, one after another. No room changes "
        + "until you choose Update Room for it."

    /// "Room 2 of 5".
    public var position: String { "Room \(min(outcomes.count + 1, entries.count)) of \(entries.count)" }

    /// What the turn did, at its end or when it is stopped, with the rooms it left out by name; `why` leads, when it
    /// ended for a reason of its own.
    public func summary(why: String? = nil) -> String {
        func names(_ outcome: Outcome) -> [String] {
            zip(entries, outcomes).filter { $0.1 == outcome }.map(\.0.name)
        }
        var parts = why.map { [$0] } ?? []
        let updated = names(.updated)
        parts.append(updated.isEmpty ? "No room was updated." : "Updated \(RoomUpdateText.list(updated)).")
        func add(_ opening: String, _ names: [String]) {
            if !names.isEmpty { parts.append("\(opening): \(RoomUpdateText.list(names)).") }
        }
        add("Skipped", names(.skipped))
        add("Already the same as the plan", names(.unchanged))
        add("Changed meanwhile, so not reviewed", names(.noLongerMatches))
        add("Not reviewed yet", entries.dropFirst(outcomes.count).map(\.name))
        add("Left out until the problems in the plan are fixed", withProblems)
        add("Left out because you skipped them in the list", markedSkip)
        return (parts + notes).joined(separator: " ")
    }
}
