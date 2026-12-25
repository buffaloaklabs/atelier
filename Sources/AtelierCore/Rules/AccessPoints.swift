import Foundation

/// Where a person stands to use an item (spec section 6, access points).
///
/// Seating is used from 0.3 m in front of its front edge's center; a bed from both long sides when it is at least
/// 1.3 m wide and otherwise from its more open side (a crib always from the middle of its more open long side, judged along the whole side), judged and used along the half of that side toward the foot; a dining chair or desk chair from behind (a person pulls it out);
/// a desk from its chair side, which is behind the desk chair when one is pulled up to it; a TV stand, sideboard,
/// bookshelf, shelving unit, dresser or wardrobe from its front. A bench at a bed's foot (`FootBench`) has none of its own: it is
/// reached beside its ends, along the bed's sides. Every other kind has no access point.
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
    /// The edge the use zone starts at. It is not always the item's edge on `side`: a desk with a chair pulled up to it
    /// is used from behind the chair.
    var accessedEdge: Segment?

    public init(itemID: String, side: Side, position: Vec2, useZone: OrientedBox) {
        self.itemID = itemID
        self.side = side
        self.position = position
        self.useZone = useZone
    }

    /// The same point with the edge its use zone starts at.
    private func starting(at edge: Segment) -> AccessPoint {
        var point = self
        point.accessedEdge = edge
        return point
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
                useZone: box.zone(inFront: depth)
            ).starting(at: box.frontEdge)
        case .back:
            return AccessPoint(
                itemID: item.id, side: side, position: box.backEdge.midpoint - box.forward * offset,
                useZone: box.zone(behind: depth)
            ).starting(at: box.backEdge)
        case .left:
            return AccessPoint(
                itemID: item.id, side: side, position: box.leftEdge.midpoint - box.right * offset,
                useZone: box.zone(leftOf: depth)
            ).starting(at: box.leftEdge)
        case .right:
            return AccessPoint(
                itemID: item.id, side: side, position: box.rightEdge.midpoint + box.right * offset,
                useZone: box.zone(rightOf: depth)
            ).starting(at: box.rightEdge)
        }
    }

    /// The access point beside the foot half of a bed's `side` (`.left` or `.right`): `accessPointOffset` out from the
    /// middle of that half, with a use zone as long as the half. A narrow bed's side is chosen along its foot half, so
    /// the place a person stands, and the floor `passageConnectivity` checks, lie beside the stretch that was measured
    /// (ruling of 2026-09-29 on the M2 fix-round re-review's N1). `.front` and `.back` give `on(_:of:constants:)`.
    static func onFootHalf(_ side: Side, of item: PlacedItem, constants: RuleConstants) -> AccessPoint {
        let box = item.footprint
        let depth = constants.accessZoneDepth
        let offset = constants.accessPointOffset
        // The foot half is the half of the side toward the front: local z from 0 to depth / 2.
        let along = box.forward * (box.depth / 4)
        switch side {
        case .left:
            let zone = box.zone(leftOf: depth)
            return AccessPoint(
                itemID: item.id, side: side, position: box.leftFootHalf.midpoint - box.right * offset,
                useZone: OrientedBox(
                    center: zone.center + along, width: zone.width, depth: box.depth / 2, yawDegrees: box.yawDegrees)
            ).starting(at: box.leftFootHalf)
        case .right:
            let zone = box.zone(rightOf: depth)
            return AccessPoint(
                itemID: item.id, side: side, position: box.rightFootHalf.midpoint + box.right * offset,
                useZone: OrientedBox(
                    center: zone.center + along, width: zone.width, depth: box.depth / 2, yawDegrees: box.yawDegrees)
            ).starting(at: box.rightFootHalf)
        case .front, .back:
            return on(side, of: item, constants: constants)
        }
    }

    /// The access points of every floor item in `items`, in item order.
    ///
    /// `clearDistance(edge, direction, itemID)` measures the open floor beyond an edge; it picks a narrow bed's more
    /// open side (the right side on a tie), measured along the half of each side toward the foot, where a person gets
    /// in, as `bedSideAccess` measures it. Something at the head, such as a nightstand or a head wall the side
    /// converges on, does not decide the choice (ruling of 2026-09-29 on the M2 review's finding 1).
    static func points(
        for items: [PlacedItem],
        constants: RuleConstants,
        clearDistance: (Segment, Vec2, String) -> Double
    ) -> [AccessPoint] {
        var points: [AccessPoint] = []
        for item in items where item.mount == .floor {
            let box = item.footprint
            switch item.kind {
            case .bench where FootBench.isAtFoot(item, among: items, constants: constants):
                // A bench at a bed's foot belongs with the bed and is reached beside its ends, from the floor along
                // the bed's sides (`FootBench`).
                break
            case .sofa, .loveseat, .sectional, .armchair, .bench, .tvStand, .sideboard, .bookshelf, .shelvingUnit,
                .dresser,
                .wardrobe:
                points.append(on(.front, of: item, constants: constants))
            case .diningChair, .deskChair:
                points.append(on(.back, of: item, constants: constants))
            case .crib:
                // A crib is reached over its rail from the middle of one long side, whatever its width: the side with
                // more clear floor along its whole length (decision 837).
                let left = clearDistance(box.leftEdge, -box.right, item.id)
                let right = clearDistance(box.rightEdge, box.right, item.id)
                points.append(on(left > right ? .left : .right, of: item, constants: constants))
            case .bed:
                if item.size.width >= constants.wideBedWidth {
                    points.append(on(.left, of: item, constants: constants))
                    points.append(on(.right, of: item, constants: constants))
                } else {
                    let left = clearDistance(box.leftFootHalf, -box.right, item.id)
                    let right = clearDistance(box.rightFootHalf, box.right, item.id)
                    points.append(onFootHalf(left > right ? .left : .right, of: item, constants: constants))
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

extension OrientedBox {
    /// The half of the left edge toward the front: for a bed, the foot half of its left side.
    var leftFootHalf: Segment {
        Segment(a: leftEdge.midpoint, b: leftEdge.b)
    }

    /// The half of the right edge toward the front: for a bed, the foot half of its right side.
    var rightFootHalf: Segment {
        Segment(a: rightEdge.a, b: rightEdge.midpoint)
    }
}
