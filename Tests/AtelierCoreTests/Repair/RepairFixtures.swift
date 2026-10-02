import Foundation
import Synchronization

@testable import AtelierCore

extension RepairOptions {
    /// The standard options, judging three candidates at once: batches judged in parallel, as the command line judges
    /// one per processor. Only the tests of that path use it (`repairIsDeterministicAndNeverRevisitsAPose` and the
    /// others that compare it with one candidate at a time); every other test judges one at a time, since the tests
    /// already run in parallel and a batch judges the candidates after the one it takes for nothing. Three, not one per
    /// processor, keeps these tests near the test run's width (`just test`): a batch's `concurrentPerform` takes
    /// Dispatch workers beside the tests' own threads.
    static let parallel = RepairOptions(batchSize: 3)
}

/// The narrow-walkway fixture's repair, made once per test run and shared by the tests that read it.
private let walkwayRepair = Mutex<RepairResult?>(nil)

/// Made-up failing layouts for repair, each reproducing a kind of failure the recorded eval runs showed. They are built
/// here from scratch; the recorded runs are private data and never enter the repo.
enum RepairFixtures {
    static func item(
        _ id: String, _ kind: FurnitureKind, width: Double, depth: Double, height: Double = 0.8, x: Double, z: Double,
        yaw: Double = 0, locked: Bool = false, zoneID: String? = nil
    ) -> PlacedItem {
        PlacedItem(
            id: id, kind: kind, name: id, size: ItemSize(width: width, depth: depth, height: height),
            position: Vec2(x: x, z: z), yawDegrees: yaw, elevation: 0, mount: .floor, locked: locked,
            placedBy: locked ? .user : .designer, zoneID: zoneID)
    }

    static func layout(_ room: Room, _ items: [PlacedItem], zones: [Zone] = []) -> Layout {
        Layout(
            id: "repair-test", roomID: room.id, name: "Repair test", items: items, zones: zones,
            provenance: LayoutProvenance(path: .direct, model: nil, createdAt: Samples.date))
    }

    static func prepared(_ name: String) throws -> PreparedRoom {
        try PreparedRoom(fixtureCatalog.room(name))
    }

    /// `narrowWalkway()` repaired with the standard options in parallel batches (`RepairOptions.parallel`), once per test
    /// run.
    static func repairedNarrowWalkway() throws -> RepairResult {
        if let cached = walkwayRepair.withLock({ $0 }) { return cached }
        let (prepared, layout) = try narrowWalkway()
        let result = LayoutRepairer.repair(layout, in: prepared, options: .parallel)
        walkwayRepair.withLock { $0 = result }
        return result
    }

    /// `living-rect`: a sofa and a console table with 0.45 m between them across the room, on the only walkway from
    /// `door-1` (in the top wall) to an armchair below them. The gaps at the walls are 0.30 and 0.32 m.
    static func narrowWalkway() throws -> (PreparedRoom, Layout) {
        let prepared = try prepared("living-rect")
        let items = [
            item("sofa-1", .sofa, width: 2.2, depth: 0.9, height: 0.85, x: 1.4, z: 2.0, yaw: 0, zoneID: "seating"),
            item("console-1", .consoleTable, width: 1.0, depth: 0.4, x: 3.45, z: 2.0, yaw: 0),
            item(
                "armchair-1", .armchair, width: 0.85, depth: 0.85, height: 0.85, x: 2.0, z: 4.0, yaw: 180,
                zoneID: "seating"),
        ]
        return (prepared, layout(prepared.room, items, zones: [Zone(id: "seating", purpose: .conversation)]))
    }

    /// `bedroom-rect`: a dresser against `wall-3` beside the closet's sliding doors, its end 0.10 m into their 0.76 m
    /// approach area.
    static func dresserInDoorApproach() throws -> (PreparedRoom, Layout) {
        let prepared = try prepared("bedroom-rect")
        // wall-3 runs from (3.66, 3.96) to (3.66, 0); closet-1 spans z 2.14 to 3.66 on it.
        let items = [item("dresser-1", .dresser, width: 1.24, depth: 0.5, height: 0.9, x: 3.41, z: 1.62, yaw: 270)]
        return (prepared, layout(prepared.room, items))
    }

    /// `living-rect`: an armchair 0.03 m through `wall-1`, beyond `containment`'s 1 cm.
    static func itemOutsideAWall() throws -> (PreparedRoom, Layout) {
        let prepared = try prepared("living-rect")
        let items = [
            item("armchair-1", .armchair, width: 0.85, depth: 0.85, height: 0.85, x: 0.425 - 0.03, z: 3.5, yaw: 90)
        ]
        return (prepared, layout(prepared.room, items))
    }

    /// `living-rect/good` with the sofa turned 3° and the coffee table 2° off the room's directions, the sofa moved
    /// 0.07 m off its wall so the turn keeps it inside. Valid.
    static func turnedSofaAndTable(sofaTurn: Double = 3, tableTurn: Double = 2) throws -> (PreparedRoom, Layout) {
        let prepared = try prepared("living-rect")
        var layout = try fixtureCatalog.layout(room: "living-rect", variant: "good")
        for index in layout.items.indices {
            switch layout.items[index].id {
            case "sofa-1":
                layout.items[index].yawDegrees = 180 + sofaTurn
                layout.items[index].position.z -= 0.07
            case "coffee-table-1":
                layout.items[index].yawDegrees = 180 + tableTurn
            default:
                break
            }
        }
        return (prepared, layout)
    }

    /// `living-rect/chair-in-door-swing` with its armchair locked.
    static func lockedChairInDoorSwing() throws -> (PreparedRoom, Layout) {
        let prepared = try prepared("living-rect")
        var layout = try fixtureCatalog.layout(room: "living-rect", variant: "chair-in-door-swing")
        for index in layout.items.indices where layout.items[index].id == "armchair-1" {
            layout.items[index].locked = true
            layout.items[index].placedBy = .user
        }
        return (prepared, layout)
    }

    /// `living-rect`: three bookshelves in a row against `wall-4` (the top wall), touching, the first 0.05 m through
    /// `wall-1`. Pulling it in pushes it into the second, the second into the third, and the third toward `door-1`'s
    /// approach.
    static func chainAgainstAWall() throws -> (PreparedRoom, Layout) {
        let prepared = try prepared("living-rect")
        // Facing +z (yaw 0), backs on z = 0.
        let items = [
            item("shelf-1", .bookshelf, width: 0.9, depth: 0.35, height: 1.8, x: 0.4, z: 0.175),
            item("shelf-2", .bookshelf, width: 0.9, depth: 0.35, height: 1.8, x: 1.3, z: 0.175),
            item("shelf-3", .bookshelf, width: 0.9, depth: 0.35, height: 1.8, x: 2.2, z: 0.175),
        ]
        return (prepared, layout(prepared.room, items))
    }

    /// `living-rect`: a sofa facing a TV at the edge of `tvViewingDistance`'s ideal (2.0 screen diagonals), 0.30 m into
    /// a coffee table the user has locked. The only way to clear the overlap moves the sofa straight back, away from the
    /// TV, beyond the ideal distance, which costs more than 5% of the soft score.
    static func repairCostsTooMuch() throws -> (PreparedRoom, Layout) {
        let prepared = try prepared("living-rect")
        let items = [
            item("sofa-1", .sofa, width: 2.2, depth: 0.95, height: 0.85, x: 1.8, z: 1.405, yaw: 0, zoneID: "media"),
            item(
                "coffee-table-1", .coffeeTable, width: 1.2, depth: 0.6, height: 0.43, x: 1.8, z: 1.88, yaw: 0,
                locked: true, zoneID: "media"),
            item(
                "tv-stand-1", .tvStand, width: 1.4, depth: 0.45, height: 0.55, x: 1.8, z: 4.655, yaw: 180,
                zoneID: "media"),
            PlacedItem(
                id: "tv-1", kind: .tv, name: "tv-1", size: ItemSize(width: 1.2, depth: 0.08, height: 0.7),
                position: Vec2(x: 1.8, z: 4.63), yawDegrees: 180, elevation: 0.55, mount: .surface, locked: false,
                placedBy: .designer, zoneID: "media"),
        ]
        return (
            prepared,
            layout(prepared.room, items, zones: [Zone(id: "media", purpose: .media, focalPoint: .item(id: "tv-1"))])
        )
    }
}
