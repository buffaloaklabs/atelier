import AtelierCore
import Foundation
import Synchronization
import Testing

@testable import AtelierStudio

/// The house's pieces shared through iCloud Drive (decision 757): the catalog's writes are coordinated, its conflict
/// copies found, and a change to it classified. Each test works in a fixture house of its own.
final class SharedPiecesTests {
    private let directory: URL
    private let house: House

    init() throws {
        directory = try temporaryDirectory()
        house = try FixtureHouse.build(at: directory.appending(path: "house"), catalog: fixtureCatalog)
    }

    deinit {
        try? FileManager.default.removeItem(at: directory)
    }

    /// Records each file a write was coordinated at, by its path under `pieces/`, and writes through.
    final class RecordingCoordinator: FileCoordinating {
        let written = Mutex<[String]>([])

        func coordinateWriting(at url: URL, _ body: (URL) throws -> Void) throws {
            let parts = url.pathComponents.suffix(2)
            written.withLock { $0.append(parts.joined(separator: "/")) }
            try body(url)
        }
    }

    /// A made-up model file: the zip signature and 60 more bytes.
    private func model() throws -> URL {
        let url = directory.appending(path: "chair.usdz")
        try (Data([0x50, 0x4B, 0x03, 0x04]) + Data(repeating: 7, count: 60)).write(to: url)
        return url
    }

    @Test func catalogWritesGoThroughTheHousesCoordinator() throws {
        let recorder = RecordingCoordinator()
        let coordinated = try House.open(at: house.url, coordinator: recorder)
        let catalog = PieceCatalog(house: coordinated)
        let piece = try catalog.add(
            PieceDraft(
                name: "Made-up Chair", maker: "Made-up Maker", kind: .armchair,
                size: ItemSize(width: 0.8, depth: 0.8, height: 0.8)))
        _ = try catalog.attachModel(from: try model(), to: piece.id)
        try catalog.detachModel(from: piece.id)
        let written = recorder.written.withLock { $0 }
        #expect(written.contains("pieces/catalog.json"))
        #expect(written.contains("models/\(piece.id).usdz"))
        #expect(written.allSatisfy { $0 == "pieces/catalog.json" || $0.hasPrefix("models/") })
        #expect(PieceCatalog(url: catalog.url).coordinator is UncoordinatedFiles)
    }

    @Test func findsThePiecesConflictCopies() throws {
        let pieces = house.url.appending(path: "pieces")
        try FileManager.default.copyItem(
            at: pieces.appending(path: "catalog.json"), to: pieces.appending(path: "catalog 2.json"))
        let models = pieces.appending(path: "models")
        try FileManager.default.createDirectory(at: models, withIntermediateDirectories: true)
        try Data("a".utf8).write(to: models.appending(path: "made-up-chair.usdz"))
        try Data("b".utf8).write(to: models.appending(path: "made-up-chair 2.usdz"))
        try Data("c".utf8).write(to: models.appending(path: "made-up-chair-2.usdz"))
        #expect(
            house.pieceConflictCopies().map(\.lastPathComponent).sorted() == ["catalog 2.json", "made-up-chair 2.usdz"])
    }

    @Test func classifiesThePiecesFiles() throws {
        let rooms = try house.rooms()
        func classify(_ relative: String) -> HouseChange? {
            HouseChange.classify(house.url.appending(path: relative), in: house.url, rooms: rooms)
        }
        #expect(classify("pieces/catalog.json") == .pieces)
        #expect(classify("pieces/models/made-up-chair.usdz") == .pieces)
        #expect(classify("pieces") == .pieces)
        #expect(classify("pieces/.lock") == nil)
        #expect(classify("pieces/.catalog.json.1234.tmp") == nil)
        let pieces = house.url.appending(path: "pieces")
        try FileManager.default.copyItem(
            at: pieces.appending(path: "catalog.json"), to: pieces.appending(path: "catalog 2.json"))
        #expect(classify("pieces/catalog 2.json") == nil)
        #expect(classify("house 2.json") == .roomList)
    }
}
