import AtelierCore
import Foundation

/// Says that Option stands a cushion or a lamp on what is under it, where the owner is dragging one (decision 2067).
public enum StandingHint {
    /// The help of a piece's row in PIECES.
    public static let rowHelp =
        "Double-click to edit. Drag onto the plan to place it, holding Option to stand it on the piece under it. Drop a "
        + ".usdz model here to attach it."

    public static func words(_ supportID: String) -> String { "Hold Option to stand it on \(supportID)" }

    /// The kinds that say so: a cushion, which is an `other`, and those that never stand on the floor. A chair dragged
    /// past a table does not.
    public static func applies(to kind: FurnitureKind) -> Bool {
        kind == .other || Stacking.needsSupport.contains(kind)
    }

    /// The hint while `piece` is dragged over the plan at `point` without Option, where a drop does `preview`; `nil`
    /// where Option changes nothing, or its drop would be refused.
    public static func hint(
        for piece: Piece, doing preview: PiecePlacing.Preview, at point: Vec2, in layout: Layout, room: PreparedRoom
    ) -> String? {
        guard applies(to: piece.kind) else { return nil }
        switch preview {
        case .target, .standing: return nil
        case .newItem where Stacking.needsSupport.contains(piece.kind): return nil
        case .newItem, .refused: break
        }
        guard case .success(let stood)? = PiecePlacing.standing(piece, at: point, in: layout, room: room) else {
            return nil
        }
        return words(stood.supportID)
    }
}
