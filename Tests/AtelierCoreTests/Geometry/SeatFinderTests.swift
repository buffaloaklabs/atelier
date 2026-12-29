import Foundation
import Testing

@testable import AtelierCore

/// A seat's height read from a model (decision 1878), over made-up models of boxes.
struct SeatFinderTests {
    private typealias Box = (min: SIMD3<Double>, max: SIMD3<Double>)

    private static func triangles(_ boxes: [Box]) -> [SeatFinder.Triangle] {
        boxes.flatMap { box -> [SeatFinder.Triangle] in
            [box.min.y, box.max.y].flatMap { y -> [SeatFinder.Triangle] in
                let a = SIMD3(box.min.x, y, box.min.z)
                let b = SIMD3(box.max.x, y, box.min.z)
                let c = SIMD3(box.max.x, y, box.max.z)
                let d = SIMD3(box.min.x, y, box.max.z)
                return [(a, b, c), (a, c, d)]
            }
        }
    }

    /// 2 m wide, 1 m deep and 0.8 m high: a seat at 0.44 m, a back and two arms.
    private static let sofa: [Box] = [
        (SIMD3(-1, 0.1, -0.5), SIMD3(1, 0.44, 0.5)), (SIMD3(-1, 0, -0.5), SIMD3(1, 0.8, -0.25)),
        (SIMD3(-1, 0, -0.5), SIMD3(-0.8, 0.6, 0.5)), (SIMD3(0.8, 0, -0.5), SIMD3(1, 0.6, 0.5)),
    ]
    private static let size = ItemSize(width: 2, depth: 1, height: 0.8)

    private static func height(_ boxes: [Box], _ kind: FurnitureKind = .sofa, _ size: ItemSize = size) -> Double? {
        SeatFinder.seatHeight(in: triangles(boxes), kind: kind, size: size)
    }

    @Test func aSofasSeatIsFoundBelowItsBackAndArms() throws {
        #expect(abs(try #require(Self.height(Self.sofa)) - 0.44) < 1e-9)
    }

    @Test func theBackBehindTheSeatIsMeasured() throws {
        let sofa = try #require(SeatFinder.seat(in: Self.triangles(Self.sofa), kind: .sofa, size: Self.size))
        #expect(abs(sofa.backDepth - 0.25) < 0.02)
        let backless = try #require(
            SeatFinder.seat(
                in: Self.triangles([(SIMD3(-1, 0, -0.5), SIMD3(1, 0.5, 0.5))]), kind: .bed,
                size: ItemSize(width: 2, depth: 1, height: 0.5)))
        #expect(backless.backDepth == 0)
        #expect(backless.leftArm == 0 && backless.rightArm == 0)
    }

    /// Each arm is measured from its own side, over what is in front of the back (decision 1920).
    @Test func theArmsBesideTheSeatAreMeasured() throws {
        func arms(_ boxes: [Box], _ kind: FurnitureKind = .sofa, _ size: ItemSize = Self.size) throws -> (
            left: Double, right: Double
        ) {
            let seat = try #require(SeatFinder.seat(in: Self.triangles(boxes), kind: kind, size: size))
            return (seat.leftArm, seat.rightArm)
        }
        let both = try arms(Self.sofa)
        #expect(abs(both.left - 0.2) < 0.015 && abs(both.right - 0.2) < 0.015)
        // As the model is scaled, so are they.
        let wide = try arms(Self.sofa, .sofa, ItemSize(width: 3, depth: 1, height: 0.8))
        #expect(abs(wide.left - 0.3) < 0.02)
        // A chaise longue has one, on its right; local +x.
        let one = try arms(Array(Self.sofa.dropLast(2)) + [Self.sofa[3]])
        #expect(one.left == 0 && abs(one.right - 0.2) < 0.015)
        // An arm that ends short of the front, as many do.
        let short = try arms(Array(Self.sofa.dropLast(2)) + [(SIMD3(-1, 0, -0.5), SIMD3(-0.8, 0.6, 0.1))])
        #expect(abs(short.left - 0.2) < 0.015 && short.right == 0)
        // An open arm, a rail set in from the side of the box its legs fill, counts from the box's side.
        let rail: [Box] = [
            (SIMD3(-0.3, 0, -0.3), SIMD3(0.3, 0.7, -0.2)), (SIMD3(-0.2, 0, -0.3), SIMD3(0.2, 0.42, 0.3)),
            (SIMD3(-0.27, 0.6, -0.3), SIMD3(-0.22, 0.64, 0.3)), (SIMD3(0.22, 0.6, -0.3), SIMD3(0.27, 0.64, 0.3)),
        ]
        let open = try arms(rail, .diningChair, ItemSize(width: 0.6, depth: 0.6, height: 0.7))
        #expect(abs(open.left - 0.08) < 0.01 && abs(open.right - 0.08) < 0.01)
        // A cushion modeled in the middle is no arm, nor is a seat edge a little higher than its middle.
        let edged: [Box] = [
            (SIMD3(-1, 0, -0.5), SIMD3(1, 0.44, 0.5)), (SIMD3(-1, 0, -0.5), SIMD3(-0.8, 0.48, 0.5)),
        ]
        let none = try arms(edged, .sofa, ItemSize(width: 2, depth: 1, height: 0.48))
        #expect(none.left == 0 && none.right == 0)
    }

    /// What is asked for in a seat's back comes forward to clear it, whichever way the seat faces, and stays put when it
    /// is clear or fits nowhere on the seat (decision 1880).
    @Test(arguments: [0.0, 90, 180, 37]) func whatStandsOnASeatClearsItsBack(yaw: Double) {
        let seat = PlacedItem(
            id: "sofa-1", kind: .sofa, name: "Sofa", size: Self.size, position: Vec2(x: 3, z: 2), yawDegrees: yaw,
            placedBy: .user)
        let forward = Vec2(x: 0, z: 1).rotated(byDegrees: yaw)
        func place(_ depth: Double, _ along: Double) -> Double {
            let rider = PlacedItem(
                id: "pillow-1", kind: .other, name: "Pillow", size: ItemSize(width: 0.5, depth: depth, height: 0.4),
                position: Vec2(x: 0, z: 0), yawDegrees: yaw, placedBy: .user)
            let center = seat.position + forward * along
            let found = SeatFinder.Seat(height: 0.44, backDepth: 0.25)
            return (SeatPlacement.clear(rider, at: center, on: seat, found: found) - seat.position).dot(forward)
        }
        #expect(abs(place(0.2, -0.45) - -0.15) < 1e-9)
        #expect(abs(place(0.2, 0.1) - 0.1) < 1e-9)
        #expect(abs(place(0.8, 0) - 0) < 1e-9)
    }

    @Test func theHeightIsScaledAsTheModelIs() throws {
        let taller = ItemSize(width: 2, depth: 1, height: 1)
        #expect(abs(try #require(Self.height(Self.sofa, .sofa, taller)) - 0.55) < 1e-9)
        let raised = Self.sofa.map { ($0.min + SIMD3(3, 0.2, -4), $0.max + SIMD3(3, 0.2, -4)) }
        #expect(abs(try #require(Self.height(raised)) - 0.44) < 1e-9)
    }

    @Test func aCushionOnTheSeatDoesNotCount() throws {
        let cushioned = Self.sofa + [(SIMD3(-0.7, 0.44, -0.25), SIMD3(-0.2, 0.75, 0.0))]
        #expect(abs(try #require(Self.height(cushioned)) - 0.44) < 1e-9)
    }

    @Test func aBedsMattressMayBeHigherThanASeat() throws {
        let bed: [Box] = [
            (SIMD3(-0.8, 0, -1), SIMD3(0.8, 0.7, 1)), (SIMD3(-0.8, 0, -1), SIMD3(0.8, 1.2, -0.9)),
        ]
        let size = ItemSize(width: 1.6, depth: 2, height: 1.2)
        #expect(abs(try #require(Self.height(bed, .bed, size)) - 0.7) < 1e-9)
        #expect(Self.height(bed, .sofa, size) == nil)
    }

    /// The three shapes of decision 1879: a seat open in front of its short part, slats with gaps and a low seat.
    @Test func openAndLowSeatsAreRead() throws {
        let sectional: [Box] = [
            (SIMD3(-1.2, 0, -0.7), SIMD3(1.2, 0.8, -0.4)), (SIMD3(-1.2, 0, -0.4), SIMD3(1.2, 0.45, 0.15)),
            (SIMD3(0.5, 0, 0.15), SIMD3(1.2, 0.45, 0.7)),
        ]
        let size = ItemSize(width: 2.4, depth: 1.4, height: 0.8)
        #expect(abs(try #require(Self.height(sectional, .sectional, size)) - 0.45) < 1e-9)

        let slats = (0..<20).map { index -> Box in
            let z = -1 + 0.1 * Double(index)
            return (SIMD3(-0.5, 0.8, z), SIMD3(0.5, 0.86, z + 0.05))
        }
        let posts: [Box] = [(SIMD3(-0.52, 0, -1), SIMD3(-0.5, 1.15, 1)), (SIMD3(0.5, 0, -1), SIMD3(0.52, 1.15, 1))]
        let bed = ItemSize(width: 1.04, depth: 2, height: 1.15)
        #expect(abs(try #require(Self.height(slats + posts, .bed, bed)) - 0.86) < 1e-9)

        let low: [Box] = [
            (SIMD3(-0.3, 0, -0.25), SIMD3(0.3, 0.19, 0.25)), (SIMD3(-0.3, 0, -0.25), SIMD3(0.3, 0.55, -0.1)),
        ]
        let small = ItemSize(width: 0.6, depth: 0.5, height: 0.55)
        #expect(abs(try #require(Self.height(low, .armchair, small)) - 0.19) < 1e-9)
    }

    @Test func nothingIsGuessed() {
        // A plain block has no seat, nor has a table; an L open in the middle of its front shows too little.
        #expect(Self.height([(SIMD3(-1, 0, -0.5), SIMD3(1, 0.8, 0.5))]) == nil)
        #expect(Self.height(Self.sofa, .coffeeTable) == nil)
        #expect(
            Self.height([
                (SIMD3(-1, 0, -0.5), SIMD3(1, 0.8, -0.3)), (SIMD3(-1, 0, -0.3), SIMD3(1, 0.44, -0.05)),
                (SIMD3(-1, 0, -0.05), SIMD3(-0.4, 0.44, 0.5)),
            ]) == nil)
        // A slope from the floor to the back shares no height.
        let slope: [SeatFinder.Triangle] = [
            (SIMD3(-1, 0.8, -0.5), SIMD3(1, 0.8, -0.5), SIMD3(1, 0, 0.5)),
            (SIMD3(-1, 0.8, -0.5), SIMD3(1, 0, 0.5), SIMD3(-1, 0, 0.5)),
        ]
        #expect(SeatFinder.seatHeight(in: slope, kind: .sofa, size: Self.size) == nil)
        #expect(SeatFinder.seatHeight(in: [], kind: .sofa, size: Self.size) == nil)
        let broken: [SeatFinder.Triangle] = [(SIMD3(.nan, 0, 0), SIMD3(1, 0, 0), SIMD3(0, 0, 1))]
        #expect(SeatFinder.seatHeight(in: broken, kind: .sofa, size: Self.size) == nil)
    }
}
