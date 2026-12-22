import AtelierCore
import Foundation
import Testing

@testable import AtelierStudio

/// `PiecePlacing`: a catalog piece dropped on the plan or added where the rules find room (decisions 490 to 493), in
/// `living-rect/good` (4.27 m by 4.88 m, the TV wall at z = 0, the sofa against z = 4.88).
struct PiecePlacingTests {
    private func piece(_ id: String) throws -> Piece {
        try #require(try fixtureCatalog.pieces().pieces.first { $0.id == id })
    }

    private func good() throws -> Layout {
        try fixtureCatalog.layout(room: "living-rect", variant: "good")
    }

    private func room() throws -> PreparedRoom {
        try PreparedRoom(fixtureCatalog.room("living-rect"))
    }

    private func madeUp(_ kind: FurnitureKind, _ size: ItemSize) -> Piece {
        Piece(id: "made-up-\(ItemFactory.kebab(kind))", name: "Made-up", kind: kind, size: size, status: .considering)
    }

    // MARK: Dropping on open floor

    @Test func aFloorPieceOnOpenFloorIsANewItemOfItsSizeFacingAwayFromTheNearestWall() throws {
        let chair = try piece("reading-lounge-chair")
        let drop = try PiecePlacing.drop(chair, at: Vec2(x: 3.4, z: 1.4), in: good(), room: room()).get()
        guard case .place(let item) = drop else {
            Issue.record("\(drop)")
            return
        }
        #expect(item.id == "armchair-2")
        #expect(item.kind == .armchair && item.pieceID == "reading-lounge-chair" && item.size == chair.size)
        #expect(item.position == Vec2(x: 3.4, z: 1.4))
        // The nearest wall is x = 4.27, so its back goes to that wall and it faces -x.
        #expect(item.yawDegrees == 270)
        #expect(item.mount == .floor && item.elevation == 0 && item.placedBy == .user && !item.locked)
    }

    @Test func aNewItemNearTheTVWallFacesIntoTheRoom() throws {
        let item = try PiecePlacing.item(
            for: piece("reading-lounge-chair"), at: Vec2(x: 2.8, z: 0.6), in: good(), room: room()
        ).get()
        #expect(item.yawDegrees == 0)
    }

    @Test func aDropOutsideTheRoomIsRefused() throws {
        let result = PiecePlacing.drop(
            try piece("reading-lounge-chair"), at: Vec2(x: -0.5, z: 2), in: try good(), room: try room())
        #expect(result == .failure(.outsideRoom))
        #expect(PiecePlacing.Refusal.outsideRoom.description == "Drop the piece inside the room.")
    }

    // MARK: Closets (decision 1325)

    private func bedroom() throws -> (layout: Layout, room: PreparedRoom) {
        (
            try fixtureCatalog.layout(room: "bedroom-closets", variant: "good"),
            try PreparedRoom(fixtureCatalog.room("bedroom-closets"))
        )
    }

    @Test func aPieceDroppedInAClosetLandsThere() throws {
        let (layout, room) = try bedroom()
        // Nearest the walk-in's west wall, x = 0, so its back goes there and it faces +x.
        let point = Vec2(x: 0.4, z: -1.0)
        let item = try PiecePlacing.item(for: piece("reading-lounge-chair"), at: point, in: layout, room: room).get()
        #expect(item.position == point)
        #expect(item.yawDegrees == 90)
        let result = EditApplier.apply([.place(item: item)], to: layout, in: room, placesInClosets: true)
        #expect(result.refused.isEmpty)
        #expect(ClosetRegions.closetID(of: item, in: room.room) == "closet-2")
        // The wall between the two is no place to drop a piece.
        let inWall = PiecePlacing.item(
            for: try piece("reading-lounge-chair"), at: Vec2(x: 1.375, z: -0.05), in: layout, room: room)
        #expect(inWall == .failure(.outsideRoom))
    }

    @Test func aWallPieceInAClosetHangsOnTheClosetsWall() throws {
        let (layout, room) = try bedroom()
        let art = madeUp(.wallArt, ItemSize(width: 0.6, depth: 0.04, height: 0.4))
        let item = try PiecePlacing.item(for: art, at: Vec2(x: 0.3, z: -1.0), in: layout, room: room).get()
        #expect(item.position.x > 0 && item.position.x < 0.05 && abs(item.position.z + 1) < 1e-9)
        #expect(item.yawDegrees == 90)
        let result = EditApplier.apply([.place(item: item)], to: layout, in: room, placesInClosets: true)
        #expect(result.refused.isEmpty && result.layout != nil)
    }

    /// Add to Room looks for a spot in the room, never in a closet.
    @Test func addWhereTheRulesFindRoom() throws {
        let (layout, room) = try bedroom()
        let shelf = madeUp(.bookshelf, ItemSize(width: 0.6, depth: 0.3, height: 1.8))
        let found = PiecePlacing.findRoom(for: shelf, in: layout, room: room, profile: nil)
        guard case .placed(let item, _) = found else {
            Issue.record("\(found)")
            return
        }
        #expect(ClosetRegions.closetID(of: item, in: room.room) == nil)
        #expect(room.room.outlinePolygon.contains(item.position))
    }

    @Test func aPieceWithNoUsableSizeIsRefused() throws {
        let flat = madeUp(.armchair, ItemSize(width: 0.8, depth: 0, height: 0.8))
        let result = PiecePlacing.drop(flat, at: Vec2(x: 3.4, z: 1.4), in: try good(), room: try room())
        #expect(result == .failure(.badSize(pieceID: flat.id)))
    }

    // MARK: Dropping on an item of the piece's kind

    @Test func aPieceDroppedOnAnItemOfItsKindGoesOnThatItem() throws {
        let result = PiecePlacing.drop(
            try piece("harbor-sofa"), at: Vec2(x: 1.8, z: 4.4), in: try good(), room: try room())
        #expect(result == .success(.setPiece(itemID: "sofa-1")))
    }

    @Test func anItemOfTheKindUnderARugOrLampIsStillFound() throws {
        let layout = try good()
        // The coffee table stands on the rug; a lamp piece over the side table finds the lamp, not the table.
        let lamp = try piece("paper-shade-lamp")
        #expect(PiecePlacing.target(for: lamp, at: Vec2(x: 3.2, z: 4.58), in: layout) == "table-lamp-1")
        let table = madeUp(.coffeeTable, ItemSize(width: 1.1, depth: 0.6, height: 0.42))
        #expect(PiecePlacing.target(for: table, at: Vec2(x: 1.8, z: 3.2), in: layout) == "coffee-table-1")
        #expect(PiecePlacing.target(for: table, at: Vec2(x: 3.2, z: 2.2), in: layout) == nil)
    }

    @Test func aLockedItemOrOneCarryingALockedItemRefusesTheDrop() throws {
        var layout = try good()
        let sofa = try #require(layout.items.firstIndex { $0.id == "sofa-1" })
        layout.items[sofa].locked = true
        let result = PiecePlacing.drop(try piece("harbor-sofa"), at: Vec2(x: 1.8, z: 4.4), in: layout, room: try room())
        #expect(result == .failure(.locked(itemID: "sofa-1")))
        #expect(
            PiecePlacing.Refusal.locked(itemID: "sofa-1").description
                == "sofa-1 is locked. Unlock it in the inspector to put a piece on it.")

        var carrying = try good()
        let lamp = try #require(carrying.items.firstIndex { $0.id == "table-lamp-1" })
        carrying.items[lamp].locked = true
        let table = madeUp(.sideTable, ItemSize(width: 0.5, depth: 0.5, height: 0.6))
        let refused = PiecePlacing.drop(table, at: Vec2(x: 3.2, z: 4.58), in: carrying, room: try room())
        #expect(refused == .failure(.locked(itemID: "side-table-1")))
    }

    // MARK: Mounted kinds (decision 314's rules)

    @Test func aLampPieceStandsOnTheTableUnderTheDropAndIsRefusedOnTheFloor() throws {
        let lamp = try piece("paper-shade-lamp")
        let item = try PiecePlacing.item(for: lamp, at: Vec2(x: 1.8, z: 3.2), in: good(), room: room()).get()
        #expect(item.mount == .surface && item.size == lamp.size && item.pieceID == lamp.id)
        #expect(abs(item.elevation - 0.43) < 1e-9)
        let floor = PiecePlacing.drop(lamp, at: Vec2(x: 3.4, z: 1.4), in: try good(), room: try room())
        #expect(floor == .failure(.noSupport(.tableLamp)))
        #expect(
            PiecePlacing.Refusal.noSupport(.tableLamp).description
                == "Drop it on a table, shelf or other piece to stand the table lamp on.")
    }

    @Test func artHangsOnTheNearestWallAtThePiecesSize() throws {
        let art = madeUp(.wallArt, ItemSize(width: 1.0, depth: 0.04, height: 0.7))
        let item = try PiecePlacing.item(for: art, at: Vec2(x: 1.8, z: 4.6), in: good(), room: room()).get()
        #expect(item.mount == .wall && item.size == art.size)
        #expect(abs(item.position.z - (4.88 - PoseProposer.wallGap - 0.02)) < 1e-9)
        #expect(item.yawDegrees == 180)
    }

    @Test func aCeilingLightPieceKeepsItsHeightAndStaysUnderTheCeiling() throws {
        let room = try room()
        let short = madeUp(.ceilingLight, ItemSize(width: 0.5, depth: 0.5, height: 0.2))
        let item = try PiecePlacing.item(for: short, at: Vec2(x: 2, z: 2), in: good(), room: room).get()
        #expect(item.size.height == 0.2)
        #expect(abs(item.elevation - room.constants.pendantClearanceIdeal.lowerBound) < 1e-9)
        let tall = madeUp(.ceilingLight, ItemSize(width: 0.5, depth: 0.5, height: 0.6))
        let hung = try PiecePlacing.item(for: tall, at: Vec2(x: 2, z: 2), in: good(), room: room).get()
        #expect(hung.size.height == 0.6)
        #expect(abs(hung.elevation + hung.size.height - room.room.ceilingHeight) < 1e-9)
    }

    // MARK: The drag's preview

    @Test func thePreviewNamesTheTargetOrDrawsTheNewFootprint() throws {
        let layout = try good()
        let room = try room()
        let sofa = try piece("harbor-sofa")
        let onSofa = PiecePlacing.preview(sofa, at: Vec2(x: 1.8, z: 4.4), in: layout, room: room)
        #expect(onSofa == .target(itemID: "sofa-1", footprint: try #require(layout.item("sofa-1")).footprint.corners))
        guard case .newItem(let footprint) = PiecePlacing.preview(sofa, at: Vec2(x: 2, z: 1.6), in: layout, room: room)
        else {
            Issue.record("no new item")
            return
        }
        #expect(footprint.count == 4)
        let lamp = try piece("paper-shade-lamp")
        guard case .refused = PiecePlacing.preview(lamp, at: Vec2(x: 3.4, z: 1.4), in: layout, room: room) else {
            Issue.record("a lamp on the floor is not refused")
            return
        }
    }

    // MARK: Add to Room

    @Test func addToRoomFindsAPlaceThatFailsNoHardRule() throws {
        let room = try room()
        let chair = try piece("reading-lounge-chair")
        guard
            case .placed(let item, let layout) = PiecePlacing.findRoom(
                for: chair, in: try good(), room: room, profile: nil)
        else {
            Issue.record("no place found")
            return
        }
        #expect(item.pieceID == chair.id && item.size == chair.size && item.id == "armchair-2")
        #expect(layout.item(item.id) == item)
        #expect(RuleCatalog.standard.evaluate(prepared: room, layout: layout).isValid)
        // The same layout and piece land in the same place.
        #expect(
            PiecePlacing.findRoom(for: chair, in: try good(), room: room, profile: nil) == .placed(item, layout: layout)
        )
    }

    @Test func addToRoomStandsALampOnAPiece() throws {
        let lamp = try piece("paper-shade-lamp")
        guard
            case .placed(let item, let layout) = PiecePlacing.findRoom(
                for: lamp, in: try good(), room: try room(), profile: nil)
        else {
            Issue.record("no place found")
            return
        }
        #expect(item.mount == .surface && item.elevation > 0)
        let support = Resting.supports(of: layout.items, tolerance: try room().constants.restingTolerance)[item.id]
        #expect(support != nil)
    }

    @Test func addToRoomSaysSoWhenNothingFits() throws {
        let huge = madeUp(.sofa, ItemSize(width: 5.5, depth: 1.0, height: 0.8))
        let found = PiecePlacing.findRoom(for: huge, in: try good(), room: try room(), profile: nil)
        #expect(
            found
                == .noRoom(
                    "Nowhere in this layout takes Made-up without failing a rule. Drag it onto the plan to place it by "
                        + "hand, or make room first."))
    }

    @Test func aLayoutThatAlreadyFailsStillTakesAPieceThatAddsNoFailure() throws {
        let room = try room()
        let failing = try fixtureCatalog.layout(room: "living-rect", variant: "chair-in-door-swing")
        let before = Set(PiecePlacing.hardFailures(in: failing, room: room, profile: nil))
        #expect(!before.isEmpty)
        guard
            case .placed(_, let layout) = PiecePlacing.findRoom(
                for: try piece("paper-shade-lamp"), in: failing, room: room, profile: nil)
        else {
            Issue.record("no place found")
            return
        }
        #expect(Set(PiecePlacing.hardFailures(in: layout, room: room, profile: nil)).isSubset(of: before))
    }

    @Test func aTVOverOpenFloorHangsOnTheNearestWall() throws {
        let tv = madeUp(.tv, ItemSize(width: 1.4, depth: 0.06, height: 0.8))
        let item = try PiecePlacing.item(for: tv, at: Vec2(x: 0.5, z: 2.2), in: good(), room: room()).get()
        #expect(item.mount == .wall && item.size == tv.size && item.yawDegrees == 90)
    }

    /// The review's M2: two thin surface items can rest on each other, and the walk for a locked rider ends anyway.
    @Test func aCycleOfSupportsDoesNotHangTheLockCheck() throws {
        var layout = try good()
        let tray = { (id: String, elevation: Double, locked: Bool) in
            PlacedItem(
                id: id, kind: .other, name: id, size: ItemSize(width: 0.3, depth: 0.3, height: 0.02),
                position: Vec2(x: 1.8, z: 3.2), yawDegrees: 0, elevation: elevation, mount: .surface, locked: locked,
                placedBy: .user)
        }
        layout.items += [tray("tray-a", 0.5, true), tray("tray-b", 0.52, false)]
        let tolerance = try room().constants.restingTolerance
        let supports = Resting.supports(of: layout.items, tolerance: tolerance)
        #expect(supports["tray-a"] == "tray-b" && supports["tray-b"] == "tray-a")
        #expect(!PiecePlacing.isLocked("sofa-1", in: layout, tolerance: tolerance))
        #expect(PiecePlacing.isLocked("tray-b", in: layout, tolerance: tolerance))
    }

    @Test func aSearchAskedToStopStops() throws {
        let found = PiecePlacing.findRoom(
            for: try piece("reading-lounge-chair"), in: try good(), room: try room(), profile: nil,
            shouldStop: { true })
        #expect(found == .stopped)
    }

    /// The screenshots' drop point (decision 494) adds no hard failure and keeps the primary walkways passing.
    @Test func theScreenshotsDropPointIsClearOfTheDoor() throws {
        let room = try room()
        let layout = try good()
        let item = try PiecePlacing.item(
            for: piece("reading-lounge-chair"), at: Vec2(x: 3.6, z: 2.2), in: layout, room: room
        ).get()
        let placed = try #require(EditApplier.apply([.place(item: item)], to: layout, in: room).layout)
        let report = RuleCatalog.standard.evaluate(prepared: room, layout: placed)
        #expect(report.isValid)
        let walkways = report.findings.filter { $0.ruleID.rawValue == "primaryWalkway" }
        #expect(walkways.allSatisfy { $0.status != .fail })
    }

    @Test func mountsFollowTheKind() {
        #expect(PiecePlacing.mounts(for: .tv) == [.surface, .wall])
        #expect(PiecePlacing.mounts(for: .mirror) == [.wall])
        #expect(PiecePlacing.mounts(for: .ceilingLight) == [.surface])
        #expect(PiecePlacing.mounts(for: .sofa) == [.floor])
    }
}
