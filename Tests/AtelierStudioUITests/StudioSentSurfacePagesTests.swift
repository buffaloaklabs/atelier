#if os(macOS)
    import AtelierCore
    import Foundation
    import Synchronization
    import Testing

    @testable import AtelierStudio
    @testable import AtelierStudioUI

    /// A page sent from Safari used as a floor or wall image (decision 1191): the made-up surface pages wrapped as
    /// queued pages in a temporary inbox, read from their files, their swatch candidates through `StandInTransport`,
    /// decoded by `StandInSwatchImageCoder`. No test reaches the network, a real page, Safari or the live app group.
    @MainActor
    final class StudioSentSurfacePagesTests {
        private let house: House
        private let directory: URL
        private let coder = StandInSwatchImageCoder()
        /// Set to make every queue file read fail from then on, as a file gone bad after it was listed.
        private let failReads = ReadSwitch()

        static let wallpaper = UUID(uuidString: "44444444-4444-4444-8444-444444444444")!
        static let plank = UUID(uuidString: "55555555-5555-4555-8555-555555555555")!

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
        private static let plankSwatch = "https://images.example.com/flooring/harbor-oak-swatch.jpg"
        private static let plankRoom = "https://images.example.com/flooring/harbor-oak-room.jpg"
        private static let wallpaperPage = "https://www.example.com/wallcoverings/fernhollow-trellis"

        init() throws {
            house = try smallFixtureHouse()
            directory = try temporaryDirectory()
        }

        deinit {
            try? FileManager.default.removeItem(at: directory)
        }

        /// One of the made-up surface pages in `Fixtures/listings/pages/`.
        private func page(_ name: String) throws -> ProductPage {
            let url = fixtureCatalog.root.appending(path: "listings/pages/\(name).page.json")
            return try JSONDecoder().decode(ProductPage.self, from: Data(contentsOf: url))
        }

        private func bytes(_ image: SwatchImage) throws -> Data { try #require(coder.png(image)) }

        /// Every candidate of both pages.
        private func bothTransport() throws -> StandInTransport {
            let flat = try bytes(Self.flat)
            return StandInTransport([
                Self.wallpaperSwatch: .body(try bytes(Self.halfDrop)), Self.wallpaperRoll: .body(flat),
                Self.wallpaperRoom: .body(flat), Self.plankSwatch: .body(try bytes(Self.planks)),
                Self.plankRoom: .body(flat),
            ])
        }

        /// The window on `living-rect/good` with the wallpaper and the plank floor sent from Safari and collected, its
        /// swatches through `transport` and a page loader that records every load, its images stored as they are
        /// given. No listing services: a sent page needs none.
        private func model(
            transport: (any HTTPTransport)?, loader: CountingPageLoader = CountingPageLoader()
        ) async throws -> (StudioModel, ListingQueue) {
            let model = StudioModel(house: house, playbook: nil)
            model.selectRoom("living-rect")
            await model.waitForVariants()
            model.paintPageLoader = loader
            model.swatchTransport = transport
            model.swatchCoder = coder
            model.surfaceImagePreparer = SentPagePassThroughPreparer()
            let inbox = directory.appending(path: "inbox")
            try FileManager.default.createDirectory(at: inbox, withIntermediateDirectories: true)
            let sent: [(UUID, String, TimeInterval)] = [
                (Self.wallpaper, "surface-wallpaper-half-drop", 0), (Self.plank, "surface-plank-floor", 60),
            ]
            for (id, name, offset) in sent {
                let queued = QueuedProductPage(
                    id: id, sentAt: Date(timeIntervalSince1970: 1_797_000_000 + offset), page: try page(name))
                try ListingQueue.write(try ListingQueue.encode(queued), to: inbox.appending(path: queued.fileName))
            }
            let queue = ListingQueue(
                inbox: inbox, queue: ListingQueue.queueURL(catalog: directory.appending(path: "data-catalog")))
            let failReads = failReads
            model.startWaitingListings(
                store: WaitingListingStore(
                    queue: queue,
                    read: { file in
                        if failReads.fails {
                            return .failure(ListingQueue.Unreadable(reason: "it was made unreadable by the test"))
                        }
                        return ListingQueue.read(file)
                    }))
            await model.waitForWaitingListings()
            #expect(Set(model.waitingListings.map(\.id)) == [Self.wallpaper, Self.plank])
            return (model, queue)
        }

        private var catalogFile: URL { house.url.appending(path: "pieces/catalog.json") }

        private func catalogBytes() -> Data? { try? Data(contentsOf: catalogFile) }

        @Test func aSentPageIsReadFromItsFileWithNoPageLoad() async throws {
            let transport = try bothTransport()
            let loader = CountingPageLoader()
            let (model, _) = try await model(transport: transport, loader: loader)
            #expect(model.listingServices == nil)
            #expect(model.sentSurfacePages.map(\.id) == [Self.plank, Self.wallpaper])
            let read = try await model.readSentSurfacePage(Self.wallpaper, kind: nil).get()
            defer { model.discardSurfaceRead() }
            #expect(loader.count == 0)
            let requested = Set(transport.requests.map(\.url.absoluteString))
            let candidates = SwatchCandidates.collect(try page("surface-wallpaper-half-drop"))
            #expect(requested == Set(candidates.map(\.absoluteString)))
            #expect(requested == [Self.wallpaperSwatch, Self.wallpaperRoll, Self.wallpaperRoom])
            #expect(read.reading.product == .wallpaper)
            #expect(read.page == Self.wallpaperPage)
            #expect(read.candidates.first?.url?.absoluteString == Self.wallpaperSwatch)
            // Reading it neither removes it nor imports it.
            #expect(model.waitingListings.contains { $0.id == Self.wallpaper })
            #expect(model.listingRows.isEmpty)
        }

        @Test func usingAPlankPageOpensTheFloor() async throws {
            let transport = try bothTransport()
            let (model, _) = try await model(transport: transport)
            #expect(model.canUseSentPageAsSurface(Self.plank))
            await model.useSentPageAsSurface(Self.plank)
            let sheet = try #require(model.finishSheet)
            #expect(sheet.target == .room && sheet.surface == .floor)
            #expect(sheet.sentPageID == Self.plank)
            #expect(sheet.sentPageProduct == .plank)
            #expect(sheet.start == model.roomSurfaces)
            // Opening reads the page's words alone: no swatch is downloaded until the sheet reads it.
            #expect(transport.requests.isEmpty)
            #expect(FinishSheetState.formKind(for: .plank, current: .paint) == .wood)
            #expect(FinishSheetState.formKind(for: .tile, current: .wood) == .tile)
            // The sheet's tile area takes the page once.
            #expect(model.takeSentPageID() == Self.plank)
            #expect(model.takeSentPageID() == nil)
            // Another sheet up: the row's action is off.
            #expect(!model.canUseSentPageAsSurface(Self.wallpaper))
            model.closeFinishSheet()
        }

        @Test func usingAWallpaperPageOpensTheWalls() async throws {
            let (model, _) = try await model(transport: try bothTransport())
            await model.useSentPageAsSurface(Self.wallpaper)
            let sheet = try #require(model.finishSheet)
            #expect(sheet.target == .room && sheet.surface == .walls)
            #expect(sheet.selectedWallID == nil)
            #expect(sheet.sentPageID == Self.wallpaper)
            #expect(sheet.sentPageProduct == .wallpaper)
            // A wallpaper keeps the walls' kind, unless that kind would read the page as planks or tiles.
            #expect(FinishSheetState.formKind(for: .wallpaper, current: .paint) == .paint)
            #expect(FinishSheetState.formKind(for: .wallpaper, current: .wood) == .other)
            #expect(FinishSheetState.formKind(for: .unknown, current: .wood) == .wood)
            model.closeFinishSheet()
        }

        /// The sheet's tile area's steps, as `TileArea` takes them: the page taken, read, the best candidate proposed
        /// and stored, and the tile noted as the sent page's.
        private func proposeFromSentPage(
            _ model: StudioModel, surface: TileSurface
        ) async throws -> SurfaceImage {
            let id = try #require(model.takeSentPageID())
            let kind: SurfaceKind? = surface == .floor ? .wood : nil
            let read = try await model.readSentSurfacePage(id, kind: kind).get()
            let (form, pixels) = try await model.proposeTile(
                from: try #require(read.candidates.first), reading: read.reading, page: read.page, surface: surface
            ).get()
            let image = try await model.storeTiledImage(form, original: pixels).get()
            model.noteSentPageTile(id, image: image)
            #expect(model.finishSheet?.consumedSentPages == [id])
            return image
        }

        @Test func savingRemovesTheSentPageAndImportsNoPiece() async throws {
            let (model, queue) = try await model(transport: try bothTransport())
            let catalog = catalogBytes()
            let pieces = model.pieces
            await model.useSentPageAsSurface(Self.plank)
            let image = try await proposeFromSentPage(model, surface: .floor)
            var floor = FinishForm(nil)
            floor.kind = .wood
            floor.image = image
            let task = model.saveFinishSheet(RoomSurfaces(floor: try floor.finish().get()))
            // The sheet stays up while the write runs, and closes once it has succeeded (decision 1848).
            #expect(model.finishSheet?.isSaving == true)
            #expect(model.waitingListings.contains { $0.id == Self.plank })
            await task?.value
            #expect(model.finishSheet == nil)
            await model.waitForWaitingListings()
            #expect(model.roomSurfaces?.floor?.image == image)
            #expect(!model.waitingListings.contains { $0.id == Self.plank })
            #expect(model.waitingListings.contains { $0.id == Self.wallpaper })
            #expect(
                !FileManager.default.fileExists(
                    atPath: queue.queue.appending(path: QueuedProductPage.fileName(for: Self.plank)).path))
            // No piece: the catalog and the imports are as they were.
            #expect(model.pieces == pieces)
            #expect(catalogBytes() == catalog)
            #expect(model.listingRows.isEmpty)
        }

        @Test func savingWithoutItsTileLeavesItWaiting() async throws {
            let (model, _) = try await model(transport: try bothTransport())
            await model.useSentPageAsSurface(Self.wallpaper)
            _ = try await proposeFromSentPage(model, surface: .wall)
            // The tiled image removed before Save: the walls saved hold no tile from the page.
            var walls = FinishForm(nil)
            walls.name = "Plain"
            await model.saveFinishSheet(RoomSurfaces(walls: try walls.finish().get()))?.value
            await model.waitForWaitingListings()
            #expect(model.roomSurfaces?.walls?.name == "Plain")
            #expect(model.waitingListings.contains { $0.id == Self.wallpaper })
        }

        /// The finishes already held a tile from the same page, saved earlier; this sheet's new tile is cleared before
        /// Save, so the page is not used by this Save and stays waiting.
        @Test func anEarlierTileFromTheSamePageLeavesItWaiting() async throws {
            let (model, _) = try await model(transport: try bothTransport())
            await model.useSentPageAsSurface(Self.wallpaper)
            let fresh = try await proposeFromSentPage(model, surface: .wall)
            model.closeFinishSheet()
            // An earlier tile of the same page, its size typed otherwise, already on the walls.
            var earlier = fresh
            earlier.tile?.repeatWidth = 0.5
            earlier.tile?.width = 1.0
            #expect(earlier != fresh && earlier.tile?.page == fresh.tile?.page)
            var walls = FinishForm(nil)
            walls.image = earlier
            await model.setRoomSurfaces(RoomSurfaces(walls: try walls.finish().get()), replacing: model.roomSurfaces)
            #expect(model.roomSurfaces?.walls?.image == earlier)
            // This sheet proposes a tile from the page again, then it is cleared: Save keeps the earlier one.
            await model.useSentPageAsSurface(Self.wallpaper)
            let again = try await proposeFromSentPage(model, surface: .wall)
            #expect(again == fresh)
            let start = try #require(model.finishSheet?.start)
            await model.saveFinishSheet(start)?.value
            await model.waitForWaitingListings()
            #expect(model.roomSurfaces?.walls?.image == earlier)
            #expect(model.waitingListings.contains { $0.id == Self.wallpaper })
        }

        @Test func aSaveInAnotherRoomLeavesItWaiting() async throws {
            let (model, _) = try await model(transport: try bothTransport())
            await model.useSentPageAsSurface(Self.plank)
            let image = try await proposeFromSentPage(model, surface: .floor)
            var floor = FinishForm(nil)
            floor.kind = .wood
            floor.image = image
            // The tiles noted in the sheet, held by finishes, still name only those pages.
            let tiles = try #require(model.finishSheet?.sentPageTiles)
            let held = RoomSurfaces(floor: try floor.finish().get())
            #expect(StudioModel.sentPages(tiles, heldBy: held) == [Self.plank])
            #expect(StudioModel.sentPages(tiles, heldBy: model.roomSurfaces).isEmpty)
            // Another room selected while the write runs: its finishes are not the ones written.
            let task = model.saveFinishSheet(held)
            model.selectRoom("bedroom-rect")
            await task?.value
            await model.waitForWaitingListings()
            #expect(model.waitingListings.contains { $0.id == Self.plank })
        }

        @Test func theSheetOpensWithAFormOfThePagesKind() throws {
            let wood = SurfaceFinish(kind: .wood, color: nil, lrv: nil, name: "Old oak", source: .lab)
            let start = RoomSurfaces(walls: wood)
            var floorState = FinishSheetState(target: .room, surface: .floor, start: start)
            // Not opened from a sent page: the forms are the finishes as they are.
            var forms = floorState.initialDraft
            #expect(forms.floor == nil)
            #expect(forms.walls?.kind == .wood)
            // A plank page on a room with no floor: an empty floor form of wood, the walls left alone.
            floorState.sentPageID = Self.plank
            floorState.sentPageProduct = .plank
            forms = floorState.initialDraft
            #expect(forms.floor?.kind == .wood)
            #expect(forms.floor?.image == nil)
            #expect(forms.walls?.kind == .wood)
            // A wallpaper on wood walls: the walls' form, its name kept, becomes other; no floor form is made.
            var wallsState = FinishSheetState(target: .room, surface: .walls, start: start)
            wallsState.sentPageID = Self.wallpaper
            wallsState.sentPageProduct = .wallpaper
            forms = wallsState.initialDraft
            #expect(forms.walls?.kind == .other)
            #expect(forms.walls?.name == "Old oak")
            #expect(forms.floor == nil)
            // A tile page on a room with no finishes at all.
            var tileState = FinishSheetState(target: .layout, surface: .floor, start: nil)
            tileState.sentPageID = Self.plank
            tileState.sentPageProduct = .tile
            forms = tileState.initialDraft
            #expect(forms.floor?.kind == .tile)
            #expect(forms.walls == nil)
        }

        @Test func cancelingLeavesItWaiting() async throws {
            let (model, queue) = try await model(transport: try bothTransport())
            let surfaces = model.roomSurfaces
            await model.useSentPageAsSurface(Self.plank)
            _ = try await proposeFromSentPage(model, surface: .floor)
            model.closeFinishSheet()
            await model.waitForWaitingListings()
            #expect(model.finishSheet == nil)
            #expect(model.roomSurfaces == surfaces)
            #expect(model.waitingListings.contains { $0.id == Self.plank })
            #expect(
                FileManager.default.fileExists(
                    atPath: queue.queue.appending(path: QueuedProductPage.fileName(for: Self.plank)).path))
        }

        @Test func aFailedReadLeavesItWaiting() async throws {
            let (model, queue) = try await model(transport: try bothTransport())
            failReads.fail()
            await model.useSentPageAsSurface(Self.plank)
            #expect(model.finishSheet == nil)
            let notice = try #require(model.notice?.message)
            #expect(notice.contains("could not be read"))
            #expect(notice.contains("it was made unreadable by the test"))
            guard case .failure = await model.readSentSurfacePage(Self.plank, kind: .wood) else {
                Issue.record("expected the read to fail")
                return
            }
            #expect(model.surfaceReadFolder == nil)
            await model.waitForWaitingListings()
            #expect(model.waitingListings.contains { $0.id == Self.plank })
            #expect(
                FileManager.default.fileExists(
                    atPath: queue.queue.appending(path: QueuedProductPage.fileName(for: Self.plank)).path))
        }

        /// No swatch downloads: the page's size is kept, the sheet asks for a file, and a dropped swatch is proposed
        /// with the page's size and counted as the sent page's.
        @Test func noCandidateKeepsTheSizeAndAsksForTheFile() async throws {
            let (model, _) = try await model(transport: StandInTransport())
            await model.useSentPageAsSurface(Self.wallpaper)
            let id = try #require(model.takeSentPageID())
            let read = try await model.readSentSurfacePage(id, kind: nil).get()
            #expect(read.candidates.isEmpty)
            #expect(read.reading.match == .halfDrop)
            #expect(abs((read.reading.repeatHeight ?? 0) - 0.6858) < 1e-6)
            #expect(model.surfaceReadFolder == nil)
            let dropped = SurfaceImageSource.data(try bytes(Self.halfDrop), name: "made-up-swatch.png")
            let (form, pixels) = try await model.proposeTile(
                from: dropped, reading: read.reading, page: read.page, surface: .wall
            ).get()
            #expect(form.widthSource == .page && form.heightSource == .page)
            #expect(abs((form.repeatHeight?.value ?? 0) - 0.6858) < 1e-6)
            #expect(form.page == Self.wallpaperPage)
            let image = try await model.storeTiledImage(form, original: pixels).get()
            model.noteSentPageTile(id, image: image)
            var walls = FinishForm(nil)
            walls.image = image
            await model.saveFinishSheet(RoomSurfaces(walls: try walls.finish().get()))?.value
            await model.waitForWaitingListings()
            #expect(!model.waitingListings.contains { $0.id == Self.wallpaper })
        }
    }

    /// Whether the queue's reads fail, set by a test.
    final class ReadSwitch: Sendable {
        private let failing = Mutex(false)
        var fails: Bool { failing.withLock { $0 } }
        func fail() { failing.withLock { $0 = true } }
    }

    /// A page loader that records every load and loads nothing: a sent page is never loaded.
    final class CountingPageLoader: ProductPageLoading, Sendable {
        private let loads = Mutex(0)
        var count: Int { loads.withLock { $0 } }

        func load(_ url: URL, progress: @escaping @Sendable (PageLoadProgress) -> Void) async throws(PageLoadError)
            -> ProductPage
        {
            loads.withLock { $0 += 1 }
            throw .canceled
        }
    }

    /// A preparer that stores the bytes it is given as they are, as a PNG: what is stored is what was chosen.
    private struct SentPagePassThroughPreparer: SurfaceImagePreparing {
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
#endif
