import AtelierCore
import Foundation

/// The item under a point of the plan, for a click on the canvas.
public enum ItemHitTest {
    /// The item whose footprint holds `point`, topmost first: wall-mounted, then surface items by elevation (highest
    /// first), then floor items other than rugs, then rugs; among equals, the later in `layout.items`.
    public static func item(at point: Vec2, in layout: Layout) -> String? {
        let hits = layout.items.enumerated().filter { $0.element.footprint.shape.contains(point) }
        return hits.max { first, second in
            let a = rank(first.element)
            let b = rank(second.element)
            if a != b { return a < b }
            return first.offset < second.offset
        }?.element.id
    }

    /// Higher is nearer the top: the layer, then the elevation within it.
    private static func rank(_ item: PlacedItem) -> (layer: Int, elevation: Double) {
        switch item.mount {
        case .wall: (3, 0)
        case .surface: (2, item.elevation)
        case .floor: (item.kind == .rug ? 0 : 1, 0)
        }
    }
}
