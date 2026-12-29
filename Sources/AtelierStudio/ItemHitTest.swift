import AtelierCore
import Foundation

/// The item under a point of the plan, for a click on the canvas.
public enum ItemHitTest {
    /// Where the plan finds `item`: its footprint, and for a wall-mounted item the bar drawn of it too, at the canvas's
    /// scale (decision 2005).
    static func shape(of item: PlacedItem) -> ConvexShape {
        PlanScene.hitBox(of: item, pixelsPerMeter: PlanOptions.canvas.pixelsPerMeter).shape
    }

    /// The item whose shape on the plan (`shape(of:)`) holds `point`, topmost first: wall-mounted, then surface items by elevation (highest
    /// first), then floor items other than rugs, then rugs; among equals, the later in `layout.items`.
    public static func item(at point: Vec2, in layout: Layout) -> String? {
        let hits = layout.items.enumerated().filter { shape(of: $0.element).contains(point) }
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
