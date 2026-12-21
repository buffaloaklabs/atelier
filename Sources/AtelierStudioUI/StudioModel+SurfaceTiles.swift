#if os(macOS)
    import AtelierCore
    import AtelierStudio
    import Foundation

    /// What reading a surface page gives the finish sheet (decision 1189): the page's reading, its swatch candidates
    /// best first, and the page's address. No candidate means the sheet asks for a dropped file.
    struct SurfaceTileRead: Sendable, Equatable {
        var reading: SurfacePageReading
        var candidates: [SwatchCandidate]
        var page: String
    }

    /// A launch's read of a surface page into the finish sheet's tile area (decision 1192): whether the correction
    /// view opens over its proposal, and whether the tile area has finished it.
    struct LaunchTileRead: Sendable, Equatable {
        var opensCorrection: Bool
        var isDone = false
    }

    /// Why a tile's unit could not be stored.
    enum TiledImageError: Error, Equatable, CustomStringConvertible {
        case form(TileFormError)
        case image(SurfaceImageError)
        case encode

        var description: String {
            switch self {
            case .form(let error): error.description
            case .image(let error): error.description
            case .encode: "The tile couldn't be drawn as an image."
            }
        }
    }

    /// A wallpaper's, tile's or plank floor's page read into a proposed tile (decision 1189; the tiled-surfaces spec's
    /// "Finding the tiling"): the page through the page loader only when the owner starts it, its swatch candidates
    /// through the transport, the chosen swatch stored as the tile's original and its unit as a second image, both in
    /// the house's `images/`. Decoding, finding and storing run off the main actor. Nothing here writes a room, a
    /// layout or a history line: the finish sheet's Save does.
    extension StudioModel {
        /// Whether the finish sheet offers to read a surface's page: only with a page loader and a transport.
        var canReadSurfacePage: Bool {
            (paintPageLoader ?? listingServices?.pageLoader) != nil
                && (swatchTransport ?? listingServices?.transport) != nil
        }

        /// Loads the page at `address` (only that page) and reads it with `readSurfacePage(_:kind:)`.
        func readSurfacePage(_ address: String, kind: SurfaceKind?) async -> Result<SurfaceTileRead, SurfacePageError> {
            let trimmed = address.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let url = URL(string: trimmed), url.scheme == "https" || url.scheme == "http", url.host() != nil
            else { return .failure(.notAWebAddress) }
            guard let loader = paintPageLoader ?? listingServices?.pageLoader else { return .failure(.load(.canceled)) }
            let page: ProductPage
            do throws(PageLoadError) {
                page = try await loader.load(url) { _ in }
            } catch {
                return .failure(.load(error))
            }
            return .success(await readSurfacePage(page, kind: kind))
        }

        /// Reads a loaded page's size and match and downloads its swatch candidates into a new folder under the
        /// temporary directory, the only requests made. The read replaces any earlier one, whose folder goes. Its
        /// folder stays while the read is the window's own, so the owner may choose among the candidates, and goes
        /// with `discardSurfaceRead()`; a read that is cancelled, finds no candidate, or was discarded or replaced
        /// while it downloaded removes its folder at once and gives no candidates.
        func readSurfacePage(_ page: ProductPage, kind: SurfaceKind?) async -> SurfaceTileRead {
            discardSurfaceRead()
            let folder = FileManager.default.temporaryDirectory.appending(
                path: "drawing-room-swatches-\(UUID().uuidString)", directoryHint: .isDirectory)
            surfaceReadFolder = folder
            let transport = swatchTransport ?? listingServices?.transport
            let coder = swatchCoder
            let work = Task.detached(priority: .userInitiated) { () -> (SurfacePageReading, [SwatchCandidate]) in
                let reading = SurfacePageReader.read(page, kind: kind)
                guard let transport else { return (reading, []) }
                let reader = SurfaceTileReader(transport: transport, coder: coder, workFolder: folder)
                return (reading, await reader.candidates(for: page, reading: reading))
            }
            let (reading, found) = await withTaskCancellationHandler {
                await work.value
            } onCancel: {
                work.cancel()
            }
            let address = reading.page ?? page.finalURL
            guard !Task.isCancelled, surfaceReadFolder == folder, !found.isEmpty else {
                if surfaceReadFolder == folder { surfaceReadFolder = nil }
                await Self.removeSurfaceReadFolder(folder)
                return SurfaceTileRead(reading: reading, candidates: [], page: address)
            }
            return SurfaceTileRead(reading: reading, candidates: found, page: address)
        }

        /// Removes the current read's candidates: the finish sheet calls it when it closes or reads another page.
        /// The folder goes at once, on the calling actor; `closeFinishSheet()` uses `discardSurfaceReadInBackground()`
        /// instead, and quitting this.
        func discardSurfaceRead() {
            guard let folder = surfaceReadFolder else { return }
            surfaceReadFolder = nil
            try? FileManager.default.removeItem(at: folder)
        }

        /// Forgets the current read at once and removes its folder off the main actor; the task is returned so a
        /// caller or a test can wait for it.
        @discardableResult
        func discardSurfaceReadInBackground() -> Task<Void, Never>? {
            guard let folder = surfaceReadFolder else { return nil }
            surfaceReadFolder = nil
            return Task { await Self.removeSurfaceReadFolder(folder) }
        }

        nonisolated private static func removeSurfaceReadFolder(_ folder: URL) async {
            await Task.detached(priority: .userInitiated) {
                try? FileManager.default.removeItem(at: folder)
            }.value
        }

        /// Stores the candidate's downloaded file as the tile's original (through the preparer and the library),
        /// decodes the stored file, and proposes a form on those pixels; the candidate's image, only a preview then,
        /// is not read. A candidate with no file, bytes that were handed to `analyze`, holds its full decoded image
        /// (`SwatchCandidate.holdsPreview` is false) and stores it encoded as PNG off the main actor. A candidate whose file is not in
        /// the window's current read is refused with `staleRead` and nothing is stored: an earlier read's files went
        /// with it (decision 1190).
        func proposeTile(
            from candidate: SwatchCandidate, reading: SurfacePageReading, page: String?, surface: TileSurface
        ) async -> Result<(TileForm, SwatchImage), SurfaceImageError> {
            let name = candidate.url?.lastPathComponent ?? "The swatch"
            let source: SurfaceImageSource
            if let file = candidate.file {
                guard let folder = surfaceReadFolder,
                    file.deletingLastPathComponent().standardizedFileURL == folder.standardizedFileURL
                else { return .failure(.unreadable(name: name, reason: Self.staleRead)) }
                source = .file(file)
            } else {
                // No file means no preview: the image is the full decoded swatch (decision 1189).
                let coder = swatchCoder
                let image = candidate.image
                let bytes = await Task.detached(priority: .userInitiated) { coder.png(image) }.value
                guard let bytes else { return .failure(.notAnImage(name: name)) }
                source = .data(bytes, name: name)
            }
            return await proposeTile(from: source, reading: reading, page: page, surface: surface)
        }

        /// Why a candidate from an earlier read is not proposed.
        static let staleRead = "a newer read of the page replaced it"

        /// A dropped or pasted swatch, through the same finding: stored as the original, decoded from the stored file
        /// and proposed. With no reading, the swatch is read for its repeat; the page's address is the reading's, else
        /// `page`.
        func proposeTile(
            from source: SurfaceImageSource, reading: SurfacePageReading?, page: String?, surface: TileSurface
        ) async -> Result<(TileForm, SwatchImage), SurfaceImageError> {
            guard let room = session?.room.room else {
                return .failure(.unreadable(name: source.displayName, reason: "no room is open"))
            }
            var reading = reading ?? SurfacePageReading(product: .unknown)
            if reading.page == nil { reading.page = page }
            let preparer = surfaceImagePreparer
            let library = surfaceImageLibrary
            let coder = swatchCoder
            let proposal = reading
            return await Task.detached(priority: .userInitiated) {
                () -> Result<(TileForm, SwatchImage), SurfaceImageError> in
                do throws(SurfaceImageError) {
                    let stored = try library.store(try preparer.prepare(source))
                    guard case .success(let pixels) = Self.decodedImage(stored, in: library, coder: coder) else {
                        throw .notAnImage(name: source.displayName)
                    }
                    let original = SurfaceTile.Original(
                        digest: stored.digest, fileExtension: stored.fileExtension, pixelWidth: pixels.width,
                        pixelHeight: pixels.height)
                    let form = TileForm.proposed(
                        original: original, pixels: pixels, reading: proposal, surface: surface, room: room)
                    return .success((form, pixels))
                } catch {
                    return .failure(error)
                }
            }.value
        }

        /// Builds the form's straight unit from `original`, the stored original's pixels, scales it to at most
        /// `TileForm.maximumUnitSide` on its long side (`storedUnit(from:)`; decision 1190), encodes it as PNG and
        /// stores it, and names it with the form's tile, whose real size the scaling leaves alone. The unit is one
        /// unit, never tiled over the surface.
        func storeTiledImage(_ form: TileForm, original: SwatchImage) async -> Result<SurfaceImage, TiledImageError> {
            let tile: SurfaceTile
            switch form.tile() {
            case .success(let made): tile = made
            case .failure(let error): return .failure(.form(error))
            }
            guard original.width == form.original.pixelWidth, original.height == form.original.pixelHeight else {
                return .failure(.form(.cropOutside))
            }
            let library = surfaceImageLibrary
            let coder = swatchCoder
            return await Task.detached(priority: .userInitiated) { () -> Result<SurfaceImage, TiledImageError> in
                let unit = form.storedUnit(from: original)
                guard unit.width > 0, unit.height > 0, let png = coder.png(unit) else { return .failure(.encode) }
                do throws(SurfaceImageError) {
                    let stored = try library.store(
                        PreparedSurfaceImage(
                            bytes: png, fileExtension: .png, pixelWidth: unit.width, pixelHeight: unit.height))
                    return .success(
                        SurfaceImage(digest: stored.digest, fileExtension: .png, quarterTurns: 0, tile: tile))
                } catch {
                    return .failure(.image(error))
                }
            }.value
        }

        /// The stored original's pixels, for marking the repeat again; `.missing` when it is not on this Mac yet.
        func originalPixels(of tile: SurfaceTile) async -> Result<SwatchImage, SurfaceImageProblem> {
            let library = surfaceImageLibrary
            let coder = swatchCoder
            let image = SurfaceImage(digest: tile.original.digest, fileExtension: tile.original.fileExtension)
            return await Task.detached(priority: .userInitiated) {
                Self.decodedImage(image, in: library, coder: coder)
            }.value
        }

        /// A stored image's pixels: its file checked by the library, read up to the largest an image may be, decoded.
        nonisolated private static func decodedImage(
            _ image: SurfaceImage, in library: SurfaceImageLibrary, coder: any SwatchImageCoding
        ) -> Result<SwatchImage, SurfaceImageProblem> {
            let file: URL
            switch library.fileURL(for: image) {
            case .success(let found): file = found
            case .failure(let problem): return .failure(problem)
            }
            let maximum = SurfaceImageLibrary.maximumSourceBytes
            guard let handle = try? FileHandle(forReadingFrom: file) else {
                return .failure(.missing(fileName: image.fileName))
            }
            defer { try? handle.close() }
            guard let data = try? handle.read(upToCount: maximum + 1), data.count <= maximum,
                let pixels = coder.decode(data)
            else { return .failure(.notAnImage(fileName: image.fileName)) }
            return .success(pixels)
        }
    }
    /// The tiled-surface launches (decision 1192): `--tiled-finish`'s made-up tiles, and the wait for the tile area's
    /// read of `--surface-page` or `--use-sent-page`.
    extension StudioModel {
        /// Tiles the room's floor or walls with each made-up swatch in turn, proposed and stored as the finish sheet
        /// proposes and stores a tile, and saved as the room's finishes as the sheet's Save would. A swatch that does
        /// not make a tile becomes the notice, and the rest are not tiled.
        func applyLaunchTiles(_ tiles: [TiledFinishLaunch]) async {
            for launch in tiles {
                let swatch = launch.swatch
                let proposed = await proposeTile(
                    from: .data(SampleSurfaceImages.png(swatch), name: "made-up-\(swatch.rawValue).png"),
                    reading: swatch.reading, page: nil, surface: launch.surface)
                let form: TileForm
                let pixels: SwatchImage
                switch proposed {
                case .success(let made): (form, pixels) = made
                case .failure(let error):
                    notice = Notice(message: "--tiled-finish: \(error.description)")
                    return
                }
                let image: SurfaceImage
                switch await storeTiledImage(form, original: pixels) {
                case .success(let stored): image = stored
                case .failure(let error):
                    notice = Notice(message: "--tiled-finish: \(error.description)")
                    return
                }
                let finish = SurfaceFinish(kind: swatch.kind, name: swatch.name, source: .image, image: image)
                let start = roomSurfaces
                var surfaces = start ?? RoomSurfaces()
                switch launch.surface {
                case .floor: surfaces.floor = finish
                case .wall: surfaces.walls = finish
                }
                await setRoomSurfaces(surfaces, replacing: start)
            }
        }

        /// The tile area's end of a launch's read: gives whether the correction view opens over the proposal, once.
        func finishLaunchTileRead() -> Bool {
            guard var read = launchTileRead, !read.isDone else { return false }
            read.isDone = true
            launchTileRead = read
            return read.opensCorrection
        }

        /// Waits until the tile area has finished a launch's read, or the sheet has closed; the screenshot's watchdog
        /// bounds it.
        func waitForLaunchTileRead() async {
            while let read = launchTileRead, !read.isDone, finishSheet != nil {
                try? await Task.sleep(for: .milliseconds(50))
            }
        }
    }
#endif
