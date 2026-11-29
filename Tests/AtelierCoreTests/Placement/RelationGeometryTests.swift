import Foundation
import Testing

@testable import AtelierCore

/// Builders for relation and solver tests.
enum RelationFixtures {
    static let date = Date(timeIntervalSince1970: 1_790_000_000)

    static func item(
        _ id: String, _ kind: FurnitureKind, width: Double, depth: Double, height: Double = 0.8, x: Double, z: Double,
        yaw: Double = 0, zone: String? = nil, mount: Mount = .floor, elevation: Double = 0
    ) -> PlacedItem {
        PlacedItem(
            id: id, kind: kind, name: id, size: ItemSize(width: width, depth: depth, height: height),
            position: Vec2(x: x, z: z), yawDegrees: Angle.normalized(yaw), elevation: elevation, mount: mount,
            placedBy: .solver, zoneID: zone)
    }

    static func layout(_ room: Room, _ items: [PlacedItem], zones: [Zone] = []) -> Layout {
        Layout(
            id: "relations", roomID: room.id, name: "Relations", items: items, zones: zones,
            provenance: LayoutProvenance(path: .intent, createdAt: date))
    }

    static func check(_ relationship: Relationship, _ items: [PlacedItem], zones: [Zone] = [], in room: Room) throws
        -> RelationCheck
    {
        let prepared = try PreparedRoom(room)
        return RelationGeometry.check(
            relationship, in: layout(prepared.room, items, zones: zones), room: prepared,
            directions: RoomDirections(prepared.room), constants: .standard)
    }
}

/// `RelationGeometry.check`: each relation's sense, measured as `ARCHITECTURE.md` ("Relations") defines it, just inside
/// and just outside its bound.
struct RelationGeometryTests {
    private typealias F = RelationFixtures
    private let room: Room
    private let lShaped: Room

    init() throws {
        room = try fixtureCatalog.room("living-rect")
        lShaped = try fixtureCatalog.room("living-l-shaped")
    }

    private func status(_ relationship: Relationship, _ items: [PlacedItem], zones: [Zone] = [], in room: Room? = nil)
        throws -> RelationCheck.Status
    {
        try F.check(relationship, items, zones: zones, in: room ?? self.room).status
    }

    @Test func everyRelationsSenseIsMeasuredAsDefined() throws {
        let c = RuleConstants.standard

        // againstWall: wall-2 runs along z = 4.88; a back 0.07 m off it is against it, 0.09 m is not.
        func sofa(backGap: Double) -> PlacedItem {
            F.item("sofa", .sofa, width: 2, depth: 0.9, x: 2, z: 4.88 - 0.45 - backGap, yaw: 180)
        }
        let against = Relationship.againstWall(item: "sofa", wallID: "wall-2")
        #expect(try status(against, [sofa(backGap: c.anchoredBackGapIdeal.upperBound - 0.01)]) == .holds)
        #expect(try status(against, [sofa(backGap: c.anchoredBackGapIdeal.upperBound + 0.01)]) == .broken)
        #expect(try status(.againstWall(item: "sofa", wallID: nil), [sofa(backGap: 0.02)]) == .holds)
        #expect(try status(.againstWall(item: "sofa", wallID: "wall-1"), [sofa(backGap: 0.02)]) == .broken)

        // inRoom: 0.62 m from wall-1 is out in the room, 0.60 m is not.
        func box(left: Double) -> PlacedItem { F.item("box", .other, width: 1, depth: 1, x: left + 0.5, z: 2.4) }
        #expect(try status(.inRoom(item: "box"), [box(left: c.minimumPassageWidth + 0.01)]) == .holds)
        let near = try F.check(.inRoom(item: "box"), [box(left: c.minimumPassageWidth - 0.01)], in: room)
        #expect(near.status == .broken)
        #expect(near.reason?.contains("wall-1") == true)

        // inCorner: living-l-shaped's vertex (0, 0) is a corner; its vertex (3.5, 2), at 270°, is not.
        func chair(x: Double, z: Double, yaw: Double) -> PlacedItem {
            F.item("chair", .armchair, width: 0.8, depth: 0.8, x: x, z: z, yaw: yaw)
        }
        let corner = Relationship.inCorner(item: "chair", wallIDs: nil)
        // Back on wall-1 (x = 0, facing +x), side 0.05 m off wall-6 (z = 0).
        #expect(try status(corner, [chair(x: 0.42, z: 0.45, yaw: 90)], in: lShaped) == .holds)
        #expect(
            try status(
                .inCorner(item: "chair", wallIDs: ["wall-6", "wall-1"]), [chair(x: 0.42, z: 0.45, yaw: 90)],
                in: lShaped) == .holds)
        // The side 1 cm past the 0.08 m allowance.
        let side = c.anchoredBackGapIdeal.upperBound + 0.01
        #expect(try status(corner, [chair(x: 0.42, z: 0.4 + side, yaw: 90)], in: lShaped) == .broken)
        // Back on wall-4 (z = 2, facing +z), side 0.02 m from wall-5's end at the reflex vertex.
        #expect(try status(corner, [chair(x: 3.92, z: 2.42, yaw: 0)], in: lShaped) == .broken)

        // inFrontOf: a coffee table ahead of a sofa's front and in line with it.
        let lounge = F.item("sofa", .sofa, width: 2, depth: 0.9, x: 2, z: 4, yaw: 180)
        func table(x: Double, gap: Double) -> PlacedItem {
            F.item("table", .coffeeTable, width: 1.2, depth: 0.6, x: x, z: 4 - 0.45 - gap - 0.3, yaw: 180)
        }
        let inFront = Relationship.inFrontOf(item: "table", target: .item(id: "sofa"), gapRange: nil)
        let good = try F.check(inFront, [lounge, table(x: 2, gap: 0.40)], in: room)
        #expect(good.status == .holds)
        #expect(good.preferencesMet == 1 && good.preferencesTotal == 1)
        let far = try F.check(inFront, [lounge, table(x: 2, gap: c.coffeeTableGapIdeal.upperBound + 0.01)], in: room)
        #expect(far.status == .holds)
        #expect(far.preferencesMet == 0)
        #expect(try status(inFront, [lounge, table(x: 2.99, gap: 0.4)]) == .holds)
        #expect(try status(inFront, [lounge, table(x: 3.01, gap: 0.4)]) == .broken)
        #expect(
            try status(inFront, [lounge, F.item("table", .coffeeTable, width: 1, depth: 0.5, x: 2, z: 4.8)]) == .broken)

        // beside: right is the observer's right, facing the target's front.
        try besideRightIsTheObserversRight()

        // centeredOn: within half the stand's width of its center line; preferred within a grid cell.
        let stand = F.item("stand", .tvStand, width: 1.6, depth: 0.45, x: 2, z: 0.225)
        func tv(x: Double) -> PlacedItem {
            F.item("tv", .tv, width: 1.2, depth: 0.08, x: x, z: 0.225, mount: .surface, elevation: 0.55)
        }
        let centered = Relationship.centeredOn(item: "tv", target: .item(id: "stand"))
        #expect(try status(centered, [stand, tv(x: 2.79)]) == .holds)
        #expect(try status(centered, [stand, tv(x: 2.81)]) == .broken)
        #expect(try F.check(centered, [stand, tv(x: 2 + c.gridCellSize - 0.01)], in: room).preferencesMet == 1)
        #expect(try F.check(centered, [stand, tv(x: 2 + c.gridCellSize + 0.01)], in: room).preferencesMet == 0)

        // faces: the yaw is the room's direction nearest the bearing to the target: 45° here, and 44° is not it.
        let target = F.item("target", .plant, width: 0.4, depth: 0.4, x: 3, z: 3)
        let faces = Relationship.faces(item: "chair", target: .item(id: "target"), distanceRange: nil)
        #expect(try status(faces, [target, chair(x: 1, z: 1, yaw: 45)]) == .holds)
        #expect(try status(faces, [target, chair(x: 1, z: 1, yaw: 44)]) == .broken)
        #expect(try status(faces, [target, chair(x: 1, z: 1, yaw: 0)]) == .broken)

        // facesFocalPoint: the sense is seatingFacesFocal's acceptable angle, the preference its ideal one.
        func seated(angle: Double) throws -> RelationCheck {
            // A 2 m sofa facing +z, its front's middle at (2, 1.5); the focal point 1 m ahead and to the side.
            let seat = F.item("sofa", .sofa, width: 2, depth: 1, x: 2, z: 1, zone: "media")
            let offset = tan(angle * .pi / 180)
            let screen = F.item("screen", .tv, width: 1, depth: 0.08, x: 2 + offset, z: 2.5, yaw: 180, zone: "media")
            return try F.check(
                .facesFocalPoint(item: "sofa", distanceRange: nil), [seat, screen],
                zones: [Zone(id: "media", purpose: .media, focalPoint: .item(id: "screen"))], in: room)
        }
        let acceptable = c.seatingFacingAngleAcceptable.upperBound
        let ideal = c.seatingFacingAngleIdeal.upperBound
        #expect(try seated(angle: acceptable - 1).status == .holds)
        let turned = try seated(angle: acceptable + 1)
        #expect(turned.status == .broken)
        #expect(turned.reason?.contains("screen") == true)
        #expect(try seated(angle: ideal - 1).preferencesMet == 1)
        let offIdeal = try seated(angle: ideal + 1)
        #expect(offIdeal.status == .holds)
        #expect(offIdeal.preferencesMet == 0 && offIdeal.preferencesTotal == 1)

        // seatedAt: the chair's center within deskChairAtDesk's acceptable 0.30 m of the seat line.
        let desk = F.item("desk", .desk, width: 1.2, depth: 0.6, x: 2, z: 0.3)
        func deskChair(distance: Double, turn: Double = 0) -> PlacedItem {
            // The seat line runs 0.3 m (half the chair's depth) off the desk's front edge at z = 0.6.
            F.item("chair", .deskChair, width: 0.6, depth: 0.6, x: 2, z: 0.9 + distance, yaw: 180 + turn)
        }
        let seatedAt = Relationship.seatedAt(item: "chair", desk: "desk")
        let limit = c.deskChairDistanceAcceptable.upperBound
        #expect(try status(seatedAt, [desk, deskChair(distance: limit - 0.01)]) == .holds)
        #expect(try status(seatedAt, [desk, deskChair(distance: limit + 0.01)]) == .broken)
        let angleLimit = c.deskChairAngleAcceptable.upperBound
        #expect(try status(seatedAt, [desk, deskChair(distance: 0.05, turn: angleLimit - 1)]) == .holds)
        #expect(try status(seatedAt, [desk, deskChair(distance: 0.05, turn: angleLimit + 1)]) == .broken)
        let idealDistance = c.deskChairDistanceIdeal.upperBound
        #expect(try F.check(seatedAt, [desk, deskChair(distance: idealDistance - 0.01)], in: room).preferencesMet == 1)
        #expect(try F.check(seatedAt, [desk, deskChair(distance: idealDistance + 0.01)], in: room).preferencesMet == 0)

        // flanking: one nightstand beside each side of the bed's head third, backs parallel to the bed's.
        let bed = F.item("bed", .bed, width: 1.5, depth: 2, x: 2, z: 1)
        func nightstand(_ id: String, x: Double, z: Double = 0.2, yaw: Double = 0) -> PlacedItem {
            F.item(id, .nightstand, width: 0.5, depth: 0.4, x: x, z: z, yaw: yaw)
        }
        let flanking = Relationship.flanking(items: ["left", "right"], target: .item(id: "bed"))
        let pair = [bed, nightstand("left", x: 0.98), nightstand("right", x: 3.02)]
        let flanked = try F.check(flanking, pair, in: room)
        #expect(flanked.status == .holds)
        #expect(flanked.preferencesMet == 4)
        let head = 2 * c.nightstandHeadShare
        #expect(try status(flanking, [bed, nightstand("left", x: 0.98, z: head - 0.01), pair[2]]) == .holds)
        #expect(try status(flanking, [bed, nightstand("left", x: 0.98, z: head + 0.01), pair[2]]) == .broken)
        #expect(try status(flanking, [bed, nightstand("left", x: 3.02, z: 0.6), pair[2]]) == .broken)
        #expect(try status(flanking, [bed, nightstand("left", x: 0.98, yaw: 2), pair[2]]) == .broken)

        // around: chairs face the table's side, their fronts within 0.30 m of its edge.
        let dining = F.item("table", .diningTable, width: 1.8, depth: 0.9, x: 2, z: 2.44)
        func diner(_ id: String, x: Double, gap: Double, yaw: Double = 180) -> PlacedItem {
            F.item(id, .diningChair, width: 0.45, depth: 0.52, x: x, z: 2.44 + 0.45 + gap + 0.26, yaw: yaw)
        }
        let around = Relationship.around(items: ["a", "b"], target: .item(id: "table"))
        #expect(
            try status(around, [dining, diner("a", x: 1.55, gap: limit - 0.01), diner("b", x: 2.45, gap: 0.1)])
                == .holds)
        #expect(
            try status(around, [dining, diner("a", x: 1.55, gap: limit + 0.01), diner("b", x: 2.45, gap: 0.1)])
                == .broken)
        #expect(
            try status(around, [dining, diner("a", x: 1.55, gap: 0.1, yaw: 170), diner("b", x: 2.45, gap: 0.1)])
                == .broken)
        let evenly = try F.check(
            around, [dining, diner("a", x: 1.55, gap: 0.1), diner("b", x: 2.45, gap: 0.1)], in: room)
        #expect(evenly.preferencesMet == 1)

        // onRug: a seat's front 0.15 m onto the rug; all of a table on it; a bench off it.
        let rug = F.item("rug", .rug, width: 3, depth: 2, height: 0.01, x: 2, z: 2.5)
        func front(onto depth: Double) -> PlacedItem {
            // Facing −z with its front edge `depth` inside the rug's far edge at z = 3.5.
            F.item("sofa", .sofa, width: 2, depth: 0.9, x: 2, z: 3.5 - depth + 0.45, yaw: 180)
        }
        let under = c.rugUnderSeatIdeal.lowerBound
        let fronts = Relationship.onRug(items: ["sofa"], rug: "rug", legs: .front)
        #expect(try status(fronts, [rug, front(onto: under + 0.01)]) == .holds)
        #expect(try status(fronts, [rug, front(onto: under - 0.01)]) == .broken)
        let all = Relationship.onRug(items: ["table"], rug: "rug", legs: .all)
        #expect(try status(all, [rug, F.item("table", .coffeeTable, width: 1, depth: 0.5, x: 2, z: 2.5)]) == .holds)
        #expect(
            try status(all, [rug, F.item("table", .coffeeTable, width: 1, depth: 0.5, x: 3.01, z: 2.5)]) == .broken)
        let off = Relationship.onRug(items: ["bench"], rug: "rug", legs: .off)
        #expect(try status(off, [rug, F.item("bench", .bench, width: 1.2, depth: 0.4, x: 2, z: 1.29)]) == .holds)
        #expect(try status(off, [rug, F.item("bench", .bench, width: 1.2, depth: 0.4, x: 2, z: 1.31)]) == .broken)

        // near and awayFrom carry only preferences.
        let lamp = F.item("lamp", .floorLamp, width: 0.4, depth: 0.4, x: 1, z: 1)
        func other(gap: Double) -> PlacedItem { F.item("other", .plant, width: 0.4, depth: 0.4, x: 1.4 + gap, z: 1) }
        let nearby = Relationship.near(item: "lamp", target: .item(id: "other"), maxDistance: 1)
        #expect(try F.check(nearby, [lamp, other(gap: 0.99)], in: room).preferencesMet == 1)
        let tooFar = try F.check(nearby, [lamp, other(gap: 1.01)], in: room)
        #expect(tooFar.status == .holds && tooFar.preferencesMet == 0 && tooFar.preferencesTotal == 1)
        let away = Relationship.awayFrom(item: "lamp", target: .item(id: "other"), minDistance: 1)
        #expect(try F.check(away, [lamp, other(gap: 1.01)], in: room).preferencesMet == 1)
        #expect(try F.check(away, [lamp, other(gap: 0.99)], in: room).preferencesMet == 0)
    }

    @Test func besideRightIsTheObserversRight() throws {
        // An armchair facing +z: someone in front of it, looking at its front, has +x on their right.
        let chair = F.item("chair", .armchair, width: 0.8, depth: 0.8, x: 2, z: 2)
        let right = Relationship.beside(item: "lamp", target: .item(id: "chair"), side: .right, gapRange: nil)
        let left = Relationship.beside(item: "lamp", target: .item(id: "chair"), side: .left, gapRange: nil)
        let either = Relationship.beside(item: "lamp", target: .item(id: "chair"), side: .either, gapRange: nil)
        func lamp(x: Double, z: Double = 2) -> PlacedItem {
            F.item("lamp", .floorLamp, width: 0.3, depth: 0.3, x: x, z: z)
        }
        #expect(try status(right, [chair, lamp(x: 2.6)]) == .holds)
        #expect(try status(left, [chair, lamp(x: 2.6)]) == .broken)
        #expect(try status(left, [chair, lamp(x: 1.4)]) == .holds)
        #expect(try status(either, [chair, lamp(x: 1.4)]) == .holds)
        // Inside the chair's half width, or ahead of its front, is not beside it.
        #expect(try status(either, [chair, lamp(x: 2.39)]) == .broken)
        #expect(try status(either, [chair, lamp(x: 2.6, z: 2.41)]) == .broken)
        // Turned to face −z, its right is −x.
        let turned = F.item("chair", .armchair, width: 0.8, depth: 0.8, x: 2, z: 2, yaw: 180)
        #expect(try status(right, [turned, lamp(x: 1.4)]) == .holds)
        #expect(try status(right, [turned, lamp(x: 2.6)]) == .broken)
    }

    @Test func aRelationNamingAMissingItemIsPending() throws {
        let sofa = F.item("sofa", .sofa, width: 2, depth: 0.9, x: 2, z: 4, yaw: 180, zone: "media")
        let pending: [(Relationship, [PlacedItem], [Zone])] = [
            (.inFrontOf(item: "table", target: .item(id: "sofa"), gapRange: nil), [sofa], []),
            (
                .inFrontOf(item: "table", target: .item(id: "sofa"), gapRange: nil),
                [F.item("table", .coffeeTable, width: 1, depth: 0.5, x: 2, z: 3)], []
            ),
            (.flanking(items: ["a", "b"], target: .item(id: "bed")), [sofa], []),
            (.around(items: ["a"], target: .item(id: "sofa")), [sofa], []),
            (.onRug(items: ["sofa"], rug: "rug", legs: .front), [sofa], []),
            (
                .seatedAt(item: "chair", desk: "desk"),
                [F.item("chair", .deskChair, width: 0.6, depth: 0.6, x: 1, z: 1)], []
            ),
            (
                .facesFocalPoint(item: "sofa", distanceRange: nil), [sofa],
                [Zone(id: "media", purpose: .media, focalPoint: .item(id: "tv"))]
            ),
            (.againstWall(item: "ghost", wallID: nil), [sofa], []),
        ]
        for (relationship, items, zones) in pending {
            let check = try F.check(relationship, items, zones: zones, in: room)
            #expect(check == RelationCheck(status: .pending, preferencesMet: 0, preferencesTotal: 0, reason: nil))
        }
        // A group relation judges the members that are placed.
        let bed = F.item("bed", .bed, width: 1.5, depth: 2, x: 2, z: 1)
        let one = F.item("a", .nightstand, width: 0.5, depth: 0.4, x: 0.98, z: 0.2)
        #expect(try status(.flanking(items: ["a", "b"], target: .item(id: "bed")), [bed, one]) == .holds)
    }
}
