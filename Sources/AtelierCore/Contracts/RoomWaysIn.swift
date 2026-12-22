import Foundation

extension Room {
    /// The doors and passages a person walks through that lead out of the room: `Opening.isWayIn` holds and no closet
    /// names it (decision 1313). A passage into a closet leads only into the closet, so it is no way in; a closet door
    /// never is. In a room without closets this is `openings.filter { $0.isWayIn(maximumSill:) }`, in file order.
    /// `PreparedRoom`'s entries, `annotationGaps`, the `mainEntry` answer and the studio's checklist read it.
    public func waysIn(maximumSill: Double = RuleConstants.standard.walkableSillMaximum) -> [Opening] {
        openings.filter { $0.isWayIn(maximumSill: maximumSill) && closet(behind: $0.id) == nil }
    }
}
