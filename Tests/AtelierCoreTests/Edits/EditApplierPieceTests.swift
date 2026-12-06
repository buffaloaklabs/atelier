import Foundation
import Testing

@testable import AtelierCore

/// `EditOperation.setPiece` through `EditApplier`: a catalog piece's ID and size on an item of its kind, keeping what
/// stands on it or hangs from it right (decision 306).
struct EditApplierPieceTests {
    private func livingRectGood() throws -> (PreparedRoom, Layout) {
        (
            try PreparedRoom(fixtureCatalog.room("living-rect")),
            try fixtureCatalog.layout(room: "living-rect", variant: "good")
        )
    }

    private let harbor = PieceAssignment(
        pieceID: "harbor-sofa", kind: .sofa, size: ItemSize(width: 2.134, depth: 0.94, height: 0.838))

    @Test func setPiecePutsThePieceOnTheItem() throws {
        let (room, layout) = try livingRectGood()
        let result = EditApplier.apply([.setPiece(itemID: "sofa-1", piece: harbor)], to: layout, in: room)
        #expect(result.applied == [0] && result.refused.isEmpty)
        let sofa = try #require(result.layout?.item("sofa-1"))
        let before = try #require(layout.item("sofa-1"))
        #expect(sofa.pieceID == "harbor-sofa")
        #expect(sofa.size == harbor.size)
        #expect(sofa.position == before.position)
        #expect(sofa.yawDegrees == before.yawDegrees)
        #expect(sofa.elevation == before.elevation && sofa.mount == before.mount)
        for item in layout.items where item.id != "sofa-1" {
            #expect(result.layout?.item(item.id) == item)
        }
    }

    @Test func setPieceRefusesAnotherKind() throws {
        let (room, layout) = try livingRectGood()
        let chair = PieceAssignment(
            pieceID: "reading-lounge-chair", kind: .armchair, size: ItemSize(width: 0.813, depth: 0.864, height: 0.787))
        let result = EditApplier.apply([.setPiece(itemID: "sofa-1", piece: chair)], to: layout, in: room)
        #expect(result.refused.map(\.reason) == [.pieceMismatch])
        #expect(result.layout == layout)
        var invalid = harbor
        invalid.pieceID = "Harbor Sofa"
        let named = EditApplier.apply([.setPiece(itemID: "sofa-1", piece: invalid)], to: layout, in: room)
        #expect(named.refused.map(\.reason) == [.pieceMismatch])
    }

    @Test func setPieceRefusesALockedItem() throws {
        let (room, layout) = try livingRectGood()
        let result = EditApplier.apply(
            [.lock(itemID: "sofa-1"), .setPiece(itemID: "sofa-1", piece: harbor)], to: layout, in: room)
        #expect(result.refused.map(\.reason) == [.lockedItem])
        #expect(result.layout?.item("sofa-1")?.pieceID == nil)
    }

    @Test func setPieceRefusesANonFiniteSize() throws {
        let (room, layout) = try livingRectGood()
        var piece = harbor
        piece.size.depth = .infinity
        let result = EditApplier.apply([.setPiece(itemID: "sofa-1", piece: piece)], to: layout, in: room)
        #expect(result.refused.map(\.reason) == [.notFinite])
    }

    @Test func aTallerSupportLiftsItsRiders() throws {
        let (room, layout) = try livingRectGood()
        let table = PieceAssignment(
            pieceID: "tall-table", kind: .sideTable, size: ItemSize(width: 0.5, depth: 0.5, height: 0.7))
        let result = EditApplier.apply([.setPiece(itemID: "side-table-1", piece: table)], to: layout, in: room)
        let edited = try #require(result.layout)
        #expect(isClose(try #require(edited.item("table-lamp-1")).elevation, 0.7))
        let report = RuleCatalog.standard.evaluate(prepared: room, layout: edited)
        let supported = report.findings.filter { $0.ruleID == "surfaceSupported" }
        #expect(!supported.isEmpty && supported.allSatisfy { $0.status != .fail })
    }

    @Test func aCeilingLightKeepsItsTop() throws {
        let (room, layout) = try livingRectGood()
        let light = PieceAssignment(
            pieceID: "tall-pendant", kind: .ceilingLight, size: ItemSize(width: 0.5, depth: 0.5, height: 0.3))
        let result = EditApplier.apply([.setPiece(itemID: "ceiling-light-1", piece: light)], to: layout, in: room)
        let before = try #require(layout.item("ceiling-light-1"))
        let after = try #require(result.layout?.item("ceiling-light-1"))
        #expect(isClose(after.elevation, before.elevation - 0.15))
        #expect(isClose(after.elevation + after.size.height, before.elevation + before.size.height))
    }

    @Test func aWallItemKeepsItsCenterHeight() throws {
        let (room, layout) = try livingRectGood()
        let art = PlacedItem(
            id: "wall-art-1", kind: .wallArt, name: "Art", size: ItemSize(width: 0.9, depth: 0.04, height: 0.7),
            position: Vec2(x: 1.8, z: 4.84), yawDegrees: 180, elevation: 0.95, mount: .wall, placedBy: .user)
        let piece = PieceAssignment(
            pieceID: "big-print", kind: .wallArt, size: ItemSize(width: 0.9, depth: 0.04, height: 0.9))
        let result = EditApplier.apply(
            [.place(item: art), .setPiece(itemID: "wall-art-1", piece: piece)], to: layout, in: room)
        #expect(result.refused.isEmpty)
        let after = try #require(result.layout?.item("wall-art-1"))
        #expect(isClose(after.elevation, 0.85))
        #expect(isClose(after.elevation + after.size.height / 2, 0.95 + 0.35))
    }

    @Test func clearingAPieceKeepsTheSize() throws {
        let (room, layout) = try livingRectGood()
        let chosen = try #require(
            EditApplier.apply([.setPiece(itemID: "sofa-1", piece: harbor)], to: layout, in: room).layout)
        let result = EditApplier.apply([.setPiece(itemID: "sofa-1", piece: nil)], to: chosen, in: room)
        let sofa = try #require(result.layout?.item("sofa-1"))
        #expect(sofa.pieceID == nil)
        #expect(sofa.size == harbor.size)
        #expect(sofa.position == chosen.item("sofa-1")?.position)
    }

    @Test func setPieceAfterResizeIsSameItemTwice() throws {
        let (room, layout) = try livingRectGood()
        let result = EditApplier.apply(
            [
                .resize(itemID: "sofa-1", size: ItemSize(width: 2.0, depth: 0.9, height: 0.8)),
                .setPiece(itemID: "sofa-1", piece: harbor),
            ], to: layout, in: room)
        #expect(result.applied == [0])
        #expect(result.refused.map(\.reason) == [.sameItemTwice])
        #expect(result.refused.map(\.index) == [1])
    }

    @Test func setPieceRoundTrips() throws {
        for operation in [
            EditOperation.setPiece(itemID: "sofa-1", piece: harbor), .setPiece(itemID: "sofa-1", piece: nil),
        ] {
            let data = try ContractCoding.encoder.encode(operation)
            #expect(try ContractCoding.decoder.decode(EditOperation.self, from: data) == operation)
            let issues = JSONSchemaValidator.validate(
                data, against: EditOperation.jsonSchema, definitions: ContractSchemas.definitions)
            #expect(issues == [])
            let text = String(decoding: data, as: UTF8.self)
            #expect(text.contains("\"type\" : \"setPiece\""))
            #expect(text.contains("\"piece\"") == (operation != .setPiece(itemID: "sofa-1", piece: nil)))
        }
    }

    @Test func aSetPieceLineIsWrittenAtVersionThree() {
        let date = Date(timeIntervalSince1970: 1_790_000_000)
        let line = HistoryEntry(
            timestamp: date, variant: "good", operation: .setPiece(itemID: "sofa-1", piece: harbor), actor: .user)
        #expect(line.schemaVersion == HistoryEntry.pieceSchemaVersion)
        let move = HistoryEntry(
            timestamp: date, variant: "good", operation: .move(itemID: "sofa-1", position: Vec2(x: 1, z: 1)),
            actor: .user)
        #expect(move.schemaVersion == HistoryEntry.editSchemaVersion)
        // A placed item naming a piece would lose it in an older reader, so it is refused there as newer.
        var item = PlacedItem(
            id: "sofa-2", kind: .sofa, name: "Sofa", size: harbor.size, position: Vec2(x: 1, z: 1), yawDegrees: 0,
            placedBy: .user)
        #expect(
            HistoryEntry(timestamp: date, variant: "good", operation: .place(item: item), actor: .user).schemaVersion
                == HistoryEntry.editSchemaVersion)
        item.pieceID = "harbor-sofa"
        #expect(
            HistoryEntry(timestamp: date, variant: "good", operation: .place(item: item), actor: .user).schemaVersion
                == HistoryEntry.pieceSchemaVersion)
    }
}
