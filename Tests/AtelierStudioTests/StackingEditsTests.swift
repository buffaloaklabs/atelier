import AtelierCore
import Foundation
import Testing

@testable import AtelierStudio

/// Standing one item on another in the studio's logic (decisions 1830 to 1835), in `living-rect/good`: the plant, 0.35 m
/// square and 1 m high, and the coffee table, 1.2 by 0.6 m and 0.43 m high at (1.8, 3.2).
final class StackingEditsTests {
    private let directory: URL
    private let house: House
    private let tolerance = RuleConstants.standard.restingTolerance

    init() throws {
        directory = try temporaryDirectory()
        house = try FixtureHouse.build(at: directory.appending(path: "house"), catalog: fixtureCatalog)
    }

    deinit { try? FileManager.default.removeItem(at: directory) }

    private func openGood() throws -> EditSession {
        let store = try house.store(forRoom: "living-rect")
        return try EditSession.open(store: store, variant: "good", room: try PreparedRoom(store.room()), profiles: [])
    }

    private func apply(_ operation: EditOperation, to session: inout EditSession) throws {
        guard case .applied = try session.apply(operation) else {
            Issue.record("\(operation) was not applied")
            return
        }
    }

    private func supports(_ layout: Layout) -> [String: String] {
        Resting.supports(of: layout.items, tolerance: tolerance)
    }

    @Test func aStandIsOneStepOneLineAtItsVersionAndUndoes() throws {
        var session = try openGood()
        let original = session.layout
        // The side table carries its lamp up with it: a stack of three.
        try apply(.stand(itemID: "side-table-1", on: "coffee-table-1"), to: &session)
        let stood = session.layout
        #expect(supports(stood)["side-table-1"] == "coffee-table-1")
        #expect(supports(stood)["table-lamp-1"] == "side-table-1")
        #expect(session.undoName == "Stand side-table-1 on coffee-table-1")
        let store = try house.store(forRoom: "living-rect")
        let line = try #require(try store.history().last)
        #expect(try store.history().count == 1)
        #expect(line.schemaVersion == 22 && line.operation == .stand(itemID: "side-table-1", on: "coffee-table-1"))
        _ = try session.undo()
        #expect(session.layout.items == original.items)
        // An undo is written as the items taken out and put back, which older builds read.
        #expect(try store.history().dropFirst().allSatisfy { $0.schemaVersion < 22 })
        let history = try LayoutHistory.read(variant: "good", in: store, limit: 10)
        #expect(history.steps.first?.reversed != nil)
        _ = try session.redo()
        #expect(session.layout.items == stood.items)
        try apply(.move(itemID: "sofa-1", position: Vec2(x: 1.81, z: 4.405)), to: &session)
        let moved = try #require(try store.history().last)
        #expect(moved.schemaVersion == 1)
    }

    @Test func anItemMovedOffItsSupportComesDownAndALampDoesNot() throws {
        var session = try openGood()
        try apply(.stand(itemID: "plant-1", on: "coffee-table-1"), to: &session)
        let layout = session.layout
        let plant = try #require(layout.item("plant-1")).position
        func operation(_ id: String, by offset: Vec2) -> EditOperation? {
            GroupMove.operations(
                moving: [id], by: offset, in: layout, room: session.room.room, tolerance: tolerance
            ).first
        }
        let within = Vec2(x: 0.5, z: 0)
        #expect(operation("plant-1", by: within) == .move(itemID: "plant-1", position: plant + within))
        let off = Vec2(x: 0.7, z: 0)
        #expect(operation("plant-1", by: off) == .stand(itemID: "plant-1", on: nil, position: plant + off))
        let lamp = try #require(layout.item("table-lamp-1")).position
        #expect(operation("table-lamp-1", by: off) == .move(itemID: "table-lamp-1", position: lamp + off))
        // Its support moved with it, so it stays up.
        let movers = GroupMove.movers(of: ["plant-1", "coffee-table-1"], in: layout, tolerance: tolerance)
        #expect(movers == ["coffee-table-1"])
        try apply(.move(itemID: "coffee-table-1", position: Vec2(x: 1.7, z: 3.1)), to: &session)
        #expect(supports(session.layout)["plant-1"] == "coffee-table-1")
    }

    @Test func aGroupBringsDownOnlyWhatLeavesItsSupport() throws {
        var session = try openGood()
        try apply(.stand(itemID: "plant-1", on: "coffee-table-1"), to: &session)
        let operations = GroupMove.operations(
            moving: ["plant-1", "armchair-1"], by: Vec2(x: 0, z: -1), in: session.layout, room: session.room.room,
            tolerance: tolerance)
        guard case .applied = try session.apply(operations, named: "Move 2 items") else {
            Issue.record("not applied")
            return
        }
        #expect(session.layout.item("plant-1")?.mount == .floor && session.layout.item("plant-1")?.elevation == 0)
        #expect(session.undoName == "Move 2 items")
    }

    @Test func anOptionDragStandsSlidesAndSaysWhyNot() throws {
        var session = try openGood()
        let table = Vec2(x: 1.8, z: 3.2)
        func standing(_ id: String, _ point: Vec2, at position: Vec2? = nil) -> StandingDrag {
            GroupMove.standing(
                id, at: position ?? point, pointer: point, in: session.layout, room: session.room.room,
                tolerance: tolerance)
        }
        #expect(
            standing("plant-1", table)
                == .support("coffee-table-1", .stand(itemID: "plant-1", on: "coffee-table-1", position: table)))
        #expect(standing("plant-1", Vec2(x: 1.8, z: 4.4)) == .unsuitable("Nothing stands on sofa-1."))
        // Only the rug is there.
        #expect(standing("plant-1", Vec2(x: 2.6, z: 2.3)) == .nothingUnder)
        #expect(standing("rug-1", table) == .nothingUnder)
        // Its own lamp is not under the side table.
        #expect(standing("side-table-1", Vec2(x: 3.2, z: 4.58)) == .nothingUnder)
        try apply(.stand(itemID: "plant-1", on: "coffee-table-1"), to: &session)
        let slid = table + Vec2(x: 0.3, z: 0)
        #expect(
            standing("plant-1", slid) == .support("coffee-table-1", .move(itemID: "plant-1", position: slid)))
    }

    // MARK: A piece from the sidebar

    private func box(_ size: ItemSize, kind: FurnitureKind = .other) -> Piece {
        Piece(id: "made-up-box", name: "Made-up Box", kind: kind, size: size, status: .considering)
    }

    @Test func aNewPieceStandsOnWhatIsUnderTheDrop() throws {
        let session = try openGood()
        let piece = box(ItemSize(width: 0.4, depth: 0.3, height: 0.3))
        let point = Vec2(x: 2.0, z: 3.2)
        let stood = try #require(
            PiecePlacing.standing(piece, at: point, in: session.layout, room: session.room)
        ).get()
        #expect(stood.supportID == "coffee-table-1")
        #expect(stood.item.mount == .surface && stood.item.elevation == 0.43 && stood.item.position == point)
        #expect(stood.item.yawDegrees == 180 && stood.item.pieceID == "made-up-box")
        #expect(
            PiecePlacing.preview(piece, at: point, standing: true, in: session.layout, room: session.room)
                == .standing(
                    supportID: "coffee-table-1",
                    support: try #require(session.layout.item("coffee-table-1")).footprint.corners,
                    footprint: stood.item.footprint.corners))
        // Over open floor Option changes nothing, and neither does it for art.
        #expect(
            PiecePlacing.standing(piece, at: Vec2(x: 3.4, z: 1.4), in: session.layout, room: session.room) == nil)
        let art = box(ItemSize(width: 0.6, depth: 0.03, height: 0.5), kind: .wallArt)
        #expect(PiecePlacing.standing(art, at: point, in: session.layout, room: session.room) == nil)
        let sofa = PiecePlacing.standing(
            piece, at: Vec2(x: 1.8, z: 4.4), in: session.layout, room: session.room)
        #expect(throws: PiecePlacing.Refusal.cannotStand("Nothing stands on sofa-1.")) { try sofa?.get() }
        #expect(
            PiecePlacing.standingChoices(for: piece, in: session.layout) == [
                "tv-stand-1", "coffee-table-1", "side-table-1", "bookshelf-1",
            ])
        // A tall one, under a 2.44 m ceiling.
        let tall = box(ItemSize(width: 0.3, depth: 0.3, height: 1.0))
        let high = PiecePlacing.standing(tall, on: "bookshelf-1", in: session.layout, room: session.room)
        #expect(throws: PiecePlacing.Refusal.self) { try high.get() }
    }
}
