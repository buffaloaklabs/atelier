import AtelierCore
import Foundation

/// The rectangle a drag from empty floor draws on the plan, and what it selects (decision 1862).
public struct SelectionRectangle: Sendable, Equatable {
    /// Where the drag began, and where the pointer is, in room meters.
    public var start: Vec2
    public var end: Vec2
    /// What was selected when the drag began.
    public var before: ItemSelection
    /// Whether the rectangle adds to `before` rather than replacing it: Shift or ⌘ held as the drag began.
    public var isExtending: Bool

    public init(start: Vec2, end: Vec2, before: ItemSelection, isExtending: Bool) {
        self.start = start
        self.end = end
        self.before = before
        self.isExtending = isExtending
    }

    public var minimum: Vec2 { Vec2(x: min(start.x, end.x), z: min(start.z, end.z)) }
    public var maximum: Vec2 { Vec2(x: max(start.x, end.x), z: max(start.z, end.z)) }

    /// The rectangle, at least a millimeter each way so a straight drag still crosses what it passes over.
    var shape: ConvexShape {
        let low = minimum
        let high = Vec2(x: max(maximum.x, low.x + 0.001), z: max(maximum.z, low.z + 0.001))
        return ConvexShape(vertices: [low, Vec2(x: low.x, z: high.z), high, Vec2(x: high.x, z: low.z)])
    }

    /// The items of `layout` the rectangle overlaps where the plan draws them (`ItemHitTest.shape(of:)`, decision 2005),
    /// however little, in the layout's order. A locked item is selected too, as a click selects it.
    public func items(in layout: Layout) -> [String] {
        let shape = shape
        return layout.items.filter { ItemHitTest.shape(of: $0).overlaps(shape) }.map(\.id)
    }

    /// The selection with the rectangle where it is: the items it overlaps, after `before`'s when it adds to them.
    public func selection(in layout: Layout) -> ItemSelection {
        ItemSelection((isExtending ? before.itemIDs : []) + items(in: layout))
    }
}
