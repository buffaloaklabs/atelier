import Foundation
import Testing

@testable import AtelierCore

/// Placement targets, twin groups and ghosts that ride a snapped wall (decisions 1293 and 1294).
struct PlacementTargetsTests {
    @Test func aBackEdgeOnAWallRidesItsSnap() throws {
        let room = try placementRoom()
        let sofa = placementItem("sofa", .sofa, width: 2.2, depth: 0.95, x: 1.8, z: 4.405, yaw: 180)
        #expect(WallBackedGhost.wall(behind: sofa, in: room)?.id == "wall-2")
        // The real wall is 6 cm outside the plan's: wall-2's inward normal is (0, −1), so its slide is −0.06.
        let snaps = [SnappedWall(wallID: "wall-2", slide: -0.06, snapped: true)]
        #expect(isClose(WallBackedGhost.offset(for: sofa, in: room, snaps: snaps), Vec2(x: 0, z: 0.06)))
        let unsnapped = [SnappedWall(wallID: "wall-2", slide: -0.06, snapped: false)]
        #expect(WallBackedGhost.offset(for: sofa, in: room, snaps: unsnapped) == .zero)
    }

    @Test func everyItemOfTheFixtureIsATarget() throws {
        let catalog = FixtureCatalog(root: fixturesRoot)
        let room = try catalog.room("living-rect").validated()
        let layout = try catalog.layout(room: "living-rect", variant: "good")
        let targets = PlacementTargets.make(layout: layout, room: room, snaps: [])
        #expect(targets.count == 13)
        #expect(targets.map(\.itemID) == layout.items.map(\.id))
        let byID = Dictionary(uniqueKeysWithValues: targets.map { ($0.itemID, $0) })
        #expect(byID["tv-1"]?.placementClass == .surface)
        #expect(byID["tv-1"]?.supportID == "tv-stand-1")
        #expect(byID["table-lamp-1"]?.placementClass == .surface)
        #expect(byID["table-lamp-1"]?.supportID == "side-table-1")
        #expect(byID["ceiling-light-1"]?.placementClass == .ceiling)
        #expect(byID["ceiling-light-1"]?.supportID == nil)
        #expect(byID["rug-1"]?.placementClass == .floor)
        #expect(byID["sofa-1"]?.wallID == "wall-2")
        #expect(byID["tv-stand-1"]?.wallID == "wall-4")
        #expect(byID["bookshelf-1"]?.wallID == "wall-1")
        // With no snaps every ghost stands at its designed pose.
        #expect(targets.allSatisfy { $0.pose == $0.designed })
        #expect(byID["sofa-1"]?.designed == PlacementPose(item: try #require(layout.items.first { $0.id == "sofa-1" })))
    }

    @Test func aWallPieceHangsOnItsWall() throws {
        let catalog = FixtureCatalog(root: fixturesRoot)
        let room = try catalog.room("bedroom-rect").validated()
        let layout = try catalog.layout(room: "bedroom-rect", variant: "good")
        let unsnapped = PlacementTargets.make(layout: layout, room: room, snaps: [])
        let art = try #require(unsnapped.first { $0.itemID == "art-1" })
        #expect(art.placementClass == .wall)
        let wallID = try #require(art.wallID)
        let wall = try #require(room.wall(wallID))
        #expect(art.designed.tiltDegrees == 0)

        let snaps = [SnappedWall(wallID: wallID, slide: 0.03, snapped: true)]
        let snapped = PlacementTargets.make(layout: layout, room: room, snaps: snaps)
        let moved = try #require(snapped.first { $0.itemID == "art-1" })
        #expect(isClose(moved.pose.center, art.designed.center + wall.inwardNormal * 0.03))
        #expect(moved.pose.yawDegrees == art.designed.yawDegrees)
        #expect(moved.pose.elevation == art.designed.elevation)
        #expect(moved.designed == art.designed)
    }

    @Test func aPieceInTheOpenHasNoWall() throws {
        let room = try placementRoom()
        let chair = placementItem("chair", .armchair, width: 0.8, depth: 0.8, x: 2, z: 2)
        #expect(WallBackedGhost.wall(behind: chair, in: room) == nil)
        let snaps = room.walls.map { SnappedWall(wallID: $0.id, slide: 0.05, snapped: true) }
        #expect(WallBackedGhost.offset(for: chair, in: room, snaps: snaps) == .zero)
        let target = try #require(
            PlacementTargets.make(layout: try placementLayout([chair]), room: room, snaps: snaps).first)
        #expect(target.wallID == nil)
        #expect(target.pose == target.designed)
    }

    @Test func aTurnedPieceIsNotWallBacked() throws {
        let room = try placementRoom()
        let sofa = placementItem("sofa", .sofa, width: 2.2, depth: 0.95, x: 1.8, z: 4.405, yaw: 185)
        #expect(WallBackedGhost.wall(behind: sofa, in: room) == nil)
    }

    @Test func aCeilingOrSurfacePieceIsNotWallBacked() throws {
        let room = try placementRoom()
        let tv = placementItem("tv", .tv, width: 1.75, depth: 0.08, x: 1.775, z: 0.04, mount: .surface)
        let light = placementItem("light", .ceilingLight, width: 0.5, depth: 0.5, x: 0.25, z: 0.25, mount: .wall)
        #expect(WallBackedGhost.wall(behind: tv, in: room) == nil)
        #expect(WallBackedGhost.wall(behind: light, in: room) == nil)
    }

    @Test func twinsShareAPieceOrAKindAndSize() {
        let a = placementItem("a", .armchair, width: 0.8, depth: 0.8, x: 1, z: 1)
        let b = placementItem("b", .armchair, width: 0.8, depth: 0.8, x: 2, z: 1)
        #expect(PlacementTargets.twinGroups(of: [a, b]) == [["a", "b"]])

        let wider = placementItem("wider", .armchair, width: 0.85, depth: 0.8, x: 2, z: 1)
        #expect(PlacementTargets.twinGroups(of: [a, wider]) == [["a"], ["wider"]])

        let chair = placementItem("chair", .armchair, width: 0.8, depth: 0.8, x: 1, z: 1, pieceID: "lounge")
        let ottoman = placementItem("ottoman", .ottoman, width: 0.5, depth: 0.5, x: 2, z: 1, pieceID: "lounge")
        #expect(PlacementTargets.twinGroups(of: [chair, ottoman]) == [["chair", "ottoman"]])

        let onASurface = placementItem("raised", .armchair, width: 0.8, depth: 0.8, x: 2, z: 1, mount: .surface)
        #expect(PlacementTargets.twinGroups(of: [a, onASurface]) == [["a"], ["raised"]])

        // A sub-millimeter difference is the same size; groups follow the layout's order.
        let near = placementItem("near", .armchair, width: 0.8004, depth: 0.8, x: 3, z: 1)
        let sofa = placementItem("sofa", .sofa, width: 2.2, depth: 0.95, x: 2, z: 3)
        #expect(PlacementTargets.twinGroups(of: [sofa, a, near]) == [["sofa"], ["a", "near"]])
    }

    @Test func aTargetNamesItsTwinGroup() throws {
        let room = try placementRoom()
        let items = [
            placementItem("sofa", .sofa, width: 2.2, depth: 0.95, x: 1.8, z: 4.405, yaw: 180),
            placementItem("chair-2", .armchair, width: 0.8, depth: 0.8, x: 3, z: 2),
            placementItem("chair-1", .armchair, width: 0.8, depth: 0.8, x: 1, z: 2),
        ]
        let targets = PlacementTargets.make(layout: try placementLayout(items), room: room, snaps: [])
        #expect(targets.map(\.groupID) == ["sofa", "chair-2", "chair-2"])
    }

    @Test func aZeroSizedItemIsNotPlaceable() throws {
        let flat = placementItem("flat", .armchair, width: 0.8, depth: 0.8, height: 0, x: 1, z: 1)
        let nan = placementItem("nan", .armchair, width: .nan, depth: 0.8, x: 1, z: 1)
        let negative = placementItem("negative", .armchair, width: 0.8, depth: -0.8, x: 1, z: 1)
        let chair = placementItem("chair", .armchair, width: 0.8, depth: 0.8, x: 2, z: 2)
        #expect(!PlacementTargets.isPlaceable(flat))
        #expect(!PlacementTargets.isPlaceable(nan))
        #expect(!PlacementTargets.isPlaceable(negative))
        #expect(PlacementTargets.isPlaceable(chair))
        let targets = PlacementTargets.make(
            layout: try placementLayout([flat, chair, nan, negative]), room: try placementRoom(), snaps: [])
        #expect(targets.map(\.itemID) == ["chair"])
    }
}
