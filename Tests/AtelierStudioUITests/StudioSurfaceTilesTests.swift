#if os(macOS)
    import AtelierCore
    import Foundation
    import Synchronization
    import Testing

    @testable import AtelierStudio
    @testable import AtelierStudioUI

    /// A product page read into a proposed tile in the window (decision 1189): the page through a saved-page loader,
    /// its swatch candidates through `StandInTransport`, decoded by `StandInSwatchImageCoder`, the original and the unit
    /// stored in the house's `images/`. No test reaches the network or a real page.
    @MainActor
    final class StudioSurfaceTilesTests {
        private let house: House
        private let coder = StandInSwatchImageCoder()

        init() throws {
            house = try smallFixtureHouse()
        }

        /// A wallpaper swatch drawn as a half drop, and a plank floor of six 40-pixel planks.
        private static let halfDrop = MadeUpSwatches.lattice(
            cell: (width: 42, height: 54), shear: 2, across: 6, down: 5)
        private static let planks = MadeUpSwatches.planks(
            widths: Array(repeating: 40, count: 6), length: 600, buttJoints: false, seamStrength: 0.6,
            streakStrength: 0.3)
        private static let flat = SwatchImage(
            width: 120, height: 120, rgba: [UInt8](repeating: 200, count: 120 * 120 * 4))

        private static let wallpaperSwatch = "https://images.example.com/wallcoverings/fernhollow-trellis-swatch.jpg"
        private static let wallpaperRoll = "https://images.example.com/wallcoverings/fernhollow-trellis-roll.jpg?w=1200"
        private static let wallpaperRoom = "https://images.example.com/wallcoverings/fernhollow-trellis-room.jpg"
        private static let wallpaperIcon = "https://images.example.com/wallcoverings/icon-sample.png"
        private static let plankSwatch = "https://images.example.com/flooring/harbor-oak-swatch.jpg"
        private static let plankRoom = "https://images.example.com/flooring/harbor-oak-room.jpg"

        /// One of the made-up surface pages in `Fixtures/listings/pages/`.
        private func page(_ name: String) throws -> ProductPage {
            let url = fixtureCatalog.root.appending(path: "listings/pages/\(name).page.json")
            return try JSONDecoder().decode(ProductPage.self, from: Data(contentsOf: url))
        }

        private func bytes(_ image: SwatchImage) throws -> Data { try #require(coder.png(image)) }

        /// The wallpaper page's three candidates: the swatch a half drop, the roll and the room flat.
        private func wallpaperTransport() throws -> StandInTransport {
            let flat = try bytes(Self.flat)
            return StandInTransport([
                Self.wallpaperSwatch: .body(try bytes(Self.halfDrop)), Self.wallpaperRoll: .body(flat),
                Self.wallpaperRoom: .body(flat),
            ])
        }

        /// The window on `living-rect/good`, reading pages through a saved page and `transport`, its images stored as
        /// they are given.
        private func openGood(page: ProductPage? = nil, transport: (any HTTPTransport)? = nil) async -> StudioModel {
            let model = StudioModel(house: house, playbook: nil)
            model.selectRoom("living-rect")
            await model.waitForVariants()
            if let page { model.paintPageLoader = SnapshotPageLoader(page: page) }
            model.swatchTransport = transport
            model.swatchCoder = coder
            model.surfaceImagePreparer = PassThroughPreparer()
            return model
        }

        private var imagesFolder: URL { house.url.appending(path: "images") }

        private func imagesFolderContents() -> [String] {
            ((try? FileManager.default.contentsOfDirectory(atPath: imagesFolder.path)) ?? [])
                .filter { !$0.hasPrefix(".") }.sorted()
        }

        private func exists(_ url: URL) -> Bool { FileManager.default.fileExists(atPath: url.path) }

        @Test func readingAPageDownloadsOnlyItsCandidates() async throws {
            let page = try page("surface-wallpaper-half-drop")
            let transport = try wallpaperTransport()
            let model = await openGood(page: page, transport: transport)
            #expect(model.canReadSurfacePage)
            let read = try await model.readSurfacePage(
                "  https://www.example.com/wallcoverings/fernhollow-trellis ", kind: nil
            ).get()
            let requested = Set(transport.requests.map(\.url.absoluteString))
            #expect(requested == Set(SwatchCandidates.collect(page).map(\.absoluteString)))
            #expect(requested == [Self.wallpaperSwatch, Self.wallpaperRoll, Self.wallpaperRoom])
            #expect(!requested.contains(Self.wallpaperIcon))
            #expect(transport.requests.allSatisfy { $0.method == "GET" })
            #expect(read.candidates.first?.url?.absoluteString == Self.wallpaperSwatch)
            #expect(read.candidates.count == 3)
            #expect(read.reading.product == .wallpaper)
            #expect(read.page == "https://www.example.com/wallcoverings/fernhollow-trellis")
            #expect(imagesFolderContents().isEmpty)
            model.discardSurfaceRead()
        }

        @Test func aWallpaperPageProposesAHalfDrop() async throws {
            let model = await openGood(transport: try wallpaperTransport())
            let read = await model.readSurfacePage(try page("surface-wallpaper-half-drop"), kind: nil)
            defer { model.discardSurfaceRead() }
            let candidate = try #require(read.candidates.first)
            let (form, pixels) = try await model.proposeTile(
                from: candidate, reading: read.reading, page: read.page, surface: .wall
            ).get()
            #expect(form.match == .halfDrop)
            #expect(form.widthSource == .page && form.heightSource == .page)
            #expect(abs((form.repeatHeight?.value ?? 0) - 0.6858) < 1e-6)
            #expect(form.directionDegrees == nil)
            #expect(form.page == "https://www.example.com/wallcoverings/fernhollow-trellis")
            #expect(pixels == Self.halfDrop)
            // The original stored is the candidate's own file.
            let file = try #require(candidate.file)
            #expect(form.original.digest == SHA256Digest.hex(of: try Data(contentsOf: file)))
            #expect(form.original.pixelWidth == Self.halfDrop.width)
            #expect(imagesFolderContents() == [form.original.fileName])
        }

        @Test func aPlankPageProposesCountedPlanks() async throws {
            let transport = StandInTransport([
                Self.plankSwatch: .body(try bytes(Self.planks)), Self.plankRoom: .body(try bytes(Self.flat)),
            ])
            let model = await openGood(transport: transport)
            let read = await model.readSurfacePage(try page("surface-plank-floor"), kind: .wood)
            defer { model.discardSurfaceRead() }
            #expect(read.reading.product == .plank)
            let candidate = try #require(read.candidates.first)
            #expect(candidate.url?.absoluteString == Self.plankSwatch)
            let (form, _) = try await model.proposeTile(
                from: candidate, reading: read.reading, page: read.page, surface: .floor
            ).get()
            let plank = try #require(form.plank)
            #expect(plank.count == 6)
            #expect(form.widthSource == .counted && form.heightSource == .counted)
            #expect(abs((form.repeatHeight?.value ?? 0) - 6 * 0.127) < 1e-9)
            let room = try #require(model.session?.room.room)
            #expect(form.directionDegrees == SurfaceTile.floorDirection(of: room))
        }

        /// The screenshots' made-up swatches (decision 1192): on each made-up surface page, served by the stand-in
        /// transport and decoded by the app's coder, the swatch is the best candidate and proposes the page's tile.
        @Test(arguments: [
            ("surface-wallpaper-half-drop", SampleSurfaceImages.Swatch.wallpaper, TileSurface.wall),
            ("surface-tile-floor", .tile, .floor), ("surface-plank-floor", .planks, .floor),
        ])
        func eachMadeUpSwatchIsItsPagesBestCandidate(
            name: String, swatch: SampleSurfaceImages.Swatch, surface: TileSurface
        ) async throws {
            let model = await openGood(transport: SampleSurfaceImages.swatchTransport())
            model.swatchCoder = SwatchImageCoder()
            let read = await model.readSurfacePage(try page(name), kind: nil)
            defer { model.discardSurfaceRead() }
            #expect(read.candidates.count >= 2)
            let best = try #require(read.candidates.first)
            #expect(SampleSurfaceImages.swatchAddresses[best.url?.absoluteString ?? ""] == swatch)
            let (form, _) = try await model.proposeTile(
                from: best, reading: read.reading, page: read.page, surface: surface
            ).get()
            let tile = try form.tile().get()
            switch swatch {
            case .wallpaper:
                #expect(tile.match == .halfDrop)
                #expect(abs(tile.repeatWidth - 21 * Length.metersPerInch) < 1e-6)
                #expect(abs(tile.repeatHeight - 27 * Length.metersPerInch) < 1e-6)
            case .tile:
                #expect(tile.match == .straight)
                #expect(abs(tile.repeatWidth - 12 * Length.metersPerInch) < 1e-6)
                #expect(abs(tile.repeatHeight - 24 * Length.metersPerInch) < 1e-6)
            case .planks:
                #expect(tile.plank?.count == 6)
                #expect(abs(tile.repeatHeight - 30 * Length.metersPerInch) < 1e-6)
            }
        }

        /// `--tiled-finish` tiles the walls and the floor with the made-up swatches, each stored as an original and a
        /// unit and saved as the room's finishes (decision 1192).
        @Test func theLaunchTilesTheWallsAndTheFloor() async throws {
            let model = await openGood()
            model.swatchCoder = SwatchImageCoder()
            await model.applyLaunchTiles([
                TiledFinishLaunch(surface: .wall, swatch: .wallpaper),
                TiledFinishLaunch(surface: .floor, swatch: .planks),
            ])
            #expect(model.notice == nil)
            let surfaces = try #require(model.roomSurfaces)
            let walls = try #require(surfaces.walls?.image?.tile)
            #expect(walls.match == .halfDrop && walls.directionDegrees == nil)
            #expect(surfaces.walls?.kind == .paint)
            let floor = try #require(surfaces.floor?.image?.tile)
            #expect(floor.plank?.count == 6)
            #expect(surfaces.floor?.kind == .wood)
            // Each tile's original and unit are in the house's images.
            #expect(imagesFolderContents().count == 4)
        }

        /// No candidate downloads: the reading is kept for the sheet, which asks for a file, and a dropped swatch is
        /// proposed through the same finding.
        @Test func noCandidateLeavesTheReadingAndAsksForAFile() async throws {
            let model = await openGood(transport: StandInTransport())
            let read = await model.readSurfacePage(try page("surface-wallpaper-half-drop"), kind: nil)
            #expect(read.candidates.isEmpty)
            #expect(read.reading.product == .wallpaper)
            #expect(read.reading.match == .halfDrop)
            #expect(abs((read.reading.repeatHeight ?? 0) - 0.6858) < 1e-6)
            #expect(model.surfaceReadFolder == nil)
            let dropped = SurfaceImageSource.data(try bytes(Self.halfDrop), name: "made-up-swatch.png")
            let (form, _) = try await model.proposeTile(
                from: dropped, reading: read.reading, page: read.page, surface: .wall
            ).get()
            #expect(form.match == .halfDrop)
            #expect(form.page == "https://www.example.com/wallcoverings/fernhollow-trellis")
        }

        /// The original and one unit, the unit the size of one unit and not tiled over the original's size.
        @Test func storingATileWritesTheOriginalAndOneUnit() async throws {
            let model = await openGood(transport: try wallpaperTransport())
            let read = await model.readSurfacePage(try page("surface-wallpaper-half-drop"), kind: nil)
            defer { model.discardSurfaceRead() }
            let (form, pixels) = try await model.proposeTile(
                from: try #require(read.candidates.first), reading: read.reading, page: read.page, surface: .wall
            ).get()
            let image = try await model.storeTiledImage(form, original: pixels).get()
            #expect(imagesFolderContents() == [form.original.fileName, image.fileName].sorted())
            #expect(image.fileExtension == .png && image.quarterTurns == 0)
            #expect(image.tile == (try form.tile().get()))
            let stored = try #require(coder.decode(try Data(contentsOf: imagesFolder.appending(path: image.fileName))))
            let unit = form.unit(from: pixels)
            #expect(stored == unit)
            // A half drop's unit is two repeats across and one down, smaller than the swatch.
            #expect(stored.width == 2 * form.crop.width && stored.height == form.crop.height)
            #expect(stored.width < pixels.width || stored.height < pixels.height)
        }

        /// A second correction begun while the first is stored stands, though the first ends last (decision 1947).
        @Test func aSecondCorrectionStandsWhenTheFirstEndsLast() async throws {
            let model = await openGood(transport: try wallpaperTransport())
            model.openFinishSheet(.room, .walls)
            var blank = FinishForm(nil)
            blank.name = "Made-up paper"
            model.finishSheet?.draft.walls = blank
            let read = await model.readSurfacePage(try page("surface-wallpaper-half-drop"), kind: nil)
            defer { model.discardSurfaceRead() }
            let (proposed, pixels) = try await model.proposeTile(
                from: try #require(read.candidates.first), reading: read.reading, page: read.page, surface: .wall
            ).get()
            var (first, second) = (proposed, proposed)
            first.typed(width: "20 in", height: nil)
            second.typed(width: "22 in", height: nil)
            let ticket = try #require(model.finishSheet?.ticket(row: nil))
            let begun = [
                model.finishSheet?.beginImage(for: ticket), model.finishSheet?.beginImage(for: ticket),
            ]
            let firstWork = try #require(begun[0])
            let secondWork = try #require(begun[1])
            func enter(_ image: SurfaceImage) -> Bool {
                model.finishSheet?.draft.walls?.image = image
                return true
            }
            let kept = try await model.storeTile(second, original: pixels, as: secondWork, enter: enter).get()
            model.finishSheet?.endImage(secondWork)
            #expect(model.saveOpenFinishSheet() == nil)
            let dropped = try await model.storeTile(first, original: pixels, as: firstWork, enter: enter).get()
            model.finishSheet?.endImage(firstWork)
            #expect(dropped == nil)
            #expect(kept?.tile == (try second.tile().get()))
            #expect(model.finishSheet?.draft.walls?.image == kept)
            await model.saveOpenFinishSheet()?.value
            #expect(try house.store(forRoom: "living-rect").room().surfaces?.walls?.image == kept)
        }

        /// Remove pressed while a tile is being stored stands: the tile does not come back when the store ends
        /// (decision 1947).
        @Test(arguments: [nil, "wall-1"])
        func aRemovedImageStaysRemovedWhenAStoreEnds(row: String?) async throws {
            let model = await openGood(transport: try wallpaperTransport())
            model.openFinishSheet(.room, .walls)
            let earlier = SurfaceImage(digest: String(repeating: "1a", count: 32), fileExtension: .png)
            var form = FinishForm(nil)
            form.name = "Made-up paper"
            form.image = earlier
            model.finishSheet?.draft.walls = form
            model.finishSheet?.draft.own["wall-1"] = form
            let read = await model.readSurfacePage(try page("surface-wallpaper-half-drop"), kind: nil)
            defer { model.discardSurfaceRead() }
            let (tile, pixels) = try await model.proposeTile(
                from: try #require(read.candidates.first), reading: read.reading, page: read.page, surface: .wall
            ).get()
            let ticket = try #require(model.finishSheet?.ticket(row: row))
            let begun = model.finishSheet?.beginImage(for: ticket)
            let work = try #require(begun)
            model.finishSheet?.removeImage(for: ticket)
            let stored = try await model.storeTile(tile, original: pixels, as: work) { image in
                if let row {
                    model.finishSheet?.draft.own[row]?.image = image
                } else {
                    model.finishSheet?.draft.walls?.image = image
                }
                return true
            }.get()
            model.finishSheet?.endImage(work)
            #expect(stored == nil)
            let draft = try #require(model.finishSheet?.draft)
            // The removed row's image is gone, and the other row's stays.
            #expect(draft.walls?.image == (row == nil ? nil : earlier))
            #expect(draft.own["wall-1"]?.image == (row == nil ? earlier : nil))
            #expect(draft.walls != nil && draft.own["wall-1"] != nil)
        }

        @Test func aFormThatMakesNoTileStoresNothing() async throws {
            let model = await openGood(transport: try wallpaperTransport())
            let read = await model.readSurfacePage(try page("surface-wallpaper-half-drop"), kind: nil)
            defer { model.discardSurfaceRead() }
            var (form, pixels) = try await model.proposeTile(
                from: try #require(read.candidates.first), reading: read.reading, page: read.page, surface: .wall
            ).get()
            form.repeatWidth = nil
            #expect(await model.storeTiledImage(form, original: pixels).failure == .form(.sizeMissing))
            #expect(imagesFolderContents() == [form.original.fileName])
        }

        @Test func aMissingOriginalSaysSo() async throws {
            let model = await openGood(transport: try wallpaperTransport())
            let read = await model.readSurfacePage(try page("surface-wallpaper-half-drop"), kind: nil)
            defer { model.discardSurfaceRead() }
            let (form, pixels) = try await model.proposeTile(
                from: try #require(read.candidates.first), reading: read.reading, page: read.page, surface: .wall
            ).get()
            let tile = try form.tile().get()
            #expect(try await model.originalPixels(of: tile).get() == pixels)
            try FileManager.default.removeItem(at: imagesFolder.appending(path: tile.original.fileName))
            #expect(await model.originalPixels(of: tile).failure == .missing(fileName: tile.original.fileName))
        }

        @Test func anOriginalThatIsNotAnImageSaysSo() async throws {
            let model = await openGood(transport: try wallpaperTransport())
            let read = await model.readSurfacePage(try page("surface-wallpaper-half-drop"), kind: nil)
            defer { model.discardSurfaceRead() }
            let (form, _) = try await model.proposeTile(
                from: try #require(read.candidates.first), reading: read.reading, page: read.page, surface: .wall
            ).get()
            let tile = try form.tile().get()
            try Data("<html></html>".utf8).write(to: imagesFolder.appending(path: tile.original.fileName))
            #expect(await model.originalPixels(of: tile).failure == .notAnImage(fileName: tile.original.fileName))
        }

        /// Reading, proposing and storing a unit write no room, layout or history: only Save does.
        @Test func nothingIsSavedByReading() async throws {
            let store = try house.store(forRoom: "living-rect")
            let roomFile = store.url.appending(path: "room.json")
            let room = try Data(contentsOf: roomFile)
            let history = try store.history()
            let model = await openGood(
                page: try page("surface-wallpaper-half-drop"), transport: try wallpaperTransport())
            let read = try await model.readSurfacePage(
                "https://www.example.com/wallcoverings/fernhollow-trellis", kind: nil
            )
            .get()
            defer { model.discardSurfaceRead() }
            let (form, pixels) = try await model.proposeTile(
                from: try #require(read.candidates.first), reading: read.reading, page: read.page, surface: .wall
            ).get()
            _ = try await model.storeTiledImage(form, original: pixels).get()
            #expect(try Data(contentsOf: roomFile) == room)
            #expect(try store.history() == history)
            #expect(model.session?.canUndo == false)
            #expect(model.roomSurfaces == nil)
        }

        @Test func anAddressThatIsNotAWebPageIsRefused() async throws {
            let model = await openGood(page: try page("surface-wallpaper-half-drop"), transport: StandInTransport())
            #expect(await model.readSurfacePage("fernhollow trellis", kind: nil).failure == .notAWebAddress)
            #expect(await model.readSurfacePage("file:///tmp/page.html", kind: nil).failure == .notAWebAddress)
        }

        @Test func readingNeedsALoaderAndATransport() async throws {
            let model = await openGood()
            #expect(!model.canReadSurfacePage)
            model.paintPageLoader = SnapshotPageLoader(page: try page("surface-wallpaper-half-drop"))
            #expect(!model.canReadSurfacePage)
            model.swatchTransport = StandInTransport()
            #expect(model.canReadSurfacePage)
        }

        /// The candidates' files stay while the read is the window's own, and go when it is discarded or replaced.
        @Test func discardingOrReplacingAReadRemovesItsFolder() async throws {
            let model = await openGood(transport: try wallpaperTransport())
            let first = await model.readSurfacePage(try page("surface-wallpaper-half-drop"), kind: nil)
            let firstFile = try #require(first.candidates.first?.file)
            let firstFolder = try #require(model.surfaceReadFolder)
            #expect(exists(firstFile))
            #expect(firstFile.deletingLastPathComponent().standardizedFileURL == firstFolder.standardizedFileURL)
            let second = await model.readSurfacePage(try page("surface-wallpaper-half-drop"), kind: nil)
            #expect(!exists(firstFolder))
            let secondFolder = try #require(model.surfaceReadFolder)
            #expect(exists(try #require(second.candidates.first?.file)))
            model.discardSurfaceRead()
            #expect(!exists(secondFolder))
            #expect(model.surfaceReadFolder == nil)
        }

        /// Every download fails: the read gives no candidate and leaves no folder.
        @Test func aFailedReadRemovesItsFolder() async throws {
            let transport = FolderRecordingTransport(
                inner: StandInTransport([Self.wallpaperSwatch: .failure(.status(404))]), blocks: false)
            let model = await openGood(transport: transport)
            let read = await model.readSurfacePage(try page("surface-wallpaper-half-drop"), kind: nil)
            #expect(read.candidates.isEmpty)
            let folders = transport.folders
            #expect(!folders.isEmpty)
            #expect(folders.allSatisfy { !exists($0) })
            #expect(model.surfaceReadFolder == nil)
        }

        /// A read cancelled while downloading gives no candidate and leaves no folder.
        @Test func aCancelledReadRemovesItsFolder() async throws {
            let transport = FolderRecordingTransport(inner: try wallpaperTransport(), blocks: true)
            let model = await openGood(transport: transport)
            let page = try page("surface-wallpaper-half-drop")
            var started = transport.started.makeAsyncIterator()
            let reading = Task { await model.readSurfacePage(page, kind: nil) }
            _ = await started.next()
            reading.cancel()
            let read = await reading.value
            #expect(read.candidates.isEmpty)
            let folders = transport.folders
            #expect(!folders.isEmpty)
            #expect(folders.allSatisfy { !exists($0) })
            #expect(model.surfaceReadFolder == nil)
        }

        /// A read the window discarded while it was downloading removes its folder when it ends.
        @Test func aReadDiscardedWhileDownloadingRemovesItsFolder() async throws {
            let transport = FolderRecordingTransport(inner: try wallpaperTransport(), blocks: true)
            let model = await openGood(transport: transport)
            let page = try page("surface-wallpaper-half-drop")
            var started = transport.started.makeAsyncIterator()
            let reading = Task { await model.readSurfacePage(page, kind: nil) }
            _ = await started.next()
            model.discardSurfaceRead()
            transport.release()
            let read = await reading.value
            #expect(read.candidates.isEmpty)
            #expect(transport.folders.allSatisfy { !exists($0) })
            #expect(model.surfaceReadFolder == nil)
        }

        // MARK: The finish sheet's reads (decision 1190)

        /// A candidate from an earlier read, whose files went with it, is never proposed: nothing is stored.
        @Test func aCandidateFromAnEarlierReadIsRefused() async throws {
            let model = await openGood(transport: try wallpaperTransport())
            let first = await model.readSurfacePage(try page("surface-wallpaper-half-drop"), kind: nil)
            let stale = try #require(first.candidates.first)
            let second = await model.readSurfacePage(try page("surface-wallpaper-half-drop"), kind: nil)
            defer { model.discardSurfaceRead() }
            let refused = await model.proposeTile(
                from: stale, reading: first.reading, page: first.page, surface: .wall)
            let expected = SurfaceImageError.unreadable(
                name: "fernhollow-trellis-swatch.jpg", reason: StudioModel.staleRead)
            #expect(refused.failure == expected)
            #expect(imagesFolderContents().isEmpty)
            _ = try await model.proposeTile(
                from: try #require(second.candidates.first), reading: second.reading, page: second.page, surface: .wall
            ).get()
            #expect(imagesFolderContents().count == 1)
        }

        /// A new read empties the sheet's candidates as it starts, and an earlier read ending later is not taken.
        @Test func aNewReadReplacesTheCandidatesAtOnce() async throws {
            let model = await openGood(transport: try wallpaperTransport())
            let read = await model.readSurfacePage(try page("surface-wallpaper-half-drop"), kind: nil)
            defer { model.discardSurfaceRead() }
            var reads = TileReads()
            let first = reads.begin()
            #expect(reads.isReading && reads.read == nil)
            let tookFirst = reads.finish(read, id: first)
            #expect(tookFirst)
            #expect(reads.read == read && !reads.isReading)
            #expect(reads.holds(try #require(read.candidates.first)))
            let second = reads.begin()
            #expect(reads.read == nil && reads.isReading)
            #expect(!reads.holds(try #require(read.candidates.first)))
            let tookLate = reads.finish(read, id: first)
            #expect(!tookLate)
            #expect(reads.read == nil)
            let tookSecond = reads.finish(read, id: second)
            #expect(tookSecond)
            reads.discard()
            #expect(reads.read == nil && !reads.isReading)
            let tookAfterDiscard = reads.finish(read, id: second)
            #expect(!tookAfterDiscard)
        }

        /// Closing the finish sheet, by Save, Cancel, Escape or the window going, removes the read's files.
        @Test func closingTheSheetDiscardsTheRead() async throws {
            let model = await openGood(transport: try wallpaperTransport())
            model.openFinishSheet(.room, .floor)
            _ = await model.readSurfacePage(try page("surface-wallpaper-half-drop"), kind: nil)
            let folder = try #require(model.surfaceReadFolder)
            model.closeFinishSheet()
            // The folder is removed off the main actor: the read is forgotten at once, the files soon after.
            #expect(model.surfaceReadFolder == nil)
            for _ in 0..<500 where exists(folder) { try await Task.sleep(for: .milliseconds(10)) }
            #expect(!exists(folder))
            model.openFinishSheet(.room, .walls)
            _ = await model.readSurfacePage(try page("surface-wallpaper-half-drop"), kind: nil)
            let again = try #require(model.surfaceReadFolder)
            model.tearDownForSwitch()
            #expect(!exists(again) && model.surfaceReadFolder == nil)
        }

        /// A half drop's unit is two repeats across: one over `TileForm.maximumUnitSide` is stored scaled to it, its
        /// shape and the tile's real size kept.
        @Test func aLargeUnitIsStoredAtTheCap() async throws {
            let model = await openGood()
            let (width, height) = (2_100, 12)
            var rgba = [UInt8](repeating: 0, count: width * height * 4)
            for index in 0..<(width * height) {
                (rgba[index * 4], rgba[index * 4 + 1], rgba[index * 4 + 2], rgba[index * 4 + 3]) =
                    (UInt8(index % width % 256), 90, 160, 255)
            }
            let pixels = SwatchImage(width: width, height: height, rgba: rgba)
            let original = SurfaceTile.Original(
                digest: String(repeating: "9f", count: 32), fileExtension: .png, pixelWidth: width, pixelHeight: height)
            let form = TileForm(
                original: original, crop: SurfaceTile.PixelRect(x: 0, y: 0, width: width, height: height),
                match: .halfDrop, repeatWidth: LengthEntry(0.5), repeatHeight: LengthEntry(0.5), widthSource: .owner,
                heightSource: .owner, page: nil, plank: nil, surface: .wall, directionDegrees: nil, notes: [])
            let image = try await model.storeTiledImage(form, original: pixels).get()
            let stored = try #require(coder.decode(try Data(contentsOf: imagesFolder.appending(path: image.fileName))))
            #expect(stored.width == TileForm.maximumUnitSide)
            #expect(stored.height == 12)
            #expect(image.tile?.width == 1.0 && image.tile?.height == 0.5)
            #expect(stored == form.storedUnit(from: pixels))
        }
    }

    /// A preparer that stores the bytes it is given as they are, as a PNG: what is stored is what was chosen.
    private struct PassThroughPreparer: SurfaceImagePreparing {
        func prepare(_ source: SurfaceImageSource) throws(SurfaceImageError) -> PreparedSurfaceImage {
            let data: Data
            switch source {
            case .data(let bytes, _): data = bytes
            case .file(let url):
                do {
                    data = try Data(contentsOf: url)
                } catch {
                    throw .unreadable(name: source.displayName, reason: "it does not exist")
                }
            }
            return PreparedSurfaceImage(bytes: data, fileExtension: .png, pixelWidth: 0, pixelHeight: 0)
        }
    }

    /// A stand-in network that records the folder each download is written to and, when `blocks`, holds every
    /// download until it is cancelled or released, saying when the first one started.
    private final class FolderRecordingTransport: HTTPTransport {
        private let inner: StandInTransport
        private let blocks: Bool
        private let recorded = Mutex<[URL]>([])
        private let released = Mutex(false)
        let started: AsyncStream<Void>
        private let startedContinuation: AsyncStream<Void>.Continuation

        init(inner: StandInTransport, blocks: Bool) {
            self.inner = inner
            self.blocks = blocks
            (started, startedContinuation) = AsyncStream.makeStream(of: Void.self)
        }

        var folders: [URL] { recorded.withLock { $0 } }

        func release() { released.withLock { $0 = true } }

        func data(for request: HTTPRequest) async throws(TransportError) -> HTTPResponse {
            try await inner.data(for: request)
        }

        func download(
            _ url: URL, to file: URL, maximumBytes: Int64, progress: @escaping @Sendable (Double) -> Void
        ) async throws(TransportError) {
            recorded.withLock { $0.append(file.deletingLastPathComponent()) }
            if blocks {
                startedContinuation.yield()
                while !released.withLock({ $0 }) {
                    do {
                        try await Task.sleep(for: .milliseconds(5))
                    } catch {
                        throw .canceled
                    }
                }
            }
            try await inner.download(url, to: file, maximumBytes: maximumBytes, progress: progress)
        }
    }

    extension Result {
        /// The failure, or `nil` on success.
        fileprivate var failure: Failure? {
            if case .failure(let error) = self { return error }
            return nil
        }
    }
#endif
