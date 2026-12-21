#if os(macOS)
    import AtelierCore
    import AtelierStudio
    import AtelierUSD
    import Foundation

    /// The finish sheet's target while it is up (decision 767): the room's finishes or the layout's proposal, its floor
    /// or its walls, the wall whose row is selected, which the plan highlights, and the finishes it opened over.
    struct FinishSheetState: Equatable {
        enum Target: Equatable { case room, layout }
        enum Surface: Equatable { case floor, walls }

        var target: Target
        var surface: Surface
        var selectedWallID: String?
        /// A paint color's page the sheet's form reads as it shows, as `--paint-page` asks (decision 838); taken once.
        var pageAddress: String?
        /// A surface product's page the sheet's tile area reads as it shows (decision 1190); taken once.
        var surfacePageAddress: String?
        /// A page sent from Safari the sheet's tile area reads as it shows (decision 1191); taken once.
        var sentPageID: UUID?
        /// What that page, or the surface page the sheet was opened to read, reads as, which gives the surface's form
        /// its kind as the sheet opens (`formKind`).
        var sentPageProduct: SurfacePageReading.Product?
        /// The pages sent from Safari a tiled image was stored from in this sheet, each with the tiled images stored
        /// from it here: a Save whose finishes hold one of them removes the page from the waiting list (decision 1191).
        var sentPageTiles: [UUID: Set<SurfaceImage>] = [:]
        /// A Nix reading's image the sheet's form reads as it shows, as `--nix-reading` asks (decision 859); taken once.
        var nixImage: SurfaceImageSource?
        /// The finishes the sheet opened over, the room's or the layout's: Save refuses when they changed meanwhile.
        var start: RoomSurfaces?

        /// The sent pages a tiled image was stored from in this sheet.
        var consumedSentPages: Set<UUID> { Set(sentPageTiles.keys) }
    }

    /// Floor and wall finishes (decision 767). The room's change through the answer path, saved to `room.json` with an
    /// answer's history line and kept off ⌘Z, as the import checklist's answers are; a layout's proposal changes as an
    /// undoable edit, "Proposed Finishes".
    extension StudioModel {
        /// The wall the plan highlights: the finish sheet's selected row.
        var highlightedWallID: String? { finishSheet?.selectedWallID }

        /// Whether a Change… button may open the sheet: on the room type's terms, with no other sheet up and nothing
        /// writing the house.
        var canChangeFinishes: Bool {
            canChangeRoomType && !isPresentingSheet && !isWritingHouse
        }

        /// The open room's finishes, as the active session holds the room.
        var roomSurfaces: RoomSurfaces? { session?.room.room.surfaces }

        /// The active layout's proposed finishes.
        var proposedSurfaces: RoomSurfaces? { session?.layout.proposedSurfaces }

        func openFinishSheet(_ target: FinishSheetState.Target, _ surface: FinishSheetState.Surface) {
            guard canChangeFinishes else { return }
            finishSheet = FinishSheetState(
                target: target, surface: surface, selectedWallID: nil,
                start: target == .room ? roomSurfaces : proposedSurfaces)
        }

        /// Closes the sheet, by Save, Cancel, Escape or the room or layout changing under it, and removes the files of
        /// any page its tile area read, off the main actor (decision 1190).
        func closeFinishSheet() {
            finishSheet = nil
            discardSurfaceReadInBackground()
        }

        /// Gives the open room the finishes `surfaces` (`nil` or empty for none) in place of `start`, the finishes the
        /// change was made over: after every commit queued before it, the room is read from disk off the main actor,
        /// and when its finishes are no longer `start`, another Mac changed them, so nothing is written, the room read
        /// is taken and the notice says so (decision 767). Otherwise `RoomAnswer.surfaces` is applied to the room on
        /// disk and written through `ProjectStore.replaceRoom` with a line naming the active variant, and every open
        /// layout of the room takes the room. A room changed between the read and the write is read again too; any
        /// other refusal becomes the notice. Not on the undo stack.
        func setRoomSurfaces(_ surfaces: RoomSurfaces?, replacing start: RoomSurfaces?) async {
            guard canChangeRoomType, !isWritingHouse, let slug = selectedRoom, let store = openRoom?.store else {
                return
            }
            isWritingFinishes = true
            defer { isWritingFinishes = false }
            await waitForQueuedCommits()
            guard openRoom?.slug == slug else { return }
            let answer = RoomAnswer.surfaces(surfaces)
            let entry = HistoryEntry(
                timestamp: Date(), variant: activeVariant ?? "main", roomAnswer: answer, actor: .user)
            let result = await Task.detached(priority: .userInitiated) { () -> FinishWrite in
                do throws(ProjectStoreError) {
                    let stored = try store.room()
                    guard stored.surfaces == start else {
                        return .changedElsewhere(try StudioModel.preparedRoom(in: store))
                    }
                    let answered: Room
                    do {
                        answered = try stored.answering(answer)
                    } catch {
                        return .refused(String(describing: error))
                    }
                    guard answered != stored else { return .unchanged }
                    try store.replaceRoom(with: answered, expecting: stored, recording: entry)
                    return .written(try StudioModel.preparedRoom(in: store))
                } catch .roomChanged {
                    return .changedElsewhere(try? StudioModel.preparedRoom(in: store))
                } catch {
                    return .refused(error.description)
                }
            }.value
            switch result {
            case .written(let prepared):
                await roomChanged(to: prepared, slug: slug)
            case .unchanged:
                break
            case .changedElsewhere(let prepared):
                if let prepared { await roomChanged(to: prepared, slug: slug) }
                notice = Notice(message: StudioModel.finishesChangedElsewhere)
            case .refused(let message):
                notice = Notice(message: message)
            }
        }

        /// The words shown when finishes changed on another Mac while the sheet was up, so the change was not saved.
        static let finishesChangedElsewhere =
            "\(updatedFromAnotherMac) The finishes changed there while you were choosing, so yours were not saved."

        /// What a room finish's write came to.
        enum FinishWrite: Sendable {
            case written(PreparedRoom)
            case unchanged
            case changedElsewhere(PreparedRoom?)
            case refused(String)
        }

        /// The room in `store`, validated and prepared.
        nonisolated static func preparedRoom(in store: ProjectStore) throws(ProjectStoreError) -> PreparedRoom {
            let stored = try store.room()
            do {
                return try PreparedRoom(stored)
            } catch {
                throw .invalid(file: "room.json", reason: String(describing: error))
            }
        }

        /// Gives the active layout the proposal `surfaces` (`nil` or empty for none) as one undoable step, "Proposed
        /// Finishes". The commit's outcome is `nil`, as a room-type change's is: no rule reads a finish, so the
        /// inspector keeps the last layout edit's change. Nothing when the layout already proposes it.
        /// `start` is the proposal the change was made over: when the layout holds another by the change's turn, read
        /// again from another Mac's change meanwhile, nothing is changed and the notice says so (decision 767).
        func setProposedSurfaces(_ surfaces: RoomSurfaces?, replacing start: RoomSurfaces?) async {
            guard canChangeRoomType else { return }
            await waitForQueuedCommits()
            guard canChangeRoomType, let current = session else { return }
            guard current.layout.proposedSurfaces == start?.nonEmptyProposal else {
                notice = Notice(message: StudioModel.finishesChangedElsewhere)
                return
            }
            let wanted = surfaces?.nonEmptyProposal
            await commit { session throws(EditSessionError) in
                guard session.layout.proposedSurfaces != wanted else { return nil }
                _ = try session.apply(.setSurfaces(wanted))
                return nil
            }
        }

        /// Gives the room and the active layout `script`'s finishes, as `--finishes` asks at launch (decision 768): the
        /// room's as an answer, then the layout's as an edit.
        func applyFinishScript(_ script: StudioLaunchOptions.FinishScript) async {
            if script.room != roomSurfaces { await setRoomSurfaces(script.room, replacing: roomSurfaces) }
            await setProposedSurfaces(script.layout, replacing: proposedSurfaces)
        }

        /// Prepares the image `source` holds and stores it in the house's `images/`, off the main actor (decision 826):
        /// the image a finish or a rug shows from then on, stored when it is entered, before any Save. The same image
        /// entered twice is one file. A tiled image, an original and its unit, is stored by `proposeTile` and
        /// `storeTiledImage` (`StudioModel+SurfaceTiles`, decision 1189) through the same preparer and library.
        func storeSurfaceImage(from source: SurfaceImageSource) async -> Result<SurfaceImage, SurfaceImageError> {
            let preparer = surfaceImagePreparer
            let library = surfaceImageLibrary
            return await Task.detached(priority: .userInitiated) { () -> Result<SurfaceImage, SurfaceImageError> in
                do throws(SurfaceImageError) {
                    return .success(try library.store(try preparer.prepare(source)))
                } catch {
                    return .failure(error)
                }
            }.value
        }

        /// Whether the finish sheet offers to read a paint color's page: only when the app gave it a page loader.
        var canReadPaintPage: Bool { paintPageLoader != nil || listingServices != nil }

        /// Reads the paint color on the page at `address` through the listing services' page loader, the offscreen
        /// WebKit view in the app (decision 838): only the page pasted, nothing else on its site. Nothing is saved.
        func readPaintPage(_ address: String) async -> Result<PaintColor, PaintPageError> {
            let trimmed = address.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let url = URL(string: trimmed), url.scheme == "https" || url.scheme == "http", url.host() != nil
            else { return .failure(.notAWebAddress) }
            guard let loader = paintPageLoader ?? listingServices?.pageLoader else { return .failure(.load(.canceled)) }
            do throws(PageLoadError) {
                return PaintPageReader.read(try await loader.load(url) { _ in })
            } catch {
                return .failure(.load(error))
            }
        }

        /// Reads a Nix reading's image (decision 859): its text through the scan text reader, then, when that finds
        /// neither a hex nor an L*a*b*, the median color of its swatch, off the main actor. A comma decimal in the text
        /// is refused rather than sampled over. Nothing is saved.
        func readNixImage(_ source: SurfaceImageSource) async -> NixScan {
            if let reader = scanTextReader, let lines = await reader.lines(in: source) {
                switch NixScanReader.read(lines) {
                case .success(let reading): return .reading(reading)
                case .failure(.commaDecimal): return .failure(.commaDecimal)
                case .failure: break
                }
            }
            let hex = await Task.detached(priority: .userInitiated) { () -> String? in
                let pixels: (width: Int, height: Int, rgba: [UInt8])?
                switch source {
                case .file(let url): pixels = FinishImage.read(url)
                case .data(let data, _): pixels = FinishImage.read(data: data)
                }
                return pixels.flatMap { FinishColorSampler.nixSwatchHex($0.rgba, width: $0.width, height: $0.height) }
            }.value
            return hex.map { .swatch(hex: $0) } ?? .failure(.notAnImage)
        }

        /// The color of a photo's central 60%, read off the main actor; `nil` when the file is not an image. The photo
        /// is not kept.
        nonisolated static func sampleColor(from url: URL) async -> LabColor? {
            await Task.detached(priority: .userInitiated) {
                guard let image = FinishImage.read(url) else { return nil }
                return FinishColorSampler.swatchColor(image.rgba, width: image.width, height: image.height)
            }.value
        }
    }

    extension RoomSurfaces {
        /// Itself, or `nil` when empty: how the studio hands a proposal to `setSurfaces`.
        fileprivate var nonEmptyProposal: RoomSurfaces? { isEmpty ? nil : self }
    }
#endif
