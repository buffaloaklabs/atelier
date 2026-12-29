#if os(macOS)
    import AtelierCore
    import AtelierUSD
    import Foundation
    import Testing

    @testable import AtelierStudio
    @testable import AtelierStudioUI

    /// The piece sheet's wall art image (decision 1198): a photo dropped or chosen, the art found and cropped, the crop
    /// corrected by hand, and only the crop stored on Save. Every photo here is made up by `MadeUpArtwork` and encoded
    /// with `StandInSwatchImageCoder`.
    @MainActor
    final class StudioWallArtTests {
        private let house: House
        private let directory: URL
        private let coder = StandInSwatchImageCoder()

        /// A 600 × 650 photo of a framed portrait print, 300 × 450, on a plain wall.
        static let photoSize = (width: 600, height: 650)
        static let art = SurfaceTile.PixelRect(x: 150, y: 100, width: 300, height: 450)

        init() throws {
            house = try smallFixtureHouse()
            directory = try temporaryDirectory()
        }

        deinit {
            try? FileManager.default.removeItem(at: directory)
        }

        private func model() -> StudioModel {
            let model = StudioModel(house: house, playbook: nil)
            model.swatchCoder = coder
            model.surfaceImagePreparer = ArtPassThroughPreparer()
            return model
        }

        private var photo: SwatchImage {
            MadeUpArtwork.photo(size: Self.photoSize, art: Self.art, frame: 12)
        }

        private func bytes(_ image: SwatchImage) throws -> Data { try #require(coder.png(image)) }

        private func photoSource() throws -> SurfaceImageSource {
            .data(try bytes(photo), name: "Made-up Harbor Print.png")
        }

        /// A new piece's sheet for wall art, with `width` and `height` in inches when given.
        private func newWallArtSheet(_ model: StudioModel, width: String = "", height: String = "") {
            model.openNewPiece()
            model.updateForm {
                $0.name = "Made-up Harbor Print"
                $0.kind = .wallArt
                $0.width = width
                $0.depth = "1.5"
                $0.height = height
            }
        }

        private var imagesFolder: URL { house.url.appending(path: SurfaceImageLibrary.folderName) }

        /// The files in `images/`, hidden ones left out.
        private func storedImages() -> [String] {
            let names = (try? FileManager.default.contentsOfDirectory(atPath: imagesFolder.path)) ?? []
            return names.filter { !$0.hasPrefix(".") }.sorted()
        }

        private func catalogPieces() throws -> [Piece] { try PieceCatalog(house: house).pieces() }

        /// A made-up real PNG of `width` × `height`, for a stored image the sheet's cache decodes with ImageIO.
        private func drawnPNG(width: Int, height: Int, name: String = "made-up-art.png") throws -> URL {
            let rgba = (0..<(width * height)).flatMap { index -> [UInt8] in
                (index / width + index % width) % 2 == 0 ? [40, 60, 110, 255] : [230, 200, 120, 255]
            }
            let url = directory.appending(path: name)
            #expect(FinishImage.writePNG(rgba, width: width, height: height, to: url))
            return url
        }

        /// A wall art piece in the catalog with `size`, and a stored image when `image` is given.
        private func wallArtPiece(size: ItemSize, image: SurfaceImage? = nil) throws -> Piece {
            try PieceCatalog(house: house).add(
                PieceDraft(
                    name: "Made-up Framed Print", kind: .wallArt, size: size, status: .considering,
                    surfaceImage: image))
        }

        @Test func aPhotoOnWallArtProposesACropAndWritesNothing() async throws {
            let model = model()
            newWallArtSheet(model)
            await model.setPieceSheetArt(from: try photoSource())
            let art = try #require(model.pieceSheet?.art)
            #expect(art.candidates.count == 1)
            #expect(art.chosen == 0)
            #expect(art.crop == ArtworkFinder.find(in: photo).crop)
            #expect(art.candidates[0].finding.whole == nil)
            #expect(model.pieceSheet?.surfaceImage == nil)
            #expect(model.pieceSheet?.imageProblem == nil)
            #expect(storedImages().isEmpty)
            #expect(try catalogPieces().filter { $0.kind == .wallArt }.isEmpty)
            // No size yet: the sheet asks for it.
            #expect(model.pieceSheetArtSizeNote == ArtText.typeTheSize)
            await model.waitForPieceSheetArtPreview()
            let preview = try #require(model.pieceSheetArtPreview)
            #expect(max(preview.width, preview.height) <= StudioModel.artPreviewSide)
            #expect(preview.width == Self.photoSize.width && preview.height == Self.photoSize.height)
        }

        /// Two photos entered one after the other: the older one, read more slowly, never replaces the newer.
        @Test func aNewerPhotoWinsOverASlowerOlderOne() async throws {
            let model = model()
            let preparer = GatedArtPreparer(holding: "older.png")
            model.surfaceImagePreparer = preparer
            newWallArtSheet(model)
            let older = Task { await model.setPieceSheetArt(from: .data(try bytes(photo), name: "older.png")) }
            await preparer.waitUntilHeld()
            let poster = MadeUpArtwork.poster(size: (400, 500))
            await model.setPieceSheetArt(from: .data(try bytes(poster), name: "newer.png"))
            #expect(model.pieceSheet?.art?.candidates.first?.name == "newer")
            preparer.release()
            try await older.value
            #expect(model.pieceSheet?.art?.candidates.first?.name == "newer")
            #expect(model.pieceSheet?.art?.crop == ArtworkFinder.find(in: poster).crop)
        }

        // MARK: Save while a photo is read (decision 2009)

        /// Save waits for the photo: a new piece is not saved without it, nor with the photo it replaces.
        @Test(arguments: [false, true])
        func saveWaitsForAPhotoStillBeingRead(overAnother: Bool) async throws {
            let model = model()
            let preparer = GatedArtPreparer(holding: "slow.png")
            model.surfaceImagePreparer = preparer
            newWallArtSheet(model, width: "24", height: "36")
            if overAnother { await model.setPieceSheetArt(from: try photoSource()) }
            let before = try catalogPieces().count
            let poster = MadeUpArtwork.poster(size: (400, 500))
            let slow = SurfaceImageSource.data(try bytes(poster), name: "slow.png")
            let reading = Task { await model.setPieceSheetArt(from: slow) }
            await preparer.waitUntilHeld()
            await model.savePieceSheet()
            #expect(model.pieceSheet?.saveProblem == PieceSheetText.photoStillRead)
            #expect(try catalogPieces().count == before && storedImages().isEmpty)
            preparer.release()
            await reading.value
            #expect(model.pieceSheet?.art?.candidates.first?.name == "slow")
            await model.savePieceSheet()
            #expect(model.pieceSheet == nil)
            #expect(try catalogPieces().first { $0.name == "Made-up Harbor Print" }?.surfaceImage != nil)
        }

        private func newRugSheet(_ model: StudioModel) {
            model.openNewPiece()
            model.updateForm {
                $0.name = "Made-up Wool Rug"
                $0.kind = .rug
                $0.width = "96"
                $0.depth = "120"
                $0.height = "0.5"
            }
        }

        @Test func saveWaitsForARugsPhotoToo() async throws {
            let model = model()
            let preparer = GatedArtPreparer(holding: "slow.png")
            model.surfaceImagePreparer = preparer
            newRugSheet(model)
            let slow = SurfaceImageSource.data(try bytes(photo), name: "slow.png")
            let reading = Task { await model.setPieceSheetImage(from: slow) }
            await preparer.waitUntilHeld()
            await model.savePieceSheet()
            #expect(model.pieceSheet?.saveProblem == PieceSheetText.photoStillRead)
            preparer.release()
            await reading.value
            #expect(model.pieceSheet?.surfaceImage != nil && model.pieceSheet?.artRequest == nil)
            await model.savePieceSheet()
            #expect(try catalogPieces().first { $0.name == "Made-up Wool Rug" }?.surfaceImage != nil)
        }

        /// The rug's newer photo stays when an older one is read more slowly.
        @Test func aRugsNewerPhotoWinsOverASlowerOlderOne() async throws {
            let model = model()
            let preparer = GatedArtPreparer(holding: "older.png")
            model.surfaceImagePreparer = preparer
            newRugSheet(model)
            let slow = SurfaceImageSource.data(try bytes(photo), name: "older.png")
            let older = Task { await model.setPieceSheetImage(from: slow) }
            await preparer.waitUntilHeld()
            let poster = MadeUpArtwork.poster(size: (400, 500))
            await model.setPieceSheetImage(from: .data(try bytes(poster), name: "newer.png"))
            let newer = try #require(model.pieceSheet?.surfaceImage)
            preparer.release()
            await older.value
            #expect(model.pieceSheet?.surfaceImage == newer)
        }

        /// A rug's photo a capture set aside is read again when the sheet is back, so Save does not wait forever.
        @Test func aRugsPhotoSetAsideByACaptureIsReadAgain() async throws {
            let model = model()
            newRugSheet(model)
            model.pieceSheet?.artRequest = UUID()
            model.pieceSheet?.artSource = try photoSource()
            model.resumePieceSheetArt()
            await model.artResumeTask?.value
            #expect(model.pieceSheet?.surfaceImage != nil && model.pieceSheet?.artRequest == nil)
        }

        @Test func aPhotoEnteredAsAnImageOnWallArtTakesTheArtPath() async throws {
            let model = model()
            newWallArtSheet(model)
            await model.setPieceSheetImage(from: try photoSource())
            #expect(model.pieceSheet?.art != nil)
            #expect(model.pieceSheet?.surfaceImage == nil)
            #expect(storedImages().isEmpty)
        }

        @Test func saveStoresOnlyTheCropAndThePieceNamesIt() async throws {
            let model = model()
            newWallArtSheet(model, width: "24", height: "36")
            await model.setPieceSheetArt(from: try photoSource())
            let crop = try #require(model.pieceSheet?.art?.crop)
            await model.savePieceSheet()
            #expect(model.pieceSheet == nil)
            let files = storedImages()
            #expect(files.count == 1)
            let stored = try #require(coder.decode(try Data(contentsOf: imagesFolder.appending(path: files[0]))))
            #expect(stored.width == crop.width && stored.height == crop.height)
            #expect(stored == photo.cropped(crop))
            let piece = try #require(try catalogPieces().first { $0.name == "Made-up Harbor Print" })
            #expect(piece.surfaceImage?.fileName == files[0])
            let list = try ContractCoding.decoder.decode(
                PieceList.self, from: try Data(contentsOf: PieceCatalog(house: house).catalogURL))
            #expect(list.schemaVersion == 7)
        }

        @Test func aDraggedCropIsTheOneStored() async throws {
            let model = model()
            newWallArtSheet(model, width: "24", height: "36")
            await model.setPieceSheetArt(from: try photoSource())
            let dragged = SurfaceTile.PixelRect(x: 100, y: 80, width: 200, height: 300)
            model.dragPieceSheetArtCrop(dragged)
            #expect(model.pieceSheet?.art?.crop == dragged)
            await model.savePieceSheet()
            let files = storedImages()
            #expect(files.count == 1)
            let stored = try #require(coder.decode(try Data(contentsOf: imagesFolder.appending(path: files[0]))))
            #expect(stored == photo.cropped(dragged))
        }

        /// The coordinator's carried ruling from Task 4's review: a crop is never degenerate, so a whole-image fallback
        /// is never stored silently; the sheet's line names the crop's size.
        @Test func aDraggedCropIsHeldInsideAndAtTheMinimum() async throws {
            let model = model()
            newWallArtSheet(model)
            await model.setPieceSheetArt(from: try photoSource())
            model.dragPieceSheetArtCrop(SurfaceTile.PixelRect(x: 590, y: -20, width: 0, height: 0))
            let crop = try #require(model.pieceSheet?.art?.crop)
            let minimum = TileCropGeometry.minimumSide
            #expect(crop.width >= minimum && crop.height >= minimum)
            #expect(crop.x >= 0 && crop.y >= 0)
            #expect(crop.x + crop.width <= Self.photoSize.width && crop.y + crop.height <= Self.photoSize.height)
            #expect(model.pieceSheetArtCropLine == StudioModel.artCropLine(crop, photoWidth: 600, photoHeight: 650))
            model.dragPieceSheetArtCrop(SurfaceTile.PixelRect(x: 0, y: 0, width: 600, height: 650))
            #expect(model.pieceSheetArtCropLine == "The whole photo, 600 × 650 pixels.")
        }

        @Test func choosingAnotherCandidateTakesItsCrop() async throws {
            let model = model()
            newWallArtSheet(model)
            let reader = ArtImageReader(preparer: ArtPassThroughPreparer(), coder: coder)
            let poster = MadeUpArtwork.poster(size: (400, 500))
            let first = try await reader.candidate(from: try photoSource()).get()
            let second = try await reader.candidate(from: .data(try bytes(poster), name: "poster.png"), pageIndex: 1)
                .get()
            model.proposePieceSheetArt([first, second])
            #expect(model.pieceSheet?.art?.crop == first.finding.crop)
            model.choosePieceSheetArt(1)
            #expect(model.pieceSheet?.art?.chosen == 1)
            #expect(model.pieceSheet?.art?.crop == second.finding.crop)
            model.choosePieceSheetArt(5)
            #expect(model.pieceSheet?.art?.chosen == 1)
            await model.waitForPieceSheetArtPreview()
            #expect(model.pieceSheetArtPreview?.width == 400)
            #expect(model.pieceSheetArtThumbnails.count == 2)
        }

        @Test func cancelingWritesNothing() async throws {
            let model = model()
            newWallArtSheet(model, width: "24", height: "36")
            await model.setPieceSheetArt(from: try photoSource())
            model.dismissPieceSheet()
            #expect(model.pieceSheet == nil)
            #expect(model.pieceSheetArtPreview == nil)
            #expect(storedImages().isEmpty)
            #expect(try catalogPieces().filter { $0.kind == .wallArt }.isEmpty)
        }

        @Test func removingTheArtWritesNothing() async throws {
            let model = model()
            newWallArtSheet(model, width: "24", height: "36")
            await model.setPieceSheetArt(from: try photoSource())
            model.removePieceSheetArt()
            #expect(model.pieceSheet?.art == nil)
            await model.savePieceSheet()
            #expect(storedImages().isEmpty)
            let piece = try #require(try catalogPieces().first { $0.name == "Made-up Harbor Print" })
            #expect(piece.surfaceImage == nil)
        }

        @Test func aStoringFailureSavesNothingAndSaysWhy() async throws {
            let model = model()
            newWallArtSheet(model, width: "24", height: "36")
            await model.setPieceSheetArt(from: try photoSource())
            // `images/` is a file, so nothing can be stored in it.
            try Data("not a folder".utf8).write(to: imagesFolder)
            await model.savePieceSheet()
            let state = try #require(model.pieceSheet)
            #expect(state.art != nil)
            #expect(state.surfaceImage == nil)
            #expect(state.imageProblem?.contains("images/ is not a real folder") == true)
            #expect(try catalogPieces().filter { $0.kind == .wallArt }.isEmpty)
        }

        @Test func aPhotoThatIsNotAnImageSaysWhy() async throws {
            let model = model()
            newWallArtSheet(model)
            await model.setPieceSheetArt(from: .data(Data("<html>Not found</html>".utf8), name: "print.png"))
            #expect(model.pieceSheet?.art == nil)
            #expect(model.pieceSheet?.imageProblem == SurfaceImageError.notAnImage(name: "print.png").description)
        }

        @Test func theAspectNoteFollowsTheSizeAndTheTurn() async throws {
            let model = model()
            // A portrait crop against a landscape size.
            newWallArtSheet(model, width: "36", height: "24")
            await model.setPieceSheetArt(from: try photoSource())
            let crop = try #require(model.pieceSheet?.art?.crop)
            let disagreement = try #require(
                ArtAspect.disagreement(
                    pixelWidth: crop.width, pixelHeight: crop.height, quarterTurns: 0, width: 36, height: 24))
            #expect(model.pieceSheetArtAspectNote == ArtText.aspectDisagrees(disagreement))
            // A size of the made-up print's shape, 2:3: no note.
            model.updateForm {
                $0.width = "24"
                $0.height = "36"
            }
            #expect(model.pieceSheetArtAspectNote == nil)
            model.dismissPieceSheet()

            // A stored portrait image is measured turned once it is turned.
            let url = try drawnPNG(width: 40, height: 60)
            let image = try SurfaceImageLibrary(house: house).store(try SurfaceImagePreparer().prepare(.file(url)))
            let piece = try wallArtPiece(size: ItemSize(width: 0.6096, depth: 0.03, height: 0.9144), image: image)
            let real = StudioModel(house: house, playbook: nil)
            real.reloadPieces(readingPlacements: false)
            real.openPiece(piece.id)
            _ = real.pieceSheetArtAspectNote
            await real.waitForSurfaceImages()
            #expect(real.pieceSheetArtAspectNote == nil)
            real.turnPieceSheetImage()
            let turned = try #require(
                ArtAspect.disagreement(
                    pixelWidth: 40, pixelHeight: 60, quarterTurns: 1, width: 0.6096, height: 0.9144))
            #expect(real.pieceSheetArtAspectNote == ArtText.aspectDisagrees(turned))
        }

        @Test func aSizeThePieceHasIsKept() async throws {
            let piece = try wallArtPiece(size: ItemSize(width: 0.9, depth: 0.03, height: 0.6))
            let model = model()
            model.reloadPieces(readingPlacements: false)
            model.openPiece(piece.id)
            let form = try #require(model.pieceSheet?.form)
            #expect(!form.width.isEmpty && !form.height.isEmpty)
            await model.setPieceSheetArt(from: try photoSource())
            #expect(model.pieceSheet?.art != nil)
            #expect(model.pieceSheet?.form.width == form.width)
            #expect(model.pieceSheet?.form.height == form.height)
            #expect(model.pieceSheet?.form.depth == form.depth)
            #expect(model.pieceSheetArtSizeNote == nil)
        }

        /// While Save stores a crop, neither Delete Piece… nor Import Capture… may take the sheet away.
        @Test func storingACropHoldsTheSheet() async throws {
            let piece = try wallArtPiece(size: ItemSize(width: 0.6096, depth: 0.03, height: 0.9144))
            let model = model()
            model.reloadPieces(readingPlacements: false)
            model.openPiece(piece.id)
            #expect(model.canDeletePiece(piece.id))
            #expect(model.canImportCapture)
            model.pieceSheet?.isSaving = true
            #expect(!model.canDeletePiece(piece.id))
            #expect(!model.canImportCapture)
        }

        /// A sheet back from a capture with a new identity draws its crop's photo again, so it does not wait forever.
        @Test func aSheetBackFromACaptureDrawsItsCropAgain() async throws {
            let model = model()
            newWallArtSheet(model)
            await model.setPieceSheetArt(from: try photoSource())
            await model.waitForPieceSheetArtPreview()
            var state = try #require(model.pieceSheet)
            model.closePieceSheetForCapture()
            model.clearPieceSheetArtImages()
            state.id = UUID()
            model.pieceSheet = state
            #expect(model.pieceSheetArtPreview == nil)
            model.resumePieceSheetArt()
            await model.waitForResumedPieceSheetArt()
            #expect(model.pieceSheetArtPreview != nil)
        }

        /// A photo whose read a capture set aside is read again when the sheet comes back.
        @Test func aReadTheCaptureInterruptedIsReadAgain() async throws {
            let model = model()
            newWallArtSheet(model)
            var state = try #require(model.pieceSheet)
            state.artRequest = UUID()
            state.artSource = try photoSource()
            model.pieceSheet = state
            model.resumePieceSheetArt()
            await model.waitForResumedPieceSheetArt()
            let art = try #require(model.pieceSheet?.art)
            #expect(art.crop == ArtworkFinder.find(in: photo).crop)
            #expect(model.pieceSheet?.artRequest == nil)
            #expect(model.pieceSheet?.artSource == nil)
            #expect(model.pieceSheetArtPreview != nil)
        }

        @Test func wallArtWithAModelSaysThePictureIsDrawn() async throws {
            let url = try drawnPNG(width: 40, height: 60)
            let image = try SurfaceImageLibrary(house: house).store(try SurfaceImagePreparer().prepare(.file(url)))
            var piece = try wallArtPiece(size: ItemSize(width: 0.6096, depth: 0.03, height: 0.9144), image: image)
            let modelFile = directory.appending(path: "made-up-art.usdz")
            try (Data([0x50, 0x4B, 0x03, 0x04]) + Data(repeating: 1, count: 60)).write(to: modelFile)
            piece = try PieceCatalog(house: house).attachModel(from: modelFile, to: piece.id)
            let model = model()
            model.reloadPieces(readingPlacements: false)
            model.openPiece(piece.id)
            #expect(model.pieceSheetModelNote == ArtText.imageIsDrawn)
            // A rug's note is the rug's alone.
            #expect(model.pieceSheetImageNote == nil)
            try model.detachModel(from: piece.id)
            let stored = try #require(try catalogPieces().first { $0.id == piece.id })
            #expect(stored.modelFile == nil)
            #expect(stored.surfaceImage == image)
            #expect(model.pieceSheet?.surfaceImage == image)
            #expect(model.pieceSheetModelNote == nil)
        }

        @Test func aRugPhotoIsStoredAtOnceAsBefore() async throws {
            let model = StudioModel(house: house, playbook: nil)
            model.openNewPiece()
            model.updateForm {
                $0.name = "Made-up Wool Rug"
                $0.kind = .rug
            }
            await model.setPieceSheetImage(from: .file(try drawnPNG(width: 8, height: 8, name: "made-up-rug.png")))
            #expect(model.pieceSheet?.art == nil)
            #expect(model.pieceSheet?.surfaceImage != nil)
            #expect(storedImages().count == 1)
        }

        /// A kind changed away from wall art keeps the crop, and Save stores it; the catalog says no to an image on a
        /// kind that shows none.
        @Test func aCropKeptAfterTheKindChangesIsRefusedByTheCatalog() async throws {
            let model = model()
            newWallArtSheet(model, width: "24", height: "36")
            await model.setPieceSheetArt(from: try photoSource())
            model.updateForm { $0.kind = .sofa }
            #expect(model.pieceSheet?.art != nil)
            await model.savePieceSheet()
            #expect(model.pieceSheet?.saveProblem != nil)
            #expect(try catalogPieces().first { $0.name == "Made-up Harbor Print" } == nil)
        }

        // MARK: Launch (decision 1200)

        /// `living-rect`'s `good` layout with wall art added over the sofa, as `--add wallArt@1.8,4.8` adds it, read
        /// with the app's own preparer and coder, since the made-up photos are real PNGs.
        private func goodWithWallArt() async throws -> StudioModel {
            let model = StudioModel(house: house, playbook: nil)
            model.selectRoom("living-rect")
            await model.waitForVariants()
            model.selectVariant("good")
            await model.beginAdding(.wallArt)
            await model.placePending(at: Vec2(x: 1.8, z: 4.8))
            await model.waitForQueuedCommits()
            #expect(model.session?.layout.item("wall-art-1")?.kind == .wallArt)
            return model
        }

        /// `--art-photo` gives the wall art the piece `made-up-art` and opens its sheet with the made-up framed photo's
        /// crop proposed on the frame; no image is stored until Save.
        @Test func anArtPhotoFlagOpensTheCropOnANewPiece() async throws {
            let model = try await goodWithWallArt()
            await model.applyLaunchArt(photo: "wall-art-1", image: nil)
            #expect(model.notice == nil)
            let piece = try #require(try catalogPieces().first { $0.id == "made-up-art" })
            #expect(piece.kind == .wallArt && piece.status == .considering && piece.surfaceImage == nil)
            #expect(piece.size == model.session?.layout.item("wall-art-1")?.size)
            #expect(model.session?.layout.item("wall-art-1")?.pieceID == "made-up-art")
            let art = try #require(model.pieceSheet?.art)
            #expect(model.pieceSheet?.pieceID == "made-up-art")
            // The crop is on the frame's outer edge, in the prepared photo's pixels.
            let prepared = try #require(art.candidates.first?.prepared)
            let scale = Double(prepared.pixelWidth) / Double(SampleSurfaceImages.artPhotoSize.width)
            let frame = SampleSurfaceImages.artPhotoArt
            let expected = [frame.x, frame.y, frame.width, frame.height].map { Double($0) * scale }
            let found = [art.crop.x, art.crop.y, art.crop.width, art.crop.height].map(Double.init)
            #expect(zip(found, expected).allSatisfy { abs($0 - $1) <= 6 }, "crop \(found), frame \(expected)")
            #expect(model.pieceSheetArtPreview != nil)
            // The added item is landscape and the print portrait, so the sheet says they disagree.
            #expect(model.pieceSheetArtAspectNote != nil)
            #expect(storedImages().isEmpty)
        }

        /// `--art-image` stores the made-up picture as the piece's image, as Save stores a crop.
        @Test func anArtImageFlagStoresThePicture() async throws {
            let model = try await goodWithWallArt()
            await model.applyLaunchArt(photo: nil, image: "wall-art-1")
            #expect(model.notice == nil)
            let piece = try #require(try catalogPieces().first { $0.id == "made-up-art" })
            let image = try #require(piece.surfaceImage)
            #expect(storedImages() == [image.fileName])
            #expect(model.session?.layout.item("wall-art-1")?.pieceID == "made-up-art")
            // Sized to the picture's shape, so it is drawn unstretched.
            let picture = SampleSurfaceImages.artPhotoArt
            #expect(abs(piece.size.width / piece.size.height - Double(picture.width) / Double(picture.height)) < 1e-9)
            #expect(model.pieceSheet == nil)
        }

        @Test func anArtFlagOnAnItemThatIsNotWallArtSaysWhy() async throws {
            let model = try await goodWithWallArt()
            let before = try catalogPieces()
            await model.applyLaunchArt(photo: "sofa-1", image: nil)
            #expect(model.notice?.message == "--art-photo: sofa-1 is not wall art in this layout.")
            await model.applyLaunchArt(photo: nil, image: "wall-art-9")
            #expect(model.notice?.message == "--art-image: wall-art-9 is not wall art in this layout.")
            #expect(try catalogPieces() == before)
        }
    }

    /// `ArtPassThroughPreparer`, holding the source named `held` until released, and no thread (decision 1507).
    private struct GatedArtPreparer: SurfaceImagePreparing {
        private let held: String
        private let holding = StepGate()
        private let released = StepGate()

        init(holding held: String) { self.held = held }

        /// Returns once the held source is being prepared.
        func waitUntilHeld() async { await holding.wait() }

        func release() { released.open() }

        func prepare(_ source: SurfaceImageSource) async throws(SurfaceImageError) -> PreparedSurfaceImage {
            if source.displayName == held {
                holding.open()
                await released.wait()
            }
            return try ArtPassThroughPreparer().prepare(source)
        }
    }

    /// The prepared bytes as they are, sized by the stand-in coder's header (decision 1196's tests' preparer).
    struct ArtPassThroughPreparer: SurfaceImagePreparing {
        func prepare(_ source: SurfaceImageSource) throws(SurfaceImageError) -> PreparedSurfaceImage {
            let bytes: Data
            switch source {
            case .file(let url):
                do {
                    bytes = try Data(contentsOf: url)
                } catch {
                    throw .unreadable(name: source.displayName, reason: "it is missing")
                }
            case .data(let data, _):
                bytes = data
            }
            let image = StandInSwatchImageCoder().decode(bytes)
            return PreparedSurfaceImage(
                bytes: bytes, fileExtension: .png, pixelWidth: image?.width ?? 0, pixelHeight: image?.height ?? 0)
        }
    }
#endif
