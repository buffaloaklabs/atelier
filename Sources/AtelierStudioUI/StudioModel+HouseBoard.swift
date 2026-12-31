#if os(macOS)
    import AtelierCore
    import AtelierStudio
    import Foundation

    /// What reading the house project's window board gave (decision 897).
    struct HouseBoardRead: Equatable {
        var folder: URL
        var board: HouseBoard?
        var problem: String?
        /// The covering catalogs' products, which a choice may name (decision 2133).
        var products = CoveringProductIndex()
        /// The one-time match for the annotated room, read with the board; `nil` when every opening has its ID.
        var match: SourceUIDProposal?
    }

    /// The house project's choices, offered as coverings for a room's windows (decision 897), and the one-time match of
    /// an older room's openings to MagicPlan's uids (decision 896). Both are shown on the room's checklist, and neither
    /// is applied until the person presses its button; each is one room answer.
    extension StudioModel {
        /// The window-board folder: `--house-board`'s, else the one chosen in Settings; `nil` with neither.
        var houseBoardFolder: URL? {
            houseBoardFolderOverride ?? houseBoardLocation?.chosenURL
        }

        /// Reads the board folder off the main actor into `houseBoardRead`; `nil` when no folder is named.
        func loadHouseBoard() async {
            guard let folder = houseBoardFolder else {
                houseBoardRead = nil
                return
            }
            let room = annotation?.room
            let slug = annotation?.slug
            let library = importLibrary
            refreshCoveringCatalogs()
            await waitForCoveringCatalogs()
            let catalogs = coveringCatalogScan.catalogs
            let result = await Task.detached(priority: .userInitiated) {
                () -> (Result<HouseBoard, HouseBoardError>, SourceUIDProposal?, CoveringProductIndex) in
                let products = CoveringProductIndex(catalogs)
                let board = Result { () throws(HouseBoardError) -> HouseBoard in try HouseBoard.read(folder: folder) }
                guard let room, let slug, room.openings.contains(where: { $0.sourceUID == nil }) else {
                    return (board, nil, products)
                }
                return (board, SourceUIDMatcher.proposal(for: room, slug: slug, library: library), products)
            }.value
            switch result.0 {
            case .success(let board):
                houseBoardRead = HouseBoardRead(
                    folder: folder, board: board, problem: nil, products: result.2, match: result.1)
            case .failure(let error):
                houseBoardRead = HouseBoardRead(folder: folder, board: nil, problem: error.description, match: nil)
            }
        }

        /// What the board proposes for the annotated room; `nil` when no board has been read.
        func houseCoveringsProposal(for state: AnnotationState) -> HouseCoveringsProposal? {
            guard let read = houseBoardRead else { return nil }
            return read.board?.proposal(for: state.room, products: read.products)
        }

        /// Applies the board's coverings to the annotated room as one answer, replacing the room's covering on each
        /// window the proposal names and keeping the rest.
        func applyHouseCoverings(_ proposal: HouseCoveringsProposal) async {
            guard let slug = annotation?.slug, !proposal.isEmpty, !isAnswering, !refusesWhileHouseMoves() else {
                return
            }
            // The products' swatches first, each once, with every other answer held off until this one begins; a covering whose swatch cannot be stored shows its color.
            isAnswering = true
            var proposal = proposal
            var textures: [String: CoveringTexture] = [:]
            var problem: SurfaceImageError?
            for product in proposal.entries.compactMap(\.product) where textures[product.id] == nil {
                switch await storeSwatch(of: product) {
                case .success(let texture): textures[product.id] = texture
                case .failure(let error): problem = error
                }
            }
            for index in proposal.entries.indices {
                proposal.entries[index].covering.texture = proposal.entries[index].product.flatMap { textures[$0.id] }
            }
            isAnswering = false
            guard let state = annotation, state.slug == slug else { return }
            await answer(.coverings(proposal.applied(to: state.room)))
            if let problem, notice == nil { notice = Notice(message: CoveringText.noSwatch(problem.description)) }
        }

        /// Applies the one-time match as one answer.
        func applySourceUIDMatch(_ proposal: SourceUIDProposal) async {
            guard let answer = proposal.answer else { return }
            await self.answer(answer)
        }
    }
#endif
