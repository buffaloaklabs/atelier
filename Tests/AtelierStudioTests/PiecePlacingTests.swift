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
                == "Drop it on a table, shelf, counter or other piece to stand the table lamp on.")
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
        #expect(support == "coffee-table-1")
    }

    /// Decision 492 as amended: a lamp stands on a table, dresser or desk, never a TV or what carries one.
    @Test func addToRoomKeepsALampOffATVAndWhatCarriesOne() throws {
        let room = try room()
        let lamp = try piece("paper-shade-lamp")
        for variant in ["good", "no-lamps"] {
            var layout = try fixtureCatalog.layout(room: "living-rect", variant: variant)
            // Nothing but the TV stand, then a dresser in its place, holds things.
            layout.items.removeAll { ["coffee-table-1", "side-table-1", "table-lamp-1"].contains($0.id) }
            #expect(
                PiecePlacing.findRoom(for: lamp, in: layout, room: room, profile: nil)
                    == .noRoom(
                        "I found no free spot for Paper Shade Lamp on a table, dresser, desk, nightstand or sideboard. "
                            + "Make room on one, or add one first."))
            let stand = try #require(layout.items.firstIndex { $0.id == "tv-stand-1" })
            layout.items[stand].kind = .dresser
            guard case .noRoom = PiecePlacing.findRoom(for: lamp, in: layout, room: room, profile: nil) else {
                Issue.record("\(variant): the lamp stands on the piece that carries the TV")
                continue
            }
            // The same dresser with no TV on it takes the lamp.
            layout.items.removeAll { $0.kind == .tv }
            for index in layout.zones.indices { layout.zones[index].focalPoint = nil }
            guard case .placed = PiecePlacing.findRoom(for: lamp, in: layout, room: room, profile: nil) else {
                Issue.record("\(variant): the bare dresser takes no lamp")
                continue
            }
        }
    }

    @Test func addToRoomSaysSoWhenNothingFits() throws {
        let huge = madeUp(.sofa, ItemSize(width: 5.5, depth: 1.0, height: 0.8))
        let found = PiecePlacing.findRoom(for: huge, in: try good(), room: try room(), profile: nil)
        #expect(
            found
                == .noRoom(
                    "I found no place for Made-up among the ones I tried. "
                        + "Drag it onto the plan to place it by hand, or make room first."))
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

    /// Decision 1209: the piece overload is the kind overload with no zone and no `near`, and lands where it landed
    /// before (the places pinned here were read from the piece overload before the kind overload existed, and the
    /// lamp's when decision 492 was amended).
    @Test func thePieceOverloadIsUnchanged() throws {
        let room = try room()
        let failing = try fixtureCatalog.layout(room: "living-rect", variant: "chair-in-door-swing")
        let pinned:
            [(piece: String, layout: Layout, id: String, x: Double, z: Double, yaw: Double, elevation: Double)] =
                [
                    ("reading-lounge-chair", try good(), "armchair-2", 3.818, 1.955, 270, 0),
                    ("paper-shade-lamp", try good(), "table-lamp-2", 1.8, 3.2, 180, 0.43),
                    ("paper-shade-lamp", failing, "table-lamp-2", 1.8, 3.2, 180, 0.43),
                ]
        for case (let id, let layout, let itemID, let x, let z, let yaw, let elevation) in pinned {
            let piece = try piece(id)
            let found = PiecePlacing.findRoom(for: piece, in: layout, room: room, profile: nil)
            guard case .placed(let item, let placed) = found else {
                Issue.record("\(id): \(found)")
                continue
            }
            #expect(item.id == itemID && item.pieceID == id && item.size == piece.size && item.zoneID == nil)
            #expect(abs(item.position.x - x) < 1e-9 && abs(item.position.z - z) < 1e-9, "\(id)")
            #expect(item.yawDegrees == yaw && abs(item.elevation - elevation) < 1e-9, "\(id)")
            #expect(
                PiecePlacing.findRoom(
                    kind: piece.kind, size: piece.size, pieceID: piece.id, zoneID: "", near: nil, in: layout,
                    room: room, profile: nil) == .placed(item, layout: placed))
        }
        let sofa = try piece("harbor-sofa")
        #expect(
            PiecePlacing.findRoom(for: sofa, in: try good(), room: room, profile: nil)
                == .noRoom(
                    "I found no place for Harbor Sofa among the ones I tried. "
                        + "Drag it onto the plan to place it by hand, or make room first."))
        guard
            case .noRoom = PiecePlacing.findRoom(
                kind: .sofa, size: sofa.size, pieceID: sofa.id, zoneID: "", near: nil, in: try good(), room: room,
                profile: nil)
        else {
            Issue.record("the kind overload found room for harbor-sofa")
            return
        }
    }

    @Test func nearRanksPlacesByTheirGapToTheItem() throws {
        let room = try room()
        let layout = try good()
        let sofa = try #require(layout.item("sofa-1"))
        let size = ItemSize(width: 0.5, depth: 0.5, height: 0.6)
        let gap = { (found: PiecePlacing.Found) -> Double in
            guard case .placed(let item, _) = found else { return .infinity }
            return item.footprint.shape.distance(to: sofa.footprint.shape)
        }
        let plain = PiecePlacing.findRoom(
            kind: .sideTable, size: size, pieceID: nil, zoneID: "", near: nil, in: layout, room: room, profile: nil)
        let near = PiecePlacing.findRoom(
            kind: .sideTable, size: size, pieceID: nil, zoneID: "media", near: "sofa-1", in: layout, room: room,
            profile: nil)
        #expect(gap(near) < gap(plain))
        #expect(gap(near) <= 0.3 + 1e-6)
        guard case .placed(let item, let placed) = near else { return }
        #expect(item.zoneID == "media" && item.pieceID == nil)
        #expect(
            Set(PiecePlacing.hardFailures(in: placed, room: room, profile: nil))
                .isSubset(of: Set(PiecePlacing.hardFailures(in: layout, room: room, profile: nil))))
        // An item the layout does not hold ranks nothing.
        #expect(
            PiecePlacing.findRoom(
                kind: .sideTable, size: size, pieceID: nil, zoneID: "", near: "ottoman-9", in: layout, room: room,
                profile: nil) == plain)
    }

    @Test func aPieceWithNoUsableSizeGetsTheSameWordsFromBothOverloads() throws {
        let flat = madeUp(.armchair, ItemSize(width: 0, depth: 0.8, height: 0.8))
        let words = PiecePlacing.Found.noRoom(PiecePlacing.Refusal.badSize(pieceID: flat.id).description)
        #expect(PiecePlacing.findRoom(for: flat, in: try good(), room: try room(), profile: nil) == words)
        #expect(
            PiecePlacing.findRoom(
                kind: flat.kind, size: flat.size, pieceID: flat.id, zoneID: "", near: nil, in: try good(),
                room: try room(), profile: nil) == words)
    }

    @Test func mountsFollowTheKind() {
        #expect(PiecePlacing.mounts(for: .tv) == [.surface, .wall])
        #expect(PiecePlacing.mounts(for: .mirror) == [.wall])
        #expect(PiecePlacing.mounts(for: .ceilingLight) == [.surface])
        #expect(PiecePlacing.mounts(for: .sofa) == [.floor])
    }
}
