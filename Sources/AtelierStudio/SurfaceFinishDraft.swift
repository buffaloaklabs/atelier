import AtelierCore
import Foundation

/// The finish sheet's forms for the floor and the walls while it is up (decision 1848), one row each for the floor, all
/// the walls and every wall with a finish of its own. A row's form is `nil` when the row has no finish.
public struct SurfaceFinishDraft: Sendable, Equatable {
    /// The rows one sheet edits; the other surface's are never the sheet's to change.
    public enum Part: Sendable {
        case floor, walls
    }

    public var floor: FinishForm?
    public var walls: FinishForm?
    /// Each wall's own form, by the wall's ID.
    public var own: [String: FinishForm]

    /// The forms over `surfaces`, as they are.
    public init(_ surfaces: RoomSurfaces?) {
        floor = surfaces?.floor.map { FinishForm($0) }
        walls = surfaces?.walls.map { FinishForm($0) }
        own = Dictionary(
            (surfaces?.wallFinishes ?? []).map { ($0.wallID, FinishForm($0.finish)) }, uniquingKeysWith: { $1 })
    }

    /// What a rebase kept of the owner's.
    public struct Rebase: Sendable, Equatable {
        /// Whether a row holds something the owner entered.
        public var keepsAny = false
        /// The rows the owner and the other writer both changed, "all walls" or a wall's ID: the next save replaces the
        /// other writer's finish on these alone.
        public var replaced: [String] = []
        /// The walls with a finish the owner entered that are no longer in the room.
        public var dropped: [String] = []
    }

    /// Moves the draft from `start`, the finishes it was opened over, to `fresh`, what another writer has made them
    /// since, in a room whose walls are now `wallIDs` (decision 1849). A row the owner did not touch takes the fresh
    /// finish; one they did keeps what they entered. The other surface takes the fresh finish.
    public mutating func rebase(
        from start: RoomSurfaces?, to fresh: RoomSurfaces?, part: Part, wallIDs: [String]
    ) -> Rebase {
        var result = Rebase()
        func moved(
            _ form: FinishForm?, _ before: SurfaceFinish?, _ now: SurfaceFinish?, _ row: String
        ) -> FinishForm? {
            let untouched = form == before.map { FinishForm($0) }
            // The owner's own finish written there already is no conflict.
            guard !untouched, form.flatMap({ try? $0.finish().get() }) != now || (form == nil) != (now == nil) else {
                return now.map { FinishForm($0) }
            }
            result.keepsAny = true
            if before != now { result.replaced.append(row) }
            return form
        }
        var next = SurfaceFinishDraft(fresh)
        switch part {
        case .floor:
            next.floor = moved(floor, start?.floor, fresh?.floor, "the floor")
        case .walls:
            next.walls = moved(walls, start?.walls, fresh?.walls, "all walls")
            let before = SurfaceFinishDraft.byWall(start)
            let now = SurfaceFinishDraft.byWall(fresh)
            for id in wallIDs { next.own[id] = moved(own[id], before[id], now[id], id) }
            result.dropped = Set(own.keys).subtracting(wallIDs).filter { id in
                own[id] != before[id].map { FinishForm($0) }
            }.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        }
        self = next
        return result
    }

    private static func byWall(_ surfaces: RoomSurfaces?) -> [String: SurfaceFinish] {
        Dictionary((surfaces?.wallFinishes ?? []).map { ($0.wallID, $0.finish) }, uniquingKeysWith: { $1 })
    }
}

/// The words of the finish and covering sheets when a save did not land (decisions 1848 and 1849).
public enum KeptSheetText {
    /// What the finish sheet says after a rebase.
    public static func finishes(_ rebase: SurfaceFinishDraft.Rebase, changed: Bool) -> String {
        var sentences = [
            changed
                ? "The finishes changed there while you were choosing, so nothing was saved yet."
                : "The room changed there while you were choosing, so nothing was saved yet."
        ]
        if !rebase.dropped.isEmpty {
            let one = rebase.dropped.count == 1
            sentences.append(
                "\(RoomUpdateText.list(rebase.dropped)) \(one ? "is" : "are") no longer in this room, so what you chose "
                    + "for \(one ? "it" : "them") is gone.")
        }
        if !rebase.replaced.isEmpty {
            sentences.append(
                "Save again to replace the finish of \(RoomUpdateText.list(rebase.replaced)) with yours. "
                    + "Everything else stays as it is there.")
        } else if rebase.keepsAny {
            sentences.append("Save again to add yours. Everything else stays as it is there.")
        } else {
            sentences.append("The sheet now shows the finishes as they are there.")
        }
        return sentences.joined(separator: " ")
    }

    /// What the covering sheet says after its opening's covering was read again.
    public static func covering(_ openingID: String, keepsYours: Bool, replaces: Bool) -> String {
        let start = "The coverings changed there while you were choosing, so nothing was saved yet. "
        guard keepsYours else { return start + "The sheet now shows \(openingID)'s covering as it is there." }
        return start
            + (replaces
                ? "Save again to replace \(openingID)'s covering with yours. The other openings stay as they are there."
                : "Save again to add yours. The other openings stay as they are there.")
    }

    /// What the finish sheet says when built-ins changed: those gone, then what the next save reaches.
    public static func builtIns(gone: [FixedFeature], canSave: Bool, keepsYours: Bool) -> String {
        let start =
            gone.isEmpty
            ? "The finishes changed there while you were choosing, so nothing was saved yet."
            : BuiltInFinishes.gone(gone)
        guard canSave else { return start }
        guard keepsYours else { return start + " The sheet now shows the finishes as they are there." }
        return start + " Save again to finish what is selected here with yours."
    }

    public static func openingTakesNoCovering(_ openingID: String) -> String {
        "\(openingID) can no longer take a covering, so nothing was saved."
    }

    public static let busy = "Something else is still being saved. Try again in a moment."
    public static let left = "The room was left before your change was saved."
    public static let finishDoesNotFit = "The room can't be saved with this finish, so nothing was saved."
    public static let coveringDoesNotFit = "The room can't be saved with this covering, so nothing was saved."
    public static let layoutChanged =
        "The layout changed elsewhere and was read again, so nothing was saved yet. Save again to add yours."
    public static let layoutUnreadable = "The layout changed elsewhere and can't be read now, so nothing was saved."
    public static let layoutNotSaved =
        "The layout couldn't be saved. Check that the house's folder is there and can be written to, then try again."
}
