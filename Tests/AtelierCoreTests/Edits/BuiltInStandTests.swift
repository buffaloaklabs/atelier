import Foundation
import Testing

@testable import AtelierCore

/// Items on the built-ins of a made-up kitchen, `dining-cabinets`: a run of base cabinets along `wall-1`, 0.914 m high,
/// wall cabinets over the first three, a tall cabinet and an island at (2.13, 1.5).
enum CounterSamples {
    static let height = 0.914

    static func room() throws -> PreparedRoom { try PreparedRoom(fixtureCatalog.room("dining-cabinets")) }

    static func lamp(
        _ id: String = "lamp-1", at position: Vec2, elevation: Double = height, by: PlacedItem.PlacedBy = .user
    )
        -> PlacedItem
    {
        PlacedItem(
            id: id, kind: .tableLamp, name: id, size: ItemSize(width: 0.3, depth: 0.3, height: 0.4),
            position: position, yawDegrees: 0, elevation: elevation, mount: .surface, locked: false, placedBy: by)
    }

    /// The good dining room with a crate on the floor at the open end of the room.
    static func layout(adding items: [PlacedItem] = []) throws -> Layout {
        var layout = try fixtureCatalog.layout(room: "dining-cabinets", variant: "good")
        layout.items += [StackSamples.box("crate-1", at: Vec2(x: 1.0, z: 3.9))] + items
        return layout
    }

    static func builtIns(_ layout: Layout, in room: PreparedRoom) -> [String: String] {
        Resting.builtIns(
            under: layout.items, in: room.room, tolerance: RuleConstants.standard.restingTolerance)
    }

    static func supported(_ id: String, _ layout: Layout, in room: PreparedRoom) -> RuleFinding? {
        RuleCatalog.standard.evaluate(prepared: room, layout: layout).findings.first {
            $0.ruleID == "surfaceSupported" && $0.itemIDs == [id]
        }
    }

    /// `room` with `change` made to its fixed features.
    static func changed(_ room: PreparedRoom, _ change: (inout [FixedFeature]) -> Void) throws -> PreparedRoom {
        var changed = room.room
        change(&changed.fixedFeatures)
        return try PreparedRoom(changed)
    }
}

/// Standing a piece on a built-in (decisions 1843 to 1847).
struct BuiltInStandTests {
    typealias Counter = CounterSamples

    @Test func aPieceTooTallForTheWallCabinetAboveIsMeasured() throws {
        let room = try Counter.room().room
        func above(_ height: Double, at position: Vec2, elevation: Double = Counter.height) -> (String, Double)? {
            var lamp = Counter.lamp(at: position, elevation: elevation)
            lamp.size.height = height
            return Stacking.builtInAbove(lamp, in: room).map { ($0.feature.id, $0.depth) }
        }
        let under = try #require(room.fixedFeatures.first { $0.id == "wallCabinet-1" }).footprint.center
        // The cabinet hangs 0.458 m over the counter.
        #expect(above(0.4, at: under) == nil && above(0.458, at: under) == nil)
        let tall = try #require(above(0.6, at: under))
        #expect(tall.0 == "wallCabinet-1" && abs(tall.1 - 0.142) < 1e-9)
        // A tall piece on the floor there meets it too; one on top of it, on the island or on the bare counter does not.
        #expect(above(1.8, at: under, elevation: 0) != nil)
        #expect(above(0.3, at: under, elevation: 1.372 + 0.762) == nil)
        #expect(above(1.2, at: Vec2(x: 2.13, z: 1.5)) == nil && above(1.2, at: Vec2(x: 0.3, z: 2.0)) == nil)
    }

    @Test func aWallCabinetNobodyGaveAHeightSaysNothing() throws {
        var room = try Counter.room().room
        let index = try #require(room.fixedFeatures.firstIndex { $0.id == "wallCabinet-1" })
        room.fixedFeatures[index].elevation = nil
        var lamp = Counter.lamp(at: room.fixedFeatures[index].footprint.center)
        lamp.size.height = 0.6
        #expect(Stacking.builtInAbove(lamp, in: room) == nil)
    }

    @Test func aPieceStandsOnABaseCabinetAndBlocksNothing() throws {
        let room = try Counter.room()
        let start = try Counter.layout()
        let layout = try StackSamples.edit([.stand(itemID: "crate-1", on: "baseCabinet-2")], start, in: room)
        let crate = try #require(layout.item("crate-1"))
        #expect(crate.mount == .surface && crate.elevation == Counter.height)
        #expect(crate.position == Vec2(x: 0.305, z: 0.9) && crate.placedBy == .user)
        #expect(Counter.builtIns(layout, in: room) == ["crate-1": "baseCabinet-2"])
        #expect(layout.schemaVersion == (try start.validated(in: room.room)).schemaVersion)
        let report = RuleCatalog.standard.evaluate(prepared: room, layout: layout)
        #expect(report.isValid)
        let finding = try #require(Counter.supported("crate-1", layout, in: room))
        #expect(finding.status == .pass && finding.featureIDs == ["baseCabinet-2"])
        #expect(finding.message == "crate-1 rests on baseCabinet-2.")
        // Nothing but the one finding about the crate differs from the room without it.
        let without = try StackSamples.edit([.remove(itemID: "crate-1")], start, in: room)
        let plain = RuleCatalog.standard.evaluate(prepared: room, layout: without)
        func failing(_ report: RuleReport) -> [String] {
            report.findings.filter { $0.status == .fail }.map { "\($0.ruleID) \($0.message)" }
        }
        #expect(failing(report) == failing(plain))
    }

    @Test func aModelsItemAtACountersHeightStillRestsOnNothing() throws {
        let room = try Counter.room()
        let point = Vec2(x: 0.305, z: 0.9)
        for author in [PlacedItem.PlacedBy.designer, .solver] {
            let layout = try Counter.layout(adding: [Counter.lamp(at: point, by: author)])
            #expect(Counter.builtIns(layout, in: room).isEmpty)
            let finding = try #require(Counter.supported("lamp-1", layout, in: room))
            #expect(finding.status == .fail && finding.message.contains("nothing under it but the floor"))
        }
        // Stood there by a person, it is theirs.
        let stood = try StackSamples.edit(
            [.stand(itemID: "lamp-1", on: "baseCabinet-2")],
            Counter.layout(adding: [Counter.lamp(at: point, by: .designer)]), in: room)
        #expect(stood.item("lamp-1")?.placedBy == .user)
        #expect(Counter.supported("lamp-1", stood, in: room)?.status == .pass)
    }

    @Test(arguments: [
        ("wallCabinet-1", "hung on a wall"), ("vent-9", "no top to stand things on"),
        ("nothing-1", "not in the layout"),
    ])
    func whatHoldsNothingIsRefused(_ id: String, _ words: String) throws {
        let room = try Counter.changed(Counter.room()) { features in
            features.append(
                FixedFeature(
                    id: "vent-9", kind: .vent,
                    footprint: OrientedBox(center: Vec2(x: 2.5, z: 3.4), width: 0.3, depth: 0.2, yawDegrees: 0),
                    height: 0.02, blocksFloor: false, origin: .annotated))
        }
        let result = StackSamples.apply([.stand(itemID: "crate-1", on: id)], to: try Counter.layout(), in: room)
        let refused = try #require(result.refused.first)
        #expect(refused.message.contains(words))
        #expect(!Stacking.choices(for: "crate-1", in: try Counter.layout(), room: room).contains { $0.supportID == id })
    }

    @Test func onlyFloorStandingKindsWithATopHoldThings() {
        func holds(_ kind: FixedFeature.Kind, elevation: Double? = nil, blocksFloor: Bool = true) -> Bool {
            Stacking.holdsThings(
                FixedFeature(
                    id: "f", kind: kind,
                    footprint: OrientedBox(center: .zero, width: 1, depth: 0.5, yawDegrees: 0), height: 0.9,
                    blocksFloor: blocksFloor, origin: .annotated, elevation: elevation))
        }
        #expect(
            Set(FixedFeature.Kind.allCases.filter { holds($0) })
                == [.baseCabinet, .island, .tallCabinet, .shelving, .builtIn])
        // A floating shelf leaves the floor open under it. A counter drawn as a slab over its cabinets does not.
        #expect(!holds(.shelving, elevation: 0.5, blocksFloor: false))
        #expect(holds(.builtIn, elevation: 0.86))
    }

    /// MagicPlan draws a counter as a feature of its own over the cabinets.
    @Test func ofTwoThatOverlapTheHigherHoldsIt() throws {
        let room = try Counter.changed(Counter.room()) { features in
            features.append(
                FixedFeature(
                    id: "builtIn-1", kind: .builtIn,
                    footprint: OrientedBox(center: Vec2(x: 0.305, z: 1.2), width: 2.4, depth: 0.61, yawDegrees: 90),
                    height: Counter.height + 0.03, blocksFloor: true, origin: .annotated))
        }
        let layout = try Counter.layout()
        let ids = Stacking.choices(for: "crate-1", in: layout, room: room).filter(\.isBuiltIn).map(\.supportID)
        #expect(ids.contains("builtIn-1") && !ids.contains("baseCabinet-2"))
        let stood = try StackSamples.edit([.stand(itemID: "crate-1", on: "builtIn-1")], layout, in: room)
        #expect(Counter.builtIns(stood, in: room) == ["crate-1": "builtIn-1"])
        let buried = StackSamples.apply([.stand(itemID: "crate-1", on: "baseCabinet-2")], to: layout, in: room)
        #expect(buried.refused.first?.reason == .notOnSupport)
        // The same heights: read alike whatever order the room lists them in.
        let level = try Counter.changed(room) { features in
            features[features.count - 1].height = Counter.height
        }
        let reversed = try Counter.changed(level) { $0.reverse() }
        let held = try Counter.layout(adding: [Counter.lamp(at: Vec2(x: 0.305, z: 0.9))])
        #expect(Counter.builtIns(held, in: level) == Counter.builtIns(held, in: reversed))
        #expect(Counter.builtIns(held, in: level) == ["lamp-1": "baseCabinet-2"])
    }

    @Test func anItemComesBeforeABuiltInAndAStackStandsOnACounter() throws {
        let room = try Counter.room()
        let layout = try StackSamples.edit(
            [.stand(itemID: "crate-1", on: "island-1"), .stand(itemID: "lamp-1", on: "crate-1")],
            Counter.layout(adding: [Counter.lamp(at: Vec2(x: 0.305, z: 0.9))]), in: room)
        #expect(StackSamples.supports(layout)["lamp-1"] == "crate-1")
        #expect(Counter.builtIns(layout, in: room) == ["crate-1": "island-1"])
        #expect(RuleCatalog.standard.evaluate(prepared: room, layout: layout).isValid)
        // Lowered, the crate comes down to the floor with the lamp on it.
        let down = try StackSamples.edit(
            [.stand(itemID: "crate-1", on: nil, position: Vec2(x: 1, z: 3.9))], layout, in: room)
        #expect(down.item("crate-1")?.mount == .floor)
        let lamp = try #require(down.item("lamp-1"))
        #expect(abs(lamp.elevation - 0.3) < 1e-9 && StackSamples.supports(down)["lamp-1"] == "crate-1")
    }

    @Test func aTallCabinetUnderTheCeilingIsListedWithTheReason() throws {
        let room = try Counter.room()
        var layout = try Counter.layout()
        let index = try #require(layout.items.firstIndex { $0.id == "crate-1" })
        layout.items[index].size.height = 0.6
        let choice = Stacking.choices(for: "crate-1", in: layout, room: room).first { $0.supportID == "tallCabinet-1" }
        #expect(choice?.refusal?.contains("ceiling") == true)
        #expect(!Stacking.choices(for: "crate-1", in: layout, room: room).contains { $0.supportID.hasPrefix("wall") })
    }

    @Test func thePointerFindsTheCounterAndAPieceOnIt() throws {
        let room = try Counter.room()
        let layout = try StackSamples.edit(
            [.stand(itemID: "crate-1", on: "island-1")],
            Counter.layout(adding: [Counter.lamp(at: Vec2(x: 0.305, z: 0.9))]), in: room)
        let lamp = try #require(layout.item("lamp-1"))
        func target(_ point: Vec2) -> Stacking.Target {
            Stacking.target(
                at: point, for: lamp, centeredAt: point, among: layout.items, in: room.room, excluding: ["lamp-1"])
        }
        #expect(target(Vec2(x: 0.4, z: 1.5)) == .support("baseCabinet-3"))
        #expect(target(Vec2(x: 2.13, z: 1.5)) == .support("crate-1"))
        #expect(target(Vec2(x: 2.13, z: 2.0)) == .support("island-1"))
        #expect(target(Vec2(x: 1.2, z: 3.2)) == .nothingUnder)
    }

    @Test func aClosetsBuiltInHoldsWhatIsInThatCloset() throws {
        let room = try PreparedRoom(fixtureCatalog.room("bedroom-closet-shelves"))
        let layout = makeLayout(
            items: [StackSamples.box("crate-1", at: Vec2(x: 0.6, z: -1.0))], roomID: room.room.id)
        let stood = try StackSamples.edit([.stand(itemID: "crate-1", on: "baseCabinet-1")], layout, in: room)
        #expect(Counter.builtIns(stood, in: room) == ["crate-1": "baseCabinet-1"])
        let findings = RuleCatalog.standard.evaluate(prepared: room, layout: stood).findings
        let supported = findings.filter { $0.ruleID == "surfaceSupported" && $0.itemIDs == ["crate-1"] }
        #expect(supported.map(\.status) == [.pass])
        #expect(!findings.contains { $0.severity == .hard && $0.status == .fail })
    }

    // MARK: The searches

    @Test func quickChecksAgreeAndTheHillClimbKeepsItOnTheCounter() throws {
        let room = try Counter.room()
        let layout = try Counter.layout(adding: [Counter.lamp(at: Vec2(x: 0.305, z: 0.9))])
        for z in [0.9, 1.2, 3.4] {
            var lamp = try #require(layout.item("lamp-1"))
            lamp.position.z = z
            var moved = layout
            moved.items[moved.items.count - 1] = lamp
            let others = moved.items.filter { $0.id != "lamp-1" }
            #expect(
                (QuickChecks.rejects(lamp, among: others, in: room) == nil)
                    == (Counter.supported("lamp-1", moved, in: room)?.status == .pass), "\(z)")
        }
        let improved = LayoutImprover.improve(
            prepared: room, layout: layout, profile: nil, options: LayoutImproverTests.small)
        let result = improved?.layout ?? layout
        #expect(Counter.builtIns(result, in: room)["lamp-1"] != nil)
        #expect(result.item("lamp-1")?.yawDegrees == 0)
    }

    @Test func anotherArrangementLeavesItWhereItStands() throws {
        let room = try Counter.room()
        let layout = try StackSamples.edit(
            [.stand(itemID: "crate-1", on: "island-1"), .stand(itemID: "lamp-1", on: "crate-1")],
            Counter.layout(adding: [Counter.lamp(at: Vec2(x: 0.305, z: 0.9))]), in: room)
        let derived = try #require(LayoutIntent.derive(from: layout, scope: .room, in: room, profile: nil))
        #expect(derived.intent.items.allSatisfy { !["crate-1", "lamp-1"].contains($0.id) })
        #expect(LayoutIntent.derive(from: layout, scope: .item(id: "crate-1"), in: room, profile: nil) == nil)
    }

    // MARK: A changed built-in (decision 1845)

    @Test func aRoomChangeNeverInvalidatesTheLayoutAndRepairFollowsASmallOne() throws {
        let room = try Counter.room()
        let layout = try Counter.layout(adding: [Counter.lamp(at: Vec2(x: 0.305, z: 0.9))])
        let raised = try Counter.changed(room) { features in
            for index in features.indices where features[index].id == "baseCabinet-2" { features[index].height = 0.99 }
        }
        _ = try layout.validated(in: raised.room)
        let finding = try #require(Counter.supported("lamp-1", layout, in: raised))
        #expect(finding.status == .fail && finding.message.contains("below the top of baseCabinet-2"))
        let repaired = LayoutRepairer.repair(layout, in: raised)
        #expect(repaired.layout?.item("lamp-1")?.elevation == 0.99)
        #expect(repaired.layout?.item("lamp-1")?.position == layout.item("lamp-1")?.position)

        let gone = try Counter.changed(room) { features in features.removeAll { $0.id == "baseCabinet-2" } }
        _ = try layout.validated(in: gone.room)
        #expect(Counter.supported("lamp-1", layout, in: gone)?.message.contains("nothing under it") == true)
    }

    // MARK: The headset

    @Test func aGhostOnACounterMovesWithTheWallBehindTheCabinet() throws {
        let room = try Counter.room()
        let layout = try StackSamples.edit(
            [.stand(itemID: "crate-1", on: "baseCabinet-4"), .stand(itemID: "lamp-1", on: "crate-1")],
            Counter.layout(adding: [Counter.lamp(at: Vec2(x: 0.305, z: 0.9))]), in: room)
        let snaps = [SnappedWall(wallID: "wall-1", slide: 0.05, snapped: true)]
        let targets = PlacementTargets.make(layout: layout, room: room.room, snaps: snaps)
        for id in ["crate-1", "lamp-1"] {
            let target = try #require(targets.first { $0.itemID == id })
            #expect(abs(target.pose.center.x - target.designed.center.x - 0.05) < 1e-9, "\(id)")
        }
        #expect(targets.first { $0.itemID == "crate-1" }?.supportID == nil)
        #expect(targets.first { $0.itemID == "lamp-1" }?.supportID == "crate-1")
    }
}
