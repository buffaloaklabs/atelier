import Foundation
import Testing

@testable import AtelierCore

/// The placement order and the assignment of measured twins to their targets (decision 1295).
struct PlacementOrderTests {
    private func order(_ items: [PlacedItem]) throws -> [String] {
        let room = try placementRoom()
        let targets = PlacementTargets.make(layout: try placementLayout(items), room: room, snaps: [])
        return PlacementOrder.order(targets, in: room)
    }

    @Test func theOrderIsCeilingRugsWallBackedOpenSurfaceThenWalls() throws {
        let items = [
            placementItem(
                "art", .wallArt, width: 1.0, depth: 0.04, height: 0.6, x: 0.02, z: 2.0, yaw: 90, elevation: 1.3,
                mount: .wall),
            placementItem(
                "lamp", .tableLamp, width: 0.3, depth: 0.3, height: 0.5, x: 0.25, z: 2.0, elevation: 0.8,
                mount: .surface),
            placementItem("table", .coffeeTable, width: 1.2, depth: 0.6, x: 1.8, z: 3.2, yaw: 180),
            placementItem("rug-small", .rug, width: 1.5, depth: 1.2, x: 1.0, z: 1.0),
            placementItem("dresser", .dresser, width: 1.2, depth: 0.5, x: 0.25, z: 2.0, yaw: 90),
            placementItem("sofa", .sofa, width: 2.2, depth: 0.95, x: 1.8, z: 4.405, yaw: 180),
            placementItem("rug-big", .rug, width: 3.0, depth: 2.0, x: 2.1, z: 3.0),
            placementItem(
                "light", .ceilingLight, width: 0.5, depth: 0.5, height: 0.15, x: 2.1, z: 2.4, elevation: 2.29,
                mount: .surface),
        ]
        #expect(
            try order(items) == ["light", "rug-big", "rug-small", "sofa", "dresser", "table", "lamp", "art"])
    }

    @Test func twinsAreAdjacent() throws {
        let items = [
            placementItem("chair-a", .armchair, width: 0.8, depth: 0.8, x: 3.3, z: 3.4),
            placementItem("stool", .ottoman, width: 0.8, depth: 0.8, x: 2, z: 2),
            placementItem("chair-b", .armchair, width: 0.8, depth: 0.8, x: 0.9, z: 3.4),
        ]
        #expect(try order(items) == ["chair-a", "chair-b", "stool"])
    }

    @Test func aTwinBringsTheRestOfItsGroupForward() throws {
        // `chair-b` names the same piece as `chair-a` but is entered larger: it leads and brings `chair-a`.
        let items = [
            placementItem("chair-a", .armchair, width: 0.7, depth: 0.7, x: 3.3, z: 3.4, pieceID: "lounge"),
            placementItem("table", .coffeeTable, width: 1.0, depth: 0.6, x: 2, z: 2),
            placementItem("chair-b", .armchair, width: 0.9, depth: 0.9, x: 0.9, z: 3.4, pieceID: "lounge"),
        ]
        #expect(try order(items) == ["chair-b", "chair-a", "table"])
    }

    @Test func wallPiecesGoWallByWallAndAlongEach() throws {
        // wall-1 runs from z = 0 to 4.88 at x = 0; wall-2 along z = 4.88; wall-3 from z = 4.88 to 0 at x = 4.27.
        let items = [
            placementItem(
                "far-on-3", .wallArt, width: 0.5, depth: 0.04, height: 0.6, x: 4.25, z: 1, yaw: 270,
                elevation: 1.3, mount: .wall),
            placementItem(
                "late-on-1", .wallArt, width: 0.6, depth: 0.04, height: 0.6, x: 0.02, z: 3, yaw: 90,
                elevation: 1.3, mount: .wall),
            placementItem(
                "on-2", .wallArt, width: 0.7, depth: 0.04, height: 0.6, x: 2, z: 4.86, yaw: 180, elevation: 1.3,
                mount: .wall),
            placementItem(
                "near-on-3", .wallArt, width: 0.8, depth: 0.04, height: 0.6, x: 4.25, z: 4, yaw: 270,
                elevation: 1.3, mount: .wall),
            placementItem(
                "early-on-1", .wallArt, width: 0.9, depth: 0.04, height: 0.6, x: 0.02, z: 1, yaw: 90,
                elevation: 1.3, mount: .wall),
        ]
        #expect(try order(items) == ["early-on-1", "late-on-1", "on-2", "near-on-3", "far-on-3"])
    }

    @Test func aSurfacePieceFollowsItsSupportsOrder() throws {
        let items = [
            placementItem(
                "loose", .plant, width: 0.2, depth: 0.2, height: 0.4, x: 3.5, z: 0.5, elevation: 0.5,
                mount: .surface),
            placementItem(
                "lamp-x", .tableLamp, width: 0.3, depth: 0.3, height: 0.5, x: 3.5, z: 2.5, elevation: 0.55,
                mount: .surface),
            placementItem(
                "lamp-y", .tableLamp, width: 0.35, depth: 0.35, height: 0.5, x: 1.5, z: 2.5, elevation: 0.45,
                mount: .surface),
            placementItem("small-table", .sideTable, width: 0.5, depth: 0.5, height: 0.55, x: 3.5, z: 2.5),
            placementItem("big-table", .coffeeTable, width: 1.2, depth: 0.6, height: 0.45, x: 1.5, z: 2.5),
        ]
        #expect(try order(items) == ["big-table", "small-table", "lamp-y", "lamp-x", "loose"])
    }

    @Test func noTargetsMakeNoOrder() throws {
        #expect(PlacementOrder.order([], in: try placementRoom()).isEmpty)
    }

    @Test func oneReadingGoesToTheNearerTarget() {
        let targets = [(itemID: "A", center: Vec2(x: 1, z: 1)), (itemID: "B", center: Vec2(x: 3, z: 1))]
        #expect(TwinAssignment.assign(measured: [Vec2(x: 2.6, z: 1.2)], to: targets) == ["B"])
    }

    @Test func twoReadingsMinimizeTheTotal() {
        let targets = [(itemID: "A", center: Vec2(x: 1, z: 1)), (itemID: "B", center: Vec2(x: 3, z: 1))]
        let measured = [Vec2(x: 1.9, z: 1), Vec2(x: 2.1, z: 1)]
        #expect(TwinAssignment.assign(measured: measured, to: targets) == ["A", "B"])
    }

    @Test func theTotalBeatsTheNearestFirst() {
        // Nearest-first would give the first reading A (0.1 away) and the second B (3.1), 3.2 in all; the other way
        // round is 3.0 (1.9 + 1.1).
        let targets = [(itemID: "A", center: Vec2(x: 0, z: 0)), (itemID: "B", center: Vec2(x: 2, z: 0))]
        let measured = [Vec2(x: 0.1, z: 0), Vec2(x: -1.1, z: 0)]
        #expect(TwinAssignment.assign(measured: measured, to: targets) == ["B", "A"])
    }

    @Test func moreReadingsThanTargetsLeaveTheFarthestOut() {
        let targets = [(itemID: "A", center: Vec2(x: 1, z: 1)), (itemID: "B", center: Vec2(x: 3, z: 1))]
        let measured = [Vec2(x: 9, z: 9), Vec2(x: 3.1, z: 1), Vec2(x: 1.1, z: 1)]
        #expect(TwinAssignment.assign(measured: measured, to: targets) == [nil, "B", "A"])
    }

    @Test func sevenTargetsStillAssign() {
        let targets = (0..<7).map { (itemID: "T\($0)", center: Vec2(x: Double($0), z: 0)) }
        let measured = [6, 2, 4, 0, 5, 1, 3].map { Vec2(x: Double($0) + 0.1, z: 0.05) }
        #expect(
            TwinAssignment.assign(measured: measured, to: targets) == ["T6", "T2", "T4", "T0", "T5", "T1", "T3"])
        let fewer = [Vec2(x: 3.2, z: 0), Vec2(x: 0.1, z: 0)]
        #expect(TwinAssignment.assign(measured: fewer, to: targets) == ["T3", "T0"])
    }

    @Test func nothingToAssignAssignsNothing() {
        #expect(TwinAssignment.assign(measured: [], to: [(itemID: "A", center: Vec2(x: 1, z: 1))]).isEmpty)
        #expect(TwinAssignment.assign(measured: [Vec2(x: 1, z: 1), Vec2(x: 2, z: 2)], to: []) == [nil, nil])
    }

    @Test func equalTotalsGoByTargetOrder() {
        let targets = [(itemID: "A", center: Vec2(x: 1, z: 0)), (itemID: "B", center: Vec2(x: 1, z: 0))]
        #expect(TwinAssignment.assign(measured: [Vec2(x: 0, z: 0)], to: targets) == ["A"])
    }
}
