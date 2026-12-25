import Foundation

extension Layout {
    /// The farthest from the origin, up or along the floor, an item is measured at. A room lies within 1 km of it.
    static let farthestMeasured = 1e6
    /// The largest side an item is measured with.
    static let largestMeasured = 1e4

    /// This layout with no item farther out than `farthestMeasured` or larger than `largestMeasured`, for what measures
    /// or draws it (decision 1770).
    ///
    /// Validation accepts any finite position and any size above 0, so that no saved layout becomes unreadable, and
    /// one edited by hand can hold numbers whose squares, or whose count of grid cells, no longer fit. An item held at
    /// the limit is as far outside its room as before for every rule. A layout with none comes back as it is.
    var measurable: Layout {
        func isMeasurable(_ item: PlacedItem) -> Bool {
            [item.position.x, item.position.z, item.elevation].allSatisfy { abs($0) <= Self.farthestMeasured }
                && max(item.size.width, item.size.depth, item.size.height) <= Self.largestMeasured
        }
        guard !items.allSatisfy(isMeasurable) else { return self }
        func held(_ value: Double) -> Double { min(max(value, -Self.farthestMeasured), Self.farthestMeasured) }
        var layout = self
        for index in layout.items.indices {
            let item = layout.items[index]
            layout.items[index].position = Vec2(x: held(item.position.x), z: held(item.position.z))
            layout.items[index].elevation = held(item.elevation)
            layout.items[index].size = ItemSize(
                width: min(item.size.width, Self.largestMeasured), depth: min(item.size.depth, Self.largestMeasured),
                height: min(item.size.height, Self.largestMeasured))
        }
        return layout
    }
}
