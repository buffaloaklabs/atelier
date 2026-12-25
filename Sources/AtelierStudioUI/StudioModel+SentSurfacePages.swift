#if os(macOS)
    import AtelierCore
    import AtelierStudio
    import Foundation

    /// A page sent from Safari through Send to Drawing Room used as a floor or wall image rather than imported as a
    /// piece (decision 1191). The page is read from its waiting file, never loaded from its site; the only requests are
    /// its swatch candidates', made when the finish sheet reads it. The page leaves the waiting list only when the sheet
    /// is saved with a tile proposed from it; Cancel, a failed read or a Save without its tile leaves it waiting.
    extension StudioModel {
        /// The waiting pages that may be used as a surface: those not started as a piece's import, nor being removed.
        var sentSurfacePages: [WaitingListing] {
            let started = Set(listingRows.compactMap(\.queuedID))
            return waitingListings.filter { !started.contains($0.id) && !waitingRemovals.contains($0.id) }
        }

        /// Whether a waiting row's "Use as Floor or Wall Image…" may start: the finish sheet may open, and the page is
        /// waiting and not started as a piece's import.
        func canUseSentPageAsSurface(_ id: UUID) -> Bool {
            canChangeFinishes && waitingStore != nil && sentSurfacePages.contains { $0.id == id }
        }

        /// Reads waiting page `id` from its file (no request but its candidate images'), off the main actor, through
        /// `readSurfacePage(_:kind:)`, so the read is the window's current one and its candidates may be proposed.
        func readSentSurfacePage(_ id: UUID, kind: SurfaceKind?) async -> Result<SurfaceTileRead, PageLoadError> {
            guard let store = waitingStore else { return .failure(.canceled) }
            let page: ProductPage
            do throws(PageLoadError) {
                page = try await store.page(id)
            } catch {
                return .failure(error)
            }
            return .success(await readSurfacePage(page, kind: kind))
        }

        /// The row's action: reads the page, then opens the room's finish sheet on the floor for a tile or plank
        /// product, else on the walls, with `sentPageID` set so the sheet proposes from it as it shows. Only the page's
        /// words are read here; its swatches are downloaded when the sheet reads it. A page that does not read becomes
        /// the notice, and stays waiting.
        func useSentPageAsSurface(_ id: UUID) async {
            guard canUseSentPageAsSurface(id), let store = waitingStore else { return }
            let name = waitingListings.first { $0.id == id }?.name ?? "The page"
            let page: ProductPage
            do throws(PageLoadError) {
                page = try await store.page(id)
            } catch {
                notice = Notice(message: Self.sentPageUnread(name: name, error: error))
                return
            }
            let product = await Task.detached(priority: .userInitiated) {
                SurfacePageReader.read(page, kind: nil).product
            }.value
            // Another sheet may have opened, or the page gone, while it was read.
            guard canUseSentPageAsSurface(id) else { return }
            openFinishSheet(.room, product == .plank || product == .tile ? .floor : .walls)
            finishSheet?.sentPageID = id
            finishSheet?.sentPageProduct = product
        }

        /// The notice when a sent page cannot be read as a surface.
        static func sentPageUnread(name: String, error: PageLoadError) -> String {
            "\(name) could not be read as a floor or wall image, so it is still waiting. \(error.description)"
        }

        /// The sent page the open sheet was opened to read, taken once by its tile area.
        func takeSentPageID() -> UUID? {
            defer { finishSheet?.sentPageID = nil }
            return finishSheet?.sentPageID
        }

        /// Notes that the tiled image `image` was stored from sent page `id` in the open sheet.
        func noteSentPageTile(_ id: UUID, image: SurfaceImage) {
            finishSheet?.sentPageTiles[id, default: []].insert(image)
        }

        /// The sheet's Save: writes `surfaces` as the room's finishes or the layout's proposal, with the sheet up until
        /// that has succeeded (decision 1848), and then removes every sent page a tiled image was stored from in the
        /// sheet when the finishes now hold one of those images. A write refused or overtaken keeps the sheet, and its
        /// pages waiting; so does a room, or for a proposal a layout, left while the write ran. The task is returned so
        /// a caller or a test can wait for it; `nil`, and nothing done, while a save runs.
        @discardableResult
        func saveFinishSheet(_ surfaces: RoomSurfaces?) -> Task<Void, Never>? {
            guard let state = finishSheet, !state.isSaving else { return nil }
            finishSheet?.isSaving = true
            finishSheet?.refusal = nil
            let room = selectedRoom
            let variant = activeVariant
            return Task {
                let save: HouseSave
                switch state.target {
                case .room: save = await attemptRoomSurfaces(surfaces, replacing: state.start, forSheet: true)
                case .layout: save = await attemptProposedSurfaces(surfaces, replacing: state.start, rereading: true)
                }
                if case .saved = save, selectedRoom == room, state.target == .room || activeVariant == variant {
                    let saved = state.target == .room ? roomSurfaces : proposedSurfaces
                    finishSentPages(Self.sentPages(state.sentPageTiles, heldBy: saved))
                }
                landFinishSheet(save, sheet: state.id)
            }
        }

        /// After a Save whose finishes hold a tile from a sent page, removes those pages through
        /// `removeWaitingListing`; nothing is imported.
        func finishSentPages(_ ids: Set<UUID>) {
            for id in ids.sorted(by: { $0.uuidString < $1.uuidString }) { removeWaitingListing(id) }
        }

        /// The sent pages one of whose tiled images noted in the sheet `surfaces` hold on the floor or any wall. A tile
        /// from the same page saved earlier is not one of them.
        nonisolated static func sentPages(
            _ tiles: [UUID: Set<SurfaceImage>], heldBy surfaces: RoomSurfaces?
        ) -> Set<UUID> {
            guard let surfaces else { return [] }
            let finishes = [surfaces.floor, surfaces.walls] + surfaces.wallFinishes.map { Optional($0.finish) }
            let images = Set(finishes.compactMap { $0?.image })
            return Set(tiles.filter { !$0.value.isDisjoint(with: images) }.keys)
        }
    }

    extension FinishSheetState {
        /// The kind the surface's form takes when the sheet opens from a sent page: a plank floor is wood and a tile
        /// is tile, so the page reads the same in the sheet; a wallpaper keeps the form's kind unless that kind would
        /// read it as planks or tiles, when it is other; a page that reads as neither keeps the form's kind.
        static func formKind(for product: SurfacePageReading.Product, current: SurfaceKind) -> SurfaceKind {
            switch product {
            case .plank: .wood
            case .tile: .tile
            case .wallpaper: current == .wood || current == .tile ? .other : current
            case .unknown: current
            }
        }
    }
#endif
