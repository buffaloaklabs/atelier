import Foundation
import Testing

@testable import AtelierCore

/// The free runs along each wall where an item of a given depth can stand against it (`WallSlots`).
struct WallSlotsTests {
    static func prepared(_ name: String) throws -> PreparedRoom {
        try PreparedRoom(fixtureCatalog.room(name))
    }

    static func runs(_ slots: [WallSlot], on wallID: String) -> [(Double, Double)] {
        slots.filter { $0.wallID == wallID }.map { ($0.start, $0.end) }
    }

    static func expectRuns(
        _ slots: [WallSlot], on wallID: String, _ expected: [(Double, Double)], within tolerance: Double = 1e-6,
        sourceLocation: SourceLocation = #_sourceLocation
    ) {
        let runs = runs(slots, on: wallID)
        #expect(runs.count == expected.count, "\(wallID): \(runs)", sourceLocation: sourceLocation)
        for (run, want) in zip(runs, expected) {
            #expect(
                isClose(run.0, want.0, within: tolerance) && isClose(run.1, want.1, within: tolerance),
                "\(wallID): \(runs) against \(expected)", sourceLocation: sourceLocation)
        }
    }

    /// The band `depth` deep along `slot`'s wall, from its start to its end.
    static func band(of slot: WallSlot, in room: Room, depth: Double) throws -> ConvexShape {
        let wall = try #require(room.wall(slot.wallID))
        let a = wall.segment.point(at: slot.start)
        let b = wall.segment.point(at: slot.end)
        let inward = wall.inwardNormal * depth
        return ConvexShape(vertices: [a, b, b + inward, a + inward])
    }

    @Test func wallSlotsSkipOpeningsFeaturesAndPlacedItems() throws {
        // living-rect: 0.45 m deep and 0.9 m tall, above the windows' 0.76 m sills plus 0.10 m.
        let rect = try Self.prepared("living-rect")
        let slots = WallSlots.find(in: rect, occupied: [], depth: 0.45, height: 0.9)
        Self.expectRuns(slots, on: "wall-1", [(0, 1.5), (2.7, 4.88)])  // window-1
        Self.expectRuns(slots, on: "wall-2", [(0, 4.27)])
        // window-2, then door-1's swing, whose hinge stands 0.3 m from wall-3 and whose leaf reaches 0.91 m out.
        Self.expectRuns(slots, on: "wall-3", [(0, 1.8), (2.8, 3.97)])
        Self.expectRuns(slots, on: "wall-4", [(0, 0.3), (1.21, 4.27)])  // door-1, its approach and swing
        #expect(slots.map(\.wallID) == ["wall-1", "wall-1", "wall-2", "wall-3", "wall-3", "wall-4", "wall-4"])

        // Low enough, the windows do not stop it.
        let low = WallSlots.find(in: rect, occupied: [], depth: 0.45, height: 0.8)
        Self.expectRuns(low, on: "wall-1", [(0, 4.88)])

        // A sofa 2 m wide on wall-2 takes its span.
        let sofa = OrientedBox(center: Vec2(x: 2, z: 4.88 - 0.45), width: 2, depth: 0.9, yawDegrees: 180)
        let beside = WallSlots.find(in: rect, occupied: [sofa], depth: 0.45, height: 0.9)
        Self.expectRuns(beside, on: "wall-2", [(0, 1), (3, 4.27)])
        Self.expectRuns(beside, on: "wall-1", [(0, 1.5), (2.7, 4.88)])

        // living-l-shaped: the fireplace on wall-2, the passage in wall-3, the door in wall-6 and its swing, which also
        // reaches the notch's wall-5.
        let lShaped = try Self.prepared("living-l-shaped")
        let lSlots = WallSlots.find(in: lShaped, occupied: [], depth: 0.45, height: 0.9)
        Self.expectRuns(lSlots, on: "wall-1", [(0, 5)])
        Self.expectRuns(lSlots, on: "wall-2", [(0, 2.25), (3.75, 6)])
        Self.expectRuns(lSlots, on: "wall-3", [(0, 0.8), (2, 3)])
        Self.expectRuns(lSlots, on: "wall-4", [(0, 2.5)])
        Self.expectRuns(lSlots, on: "wall-5", [(0, 1.09)])
        Self.expectRuns(lSlots, on: "wall-6", [(0, 0.4), (1.31, 3.5)])
    }

    @Test func slotsOnABayWallAreAt45Degrees() throws {
        let prepared = try Self.prepared("bedroom-bay")
        let room = prepared.room
        let window = try #require(room.opening("window-3"))
        let wall = try #require(room.wall("wall-5"))
        let low = window.sillHeight + RuleConstants.standard.windowSillAllowance - 0.05
        let slots = WallSlots.find(in: prepared, occupied: [], depth: 0.4, height: low)
        let onBay = try #require(slots.first { $0.wallID == "wall-5" })
        #expect(onBay.end - onBay.start > 0.7, "\(onBay)")
        // A 1.8 m bookshelf would block window-3 or window-2 wherever it stood on the wall: beside window-3's zone is
        // 0.13 m, shorter than any item (`WallSlots.minimumLength`).
        let tall = WallSlots.find(in: prepared, occupied: [], depth: 0.35, height: 1.8)
        #expect(tall.allSatisfy { $0.wallID != "wall-5" }, "\(tall.filter { $0.wallID == "wall-5" })")
        // An item placed in the slot at `yaw(backTo:)` is against the wall and on one of the room's directions.
        let yaw = RoomDirections.yaw(backTo: wall)
        #expect(isClose(yaw, 225), "\(yaw)")
        let middle = wall.segment.point(at: (onBay.start + onBay.end) / 2)
        let bench = PlacedItem(
            id: "bench-1", kind: .bench, name: "bench-1", size: ItemSize(width: 0.6, depth: 0.4, height: low),
            position: middle + wall.inwardNormal * 0.2, yawDegrees: yaw, elevation: 0, mount: .floor, locked: false,
            placedBy: .designer)
        #expect(RoomDirections.isAgainst(bench, wall, constants: .standard))
        #expect(RoomDirections(room).yaws.contains { isClose($0, yaw, within: 1e-6) })
        let report = RuleCatalog.standard.evaluate(room: room, layout: makeLayout(items: [bench], roomID: room.id))
        #expect(report.failingHardRules.isEmpty, "\(report.failingHardRules)")
    }

    @Test func slotsLeaveTheClosetDoorsApproachClear() throws {
        let prepared = try Self.prepared("bedroom-bay")
        let room = prepared.room
        let closet = try #require(room.opening("closet-1"))
        #expect(closet.kind == .closetDoor && closet.wallID == "wall-1")
        let approach = try #require(
            DoorApproachClearRule.approachArea(of: closet, in: room, depth: RuleConstants.standard.doorApproachDepth))
        let slots = WallSlots.find(in: prepared, occupied: [], depth: 0.5, height: 0.9)
        // Nothing on wall-1 between 0.6 and 2.4 m, and no slot's band enters the approach.
        for slot in slots where slot.wallID == "wall-1" {
            #expect(slot.end <= 0.6 + 1e-9 || slot.start >= 2.4 - 1e-9, "\(slot)")
        }
        #expect(slots.contains { $0.wallID == "wall-1" && $0.start < 0.6 })
        for slot in slots {
            let band = try Self.band(of: slot, in: room, depth: 0.5)
            #expect(approach.clipped(to: band).area <= 1e-9, "\(slot)")
        }
    }

    @Test func noRunIsShorterThanTheNarrowestFloorItem() throws {
        let narrowest = [FurnitureKind.plant, .floorLamp, .other].map(\.typicalSize.width.lowerBound)
        #expect(narrowest.allSatisfy { $0 == WallSlots.minimumLength })
        let floorKinds = FurnitureKind.allCases.filter {
            ![.rug, .tv, .wallArt, .mirror, .wallLamp, .tableLamp, .ceilingLight].contains($0)
        }
        #expect(floorKinds.allSatisfy { $0.typicalSize.width.lowerBound >= WallSlots.minimumLength })
        for name in fixtureCatalog.rooms() {
            let slots = WallSlots.find(in: try Self.prepared(name), occupied: [], depth: 0.35, height: 1.8)
            #expect(slots.allSatisfy { $0.length >= WallSlots.minimumLength - 1e-9 }, "\(name)")
        }
    }

    @Test func aSlotHoldsAnItemTheHardRulesAccept() throws {
        let rules: [RuleID] = [
            "containment", "noOverlap", "fixedFeatureClear", "doorSwingClear", "doorApproachClear", "fireplaceClear",
        ]
        var tried = 0
        for name in fixtureCatalog.rooms() {
            let prepared = try Self.prepared(name)
            let room = prepared.room
            for slot in WallSlots.find(in: prepared, occupied: [], depth: 0.45, height: 0.9)
            where slot.end - slot.start >= 0.6 {
                let wall = try #require(room.wall(slot.wallID))
                let middle = wall.segment.point(at: (slot.start + slot.end) / 2)
                let item = PlacedItem(
                    id: "cabinet-1", kind: .other, name: "cabinet-1",
                    size: ItemSize(width: 0.6, depth: 0.45, height: 0.9),
                    position: middle + wall.inwardNormal * (0.02 + 0.225), yawDegrees: RoomDirections.yaw(backTo: wall),
                    elevation: 0, mount: .floor, locked: false, placedBy: .designer)
                let report = RuleCatalog.standard.evaluate(
                    prepared: prepared, layout: makeLayout(items: [item], roomID: room.id), mode: .hardOnly)
                for rule in rules {
                    #expect(report.failures(rule).isEmpty, "\(name) \(slot): \(rule)")
                }
                tried += 1
            }
        }
        #expect(tried > 30, "\(tried)")
    }
}

extension WallSlotsTests {
    @Test func wallMountedRunsSkipOnlyWhatMeetsTheirHeight() throws {
        // living-rect, a piece 0.1 m deep hanging from 0.9 m to 1.7 m: the windows' 0.76 to 2.13 m and door-1's 0 to
        // 2.03 m meet it, so their spans are taken; door-1's approach area and swing, which a floor item keeps clear
        // of, are not.
        let rect = try Self.prepared("living-rect")
        let slots = WallSlots.findForWallMount(in: rect, occupied: [], depth: 0.1, bottom: 0.9, top: 1.7)
        Self.expectRuns(slots, on: "wall-1", [(0, 1.5), (2.7, 4.88)])
        Self.expectRuns(slots, on: "wall-2", [(0, 4.27)])
        Self.expectRuns(slots, on: "wall-3", [(0, 1.8), (2.8, 4.88)])
        Self.expectRuns(slots, on: "wall-4", [(0, 0.3), (1.21, 4.27)])

        // Above the windows' heads and the door's, nothing in the walls stops it.
        let high = WallSlots.findForWallMount(in: rect, occupied: [], depth: 0.1, bottom: 2.15, top: 2.4)
        for wall in ["wall-1", "wall-3"] { Self.expectRuns(high, on: wall, [(0, 4.88)]) }
        for wall in ["wall-2", "wall-4"] { Self.expectRuns(high, on: wall, [(0, 4.27)]) }

        // A box the caller passes (one whose height meets the piece's) takes its span, as for a floor item.
        let shelf = OrientedBox(center: Vec2(x: 2, z: 4.88 - 0.15), width: 1, depth: 0.3, yawDegrees: 180)
        let beside = WallSlots.findForWallMount(in: rect, occupied: [shelf], depth: 0.1, bottom: 0.9, top: 1.7)
        // Shrunk by `containmentTolerance` on every side, as `noOverlap` allows a piece 1 cm into it.
        Self.expectRuns(beside, on: "wall-2", [(0, 1.51), (2.49, 4.27)])

        // living-l-shaped: the fireplace on wall-2 and its clear area do not block a piece hung above them.
        let shaped = try Self.prepared("living-l-shaped")
        let floor = WallSlots.find(in: shaped, occupied: [], depth: 0.1, height: 0.6)
        let wall = WallSlots.findForWallMount(in: shaped, occupied: [], depth: 0.1, bottom: 1.0, top: 1.6)
        let length = try #require(shaped.room.wall("wall-2")).length
        #expect(Self.runs(floor, on: "wall-2").count == 2, "\(Self.runs(floor, on: "wall-2"))")
        Self.expectRuns(wall, on: "wall-2", [(0, length)])
    }

    /// In each fixture room, a wall piece slid along each long enough wall in 1 cm steps beside a placed piece at its
    /// height (a floor piece standing on the wall, another wall piece, a mirror 0.02 m deep, a box 0.015 m long): a
    /// pose the wall-mount runs offer passes `noOverlap`, and a pose `noOverlap` accepts lies in a run, so the runs
    /// refuse no piece within 1 cm of another that the rule accepts (decisions-log entry 171's difference).
    @Test(arguments: [
        "bedroom-bay", "bedroom-rect", "dining-rect", "living-dining-open", "living-l-shaped",
        "living-narrow", "living-rect", "office-small",
    ])
    func wallMountRunsAgreeWithNoOverlap(room name: String) throws {
        let prepared = try Self.prepared(name)
        let tolerance = prepared.constants.containmentTolerance
        let (width, depth, bottom, top) = (0.6, 0.05, 1.0, 1.5)
        let clear = WallSlots.findForWallMount(in: prepared, occupied: [], depth: depth, bottom: bottom, top: top)
        var checked = 0
        for wall in prepared.room.walls {
            // The placed piece stands in the middle of the wall's longest clear run, if it holds both pieces side by
            // side with room to slide.
            guard let run = clear.filter({ $0.wallID == wall.id }).max(by: { $0.length < $1.length }),
                run.length >= 2.4
            else { continue }
            let yaw = RoomDirections.yaw(backTo: wall)
            let direction = wall.segment.direction
            let inward = wall.inwardNormal
            func box(at offset: Double, width: Double, depth: Double) -> OrientedBox {
                OrientedBox(
                    center: wall.start + direction * offset + inward * (depth / 2), width: width, depth: depth,
                    yawDegrees: yaw)
            }
            let middle = (run.start + run.end) / 2
            // A floor piece standing on the wall, a wall piece, a mirror at the 0.02 m its kind starts at, and a box
            // 0.015 m long along the wall, between the tolerance and twice it.
            for placed in [
                box(at: middle, width: 0.8, depth: 0.4), box(at: middle, width: 0.9, depth: 0.08),
                box(at: middle, width: 0.6, depth: 0.02), box(at: middle, width: 0.015, depth: 0.3),
            ] {
                let runs = WallSlots.findForWallMount(
                    in: prepared, occupied: [placed], depth: depth, bottom: bottom, top: top
                ).filter { $0.wallID == wall.id }
                var offset = run.start + width / 2
                while offset <= run.end - width / 2 + 1e-9 {
                    let piece = box(at: offset, width: width, depth: depth)
                    let penetration =
                        piece.shape.minimumTranslation(awayFrom: placed.shape)?.length ?? 0
                    let accepted = penetration <= tolerance + 1e-9
                    let offered = runs.contains {
                        offset - width / 2 >= $0.start - 1e-6 && offset + width / 2 <= $0.end + 1e-6
                    }
                    #expect(
                        offered == accepted,
                        "\(name) \(wall.id) at \(offset): runs \(offered), noOverlap \(accepted), \(penetration)")
                    checked += 1
                    offset += 0.01
                }
            }
        }
        #expect(checked > 0)
    }
}
