import AtelierCore
import Foundation
import Testing

@testable import AtelierStudio

/// Standing items on built-ins in the studio's logic (decisions 1843 to 1847), in the made-up `dining-cabinets/good`: base
/// cabinets 1 to 4 along `wall-1`, 0.6 m wide each from z = 0 and 0.914 m high, and the plant, 1.4 m high, at
/// (4.87, 3.87).
final class BuiltInStandingTests {
    private let directory: URL
    private let house: House
    private let tolerance = RuleConstants.standard.restingTolerance

    init() throws {
        directory = try temporaryDirectory()
        house = try FixtureHouse.build(at: directory.appending(path: "house"), catalog: fixtureCatalog)
    }

    deinit { try? FileManager.default.removeItem(at: directory) }

    private func openGood() throws -> EditSession {
        let store = try house.store(forRoom: "dining-cabinets")
        return try EditSession.open(store: store, variant: "good", room: try PreparedRoom(store.room()), profiles: [])
    }

    private func apply(_ operation: EditOperation, to session: inout EditSession) throws {
        guard case .applied = try session.apply(operation) else {
            Issue.record("\(operation) was not applied")
            return
        }
    }

    @Test func aStandOnACabinetIsOneLineAndUndoes() throws {
        var session = try openGood()
        let original = session.layout
        try apply(.stand(itemID: "plant-1", on: "baseCabinet-4"), to: &session)
        #expect(session.undoName == "Stand plant-1 on baseCabinet-4")
        let store = try house.store(forRoom: "dining-cabinets")
        let line = try #require(try store.history().last)
        #expect(line.schemaVersion == 22 && line.operation == .stand(itemID: "plant-1", on: "baseCabinet-4"))
        let history = try LayoutHistory.read(variant: "good", in: store, limit: 10)
        #expect(history.steps.count == 1)
        #expect(try store.layout(variant: "good") == session.layout)
        _ = try session.undo()
        #expect(session.layout.items == original.items)
    }

    @Test func itSlidesAlongTheRunAndComesDownPastIt() throws {
        var session = try openGood()
        try apply(.stand(itemID: "plant-1", on: "baseCabinet-4"), to: &session)
        let start = try #require(session.layout.item("plant-1")).position
        func operation(_ offset: Vec2) -> EditOperation? {
            GroupMove.operations(
                moving: ["plant-1"], by: offset, in: session.layout, room: session.room.room, tolerance: tolerance
            ).first
        }
        let along = Vec2(x: 0, z: -1.2)
        #expect(operation(along) == .move(itemID: "plant-1", position: start + along))
        let off = Vec2(x: 0.8, z: 1.5)
        #expect(operation(off) == .stand(itemID: "plant-1", on: nil, position: start + off))
        // Over the tall cabinet, which is higher, it does not stay in the air.
        #expect(
            operation(Vec2(x: 0, z: 0.6)) == .stand(itemID: "plant-1", on: nil, position: start + Vec2(x: 0, z: 0.6)))
    }

    @Test func anOptionDragStandsItOnTheIsland() throws {
        let session = try openGood()
        let island = Vec2(x: 2.2, z: 1.6)
        #expect(
            GroupMove.standing(
                "plant-1", at: island, pointer: island, in: session.layout, room: session.room.room,
                tolerance: tolerance)
                == .support("island-1", .stand(itemID: "plant-1", on: "island-1", position: island)))
    }

    @Test func aLampAndATVClickedOnACounterStandOnIt() throws {
        let session = try openGood()
        let point = Vec2(x: 0.3, z: 2.0)
        for kind in [FurnitureKind.tableLamp, .tv] {
            let item = try ItemFactory.mountedItem(kind: kind, at: point, in: session.layout, room: session.room).get()
            #expect(item.mount == .surface && item.elevation == 0.914 && item.yawDegrees == 90)
            var layout = session.layout
            layout.items.append(item)
            #expect(
                Resting.builtIns(under: layout.items, in: session.room.room, tolerance: tolerance)
                    == [item.id: "baseCabinet-4"])
        }
        #expect(throws: (any Error).self) {
            try ItemFactory.mountedItem(
                kind: .tableLamp, at: Vec2(x: 1.2, z: 3.4), in: session.layout, room: session.room
            ).get()
        }
    }

    @Test func aRemovalNamesWhatItLeavesStanding() throws {
        var session = try openGood()
        try apply(.stand(itemID: "plant-1", on: "baseCabinet-4"), to: &session)
        let layouts = [BuiltInChanges.NamedLayout(name: "good", layout: session.layout)]
        let room = session.room.room
        #expect(BuiltInChanges.standing(on: ["baseCabinet-1"], in: room, layouts: layouts).isEmpty)
        let standing = BuiltInChanges.standing(on: ["baseCabinet-4"], in: room, layouts: layouts)
        #expect(
            BuiltInText.strands(standing, count: 1)
                == "plant-1 in the layout “good” stands on it. It stays where it is with nothing underneath until you move "
                + "it.")
        #expect(BuiltInText.strands([], count: 1) == nil)
        // The room takes the removal, the layout is left as it is, and the check names it.
        let removal = BuiltInChanges.removal(of: ["baseCabinet-4"], in: room)
        #expect(BuiltInChanges.newlyFailing(removal, in: room, layouts: layouts) == ["good"])
        let store = try house.store(forRoom: "dining-cabinets")
        let answered = try room.answering(removal)
        try store.replaceRoom(
            with: answered, expecting: store.room(),
            recording: HistoryEntry(
                timestamp: Date(timeIntervalSince1970: 1_800_000_000), variant: "good", roomAnswer: removal,
                actor: .user))
        #expect(try store.layout(variant: "good").items == session.layout.items)
    }
}
