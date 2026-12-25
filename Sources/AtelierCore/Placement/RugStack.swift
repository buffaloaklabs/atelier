import Foundation

/// How far each rug is raised so that one laid over another lies on it, rather than with its top on the same plane,
/// where the two would flicker (decision 1601). The USDZ exporter and the headset both use it.
public enum RugStack {
    /// 2 mm: how far a rug's top lies above the top of each rug under it.
    public static let step = 0.002

    /// How much higher than alone on the floor the top of each rug of `items` is drawn, by item ID; a rug over none has
    /// no entry. A rug lies over every earlier one it overlaps, in the order of `items`, which is the order the plan
    /// draws them in. `height` is how high a rug is drawn: `ItemPose.rugHeight` as a box, its size's height as a model.
    public static func lifts(of items: [PlacedItem], height: (PlacedItem) -> Double) -> [String: Double] {
        var lifts: [String: Double] = [:]
        var laid: [(shape: ConvexShape, top: Double)] = []
        for rug in items where rug.kind == .rug {
            let shape = rug.footprint.shape
            let top = rug.elevation + height(rug)
            let under = laid.filter { $0.shape.overlaps(shape, tolerance: 1e-6) }.map(\.top).max()
            let lift = max(0, (under.map { $0 + step } ?? 0) - top)
            if lift > 0 { lifts[rug.id] = lift }
            laid.append((shape, top + lift))
        }
        return lifts
    }

    /// 2 mm: how far inside the rug's sides its underlay's lie, so that the two never share a face.
    static let underlayInset = 0.002

    /// The size of the second copy of a raised rug's model that stands on the floor under the first (decision 1783), so
    /// that nothing past the rug below it floats. It reaches half way up into the raised model, inside its sides, so it
    /// shows only below it, with the model's own outline and colors.
    public static func underlay(of size: ItemSize, lift: Double) -> ItemSize {
        ItemSize(
            width: max(size.width - 2 * underlayInset, size.width / 2),
            depth: max(size.depth - 2 * underlayInset, size.depth / 2), height: lift + size.height / 2)
    }
}
