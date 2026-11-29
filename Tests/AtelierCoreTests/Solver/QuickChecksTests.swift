import Foundation
import Testing

@testable import AtelierCore

/// `QuickChecks.rejects` against the rule engine's geometric hard rules.
struct QuickChecksTests {
    /// The hard rules `QuickChecks` stands in for, in catalog order.
    static let rules: [any DesignRule] = [
        ContainmentRule(), NoOverlapRule(), FixedFeatureClearRule(), DoorSwingClearRule(), DoorApproachClearRule(),
        FireplaceClearRule(), SurfaceSupportedRule(),
    ]

    /// The first of the seven rules whose finding about `item` fails in a layout of `item` and `others`.
    static func engine(_ item: PlacedItem, among others: [PlacedItem], in room: PreparedRoom) -> RuleID? {
        let layout = Layout(
            id: "quick", roomID: room.room.id, name: "Quick", items: others + [item], zones: [],
            provenance: LayoutProvenance(path: .intent, createdAt: RelationFixtures.date))
        let context = RuleContext(prepared: room, layout: layout)
        for rule in rules {
            let failing = rule.evaluate(context).contains { $0.status == .fail && $0.itemIDs.contains(item.id) }
            if failing { return rule.id }
        }
        return nil
    }

    static let kinds: [FurnitureKind] = [
        .sofa, .armchair, .coffeeTable, .bookshelf, .rug, .bed, .nightstand, .diningTable, .desk, .plant, .tvStand,
        .dresser, .floorLamp,
    ]

    /// A random item in or near `room`: mostly on the floor anywhere in its bounding box and a little past it, at a
    /// random yaw or one of the room's directions; some hung on a wall, near it and nearly square to it; a few resting
    /// on a surface.
    static func randomItem(_ index: Int, in room: PreparedRoom, using generator: inout SeededGenerator) -> PlacedItem {
        let kind = kinds[Int(generator.next() % UInt64(kinds.count))]
        let typical = kind.typicalSize
        func draw(_ range: ClosedRange<Double>) -> Double { generator.uniform(range) }
        let size = ItemSize(width: draw(typical.width), depth: draw(typical.depth), height: draw(typical.height))
        let roll = generator.unit()
        if roll < 0.12 {
            // On a wall: its back within 0 to 8 cm of the wall, turned up to 7° off square, at any height.
            let wall = room.room.walls[Int(generator.next() % UInt64(room.room.walls.count))]
            let along = draw(0...wall.length)
            let gap = draw(-0.02...0.08)
            let yaw = Angle.normalized(RoomDirections.yaw(backTo: wall) + draw(-7...7))
            let position = wall.start + wall.segment.direction * along + wall.inwardNormal * (gap + 0.03)
            return PlacedItem(
                id: "item-\(index)", kind: .wallArt, name: "art",
                size: ItemSize(width: size.width, depth: 0.04, height: 0.8),
                position: position, yawDegrees: yaw, elevation: draw(0...2.2), mount: .wall, placedBy: .solver)
        }
        let box = room.outline.boundingBox
        let position = Vec2(
            x: draw((box.min.x - 0.3)...(box.max.x + 0.3)), z: draw((box.min.z - 0.3)...(box.max.z + 0.3)))
        let yaw =
            generator.unit() < 0.5
            ? room.directions.yaws[Int(generator.next() % UInt64(room.directions.yaws.count))] : draw(0...359.99)
        let mount: Mount = roll < 0.16 ? .surface : .floor
        return PlacedItem(
            id: "item-\(index)", kind: kind, name: kind.rawValue, size: size, position: position, yawDegrees: yaw,
            elevation: mount == .surface ? 0.7 : 0, mount: mount, placedBy: .solver)
    }

    @Test(arguments: FixtureCatalog(root: fixturesRoot).rooms())
    func quickChecksAgreeWithTheRuleEngine(room name: String) throws {
        let room = try PreparedRoom(try fixtureCatalog.room(name))
        let c = room.constants
        var generator = SeededGenerator(seed: 2026).split(name.utf8.reduce(0) { $0 &* 31 &+ Int($1) })
        var disagreements: [String] = []
        var failing: [RuleID: Int] = [:]
        func compare(_ item: PlacedItem, among others: [PlacedItem] = [], _ label: String) {
            let expected = Self.engine(item, among: others, in: room)
            let quick = QuickChecks.rejects(item, among: others, in: room)
            if let expected { failing[expected, default: 0] += 1 }
            if quick != expected {
                disagreements.append(
                    "\(label): quick \(quick?.rawValue ?? "none"), engine \(expected?.rawValue ?? "none") for "
                        + "\(item.kind.rawValue) at (\(item.position.x), \(item.position.z)) yaw \(item.yawDegrees)")
            }
        }
        // Each random placement among zero to three random others, so `noOverlap` is reached as often as the rest.
        for index in 0..<2000 {
            let item = Self.randomItem(index, in: room, using: &generator)
            let count = Int(generator.next() % 4)
            let others = (0..<count).map { other in
                var placed = Self.randomItem(index * 4 + other, in: room, using: &generator)
                placed.id = "other-\(index)-\(other)"
                return placed
            }
            compare(item, among: others, "random \(index) among \(count)")
        }

        // Within 2 mm either side of each 1 cm tolerance: a box poking through each wall, and two boxes into each other.
        let tolerance = c.containmentTolerance
        for wall in room.room.walls where wall.length > 1.2 {
            for depth in [tolerance - 0.002, tolerance + 0.002] {
                let middle = wall.start + wall.segment.direction * (wall.length / 2)
                let box = PlacedItem(
                    id: "poke", kind: .plant, name: "poke", size: ItemSize(width: 1, depth: 0.4, height: 1),
                    position: middle + wall.inwardNormal * (0.2 - depth),
                    yawDegrees: room.directions.nearest(to: RoomDirections.yaw(backTo: wall)).yaw, placedBy: .solver)
                compare(box, "\(wall.id) poked \(depth)")
            }
            for gap in [c.wallMountTolerance - 0.002, c.wallMountTolerance + 0.002] {
                let middle = wall.start + wall.segment.direction * (wall.length / 2)
                let art = PlacedItem(
                    id: "art", kind: .wallArt, name: "art", size: ItemSize(width: 0.6, depth: 0.04, height: 0.4),
                    position: middle + wall.inwardNormal * (gap + 0.02), yawDegrees: RoomDirections.yaw(backTo: wall),
                    elevation: 2.2, mount: .wall, placedBy: .solver)
                compare(art, "\(wall.id) art \(gap) off")
            }
            for turn in [c.wallMountAngleTolerance - 0.2, c.wallMountAngleTolerance + 0.2] {
                let middle = wall.start + wall.segment.direction * (wall.length / 2)
                let art = PlacedItem(
                    id: "art", kind: .wallArt, name: "art", size: ItemSize(width: 0.2, depth: 0.02, height: 0.3),
                    position: middle + wall.inwardNormal * 0.02,
                    yawDegrees: Angle.normalized(RoomDirections.yaw(backTo: wall) + turn), elevation: 2.2, mount: .wall,
                    placedBy: .solver)
                compare(art, "\(wall.id) art turned \(turn)")
            }
        }
        let center = room.outline.centroid
        let anchor = PlacedItem(
            id: "anchor", kind: .plant, name: "anchor", size: ItemSize(width: 0.5, depth: 0.5, height: 1),
            position: center, yawDegrees: room.directions.yaws[0], placedBy: .solver)
        for depth in [tolerance - 0.002, tolerance + 0.002] {
            let direction = anchor.footprint.right
            let other = PlacedItem(
                id: "other", kind: .plant, name: "other", size: ItemSize(width: 0.5, depth: 0.5, height: 1),
                position: center + direction * (0.5 - depth), yawDegrees: anchor.yawDegrees, placedBy: .solver)
            compare(other, among: [anchor], "overlap \(depth)")
            var high = other
            high.elevation = 1
            compare(high, among: [anchor], "stacked above, overlap \(depth)")
        }
        // Task 9: within 2 mm either side of `restingTolerance`, a lamp above and sunk into a table, a lamp on a rug, and
        // a ceiling light below and above the ceiling.
        let resting = c.restingTolerance
        let table = PlacedItem(
            id: "table", kind: .sideTable, name: "table", size: ItemSize(width: 0.5, depth: 0.5, height: 0.6),
            position: center, yawDegrees: room.directions.yaws[0], placedBy: .solver)
        let rug = PlacedItem(
            id: "rug", kind: .rug, name: "rug", size: ItemSize(width: 2, depth: 1.5, height: 0.01),
            position: center, yawDegrees: room.directions.yaws[0], placedBy: .solver)
        for offset in [resting - 0.002, resting + 0.002, -(resting - 0.002), -(resting + 0.002)] {
            let lamp = PlacedItem(
                id: "lamp", kind: .tableLamp, name: "lamp", size: ItemSize(width: 0.3, depth: 0.3, height: 0.5),
                position: center, yawDegrees: 0, elevation: 0.6 + offset, mount: .surface, placedBy: .solver)
            compare(lamp, among: [table], "lamp \(offset) off the table")
            var onRug = lamp
            onRug.elevation = 0.01 + offset
            compare(onRug, among: [rug], "lamp \(offset) off the rug")
            let light = PlacedItem(
                id: "light", kind: .ceilingLight, name: "light", size: ItemSize(width: 0.4, depth: 0.4, height: 0.3),
                position: center, yawDegrees: 0, elevation: room.room.ceilingHeight - 0.3 + offset, mount: .surface,
                placedBy: .solver)
            compare(light, "ceiling light \(offset) off")
        }
        print(
            "quickChecksAgreeWithTheRuleEngine: \(name), failing \(failing.sorted { $0.key.rawValue < $1.key.rawValue })"
        )
        #expect(disagreements.isEmpty, "\(name): \(disagreements.prefix(5)) of \(disagreements.count)")
        // The sample reaches containment and overlap in every room.
        #expect(failing["containment", default: 0] > 0, "\(failing)")
        #expect(failing["noOverlap", default: 0] > 20, "\(failing)")
        #expect(failing["surfaceSupported", default: 0] > 0, "\(failing)")
    }
}
