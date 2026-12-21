import Foundation
import Testing

@testable import AtelierCore

/// A file holding a later kind (`FurnitureKind.laterKinds`, decisions 836 and 837) is written at a version an older
/// build refuses as newer, and a file without one is written as before.
struct LaterKindVersionTests {
    static func crib(_ id: String = "crib-1") -> PlacedItem {
        PlacedItem(
            id: id, kind: .crib, name: id, size: ItemSize(width: 0.75, depth: 1.35, height: 0.9),
            position: Vec2(x: 0.675, z: 3.5), yawDegrees: 90, elevation: 0, mount: .floor, locked: false,
            placedBy: .designer, zoneID: nil, rationale: nil)
    }

    @Test func theLaterKindsAreTheShelvingUnitTheCribAndTheWallLamp() {
        #expect(FurnitureKind.laterKinds == [.shelvingUnit, .crib, .wallLamp])
        #expect(FurnitureKind.allCases.filter(\.isLaterKind) == [.shelvingUnit, .wallLamp, .crib])
    }

    @Test func aLayoutWithALaterKindIsVersionFour() throws {
        let room = try ShelvingUnitTests.plainRoom()
        #expect(Layout.currentSchemaVersion == Layout.ignoredFindingsSchemaVersion)
        let plain = makeLayout(items: [])
        #expect(plain.schemaVersion == 1)
        #expect(try plain.validated(in: room).schemaVersion == 1)
        let withCrib = makeLayout(items: [Self.crib()])
        #expect(withCrib.schemaVersion == 4)
        #expect(try withCrib.validated(in: room).schemaVersion == 4)
        var proposed = withCrib
        proposed.proposedSurfaces = RoomSurfaces(floor: SurfaceFinish(kind: .wood, source: .lab))
        #expect(try proposed.validated(in: room).schemaVersion == 4)
        #expect(proposed.withoutProposedSurfaces().schemaVersion == 4)
        // Removing the crib brings a layout back to the version that holds the rest.
        var removed = withCrib
        removed.items = []
        #expect(try removed.validated(in: room).schemaVersion == 1)
    }

    /// What an older build, which reads layouts up to version 3, makes of one holding a crib: newer, not malformed.
    @Test func anOlderBuildRefusesALayoutWithACribAsNewer() throws {
        let data = try ContractCoding.encoder.encode(makeLayout(items: [Self.crib()]))
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = try ProjectStore.create(
            at: directory.appending(path: "Made-up.atelier"), name: "Made-up", room: Samples.room)
        #expect(throws: ProjectStoreError.newerSchemaVersion(file: "designs/a.json", found: 4, supported: 3)) {
            _ = try store.decode(Layout.self, from: data, file: "designs/a.json", supported: 3)
        }
    }

    @Test func aCatalogWithALaterKindIsVersionThree() {
        var shelf = PieceTests.harbor
        shelf.kind = .shelvingUnit
        #expect(PieceList.schemaVersion(for: [PieceTests.harbor]) == 1)
        #expect(PieceList.schemaVersion(for: [PieceTests.harbor, shelf]) == 3)
        #expect(PieceList.schemaVersion(for: [PieceTests.rug, shelf]) == 3)
        #expect(PieceList(pieces: [shelf]).schemaVersion == 3)
    }

    @Test func historyLinesOfALaterKindAreVersionSeven() {
        let size = ItemSize(width: 0.75, depth: 1.35, height: 0.9)
        let range = LengthRange(min: 0.6, max: 0.85)
        let intent = ItemIntent(
            id: "crib-1", kind: .crib, zoneID: "sleep", widthRange: range, depthRange: range, heightRange: range,
            required: true, isAnchor: false, mount: .floor)
        #expect(HistoryEntry.laterKindSchemaVersion == 7)
        #expect(HistoryEntry.schemaVersion(for: .place(item: Self.crib())) == 7)
        #expect(HistoryEntry.schemaVersion(for: .add(item: intent)) == 7)
        #expect(
            HistoryEntry.schemaVersion(
                for: .setPiece(itemID: "crib-1", piece: PieceAssignment(pieceID: "crib", kind: .crib, size: size))) == 7
        )
        var sofa = Self.crib("sofa-1")
        sofa.kind = .sofa
        #expect(HistoryEntry.schemaVersion(for: .place(item: sofa)) == 1)
        #expect(
            HistoryEntry.schemaVersion(for: .setPiece(itemID: "crib-1", piece: nil)) == HistoryEntry.pieceSchemaVersion)
    }

    @Test func anIntentAndABriefWithALaterKindAreVersionTwo() throws {
        let range = LengthRange(min: 0.6, max: 0.85)
        func item(_ kind: FurnitureKind) -> ItemIntent {
            ItemIntent(
                id: "item-1", kind: kind, zoneID: "z", widthRange: range, depthRange: range, heightRange: range,
                required: true, isAnchor: false, mount: .floor)
        }
        #expect(DesignIntent(zones: [], items: [item(.sofa)], relationships: [], rationale: "").schemaVersion == 1)
        #expect(DesignIntent(zones: [], items: [item(.crib)], relationships: [], rationale: "").schemaVersion == 2)
        #expect(DesignBrief.currentSchemaVersion == 2)
        func brief(_ kinds: [FurnitureKind], kept: [PlacedItem] = []) -> DesignBrief {
            DesignBrief(text: "", roomType: .bedroom, requiredZones: [], requiredKinds: kinds, keptItems: kept)
        }
        #expect(brief([.bed]).schemaVersion == 1)
        #expect(brief([.shelvingUnit]).schemaVersion == 2)
        #expect(brief([], kept: [Self.crib()]).schemaVersion == 2)
        #expect(brief([], kept: [Self.crib()]).holdsLaterKind)
    }
}
