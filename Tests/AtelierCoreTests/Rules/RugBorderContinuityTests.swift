import Foundation
import Testing

@testable import AtelierCore

/// Fix round 1 of Task 6b: `rugSizing`'s border reading moves by millimeters under a small turn, and a rug laid over a
/// floor-blocking feature reads no border at any yaw.
struct RugBorderContinuityTests {
    /// The rug's border reading in `layout` with the rug turned to `yaw`.
    static func border(_ room: Room, _ layout: Layout, rug: String, yaw: Double) throws -> Double {
        var layout = layout
        let index = try #require(layout.items.firstIndex { $0.id == rug })
        layout.items[index].yawDegrees = yaw
        let context = RuleContext(room: room, layout: layout)
        let measurements = RugSizingRule().border(of: layout.items[index], in: context)
        return try #require(measurements.first { $0.key == "borderToWall" }).value
    }

    /// `living-rect/good`'s rug, 3.1 × 2.2 m, turned about its center: the nearest border moves by no more than the
    /// rug's half-diagonal times the sine of the turn, plus a millimeter.
    @Test(arguments: [0.1, 1.0, 3.0])
    func aSmallTurnMovesTheBorderBySoLittle(degrees: Double) throws {
        let room = try fixtureCatalog.room("living-rect")
        let layout = try fixtureCatalog.layout(room: "living-rect", variant: "good")
        let square = try Self.border(room, layout, rug: "rug-1", yaw: 0)
        let bound = (3.1 * 3.1 + 2.2 * 2.2).squareRoot() / 2 * sin(degrees * .pi / 180) + 0.001
        for yaw in [degrees, 360 - degrees] {
            let turned = try Self.border(room, layout, rug: "rug-1", yaw: yaw)
            #expect(abs(turned - square) <= bound, "\(yaw)°: \(square) → \(turned), bound \(bound)")
        }
    }

    /// A rug whose side runs over `living-dining-open`'s column (x 4.0 to 4.4, z 1.6 to 2.0) has no border, square or
    /// turned, where the sweep from inside the column read the wall beyond it square and the column turned.
    @Test(arguments: [0.0, 0.1, 359.9, 1.0])
    func aRugOverAColumnHasNoBorder(yaw: Double) throws {
        let room = try fixtureCatalog.room("living-dining-open")
        let rug = makeItem(
            id: "rug-1", kind: .rug, size: ItemSize(width: 2.6, depth: 1.85, height: 0.01),
            position: Vec2(x: 3.0325, z: 1.725))
        let layout = makeLayout(items: [rug], roomID: room.id)
        #expect(try Self.border(room, layout, rug: "rug-1", yaw: yaw) == 0)
    }

    /// Moved clear of the column, the same rug reads the gap to it, and the gap grows smoothly as it moves away.
    @Test func aRugBesideAColumnReadsTheGap() throws {
        let room = try fixtureCatalog.room("living-dining-open")
        func reading(rightEdge: Double) throws -> Double {
            let rug = makeItem(
                id: "rug-1", kind: .rug, size: ItemSize(width: 2.6, depth: 1.85, height: 0.01),
                position: Vec2(x: rightEdge - 1.3, z: 1.725))
            return try Self.border(room, makeLayout(items: [rug], roomID: room.id), rug: "rug-1", yaw: 0)
        }
        #expect(isClose(try reading(rightEdge: 3.9), 0.1, within: 1e-9))
        #expect(isClose(try reading(rightEdge: 3.95), 0.05, within: 1e-9))
        #expect(try reading(rightEdge: 4.01) == 0)
    }
}

/// Fix round 2 of Task 6b: the room-size reading fades in over `roomRugReachRamp` instead of switching on at
/// `roomRugReach`.
struct RoomRugReachRampTests {
    /// `living-rect/good` with `rug-1` stretched toward wall-4 so that its widest border, to wall-4, is `widest`: x 0.5
    /// to 3.6 and z from `widest` to 4.2 (its other borders are 0.5, 0.67 and 0.68 m).
    static func finding(widest: Double) throws -> RuleFinding {
        let room = try fixtureCatalog.room("living-rect")
        var layout = try fixtureCatalog.layout(room: "living-rect", variant: "good")
        let index = try #require(layout.items.firstIndex { $0.id == "rug-1" })
        layout.items[index].position = Vec2(x: 2.05, z: (widest + 4.2) / 2)
        layout.items[index].size.depth = 4.2 - widest
        return try #require(RugSizingRule().evaluate(RuleContext(room: room, layout: layout)).first)
    }

    @Test func crossingTheReachInMillimeterStepsHasNoStep() throws {
        var previous: Double?
        for millimeters in 850...1050 {
            let score = try #require(try Self.finding(widest: Double(millimeters) / 1000).score)
            if let previous {
                // Inside the ramp the score rises 0.01 per millimeter; below the reach it falls 1/300 per millimeter.
                #expect(abs(score - previous) <= 0.0101, "\(millimeters) mm: \(previous) → \(score)")
            }
            previous = score
        }
    }

    @Test(arguments: [(0.90, 0.0), (0.95, 0.5), (1.00, 1.0), (0.75, 0.5)])
    func theRampBlendsTheWidestBorder(widest: Double, score: Double) throws {
        let finding = try Self.finding(widest: widest)
        #expect(isClose(try #require(finding.score), score, within: 1e-6), "\(finding.message)")
        let share = finding.measurements.first { $0.key == "roomRugShare" }?.value
        if widest > 0.9 && widest < 1.0 {
            #expect(isClose(try #require(share), (1.0 - widest) / 0.1, within: 1e-6))
        } else {
            #expect(share == nil)
        }
        #expect(RuleConstants.standard.roomRugReachRamp == 0.10)
    }
}
