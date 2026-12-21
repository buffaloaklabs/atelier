#if os(macOS)
    import AtelierCore
    import AtelierUSD
    import Foundation
    import Testing

    @testable import AtelierStudio
    @testable import AtelierStudioUI

    /// A rug's image (decision 827): its piece's, entered from the inspector or the piece sheet. Every image is drawn
    /// here.
    @MainActor
    final class StudioRugImageTests {
        private let house: House
        private let directory: URL

        init() throws {
            house = try smallFixtureHouse()
            directory = try temporaryDirectory()
        }

        deinit {
            try? FileManager.default.removeItem(at: directory)
        }

        private func openGood() async throws -> StudioModel {
            let model = StudioModel(house: house, playbook: nil)
            model.selectRoom("living-rect")
            await model.waitForVariants()
            model.selectVariant("good")
            return model
        }

        /// A made-up checkered PNG, `name`, in this test's folder.
        private func drawnPNG(_ name: String = "made-up-rug.png") throws -> URL {
            let rgba = (0..<(8 * 8)).flatMap { index -> [UInt8] in
                (index / 8 + index % 8) % 2 == 0 ? [150, 60, 50, 255] : [235, 220, 190, 255]
            }
            let url = directory.appending(path: name)
            #expect(FinishImage.writePNG(rgba, width: 8, height: 8, to: url))
            return url
        }

        /// A rug piece in the catalog, given to `rug-1`.
        private func rugWithAPiece(_ model: StudioModel, model modelFile: Bool = false) async throws -> Piece {
            let rug = try #require(model.session?.layout.item("rug-1"))
            var piece = try PieceCatalog(house: house).add(
                PieceDraft(name: "Made-up Wool Rug", kind: .rug, size: rug.size))
            if modelFile {
                let model = directory.appending(path: "made-up-rug.usdz")
                try (Data([0x50, 0x4B, 0x03, 0x04]) + Data(repeating: 1, count: 60)).write(to: model)
                piece = try PieceCatalog(house: house).attachModel(from: model, to: piece.id)
            }
            model.reloadPieces(readingPlacements: false)
            model.selectedItemID = "rug-1"
            await model.usePiece(piece.id)
            await model.waitForQueuedCommits()
            return piece
        }

        private func catalogPiece(_ id: String) throws -> Piece? {
            try PieceCatalog(house: house).pieces().first { $0.id == id }
        }

        @Test func pastingOntoAPiecesRugSetsThePiecesImage() async throws {
            let model = try await openGood()
            let piece = try await rugWithAPiece(model)
            let layout = model.session?.layout
            let couldUndo = model.session?.canUndo
            #expect(model.canSetRugImage)
            await model.setRugImage(from: .file(try drawnPNG()))
            let image = try #require(try catalogPiece(piece.id)?.surfaceImage)
            #expect(model.selectedRugImage == image)
            #expect(model.session?.layout == layout)
            #expect(model.session?.canUndo == couldUndo)
            #expect(model.rugImageProblem == nil)
        }

        @Test func pastingOntoAPlainRugMakesAPieceInOneStep() async throws {
            let model = try await openGood()
            model.selectedItemID = "rug-1"
            let rug = try #require(model.session?.layout.item("rug-1"))
            let store = try house.store(forRoom: "living-rect")
            let lines = try store.history().count
            await model.setRugImage(from: .file(try drawnPNG()))
            await model.waitForQueuedCommits()
            let pieceID = try #require(model.session?.layout.item("rug-1")?.pieceID)
            let piece = try #require(try catalogPiece(pieceID))
            #expect(piece.name == "made-up-rug")
            #expect(piece.kind == .rug && piece.status == .considering && piece.size == rug.size)
            #expect(piece.surfaceImage != nil)
            #expect(model.selectedRugImage == piece.surfaceImage)
            let history = try store.history()
            #expect(history.count == lines + 1)
            guard case .setPiece(itemID: "rug-1", piece: PieceAssignment(piece))? = history.last?.operation else {
                Issue.record("The last line is not the rug's setPiece: \(String(describing: history.last))")
                return
            }
        }

        @Test func aPasteWithNoNameIsRugImage() async throws {
            let model = try await openGood()
            model.selectedItemID = "rug-1"
            await model.setRugImage(from: .data(try Data(contentsOf: try drawnPNG()), name: nil))
            await model.waitForQueuedCommits()
            let pieceID = try #require(model.session?.layout.item("rug-1")?.pieceID)
            #expect(try catalogPiece(pieceID)?.name == "Rug image")
        }

        @Test func undoLeavesTheNewPiece() async throws {
            let model = try await openGood()
            model.selectedItemID = "rug-1"
            await model.setRugImage(from: .file(try drawnPNG()))
            await model.waitForQueuedCommits()
            let pieceID = try #require(model.session?.layout.item("rug-1")?.pieceID)
            await model.undo()
            await model.waitForQueuedCommits()
            #expect(model.session?.layout.item("rug-1")?.pieceID == nil)
            #expect(try catalogPiece(pieceID) != nil)
            await model.redo()
            await model.waitForQueuedCommits()
            #expect(model.session?.layout.item("rug-1")?.pieceID == pieceID)
        }

        @Test func aLockedPlainRugRefusesAPaste() async throws {
            let model = try await openGood()
            model.selectedItemID = "rug-1"
            await model.setSelectedLocked(true)
            await model.waitForQueuedCommits()
            let before = try PieceCatalog(house: house).pieces()
            #expect(!model.canSetRugImage)
            await model.setRugImage(from: .file(try drawnPNG()))
            await model.waitForQueuedCommits()
            #expect(try PieceCatalog(house: house).pieces() == before)
            #expect(model.session?.layout.item("rug-1")?.pieceID == nil)
        }

        @Test func turnAndRemoveEditTheCatalog() async throws {
            let model = try await openGood()
            let piece = try await rugWithAPiece(model)
            await model.setRugImage(from: .file(try drawnPNG()))
            let image = try #require(model.selectedRugImage)
            await model.turnRugImage()
            #expect(try catalogPiece(piece.id)?.surfaceImage == image.turned())
            #expect(model.selectedRugImage == image.turned())
            await model.removeRugImage()
            #expect(try catalogPiece(piece.id)?.surfaceImage == nil)
            #expect(model.selectedRugImage == nil)
        }

        @Test func theSheetSavesItsImage() async throws {
            let model = try await openGood()
            // A new rug piece.
            model.openNewPiece()
            model.updateForm { form in
                form.name = "Made-up Runner"
                form.kind = .rug
                form.width = "30"
                form.depth = "96"
                form.height = "0.5"
            }
            await model.setPieceSheetImage(from: .file(try drawnPNG()))
            let image = try #require(model.pieceSheet?.surfaceImage)
            try model.savePiece()
            let added = try #require(try PieceCatalog(house: house).pieces().first { $0.name == "Made-up Runner" })
            #expect(added.surfaceImage == image)
            // An edited one, turned.
            model.openPiece(added.id)
            #expect(model.pieceSheet?.surfaceImage == image)
            model.turnPieceSheetImage()
            try model.savePiece()
            #expect(try catalogPiece(added.id)?.surfaceImage == image.turned())
            model.openPiece(added.id)
            model.removePieceSheetImage()
            try model.savePiece()
            #expect(try catalogPiece(added.id)?.surfaceImage == nil)
        }

        @Test func theSheetsKindChangeWithAnImageSaysWhy() async throws {
            let model = try await openGood()
            let piece = try await rugWithAPiece(model)
            await model.setRugImage(from: .file(try drawnPNG()))
            // Not standing anywhere, so the kind may change.
            await model.clearPiece()
            await model.waitForQueuedCommits()
            let before = try PieceCatalog(house: house).pieces()
            model.openPiece(piece.id)
            model.updateForm { $0.kind = .sofa }
            #expect(throws: (any Error).self) { try model.savePiece() }
            #expect(model.pieceSheet?.saveProblem?.contains("only a rug or wall art shows an image") == true)
            #expect(try PieceCatalog(house: house).pieces() == before)
        }

        @Test func aRugWithAModelSaysItsImageIsKept() async throws {
            let model = try await openGood()
            let piece = try await rugWithAPiece(model, model: true)
            await model.setRugImage(from: .file(try drawnPNG()))
            model.openPiece(piece.id)
            #expect(model.pieceSheetImageNote == "The rug's model is drawn, so this image is kept but not shown.")
            #expect(try catalogPiece(piece.id)?.surfaceImage != nil)
        }

        // MARK: The canvas (decision 828)

        @Test func rugImagesSkipsAPieceWithAModel() async throws {
            let model = try await openGood()
            let piece = try await rugWithAPiece(model, model: true)
            await model.setRugImage(from: .file(try drawnPNG()))
            #expect(try catalogPiece(piece.id)?.surfaceImage != nil)
            let layout = try #require(model.session?.layout)
            #expect(model.rugImages(for: layout).isEmpty)
        }

        @Test func everyLayoutWithThePieceShowsIt() async throws {
            let model = try await openGood()
            let piece = try await rugWithAPiece(model)
            await model.setRugImage(from: .file(try drawnPNG()))
            let image = try #require(model.selectedRugImage)
            let store = try house.store(forRoom: "living-rect")
            for variant in ["good", "no-lamps"] {
                var layout = try store.layout(variant: variant)
                let index = try #require(layout.items.firstIndex { $0.id == "rug-1" })
                layout.items[index].pieceID = piece.id
                #expect(model.rugImages(for: layout) == ["rug-1": image], "\(variant)")
            }
        }

        @Test func aMissingImageAsksTheCloudOnce() async throws {
            let model = try await openGood()
            let cloud = StandInCloudFiles()
            model.houseCloud = cloud
            let piece = try await rugWithAPiece(model)
            let absent = SurfaceImage(digest: String(repeating: "5", count: 64), fileExtension: .png)
            try PieceCatalog(house: house).setSurfaceImage(absent, of: piece.id)
            model.reloadPieces(readingPlacements: false)
            for _ in 0..<3 {
                #expect(model.canvasRugImages().isEmpty)
                await model.waitForSurfaceImages()
            }
            // The file itself, once, never the folder.
            #expect(cloud.downloadedFiles == [[house.url.appending(path: "images").appending(path: absent.fileName)]])
            #expect(cloud.downloaded.isEmpty)
        }

        @Test func aStoredImageIsDrawnOnTheCanvas() async throws {
            let model = try await openGood()
            _ = try await rugWithAPiece(model)
            await model.setRugImage(from: .file(try drawnPNG()))
            await model.prepareSurfaceImages()
            let drawn = try #require(model.canvasRugImages()["rug-1"])
            #expect(drawn.image.width == 8 && drawn.quarterTurns == 0 && drawn.item.id == "rug-1")
        }

        // MARK: Launch (decision 829)

        @Test func aRugImageFlagMakesThePiece() async throws {
            let model = try await openGood()
            await model.applyLaunchImages(wall: nil, rug: "rug-1")
            await model.waitForQueuedCommits()
            let piece = try #require(try catalogPiece("made-up-rug"))
            #expect(piece.surfaceImage != nil && piece.kind == .rug)
            #expect(model.session?.layout.item("rug-1")?.pieceID == "made-up-rug")
            #expect(model.selectedItemID == nil)
            #expect(model.notice == nil)
        }

        @Test func aWallImageFlagSetsTheWall() async throws {
            let model = try await openGood()
            await model.applyLaunchImages(wall: "wall-2", rug: nil)
            let entry = try #require(model.roomSurfaces?.wallFinishes.first)
            #expect(entry.wallID == "wall-2" && entry.finish.source == .image && entry.finish.image != nil)
            await model.applyLaunchImages(wall: "walls", rug: nil)
            #expect(model.roomSurfaces?.walls?.image != nil)
            #expect(model.roomSurfaces?.wallFinishes.count == 1)
        }

        @Test func aRugImageFlagOnANonRugSaysWhy() async throws {
            let model = try await openGood()
            let before = try PieceCatalog(house: house).pieces()
            await model.applyLaunchImages(wall: nil, rug: "sofa-1")
            #expect(model.notice?.message == "--rug-image: sofa-1 is not a rug in this layout.")
            #expect(try PieceCatalog(house: house).pieces() == before)
            await model.applyLaunchImages(wall: "wall-9", rug: nil)
            #expect(model.notice?.message == "--wall-image: the room has no wall wall-9.")
        }

        /// A preparer held at a gate, so an edit lands while an image is being prepared, however loaded the machine:
        /// preparing signals that it has begun, then waits to be released before it finishes. It runs detached,
        /// never on the main actor, so its waits block no edit.
        private final class GatedPreparer: SurfaceImagePreparing, @unchecked Sendable {
            private let started = DispatchSemaphore(value: 0)
            private let released = DispatchSemaphore(value: 0)

            /// Blocks until preparing has begun; call it off the main actor.
            func waitUntilStarted() { started.wait() }

            func release() { released.signal() }

            func prepare(_ source: SurfaceImageSource) throws(SurfaceImageError) -> PreparedSurfaceImage {
                started.signal()
                released.wait()
                return try SurfaceImagePreparer().prepare(source)
            }
        }

        /// The rug is read again after the image is prepared (the review's finding 6): given a piece meanwhile, that
        /// piece takes the image and no second piece is made.
        @Test func aRugGivenAPieceMeanwhileTakesTheImageOnIt() async throws {
            let model = try await openGood()
            let preparer = GatedPreparer()
            model.surfaceImagePreparer = preparer
            let rug = try #require(model.session?.layout.item("rug-1"))
            let piece = try PieceCatalog(house: house).add(
                PieceDraft(name: "Made-up Wool Rug", kind: .rug, size: rug.size))
            model.reloadPieces(readingPlacements: false)
            model.selectedItemID = "rug-1"
            let url = try drawnPNG()
            let entering = Task { await model.setRugImage(from: .file(url)) }
            await Task.detached { preparer.waitUntilStarted() }.value
            await model.apply(.setPiece(itemID: "rug-1", piece: PieceAssignment(piece)))
            preparer.release()
            await entering.value
            await model.waitForQueuedCommits()
            #expect(model.session?.layout.item("rug-1")?.pieceID == piece.id)
            #expect(try catalogPiece(piece.id)?.surfaceImage != nil)
            #expect(try PieceCatalog(house: house).pieces().filter { $0.kind == .rug }.count == 1)
        }
    }
#endif
