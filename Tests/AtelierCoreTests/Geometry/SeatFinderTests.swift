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
