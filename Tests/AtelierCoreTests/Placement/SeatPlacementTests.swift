import Foundation
import Testing

@testable import AtelierCore

/// Where on a seat a thing stands (decisions 1920 to 1922), on a sofa 2 m wide and 1 m deep with a back 0.25 m deep and
/// two arms 0.2 m wide, turned four ways. Places are in the sofa's own frame, its front toward +z.
struct SeatPlacementTests {
    private static let found = SeatFinder.Seat(height: 0.44, backDepth: 0.25, leftArm: 0.2, rightArm: 0.2)

    private static func seat(_ yaw: Double) -> PlacedItem {
        PlacedItem(
            id: "sofa-1", kind: .sofa, name: "Sofa", size: ItemSize(width: 2, depth: 1, height: 0.8),
            position: Vec2(x: 3, z: 2), yawDegrees: yaw, placedBy: .user)
    }

    private static func pillow(_ yaw: Double, width: Double = 0.5, depth: Double = 0.2) -> PlacedItem {
        PlacedItem(
            id: "pillow-1", kind: .other, name: "Pillow", size: ItemSize(width: width, depth: depth, height: 0.4),
            position: .zero, yawDegrees: yaw, placedBy: .user)
    }

    private static func room(_ spot: Vec2, _ yaw: Double) -> Vec2 {
        seat(yaw).position + spot.rotated(byDegrees: yaw)
    }

    private static func isClose(_ a: Vec2, _ b: Vec2) -> Bool { a.distance(to: b) < 1e-9 }

    @Test(arguments: [0.0, 90, 180, 37]) func whatStandsOnASeatClearsItsArms(yaw: Double) {
        func place(_ x: Double, _ z: Double, width: Double = 0.5) -> Vec2 {
            SeatPlacement.clear(
                Self.pillow(yaw, width: width), at: Self.room(Vec2(x: x, z: z), yaw), on: Self.seat(yaw),
                found: Self.found)
        }
        func expect(_ got: Vec2, _ x: Double, _ z: Double) {
            #expect(Self.isClose(got, Self.room(Vec2(x: x, z: z), yaw)), "\(got)")
        }
        expect(place(-0.9, 0.1), -0.55, 0.1)
        expect(place(0.9, 0.1), 0.55, 0.1)
        // Into the corner of the back and an arm.
        expect(place(0.95, -0.45), 0.55, -0.15)
        #expect(place(0.3, 0.1) == Self.room(Vec2(x: 0.3, z: 0.1), yaw))
        // Too wide to lie between the arms: it stays across the seat, and still clears the back.
        expect(place(0.1, -0.45, width: 1.7), 0.1, -0.15)
    }

    /// With no arm on a side a thing may hang over that edge.
    @Test func anOpenSideHoldsNothingBack() {
        let found = SeatFinder.Seat(height: 0.44, backDepth: 0.25, leftArm: 0.2)
        let over = Self.room(Vec2(x: 0.9, z: 0.1), 0)
        #expect(SeatPlacement.clear(Self.pillow(0), at: over, on: Self.seat(0), found: found) == over)
    }

    @Test(arguments: [0.0, 90, 180, 37]) func aNudgeStopsAtTheBackAndTheArms(yaw: Double) {
        func nudge(from start: Vec2, by offset: Vec2, depth: Double = 0.2) -> Vec2 {
            SeatPlacement.stopping(
                Self.pillow(yaw, depth: depth), from: Self.room(start, yaw), by: offset.rotated(byDegrees: yaw),
                on: Self.seat(yaw), found: Self.found)
        }
        func expect(_ got: Vec2, _ x: Double, _ z: Double) {
            #expect(Self.isClose(got, Self.room(Vec2(x: x, z: z), yaw)), "\(got)")
        }
        // A foot at once does not jump the back or an arm.
        expect(nudge(from: Vec2(x: 0, z: 0), by: Vec2(x: 0, z: -0.6)), 0, -0.15)
        expect(nudge(from: Vec2(x: 0.5, z: 0), by: Vec2(x: 0.6, z: 0)), 0.55, 0)
        expect(nudge(from: Vec2(x: -0.5, z: 0), by: Vec2(x: -0.6, z: 0)), -0.55, 0)
        // The front is open.
        expect(nudge(from: Vec2(x: 0, z: 0.3), by: Vec2(x: 0, z: 0.4)), 0, 0.7)
        // Held where it is, to the last bit.
        let resting = Self.room(Vec2(x: 0, z: -0.15), yaw)
        let held = SeatPlacement.stopping(
            Self.pillow(yaw), from: resting, by: Vec2(x: 0, z: -0.0254).rotated(byDegrees: yaw), on: Self.seat(yaw),
            found: Self.found)
        #expect(held == resting)
        // Pressed into the back by a typed place, it goes no deeper, slides along it and comes out.
        expect(nudge(from: Vec2(x: 0, z: -0.3), by: Vec2(x: 0, z: -0.05)), 0, -0.3)
        expect(nudge(from: Vec2(x: 0, z: -0.3), by: Vec2(x: 0.1, z: 0)), 0.1, -0.3)
        expect(nudge(from: Vec2(x: 0, z: -0.3), by: Vec2(x: 0, z: 0.05)), 0, -0.25)
        // Too deep for the seat, it goes where it is told.
        expect(nudge(from: Vec2(x: 0, z: 0), by: Vec2(x: 0, z: -0.1), depth: 0.8), 0, -0.1)
    }

    /// One after another they fill the row beside the first, then the next row, and the last, with no room, stays.
    @Test(arguments: [0.0, 90, 180, 37]) func pillowsStandClearOfEachOther(yaw: Double) {
        let seat = Self.seat(yaw)
        var pillow = Self.pillow(yaw)
        var others: [OrientedBox] = []
        var spots: [Vec2] = []
        for _ in 0..<10 {
            let spot = SeatPlacement.clear(
                pillow, at: seat.position, of: others, on: seat, found: Self.found)
            pillow.position = spot
            others.append(pillow.footprint)
            spots.append((spot - seat.position).rotated(byDegrees: -yaw))
        }
        // Three fit between the arms, 1.6 m apart, and three rows between the back and the front.
        let expected = [
            (0, 0), (0.5, 0), (-0.5, 0), (0, 0.2), (0.5, 0.2), (-0.5, 0.2), (0, 0.4), (0.5, 0.4), (-0.5, 0.4), (0, 0),
        ].map { Vec2(x: $0.0, z: $0.1) }
        for (spot, wanted) in zip(spots, expected) { #expect(spot.distance(to: wanted) < 1e-9, "\(spot) \(wanted)") }
    }

    @Test func aSeatWithNoModelHasABackAndNoArms() {
        let seat = SeatPlacement.drawnSeat(of: Self.seat(0))
        #expect(seat == SeatFinder.Seat(height: Stacking.seatHeight, backDepth: 0.2))
        #expect(seat.leftArm == 0 && seat.rightArm == 0)
    }
}
