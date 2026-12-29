import Foundation
import Testing

@testable import AtelierCore
@testable import AtelierStudio

/// Deleting a piece (decisions 660 to 665): its layouts cleared with their history, its entry and models removed, and
/// the shared model catalog left alone. Each test works on the made-up fixture house in a temporary directory.
final class PieceDeletionTests {
    private let directory: URL
    private let house: House

    init() throws {
        directory = try temporaryDirectory()
        house = try FixtureHouse.build(at: directory.appending(path: "house"), catalog: fixtureCatalog)
    }

    deinit {
        try? FileManager.default.removeItem(at: directory)
    }

    private var catalog: PieceCatalog { PieceCatalog(house: house) }

    private func store() throws -> ProjectStore {
        try house.store(forRoom: "living-rect")
    }

    private func choose(_ pieceID: String, on itemID: String, in variant: String) throws {
        let store = try store()
        var session = try EditSession.open(
            store: store, variant: variant, room: try PreparedRoom(store.room()), profiles: [])
        let piece = try #require(try catalog.piece(pieceID))
        guard case .applied = try session.apply(.setPiece(itemID: itemID, piece: PieceAssignment(piece))) else {
            Issue.record("setPiece did not apply")
            return
        }
    }

    /// A made-up model: the zip signature and 60 more bytes.
    private func model(named name: String) throws -> URL {
        let url = directory.appending(path: name)
        try (Data([0x50, 0x4B, 0x03, 0x04]) + Data(repeating: 7, count: 60)).write(to: url)
        return url
    }

    private var modelsFolder: URL { catalog.url.appending(path: "models") }

    @Test func removeTakesTheEntryAndBothModels() throws {
        try catalog.attachModel(from: try model(named: "working.usdz"), to: "harbor-sofa")
        try catalog.attachFullModel(from: try model(named: "full.usdz"), to: "harbor-sofa")
        try catalog.attachModel(from: try model(named: "other.usdz"), to: "grand-sofa")
        let removed = try catalog.remove("harbor-sofa")
        #expect(removed.id == "harbor-sofa")
        #expect(try catalog.piece("harbor-sofa") == nil)
        let left = try FileManager.default.contentsOfDirectory(atPath: modelsFolder.path).sorted()
        #expect(left == ["grand-sofa.usdz"])
        #expect(try catalog.piece("grand-sofa")?.modelFile == "grand-sofa.usdz")
    }

    @Test func removeRefusesAnUnknownPieceAndLeavesAFolderInAModelsPlace() throws {
        #expect(throws: PieceCatalogError.unknownPiece("no-such-piece")) { try self.catalog.remove("no-such-piece") }
        let folder = modelsFolder.appending(path: "harbor-sofa.usdz")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try catalog.remove("harbor-sofa")
        #expect(FileManager.default.fileExists(atPath: folder.path))
    }

    @Test func aPieceNotPlacedIsRemovedAndNoLayoutChanges() throws {
        let before = try store().readHistory().entries.count
        let outcome = PieceDeletion.delete("harbor-sofa", house: house)
        #expect(outcome.removed?.id == "harbor-sofa")
        #expect(outcome.cleared.isEmpty && outcome.failures.isEmpty && outcome.catalogProblem == nil)
        #expect(try catalog.piece("harbor-sofa") == nil)
        #expect(try store().readHistory().entries.count == before)
    }

    @Test func everyLayoutNamingThePieceKeepsItsItemsAsPlainItems() throws {
        try choose("harbor-sofa", on: "sofa-1", in: "good")
        try choose("harbor-sofa", on: "sofa-1", in: "walkway-20-inches")
        let store = try store()
        let placed = try store.layout(variant: "good")
        let before = try store.readHistory().entries.count
        let outcome = PieceDeletion.delete("harbor-sofa", house: house)
        #expect(outcome.removed?.id == "harbor-sofa")
        #expect(Set(outcome.cleared) == ["living-rect/good", "living-rect/walkway-20-inches"])
        let cleared = try store.layout(variant: "good")
        let sofa = try #require(cleared.item("sofa-1"))
        let original = try #require(placed.item("sofa-1"))
        #expect(sofa.pieceID == nil)
        #expect(sofa.kind == original.kind && sofa.size == original.size && sofa.position == original.position)
        #expect(sofa.yawDegrees == original.yawDegrees)
        #expect(try store.layout(variant: "walkway-20-inches").item("sofa-1")?.pieceID == nil)
        // One history line per layout: the `setPiece` that cleared it, by the person.
        let added = try store.readHistory().entries.dropFirst(before)
        #expect(added.count == 2)
        for entry in added {
            #expect(entry.actor == .user)
            #expect(entry.change == .edit(.setPiece(itemID: "sofa-1", piece: nil)))
        }
        #expect(PiecePlacements.read(house: house).byPiece["harbor-sofa"] == nil)
    }

    @Test func aLockedItemIsClearedToo() throws {
        try choose("harbor-sofa", on: "sofa-1", in: "good")
        let store = try store()
        var session = try EditSession.open(
            store: store, variant: "good", room: try PreparedRoom(store.room()), profiles: [])
        _ = try session.apply(.lock(itemID: "sofa-1"))
        let outcome = PieceDeletion.delete("harbor-sofa", house: house)
        #expect(outcome.failures.isEmpty && outcome.removed != nil)
        let sofa = try #require(try store.layout(variant: "good").item("sofa-1"))
        #expect(sofa.pieceID == nil && sofa.locked)
    }

    @Test func aLayoutSkippedIsLeftToItsCaller() throws {
        try choose("harbor-sofa", on: "sofa-1", in: "good")
        try choose("harbor-sofa", on: "sofa-1", in: "walkway-20-inches")
        let outcome = PieceDeletion.delete("harbor-sofa", house: house, skipping: ["living-rect/good"])
        #expect(outcome.cleared == ["living-rect/walkway-20-inches"])
        #expect(try store().layout(variant: "good").item("sofa-1")?.pieceID == "harbor-sofa")
    }

    @Test func theSharedModelCatalogIsLeftAlone() throws {
        // `ATELIER_DATA_DIR/catalog/` sits beside `house/`; a made-up entry stands for the product.
        let entry = directory.appending(path: "catalog/made-up-entry")
        try FileManager.default.createDirectory(at: entry, withIntermediateDirectories: true)
        try Data("{}".utf8).write(to: entry.appending(path: "entry.json"))
        try Data([0x50, 0x4B, 0x03, 0x04]).write(to: entry.appending(path: "working.usdz"))
        var piece = try #require(try catalog.piece("harbor-sofa"))
        piece.catalogEntryID = "made-up-entry"
        try catalog.update(piece)
        try catalog.attachModel(from: try model(named: "working.usdz"), to: "harbor-sofa")
        let outcome = PieceDeletion.delete("harbor-sofa", house: house)
        #expect(outcome.removed?.catalogEntryID == "made-up-entry")
        #expect(
            try FileManager.default.contentsOfDirectory(atPath: entry.path).sorted() == ["entry.json", "working.usdz"])
    }

    @Test func aLayoutThatCannotBeClearedKeepsThePiece() throws {
        try choose("harbor-sofa", on: "sofa-1", in: "good")
        // A history that is not a regular file refuses the clearing's append, so the layout is put back.
        let store = try store()
        let history = store.url.appending(path: "history.jsonl")
        try FileManager.default.removeItem(at: history)
        try FileManager.default.createDirectory(at: history, withIntermediateDirectories: true)
        let outcome = PieceDeletion.delete("harbor-sofa", house: house)
        #expect(outcome.removed == nil)
        #expect(outcome.failures.count == 1)
        #expect(outcome.failures.first?.hasPrefix("living-rect · good: ") == true)
        #expect(try catalog.piece("harbor-sofa") != nil)
        #expect(try store.layout(variant: "good").item("sofa-1")?.pieceID == "harbor-sofa")
    }

    @Test func theConfirmationSaysWhereThePieceStands() throws {
        let piece = try #require(try catalog.piece("harbor-sofa"))
        #expect(PieceDeletionText.question(piece) == "Delete the piece “Harbor Sofa”?")
        #expect(
            PieceDeletionText.message(piece, placements: [], hasSavedModel: false)
                == "It isn't placed in any layout. The piece will be removed from the house, and this can't be undone.")
        let one = PiecePlacement(
            roomSlug: "living-rect", roomName: "Living room", variant: "good", itemID: "sofa-1", isActive: true)
        #expect(
            PieceDeletionText.message(piece, placements: [one], hasSavedModel: false)
                == "Placed in 1 layout in Living room; that item stays where it is as a plain sofa. The piece will be "
                + "removed from the house, and this can't be undone.")
        var two = one
        two.variant = "no-lamps"
        var bedroom = one
        bedroom.roomSlug = "bedroom"
        bedroom.roomName = "Bedroom"
        var modeled = piece
        modeled.modelFile = "harbor-sofa.usdz"
        modeled.catalogEntryID = "made-up-entry"
        #expect(
            PieceDeletionText.message(modeled, placements: [one, two, bedroom], hasSavedModel: true)
                == "Placed in 3 layouts in Living room and Bedroom; those items stay where they are as plain sofas. "
                + "The piece and its model will be removed from the house, and this can't be undone. Adding the "
                + "product again reuses its saved model at no charge.")
        // Its product known, but no model of it on this Mac (decision 2013).
        #expect(!PieceDeletionText.message(modeled, placements: [], hasSavedModel: false).contains("no charge"))
        #expect(PieceDeletionText.noun(.bench, plural: true) == "benches")
        #expect(PieceDeletionText.noun(.tvStand, plural: false) == "TV stand")
        #expect(PieceDeletionText.noun(.coffeeTable, plural: true) == "coffee tables")
    }
}
