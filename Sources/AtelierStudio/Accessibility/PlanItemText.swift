import AtelierCore
import Foundation

/// What VoiceOver says of an item on the plan, which it cannot read (decision 1701).
public enum PlanItemText {
    /// "Sofa, Harbor Sofa", or "Sofa, sofa-1" for one with no piece.
    public static func name(_ item: PlacedItem, names: PlanItemNames = PlanItemNames()) -> String {
        "\(ItemFactory.words(item.kind)), \(names[item.id])"
    }

    /// Where every item of `layout` stands, by ID: "On side-table-1, at the top left, facing right, locked", or for one
    /// in a closet "In Walk-in, facing down". The ninths are of the plan as drawn, the top being the room's −z side.
    public static func places(
        of layout: Layout, in room: Room, tolerance: Double, names: PlanItemNames = PlanItemNames()
    ) -> [String: String] {
        let supports = Resting.supports(of: layout.items, tolerance: tolerance)
            .merging(Resting.builtIns(under: layout.items, in: room, tolerance: tolerance)) { item, _ in item }
        let box = room.outlinePolygon.boundingBox
        return Dictionary(
            layout.items.map { item -> (String, String) in
                var parts: [String] = []
                if let support = supports[item.id] { parts.append("on \(names[support])") }
                if let closet = ClosetRegions.closetID(of: item, in: room).flatMap({ room.closet($0) }) {
                    let place = ClosetText.itemPlace(closet)
                    parts.append(place.prefix(1).lowercased() + place.dropFirst())
                } else {
                    parts.append(
                        ninth(
                            x: share(item.position.x, from: box.min.x, to: box.max.x),
                            z: share(item.position.z, from: box.min.z, to: box.max.z)))
                }
                if item.kind.hasFront { parts.append("facing \(direction(yawDegrees: item.yawDegrees))") }
                if item.locked { parts.append("locked") }
                let words = parts.joined(separator: ", ")
                return (item.id, words.prefix(1).uppercased() + words.dropFirst())
            }, uniquingKeysWith: { first, _ in first })
    }

    /// The item a step of `offset` goes to: from the item selected last, in the layout's own order, which moving an item
    /// does not change, around the end; with none selected, the first or the last. `nil` for a layout without items.
    public static func step(from selection: ItemSelection, by offset: Int, in layout: Layout) -> String? {
        let ids = layout.items.map(\.id)
        guard !ids.isEmpty else { return nil }
        guard let index = selection.itemIDs.last.flatMap(ids.firstIndex(of:)) else {
            return offset < 0 ? ids.last : ids.first
        }
        return ids[((index + offset) % ids.count + ids.count) % ids.count]
    }

    /// The way a front faces on the plan, to the nearest eighth of a turn: yaw 0 is down the page, 90 to the right.
    static func direction(yawDegrees: Double) -> String {
        let names = ["down", "down and right", "right", "up and right", "up", "up and left", "left", "down and left"]
        return names[Int((Angle.normalized(yawDegrees) / 45).rounded()) % 8]
    }

    private static func share(_ value: Double, from low: Double, to high: Double) -> Double {
        high > low ? (value - low) / (high - low) : 0.5
    }

    private static func ninth(x: Double, z: Double) -> String {
        let row = z < 1.0 / 3 ? "top" : z > 2.0 / 3 ? "bottom" : nil
        let column = x < 1.0 / 3 ? "left" : x > 2.0 / 3 ? "right" : nil
        let words = [row, column].compactMap(\.self).joined(separator: " ")
        return words.isEmpty ? "in the middle" : "at the \(words)"
    }
}
