import Foundation
import Testing

@testable import AtelierCore
@testable import AtelierStudio

/// The catalog's full-detail model and plan outline beside a piece's working model (decision 421), with made-up
/// files of 64 bytes starting with the zip signature.
final class PieceCatalogFullModelTests {
    private let directory: URL

    init() throws {
        directory = try temporaryDirectory()
    }

    deinit {
        try? FileManager.default.removeItem(at: directory)
    }

    private func catalog() -> PieceCatalog {
        PieceCatalog(url: directory.appending(path: "pieces"))
    }

    private func model(named name: String, fill: UInt8 = 7) throws -> URL {
        let url = directory.appending(path: name)
        try (Data([0x50, 0x4B, 0x03, 0x04]) + Data(repeating: fill, count: 60)).write(to: url)
        return url
    }

    private func chair(_ catalog: PieceCatalog) throws -> Piece {
        try catalog.add(
            PieceDraft(
                name: "Made-up Chair", maker: "Made-up Maker", kind: .armchair,
                size: ItemSize(width: 0.6, depth: 0.8, height: 0.9)))
    }

    /// An L inside a 0.6 by 0.8 box, counterclockwise from above.
    private let outline = [
        Vec2(x: -0.3, z: -0.4), Vec2(x: -0.3, z: 0.4), Vec2(x: 0.3, z: 0.4), Vec2(x: 0.3, z: 0),
        Vec2(x: 0, z: 0), Vec2(x: 0, z: -0.4),
    ]

    @Test func aFullModelIsKeptBesideTheWorkingOne() throws {
        let catalog = catalog()
        let piece = try chair(catalog)
        #expect(throws: PieceCatalogError.self) {
            try catalog.attachFullModel(from: try self.model(named: "full.usdz"), to: piece.id)
        }
        try catalog.attachModel(from: try model(named: "medium.usdz"), to: piece.id)
        let stored = try catalog.attachFullModel(from: try model(named: "full.usdz", fill: 9), to: piece.id)
        #expect(stored.fullModelFile == "made-up-chair.full.usdz")
        let url = try catalog.fullModelURL(for: stored).get()
        #expect(url.lastPathComponent == "made-up-chair.full.usdz")
        #expect(try Data(contentsOf: url).last == 9)
        #expect(try catalog.modelURL(for: stored).get().lastPathComponent == "made-up-chair.usdz")
    }

    @Test func anotherWorkingModelDropsTheFullOneAndTheOutline() throws {
        let catalog = catalog()
        let piece = try chair(catalog)
        try catalog.attachModel(from: try model(named: "medium.usdz"), to: piece.id)
        try catalog.attachFullModel(from: try model(named: "full.usdz"), to: piece.id)
        try catalog.setPlanOutline(outline, of: piece.id)
        let replaced = try catalog.attachModel(from: try model(named: "other.usdz", fill: 3), to: piece.id)
        #expect(replaced.fullModelFile == nil)
        #expect(replaced.planOutline == nil)
        #expect(try catalog.piece(piece.id)?.planOutline == nil)
        #expect(
            !FileManager.default.fileExists(atPath: catalog.modelsURL.appending(path: "made-up-chair.full.usdz").path))
    }

    @Test func detachingRemovesBothModelsAndTheOutline() throws {
        let catalog = catalog()
        let piece = try chair(catalog)
        try catalog.attachModel(from: try model(named: "medium.usdz"), to: piece.id)
        try catalog.attachFullModel(from: try model(named: "full.usdz"), to: piece.id)
        try catalog.setPlanOutline(outline, of: piece.id)
        try catalog.detachModel(from: piece.id)
        let stored = try #require(try catalog.piece(piece.id))
        #expect(stored.modelFile == nil && stored.fullModelFile == nil && stored.planOutline == nil)
        #expect(try FileManager.default.contentsOfDirectory(atPath: catalog.modelsURL.path).isEmpty)
    }

    /// What was done to a model goes with it, when it is removed or another file takes its place, but not when a page's
    /// own model is attached, whose finishes were just written (decision 2010).
    @Test(arguments: ["attached", "dropped", "removed"])
    func finishesGoWithTheModelTheyWereMadeFor(how: String) throws {
        let catalog = catalog()
        var piece = try chair(catalog)
        try catalog.attachModel(from: try model(named: "medium.usdz"), to: piece.id)
        piece = try #require(try catalog.piece(piece.id))
        piece.mirrored = true
        piece.finishes = [
            AppliedFinish(
                part: .legs, optionValue: "Walnut", color: LabColor(l: 30, a: 8, b: 15),
                source: .builtIn(name: "walnut"))
        ]
        piece.retexture = RetextureRecord(
            service: "made-up", requestID: "made-up-1", cost: Money(amount: 0.1, currency: "USD"),
            at: Date(timeIntervalSince1970: 0), prompt: "Made-up walnut legs.")
        try catalog.update(piece)
        switch how {
        case "attached": try catalog.attachModel(from: try model(named: "other.usdz", fill: 3), to: piece.id)
        case "dropped":
            try catalog.attachModel(from: try model(named: "other.usdz", fill: 3), to: piece.id, clearingFinishes: true)
        default: try catalog.detachModel(from: piece.id)
        }
        let stored = try #require(try catalog.piece(piece.id))
        let kept = how == "attached"
        #expect((stored.mirrored == true) == kept)
        #expect((stored.finishes != nil) == kept)
        #expect((stored.retexture != nil) == kept)
    }

    @Test func anOutlineIsValidatedAndStretchesWithThePiece() throws {
        let catalog = catalog()
        let piece = try chair(catalog)
        try catalog.setPlanOutline(outline, of: piece.id)
        #expect(try catalog.piece(piece.id)?.planOutline == outline)
        // Clockwise is refused, and the catalog is unchanged.
        #expect(throws: PieceCatalogError.self) { try catalog.setPlanOutline(self.outline.reversed(), of: piece.id) }
        #expect(try catalog.piece(piece.id)?.planOutline == outline)
        var wider = try #require(try catalog.piece(piece.id))
        wider.size = ItemSize(width: 1.2, depth: 0.8, height: 0.9)
        wider.planOutline = nil
        try catalog.update(wider, placements: [])
        let stored = try #require(try catalog.piece(piece.id))
        let stretched = try #require(stored.planOutline)
        #expect(zip(stretched, outline).allSatisfy { abs($0.x - $1.x * 2) < 1e-9 && abs($0.z - $1.z) < 1e-9 })
        try catalog.setPlanOutline(nil, of: piece.id)
        #expect(try catalog.piece(piece.id)?.planOutline == nil)
    }
}
