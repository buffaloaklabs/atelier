import Foundation

/// Where a person stands to use an item (spec section 6, access points).
///
/// Seating is used from 0.3 m in front of its front edge's center; a bed from both long sides when it is at least
/// 1.3 m wide and from its more open side otherwise; a dining chair or desk chair from behind (a person pulls it out);
/// a desk from its chair side, which is behind the desk chair when one is pulled up to it; a TV stand, sideboard,
/// bookshelf, dresser or wardrobe from its front. Every other kind has no access point.
public struct AccessPoint: Codable, Sendable, Equatable {
    /// The item's edge the person uses, in the item's own frame: `right` is local +x.
    public enum Side: String, Codable, Sendable, Comparable {
        case front
        case back
        case left
        case right

        public static func < (lhs: Side, rhs: Side) -> Bool {
            lhs.rawValue < rhs.rawValue
        }
    }

    public var itemID: String
    public var side: Side
    /// `RuleConstants.accessPointOffset` out from the middle of the accessed edge.
    public var position: Vec2
    /// The use zone: the rectangle along the accessed edge, as long as the edge and `RuleConstants.accessZoneDepth`
    /// deep. Near it a person may step through gaps narrower than a walkway, such as the legroom between a sofa and its
    /// coffee table (spec section 6, "Reaching an item").
    public var useZone: OrientedBox

    public init(itemID: String, side: Side, position: Vec2, useZone: OrientedBox) {
        self.itemID = itemID
        self.side = side
        self.position = position
        self.useZone = useZone
    }

    /// The access point on `side` of `item`.
    static func on(_ side: Side, of item: PlacedItem, constants: RuleConstants) -> AccessPoint {
        let box = item.footprint
        let depth = constants.accessZoneDepth
        let offset = constants.accessPointOffset
        switch side {
        case .front:
            return AccessPoint(
                itemID: item.id, side: side, position: box.frontEdge.midpoint + box.forward * offset,
                useZone: box.zone(inFront: depth))
        case .back:
            return AccessPoint(
                itemID: item.id, side: side, position: box.backEdge.midpoint - box.forward * offset,
                useZone: box.zone(behind: depth))
        case .left:
            return AccessPoint(
                itemID: item.id, side: side, position: box.leftEdge.midpoint - box.right * offset,
                useZone: box.zone(leftOf: depth))
        case .right:
            return AccessPoint(
                itemID: item.id, side: side, position: box.rightEdge.midpoint + box.right * offset,
                useZone: box.zone(rightOf: depth))
        }
    }

    /// The access points of every floor item in `items`, in item order.
    ///
    /// `clearDistance(edge, direction, itemID)` measures the open floor beyond an edge; it picks a narrow bed's more
    /// open side (the right side on a tie).
    static func points(
        for items: [PlacedItem],
        constants: RuleConstants,
        clearDistance: (Segment, Vec2, String) -> Double
    ) -> [AccessPoint] {
        var points: [AccessPoint] = []
        for item in items where item.mount == .floor {
            let box = item.footprint
            switch item.kind {
            case .sofa, .loveseat, .sectional, .armchair, .bench, .tvStand, .sideboard, .bookshelf, .dresser, .wardrobe:
                points.append(on(.front, of: item, constants: constants))
            case .diningChair, .deskChair:
                points.append(on(.back, of: item, constants: constants))
            case .bed:
                if item.size.width >= constants.wideBedWidth {
                    points.append(on(.left, of: item, constants: constants))
                    points.append(on(.right, of: item, constants: constants))
                } else {
                    let left = clearDistance(box.leftEdge, -box.right, item.id)
                    let right = clearDistance(box.rightEdge, box.right, item.id)
                    points.append(on(left > right ? .left : .right, of: item, constants: constants))
                }
            case .desk:
                if let chair = chair(at: item, among: items) {
                    var point = on(.back, of: chair, constants: constants)
                    point.itemID = item.id
                    point.side = .front
                    points.append(point)
                } else {
                    points.append(on(.front, of: item, constants: constants))
                }
            default:
                break
            }
        }
        return points
    }

    /// The desk chair pulled up to `desk`: the nearest one whose center lies within 1 m in front of the desk.
    static func chair(at desk: PlacedItem, among items: [PlacedItem]) -> PlacedItem? {
        let front = desk.footprint.zone(inFront: 1.0).shape
        return items.filter { $0.kind == .deskChair && front.contains($0.position) }
            .min { $0.position.distance(to: desk.position) < $1.position.distance(to: desk.position) }
    }
}
