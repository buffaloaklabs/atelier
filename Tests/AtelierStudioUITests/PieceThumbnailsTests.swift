#if os(macOS)
    import AtelierCore
    import AtelierUSD
    import CoreGraphics
    import Foundation
    import Metal
    import Synchronization
    import Testing

    @testable import AtelierStudio
    @testable import AtelierStudioUI

    /// The sidebar's piece thumbnails (decision 1395): the piece's own image, then its model drawn, then its catalog
    /// entry's photo, then the kind symbol; kept in memory by a key that changes with the source, and a drawn model
    /// kept on disk. Every house, catalog, image and model here is made up, in a temporary folder.
    @MainActor
    final class PieceThumbnailsTests {
        private let house: House
        private let directory: URL
        private let products: LocalProductCatalog

        init() throws {
            house = try smallFixtureHouse()
            directory = try temporaryDirectory()
            products = LocalProductCatalog(url: directory.appending(path: "catalog"))
        }

        deinit {
            try? FileManager.default.removeItem(at: directory)
        }

        private var pieces: PieceCatalog { PieceCatalog(house: house) }
        private var library: SurfaceImageLibrary { SurfaceImageLibrary(house: house) }
        private var sources: PieceThumbnailSources {
            PieceThumbnailSources(pieces: pieces, images: library, catalog: products)
        }

        /// A made-up 8 by 8 checkered PNG's bytes.
        private func pngBytes(_ shade: UInt8 = 150) throws -> Data {
            let rgba = (0..<(8 * 8)).flatMap { index -> [UInt8] in
                (index / 8 + index % 8) % 2 == 0 ? [shade, 60, 50, 255] : [235, 220, 190, 255]
            }
            let url = directory.appending(path: "drawn-\(UUID().uuidString).png")
            #expect(FinishImage.writePNG(rgba, width: 8, height: 8, to: url))
            return try Data(contentsOf: url)
        }

        private func photo(_ name: String) throws -> URL {
            let url = directory.appending(path: name)
            try pngBytes(90).write(to: url)
            return url
        }

        /// A made-up file that passes as a model for the catalogs, which never open it.
        private func fakeModel(_ fill: UInt8 = 7) throws -> URL {
            let url = directory.appending(path: "model-\(fill)-\(UUID().uuidString).usdz")
            try (Data([0x50, 0x4B, 0x03, 0x04]) + Data(repeating: fill, count: 60)).write(to: url)
            return url
        }

        private func add(_ name: String, kind: FurnitureKind = .armchair, entryID: String? = nil) throws -> Piece {
            try pieces.add(
                PieceDraft(
                    name: name, kind: kind, size: ItemSize(width: 0.8, depth: 0.8, height: 0.8),
                    catalogEntryID: entryID))
        }

        /// A catalog entry with one made-up photo.
        private func entryWithPhoto(_ name: String) throws -> CatalogEntry {
            try products.add(
                CatalogEntryDraft(
                    identifiers: [ProductIdentifier.canonicalURL("https://shop.example.com/p/\(name)")!],
                    name: name, maker: "Made-up Maker", productURL: "https://shop.example.com/p/\(name)",
                    provenance: .pageModel(url: "https://models.example.com/\(name).usdz")),
                workingModel: try fakeModel(), fullModel: nil, photos: [try photo("\(name).png")])
        }

        private func withImage(_ piece: Piece) throws -> Piece {
            let png = try pngBytes()
            let image = try library.store(
                PreparedSurfaceImage(bytes: png, fileExtension: .png, pixelWidth: 8, pixelHeight: 8))
            try pieces.setSurfaceImage(image, of: piece.id)
            return try #require(try pieces.piece(piece.id))
        }

        private func withModel(_ piece: Piece, fill: UInt8 = 9) throws -> Piece {
            try pieces.attachModel(from: try fakeModel(fill), to: piece.id)
        }

        /// A made-up 4 by 4 image standing in for a drawn model.
        nonisolated private static func madeUpImage() -> CGImage? {
            let context = CGContext(
                data: nil, width: 4, height: 4, bitsPerComponent: 8, bytesPerRow: 16,
                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            context?.setFillColor(CGColor(red: 0.4, green: 0.3, blue: 0.2, alpha: 1))
            context?.fill(CGRect(x: 0, y: 0, width: 4, height: 4))
            return context?.makeImage()
        }

        /// Counts the drawings asked of it and answers each with a made-up image.
        final class StandInDrawer: Sendable {
            private let count = Mutex(0)
            var drawings: Int { count.withLock { $0 } }

            var draw: PieceThumbnails.ModelDrawing {
                { [self] _ in
                    count.withLock { $0 += 1 }
                    return PieceThumbnailsTests.madeUpImage()
                }
            }
        }

        // MARK: The source

        @Test func theSourceIsTheImageThenTheModelThenThePhotoThenNone() throws {
            let entry = try entryWithPhoto("made-up-chair")

            // A rug with an image and no model draws its image.
            let rug = try withImage(try add("Made-up Rug", kind: .rug))
            let rugKey = try #require(sources.key(for: rug))
            guard case .image(let imageFile) = rugKey.source else {
                Issue.record("expected the rug's image, got \(rugKey.source)")
                return
            }
            #expect(imageFile.lastPathComponent == rug.surfaceImage?.fileName)

            // A rug with an image and a model draws its model, as the room does (decision 821).
            let rugWithModel = try withModel(try withImage(try add("Made-up Modeled Rug", kind: .rug)))
            #expect(try #require(sources.key(for: rugWithModel)).source.kind == .model)

            // A model wins over the catalog entry's photo.
            let modeled = try withModel(try add("Made-up Modeled Chair", entryID: entry.id))
            let modelKey = try #require(sources.key(for: modeled))
            #expect(modelKey.source.kind == .model)
            #expect(modelKey.source.file == (try pieces.modelURL(for: modeled).get()))

            // With no model, the entry's main photo.
            let photographed = try add("Made-up Photographed Chair", entryID: entry.id)
            let photoKey = try #require(sources.key(for: photographed))
            #expect(photoKey.source.kind == .photo)
            #expect(photoKey.source.file == products.photoURLs(for: entry).first)

            // Nothing to show: the row keeps the kind symbol.
            #expect(sources.key(for: try add("Made-up Bare Chair")) == nil)
            // An entry this Mac does not have is no source either.
            #expect(sources.key(for: try add("Made-up Elsewhere Chair", entryID: "made-up-elsewhere-0000")) == nil)
            // Without a product catalog, only the image and the model.
            let noCatalog = PieceThumbnailSources(pieces: pieces, images: library, catalog: nil)
            #expect(noCatalog.key(for: photographed) == nil)
        }

        @Test func aChangedSourceGivesANewKey() async throws {
            let chair = try withModel(try add("Made-up Chair"), fill: 1)
            let before = try #require(sources.key(for: chair))
            #expect(sources.key(for: chair) == before)
            // The same piece, its model replaced at the same path: a new key.
            let replaced = try withModel(chair, fill: 2)
            let modelURL = try pieces.modelURL(for: replaced).get()
            #expect(modelURL == before.source.file)
            let after = try #require(sources.key(for: replaced))
            #expect(after != before)
            #expect(after.diskName != before.diskName)

            // A rug given another image: a new key.
            let rug = try withImage(try add("Made-up Rug", kind: .rug))
            let first = try #require(sources.key(for: rug))
            let png = try pngBytes(40)
            let other = try library.store(
                PreparedSurfaceImage(bytes: png, fileExtension: .png, pixelWidth: 8, pixelHeight: 8))
            try pieces.setSurfaceImage(other, of: rug.id)
            let changed = try #require(try pieces.piece(rug.id))
            let second = try #require(sources.key(for: changed))
            #expect(second != first)
        }

        // MARK: Loading and the caches

        @Test func anImageAndAPhotoAreDecodedAndKeptInMemory() async throws {
            let rug = try withImage(try add("Made-up Rug", kind: .rug))
            let photographed = try add("Made-up Photographed Chair", entryID: try entryWithPhoto("made-up-chair").id)
            let drawer = StandInDrawer()
            let thumbnails = PieceThumbnails(diskFolder: nil, draw: drawer.draw)
            #expect(thumbnails.thumbnail(for: rug.id) == nil)
            await thumbnails.load(rug, from: sources)
            await thumbnails.load(photographed, from: sources)
            #expect(thumbnails.thumbnail(for: rug.id)?.kind == .image)
            #expect(thumbnails.thumbnail(for: photographed.id)?.kind == .photo)
            #expect(drawer.drawings == 0)
            #expect(thumbnails.decodes == 2)
            // Asked again, nothing is decoded again.
            await thumbnails.load(rug, from: sources)
            #expect(thumbnails.decodes == 2)
        }

        @Test func aDrawnModelIsWrittenToDiskAndReadFromItOnTheNextLaunch() async throws {
            let folder = directory.appending(path: "cache/piece-thumbnails")
            let chair = try withModel(try add("Made-up Chair"))
            let key = try #require(sources.key(for: chair))
            let drawer = StandInDrawer()
            let first = PieceThumbnails(diskFolder: folder, draw: drawer.draw)
            await first.load(chair, from: sources)
            #expect(drawer.drawings == 1)
            #expect(first.thumbnail(for: chair.id)?.kind == .model)
            #expect(FileManager.default.fileExists(atPath: folder.appending(path: key.diskName).path))
            // Asked again in the same window, it is the memory's.
            await first.load(chair, from: sources)
            #expect(drawer.drawings == 1)

            // A new window, as after a relaunch, reads the file and draws nothing.
            let second = PieceThumbnails(diskFolder: folder, draw: drawer.draw)
            await second.load(chair, from: sources)
            #expect(drawer.drawings == 1)
            #expect(second.thumbnail(for: chair.id)?.kind == .model)

            // The model replaced: drawn again, and the earlier file removed.
            let replaced = try withModel(chair, fill: 3)
            let newKey = try #require(sources.key(for: replaced))
            await second.load(replaced, from: sources)
            #expect(drawer.drawings == 2)
            let files = try FileManager.default.contentsOfDirectory(atPath: folder.path)
            #expect(files == [newKey.diskName])
        }

        @Test func withNoDiskFolderAModelIsDrawnOncePerWindow() async throws {
            let chair = try withModel(try add("Made-up Chair"))
            let drawer = StandInDrawer()
            await PieceThumbnails(diskFolder: nil, draw: drawer.draw).load(chair, from: sources)
            await PieceThumbnails(diskFolder: nil, draw: drawer.draw).load(chair, from: sources)
            #expect(drawer.drawings == 2)
        }

        @Test func aPieceWhoseSourceGoesShowsTheSymbolAgain() async throws {
            let chair = try withModel(try add("Made-up Chair"))
            let thumbnails = PieceThumbnails(diskFolder: nil, draw: StandInDrawer().draw)
            await thumbnails.load(chair, from: sources)
            #expect(thumbnails.thumbnail(for: chair.id) != nil)
            try pieces.detachModel(from: chair.id)
            await thumbnails.load(try #require(try pieces.piece(chair.id)), from: sources)
            #expect(thumbnails.thumbnail(for: chair.id) == nil)
        }

        @Test func aModelThatCannotBeDrawnIsNotDrawnAgainForTheSameKey() async throws {
            let chair = try withModel(try add("Made-up Chair"))
            let count = Mutex(0)
            let thumbnails = PieceThumbnails(diskFolder: nil) { _ in
                count.withLock { $0 += 1 }
                return nil
            }
            await thumbnails.load(chair, from: sources)
            await thumbnails.load(chair, from: sources)
            #expect(thumbnails.thumbnail(for: chair.id) == nil)
            #expect(count.withLock { $0 } == 1)
        }

        @Test func theRealDrawingDrawsAMadeUpModel() async throws {
            // No Metal device (a virtual machine without one) draws nothing.
            guard MTLCreateSystemDefaultDevice() != nil else { return }
            let source = directory.appending(path: "stool.usdz")
            try SyntheticFinishModel.write(.leggedStool(.init()), to: source)
            let image = try #require(await PieceThumbnails.drawModel(source))
            #expect(image.width == PieceThumbnails.pixels)
            #expect(image.height == PieceThumbnails.pixels)
        }

        // MARK: The window

        @Test func reloadingThePiecesAsksTheRowsAgain() throws {
            let model = StudioModel(house: house, playbook: nil)
            let before = model.pieceThumbnails.revision
            model.reloadPieces(readingPlacements: false)
            #expect(model.pieceThumbnails.revision != before)
        }

        @Test func theWindowPreparesEveryShownPiecesThumbnail() async throws {
            let model = StudioModel(house: house, playbook: nil)
            let rug = try withImage(try add("Made-up Rug", kind: .rug))
            model.reloadPieces(readingPlacements: false)
            await model.preparePieceThumbnails()
            #expect(model.pieceThumbnails.thumbnail(for: rug.id)?.kind == .image)
        }

        @Test func aFixtureHouseLaunchKeepsNoThumbnailsOnDisk() throws {
            let environment = ["ATELIER_DATA_DIR": "/made-up/data"]
            let fixture = StudioLaunchOptions(fixtureHouse: URL(fileURLWithPath: "/made-up/house"))
            #expect(StudioLaunch.pieceThumbnailFolder(for: fixture, environment: environment) == nil)
            let plain = StudioLaunchOptions()
            #expect(
                StudioLaunch.pieceThumbnailFolder(for: plain, environment: environment)?.path
                    == "/made-up/data/cache/piece-thumbnails")
        }
    }
#endif
