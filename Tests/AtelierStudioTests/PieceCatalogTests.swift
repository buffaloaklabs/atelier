import Foundation
import Testing

@testable import AtelierCore
@testable import AtelierStudio

/// `PieceCatalog`: the house's pieces in `pieces/catalog.json`, models copied in as `pieces/models/<id>.usdz`
/// (decision 307). Each test works in a temporary directory; a made-up model is 64 bytes starting with the zip
/// signature, since this target cannot write a real USDZ.
final class PieceCatalogTests {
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

    private func draft(_ name: String, kind: FurnitureKind = .sofa) -> PieceDraft {
        PieceDraft(
            name: name, maker: "Made-up Maker", kind: kind, size: ItemSize(width: 2.134, depth: 0.94, height: 0.838))
    }

    /// A made-up model file outside the catalog: the zip signature and 60 more bytes.
    private func model(named name: String = "sofa.usdz", fill: UInt8 = 7) throws -> URL {
        let url = directory.appending(path: name)
        try (Data([0x50, 0x4B, 0x03, 0x04]) + Data(repeating: fill, count: 60)).write(to: url)
        return url
    }

    private func writeCatalogText(_ text: String) throws {
        let folder = directory.appending(path: "pieces")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data(text.utf8).write(to: folder.appending(path: "catalog.json"))
    }

    @Test func aMissingCatalogIsEmpty() throws {
        #expect(try catalog().pieces().isEmpty)
    }

    @Test func addMakesTheIDFromTheName() throws {
        let catalog = catalog()
        #expect(try catalog.add(draft("Harbor Sofa")).id == "harbor-sofa")
        #expect(try catalog.add(draft("Harbor Sofa")).id == "harbor-sofa-2")
        #expect(try catalog.add(draft("Ça va")).id == "ca-va")
        #expect(try catalog.add(draft("!!!")).id == "piece")
        #expect(try catalog.pieces().map(\.id) == ["harbor-sofa", "harbor-sofa-2", "ca-va", "piece"])
        let stored = try ContractCoding.decoder.decode(
            PieceList.self, from: Data(contentsOf: catalog.url.appending(path: "catalog.json")))
        #expect(stored.pieces.count == 4)
    }

    @Test func updateKeepsTheIDAndModel() throws {
        let catalog = catalog()
        let piece = try catalog.add(draft("Harbor Sofa"))
        try catalog.attachModel(from: try model(), to: piece.id)
        var changed = try #require(try catalog.piece(piece.id))
        changed.name = "Harbor Sofa, Linen"
        changed.modelFile = nil
        try catalog.update(changed)
        let stored = try #require(try catalog.piece(piece.id))
        #expect(stored.name == "Harbor Sofa, Linen")
        #expect(stored.modelFile == "harbor-sofa.usdz")
        var unknown = changed
        unknown.id = "no-such-piece"
        #expect(throws: PieceCatalogError.unknownPiece("no-such-piece")) { try catalog.update(unknown) }
    }

    @Test func setStatusChangesOnlyTheStatus() throws {
        let catalog = catalog()
        let piece = try catalog.add(draft("Harbor Sofa"))
        try catalog.setStatus(.chosen, of: piece.id)
        var expected = piece
        expected.status = .chosen
        #expect(try catalog.pieces() == [expected])
    }

    @Test func aPlacedPieceKeepsItsKind() throws {
        let catalog = catalog()
        var piece = try catalog.add(draft("Harbor Sofa"))
        piece.kind = .loveseat
        let placement = PiecePlacement(
            roomSlug: "living-rect", roomName: "Living", variant: "good", itemID: "sofa-1", isActive: true)
        #expect(throws: PieceCatalogError.kindInUse(pieceID: "harbor-sofa", layouts: ["Living · good"])) {
            try catalog.update(piece, placements: [placement])
        }
        try catalog.update(piece)
        #expect(try catalog.piece("harbor-sofa")?.kind == .loveseat)
    }

    @Test func aNewerCatalogIsRefused() throws {
        try writeCatalogText(#"{"schemaVersion": 8, "pieces": [], "somethingNew": true}"#)
        #expect(throws: PieceCatalogError.newerSchemaVersion(found: 8, supported: 7)) { try self.catalog().pieces() }
    }

    // MARK: A suggestion's origin (decision 953)

    @Test func aPieceWithAnOriginMakesTheCatalogVersionFourAndClearingItGoesBack() throws {
        let catalog = catalog()
        try catalog.add(draft("Made-up Sofa", kind: .sofa))
        let before = try catalogBytes()
        #expect(try ContractCoding.decoder.decode(PieceList.self, from: before).schemaVersion == 1)
        var piece = try #require(try catalog.piece("made-up-sofa"))
        piece.suggestedFrom = SuggestionOrigin(source: "example-furniture", termsVersion: "2026-12-01")
        try catalog.update(piece)
        #expect(try ContractCoding.decoder.decode(PieceList.self, from: catalogBytes()).schemaVersion == 4)
        #expect(try catalog.piece("made-up-sofa")?.suggestedFrom?.source == "example-furniture")
        piece.suggestedFrom = nil
        try catalog.update(piece)
        #expect(try ContractCoding.decoder.decode(PieceList.self, from: catalogBytes()).schemaVersion == 1)
    }

    @Test func aVersionOneCatalogReadsAndIsWrittenAtVersionFourOnlyOnceItHoldsAnOrigin() throws {
        try writeCatalogText(
            #"{"schemaVersion": 1, "pieces": [{"id": "harbor-sofa", "name": "Harbor Sofa", "kind": "sofa", "size": {"width": 2, "depth": 0.9, "height": 0.8}, "status": "considering"}]}"#
        )
        let catalog = catalog()
        #expect(try catalog.pieces().map(\.id) == ["harbor-sofa"])
        try catalog.setStatus(.owned, of: "harbor-sofa")
        #expect(try ContractCoding.decoder.decode(PieceList.self, from: catalogBytes()).schemaVersion == 1)
    }

    // MARK: A rug's image (decision 821)

    private static let image = SurfaceImage(digest: String(repeating: "5e", count: 32), fileExtension: .png)

    private func catalogBytes() throws -> Data {
        try Data(contentsOf: directory.appending(path: "pieces/catalog.json"))
    }

    @Test func setSurfaceImageSetsAndClears() throws {
        let catalog = catalog()
        try catalog.add(draft("Made-up Rug", kind: .rug))
        let before = try catalogBytes()
        try catalog.setSurfaceImage(Self.image, of: "made-up-rug")
        #expect(try catalog.piece("made-up-rug")?.surfaceImage == Self.image)
        #expect(try ContractCoding.decoder.decode(PieceList.self, from: catalogBytes()).schemaVersion == 2)
        try catalog.setSurfaceImage(nil, of: "made-up-rug")
        #expect(try catalog.piece("made-up-rug")?.surfaceImage == nil)
        #expect(try catalogBytes() == before)
    }

    @Test func setSurfaceImageOnAnUnknownPieceIsRefused() throws {
        #expect(throws: PieceCatalogError.unknownPiece("nothing")) {
            try self.catalog().setSurfaceImage(Self.image, of: "nothing")
        }
    }

    @Test func setSurfaceImageOnASofaIsRefused() throws {
        let catalog = catalog()
        try catalog.add(draft("Harbor Sofa"))
        let before = try catalogBytes()
        #expect {
            try catalog.setSurfaceImage(Self.image, of: "harbor-sofa")
        } throws: { error in
            guard case .invalid(let issues) = error as? PieceCatalogError else { return false }
            return issues.map(\.path) == ["/pieces/0/surfaceImage"]
        }
        #expect(try catalogBytes() == before)
    }

    @Test func aKindChangeAwayFromRugWithAnImageIsRefused() throws {
        let catalog = catalog()
        try catalog.add(draft("Made-up Rug", kind: .rug))
        try catalog.setSurfaceImage(Self.image, of: "made-up-rug")
        let before = try catalogBytes()
        var piece = try #require(try catalog.piece("made-up-rug"))
        piece.kind = .sofa
        #expect {
            try catalog.update(piece)
        } throws: { error in
            guard case .invalid(let issues) = error as? PieceCatalogError else { return false }
            return issues.map(\.path) == ["/pieces/0/surfaceImage"]
        }
        #expect(try catalogBytes() == before)
    }

    @Test func updateWritesThePiecesImage() throws {
        let catalog = catalog()
        try catalog.add(draft("Made-up Rug", kind: .rug))
        var piece = try #require(try catalog.piece("made-up-rug"))
        piece.surfaceImage = Self.image.turned()
        try catalog.update(piece)
        #expect(try catalog.piece("made-up-rug")?.surfaceImage?.quarterTurns == 1)
    }

    @Test func addKeepsTheDraftsImage() throws {
        let catalog = catalog()
        var rug = draft("Made-up Rug", kind: .rug)
        rug.surfaceImage = Self.image
        #expect(try catalog.add(rug).surfaceImage == Self.image)
        #expect(try catalog.piece("made-up-rug")?.surfaceImage == Self.image)
    }

    @Test func aCatalogBelowVersionOneIsUnreadable() throws {
        try writeCatalogText(#"{"schemaVersion": 0, "pieces": []}"#)
        #expect {
            try self.catalog().pieces()
        } throws: { error in
            guard case PieceCatalogError.unreadable = error else { return false }
            return true
        }
    }

    @Test func aCatalogThatIsASymbolicLinkIsUnreadable() throws {
        let elsewhere = directory.appending(path: "elsewhere.json")
        try Data(#"{"schemaVersion": 1, "pieces": []}"#.utf8).write(to: elsewhere)
        let folder = directory.appending(path: "pieces")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(
            at: folder.appending(path: "catalog.json"), withDestinationURL: elsewhere)
        #expect(throws: PieceCatalogError.unreadable(reason: "catalog.json is not a regular file")) {
            try self.catalog().pieces()
        }
    }

    @Test func aCatalogThatIsAPipeIsUnreadable() throws {
        let folder = directory.appending(path: "pieces")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        #expect(mkfifo(folder.appending(path: "catalog.json").path, 0o644) == 0)
        #expect(throws: PieceCatalogError.unreadable(reason: "catalog.json is not a regular file")) {
            try self.catalog().pieces()
        }
    }

    @Test func attachCopiesTheModelIn() throws {
        let catalog = catalog()
        let piece = try catalog.add(draft("Harbor Sofa"))
        let source = try model()
        let attached = try catalog.attachModel(from: source, to: piece.id)
        let target = catalog.url.appending(path: "models/harbor-sofa.usdz")
        #expect(try Data(contentsOf: target) == Data(contentsOf: source))
        #expect(attached.modelFile == "harbor-sofa.usdz")
        #expect(try catalog.piece(piece.id)?.modelFile == "harbor-sofa.usdz")
        #expect(catalog.modelURL(for: attached) == .success(target))
        let second = try model(named: "SOFA-2.USDZ", fill: 9)
        try catalog.attachModel(from: second, to: piece.id)
        #expect(try Data(contentsOf: target) == Data(contentsOf: second))
        let left = try FileManager.default.contentsOfDirectory(atPath: catalog.url.appending(path: "models").path)
        #expect(left == ["harbor-sofa.usdz"])
    }

    @Test func aModelThroughALinkIsCopiedFromItsTarget() throws {
        let catalog = catalog()
        let piece = try catalog.add(draft("Harbor Sofa"))
        let source = try model()
        let link = directory.appending(path: "link.usdz")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: source)
        try catalog.attachModel(from: link, to: piece.id)
        let target = catalog.url.appending(path: "models/harbor-sofa.usdz")
        #expect(PieceCatalog.FileKind.of(target) == .regular)
    }

    private func expectNotAModel(_ source: URL) throws {
        let catalog = catalog()
        let piece = try catalog.add(draft("Harbor Sofa"))
        #expect {
            try catalog.attachModel(from: source, to: piece.id)
        } throws: { error in
            guard case PieceCatalogError.notAModel = error else { return false }
            return true
        }
        #expect(try catalog.piece(piece.id)?.modelFile == nil)
    }

    @Test func aPipeIsNotAttached() throws {
        let pipe = directory.appending(path: "pipe.usdz")
        #expect(mkfifo(pipe.path, 0o644) == 0)
        try expectNotAModel(pipe)
    }

    @Test func aDirectoryIsNotAttached() throws {
        let folder = directory.appending(path: "folder.usdz")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try expectNotAModel(folder)
    }

    @Test func aFileWithoutTheZipSignatureIsNotAttached() throws {
        let text = directory.appending(path: "text.usdz")
        try Data("#usda 1.0\n".utf8).write(to: text)
        try expectNotAModel(text)
    }

    @Test func aFileNotEndingInUSDZIsNotAttached() throws {
        try expectNotAModel(try model(named: "sofa.zip"))
    }

    @Test func aModelThatIsASymbolicLinkIsRefused() throws {
        let catalog = catalog()
        let piece = try catalog.attachModel(from: try model(), to: try catalog.add(draft("Harbor Sofa")).id)
        let target = catalog.url.appending(path: "models/harbor-sofa.usdz")
        try FileManager.default.removeItem(at: target)
        try FileManager.default.createSymbolicLink(at: target, withDestinationURL: try model(named: "outside.usdz"))
        #expect(catalog.modelURL(for: piece) == .failure(.notARegularFile("harbor-sofa.usdz")))
    }

    @Test func aModelsFolderThatIsALinkIsRefused() throws {
        let catalog = catalog()
        let piece = try catalog.attachModel(from: try model(), to: try catalog.add(draft("Harbor Sofa")).id)
        let models = catalog.url.appending(path: "models")
        let moved = directory.appending(path: "models-elsewhere")
        try FileManager.default.moveItem(at: models, to: moved)
        try FileManager.default.createSymbolicLink(at: models, withDestinationURL: moved)
        #expect(catalog.modelURL(for: piece) == .failure(.modelsFolderIsALink))
        #expect(throws: PieceCatalogError.self) { try catalog.attachModel(from: try self.model(), to: piece.id) }
    }

    @Test func aMissingModelIsReported() throws {
        let catalog = catalog()
        let piece = try catalog.attachModel(from: try model(), to: try catalog.add(draft("Harbor Sofa")).id)
        try FileManager.default.removeItem(at: catalog.url.appending(path: "models/harbor-sofa.usdz"))
        #expect(catalog.modelURL(for: piece) == .failure(.missing("harbor-sofa.usdz")))
        var without = piece
        without.modelFile = nil
        #expect(catalog.modelURL(for: without) == .failure(.noModel))
    }

    @Test func aModelFileNameOtherThanTheIDIsInvalid() throws {
        try writeCatalogText(
            """
            {"schemaVersion": 1, "pieces": [{"id": "harbor-sofa", "name": "Harbor Sofa", "kind": "sofa",
            "size": {"width": 2.1, "depth": 0.9, "height": 0.8}, "modelFile": "../other.usdz",
            "status": "considering"}]}
            """)
        #expect {
            try self.catalog().pieces()
        } throws: { error in
            guard case PieceCatalogError.invalid(let issues) = error else { return false }
            return issues.map(\.path) == ["/pieces/0/modelFile"]
        }
    }

    @Test func detachRemovesTheFile() throws {
        let catalog = catalog()
        let piece = try catalog.attachModel(from: try model(), to: try catalog.add(draft("Harbor Sofa")).id)
        try catalog.detachModel(from: piece.id)
        #expect(try catalog.piece(piece.id)?.modelFile == nil)
        #expect(!FileManager.default.fileExists(atPath: catalog.url.appending(path: "models/harbor-sofa.usdz").path))
    }

    /// Refuses every write of `catalog.json`.
    private struct CatalogRefused: FileCoordinating {
        func coordinateWriting(at url: URL, _ accessor: (URL) throws -> Void) throws {
            if url.lastPathComponent == PieceCatalog.catalogFile { throw CocoaError(.fileWriteOutOfSpace) }
            try accessor(url)
        }
    }

    /// The catalog stops naming a model before the file goes, so a write that fails leaves both (decision 1567).
    @Test func aDetachThatCannotBeWrittenKeepsTheModel() throws {
        let catalog = catalog()
        let piece = try catalog.attachModel(from: try model(), to: try catalog.add(draft("Harbor Sofa")).id)
        _ = try catalog.attachFullModel(from: try model(), to: piece.id)
        let stored = try #require(try catalog.piece(piece.id))
        let refusing = PieceCatalog(url: catalog.url, coordinator: CatalogRefused())
        #expect(throws: PieceCatalogError.self) { try refusing.detachModel(from: piece.id) }
        #expect(try catalog.piece(piece.id) == stored)
        #expect((try? catalog.modelURL(for: stored).get()) != nil)
        #expect((try? catalog.fullModelURL(for: stored).get()) != nil)
        // Nor is the full-detail model of the one replaced.
        #expect(throws: PieceCatalogError.self) { try refusing.attachModel(from: self.model(), to: piece.id) }
        #expect((try? catalog.fullModelURL(for: stored).get()) != nil)
    }

    // MARK: A model attached in one piece (decision 1938)

    /// Refuses every write of a model.
    private struct ModelRefused: FileCoordinating {
        func coordinateWriting(at url: URL, _ accessor: (URL) throws -> Void) throws {
            if url.pathExtension == "usdz" { throw CocoaError(.fileWriteOutOfSpace) }
            try accessor(url)
        }
    }

    private func modelFiles(_ catalog: PieceCatalog) throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: catalog.modelsURL.path).sorted()
    }

    /// A piece with a working model of 1s, a full-detail model of 2s and an outline.
    private func pieceWithModels(_ catalog: PieceCatalog) throws -> Piece {
        let id = try catalog.add(draft("Harbor Sofa")).id
        try catalog.attachModel(from: try model(fill: 1), to: id)
        try catalog.attachFullModel(from: try model(fill: 2), to: id)
        try catalog.setPlanOutline(
            [Vec2(x: -1, z: -0.4), Vec2(x: -1, z: 0.4), Vec2(x: 1, z: 0.4), Vec2(x: 1, z: -0.4)], of: id)
        return try #require(try catalog.piece(id))
    }

    @Test func aReplacementTheCatalogRefusesKeepsTheFirstModel() throws {
        let catalog = catalog()
        let stored = try pieceWithModels(catalog)
        for refusal in [CatalogRefused(), ModelRefused()] as [any FileCoordinating] {
            let refusing = PieceCatalog(url: catalog.url, coordinator: refusal)
            #expect(throws: PieceCatalogError.self) {
                try refusing.attachModel(from: self.model(fill: 9), to: stored.id)
            }
            #expect(throws: PieceCatalogError.self) {
                try refusing.attachFullModel(from: self.model(fill: 9), to: stored.id)
            }
            #expect(try catalog.piece(stored.id) == stored)
            #expect(try Data(contentsOf: catalog.modelURL(for: stored).get()).last == 1)
            #expect(try Data(contentsOf: catalog.fullModelURL(for: stored).get()).last == 2)
            #expect(try modelFiles(catalog) == ["harbor-sofa.full.usdz", "harbor-sofa.usdz"])
        }
    }

    @Test func aReplacementLeavesTheNewModelAlone() throws {
        let catalog = catalog()
        let stored = try pieceWithModels(catalog)
        let replaced = try catalog.attachModel(from: try model(fill: 9), to: stored.id)
        #expect(replaced.fullModelFile == nil && replaced.planOutline == nil)
        #expect(try Data(contentsOf: catalog.modelURL(for: replaced).get()).last == 9)
        #expect(try modelFiles(catalog) == ["harbor-sofa.usdz"])
    }

    @Test func aFirstModelTheCatalogRefusesLeavesNoFile() throws {
        let catalog = catalog()
        let piece = try catalog.add(draft("Harbor Sofa"))
        let refusing = PieceCatalog(url: catalog.url, coordinator: CatalogRefused())
        #expect(throws: PieceCatalogError.self) { try refusing.attachModel(from: self.model(), to: piece.id) }
        #expect(try catalog.piece(piece.id) == piece)
        #expect(try modelFiles(catalog).isEmpty)
    }

    /// A crash during the copy leaves its hidden file, which the next attach removes; a copy another writer is making
    /// is kept, and so is anything the catalog did not name.
    @Test func aCopyACrashLeftIsRemoved() throws {
        let catalog = catalog()
        let piece = try catalog.attachModel(from: try model(), to: try catalog.add(draft("Harbor Sofa")).id)
        let left = catalog.modelsURL.appending(path: ".harbor-sofa.usdz.\(UUID().uuidString).tmp")
        try Data("half a model".utf8).write(to: left)
        try Data("not ours".utf8).write(to: catalog.modelsURL.appending(path: ".notes.tmp"))
        // Its modification date is what it was copied from has, which says nothing of when it was made.
        try FileManager.default.setAttributes(
            [.modificationDate: Date(timeIntervalSince1970: 0)], ofItemAtPath: left.path)
        catalog.removeAbandonedCopies()
        #expect(FileManager.default.fileExists(atPath: left.path))
        catalog.removeAbandonedCopies(now: Date().addingTimeInterval(PieceCatalog.abandonedCopyAge + 60))
        #expect(try modelFiles(catalog) == [".notes.tmp", "harbor-sofa.usdz"])
        #expect((try? catalog.modelURL(for: piece).get()) != nil)
    }

    // MARK: The folder's hardening (the review's M3)

    @Test func aPiecesFolderThatIsALinkIsRefused() throws {
        let elsewhere = directory.appending(path: "elsewhere")
        try FileManager.default.createDirectory(at: elsewhere, withIntermediateDirectories: true)
        try Data(#"{"schemaVersion": 1, "pieces": []}"#.utf8).write(to: elsewhere.appending(path: "catalog.json"))
        try FileManager.default.createSymbolicLink(
            at: directory.appending(path: "pieces"), withDestinationURL: elsewhere)
        #expect(throws: PieceCatalogError.unreadable(reason: "pieces/ is not a real folder")) {
            try self.catalog().pieces()
        }
        #expect(throws: PieceCatalogError.self) { try self.catalog().add(self.draft("Harbor Sofa")) }
    }

    @Test func anOversizedCatalogIsUnreadable() throws {
        try writeCatalogText(String(repeating: " ", count: Int(PieceCatalog.maximumCatalogBytes) + 1))
        #expect(throws: PieceCatalogError.unreadable(reason: "catalog.json is larger than 4 MiB")) {
            try self.catalog().pieces()
        }
    }

    @Test func detachNeverRemovesAFolder() throws {
        let catalog = catalog()
        let piece = try catalog.attachModel(from: try model(), to: try catalog.add(draft("Harbor Sofa")).id)
        let target = catalog.url.appending(path: "models/harbor-sofa.usdz")
        try FileManager.default.removeItem(at: target)
        try FileManager.default.createDirectory(
            at: target.appending(path: "inside"), withIntermediateDirectories: true)
        try catalog.detachModel(from: piece.id)
        #expect(FileManager.default.fileExists(atPath: target.appending(path: "inside").path))
        #expect(try catalog.piece(piece.id)?.modelFile == nil)
    }
}
