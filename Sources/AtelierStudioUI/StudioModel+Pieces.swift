#if os(macOS)
    import AtelierCore
    import AtelierStudio
    import AtelierUSD
    import Foundation

    extension StudioModel {
        /// Which pieces the sidebar lists.
        enum PiecesFilter: String, CaseIterable, Sendable {
            case all
            /// Status `chosen` or `owned`: the house's list of chosen pieces.
            case chosen
        }

        /// The piece sheet: a new piece's form or an existing one's, with the extraction's state and the model's check.
        struct PieceSheetState: Equatable {
            /// This sheet, as opened: an answer that lands for another sheet is dropped (the review's I3).
            var id = UUID()
            /// `nil` for a new piece.
            var pieceID: String?
            var form: PieceForm
            var isExtracting = false
            /// What the extractor dropped, or why the call failed.
            var extractionNotes: [String] = []
            var modelCheck: PieceModelCheck?
            var modelProblem: String?
            /// Why the last save failed.
            var saveProblem: String?
            var isAttaching = false
            /// A model imported from a capture for this sheet, attached when the piece is saved (decision 427).
            var pendingModel: PendingModel?
            /// The waiting product from Send to Drawing Room this piece is made from, removed once it is saved
            /// (decision 506).
            var queuedListingID: UUID?
            /// The variant chosen on the product page this piece is made from, saved with it (decision 542).
            var selection: ProductSelection?
            /// The import this piece is placed from, which saving ends and canceling makes ready again (decision 610).
            var listingRowID: UUID?
        }

        /// The sidebar's groups, owned first, then chosen, then considering, each by name, filtered by `piecesFilter`.
        var pieceGroups: [(status: Piece.Status, pieces: [Piece])] {
            let order: [Piece.Status] = piecesFilter == .chosen ? [.owned, .chosen] : [.owned, .chosen, .considering]
            return order.compactMap { status in
                let members = pieces.filter { $0.status == status }
                    .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
                return members.isEmpty ? nil : (status, members)
            }
        }

        /// Whether the piece sheet offers the paste area: an extractor was given to the app.
        var canExtract: Bool { pieceExtractor != nil }

        /// The models the paste area may use, by registry name.
        var extractionModelNames: [String] { pieceExtractor?.modelNames ?? [] }

        var pieceCatalog: PieceCatalog { PieceCatalog(house: house) }

        // MARK: Reading

        /// Reads the catalog again and checks its models off the main actor; the placements are read off it too.
        func reloadPieces(readingPlacements: Bool = true) {
            do {
                pieces = try pieceCatalog.pieces()
            } catch {
                pieces = []
                notice = Notice(message: error.description)
            }
            let outlines = StudioModel.outlines(of: pieces)
            if outlines != pieceOutlines {
                pieceOutlines = outlines
                refreshThumbnails()
            }
            refreshModelChecks()
            if readingPlacements { readPlacements() }
        }

        /// Every room's placements, read off the main actor (the plan review's M10).
        func readPlacements() {
            let house = house
            placementsTask?.cancel()
            placementsTask = Task {
                let read = await Task.detached(priority: .utility) { PiecePlacements.read(house: house) }.value
                guard !Task.isCancelled else { return }
                piecePlacements = read.byPiece
            }
        }

        /// Waits for the placements being read, for tests and screenshots.
        func waitForPlacements() async {
            await placementsTask?.value
        }

        /// The placements of one room read again, after an edit in it, the others kept.
        func refreshPlacements(ofRoom slug: String) {
            let house = house
            let previous = placementsTask
            placementsTask = Task {
                await previous?.value
                let read = await Task.detached(priority: .utility) { () -> [String: [PiecePlacement]]? in
                    guard let room = try? house.rooms().first(where: { $0.slug == slug }) else { return nil }
                    return PiecePlacements.read(room: room, in: house).byPiece
                }.value
                guard let read else { return }
                var merged = piecePlacements.mapValues { $0.filter { $0.roomSlug != slug } }
                for (pieceID, placements) in read { merged[pieceID, default: []] += placements }
                piecePlacements = merged.mapValues { list in list.filter(\.isActive) + list.filter { !$0.isActive } }
                    .filter { !$0.value.isEmpty }
            }
        }

        /// Checks each piece's model off the main actor, reusing a check while the file's size and date stand
        /// (the plan review's M8).
        func refreshModelChecks() {
            let catalog = pieceCatalog
            let pieces = pieces
            let cached = modelCheckCache
            modelChecksTask?.cancel()
            modelChecksTask = Task {
                let results = await Task.detached(priority: .utility) {
                    StudioModel.checkModels(pieces, catalog: catalog, cached: cached)
                }.value
                guard !Task.isCancelled else { return }
                modelCheckCache = results.entries
                modelChecks = results.checks
            }
        }

        func waitForModelChecks() async {
            await modelChecksTask?.value
        }

        /// A model's measurement, kept while its file's size and date stand. The measurement does not depend on the
        /// piece, so each refresh compares it with the piece's size as it is then (decision 315; the review's I2).
        typealias ModelCheckEntry = (
            size: Int, date: Date, measurement: Result<PieceModelMeasurement, PieceModelError>
        )

        /// Each piece's model measured again unless its file is unchanged, and each compared with the piece's
        /// current size.
        nonisolated static func checkModels(
            _ pieces: [Piece], catalog: PieceCatalog, cached: [String: ModelCheckEntry]
        ) -> (entries: [String: ModelCheckEntry], checks: [String: Result<PieceModelCheck, PieceModelError>]) {
            var entries: [String: ModelCheckEntry] = [:]
            var checks: [String: Result<PieceModelCheck, PieceModelError>] = [:]
            for piece in pieces where piece.modelFile != nil {
                guard case .success(let url) = catalog.modelURL(for: piece) else { continue }
                let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
                let size = (attributes?[.size] as? Int) ?? -1
                let date = (attributes?[.modificationDate] as? Date) ?? .distantPast
                let entry: ModelCheckEntry
                if let kept = cached[piece.id], kept.size == size, kept.date == date {
                    entry = kept
                } else {
                    let measurement: Result<PieceModelMeasurement, PieceModelError>
                    do throws(PieceModelError) {
                        measurement = .success(try PieceModelCheck.measurement(modelAt: url))
                    } catch {
                        measurement = .failure(error)
                    }
                    entry = (size, date, measurement)
                }
                entries[piece.id] = entry
                checks[piece.id] = entry.measurement.map { PieceModelCheck($0, against: piece.size) }
            }
            return (entries, checks)
        }

        // MARK: The sheet

        /// Whether New Piece… may open its sheet: no piece sheet is up, nor the Send sheet (decision 398).
        var canOpenNewPiece: Bool {
            pieceSheet == nil && sendState == nil
        }

        func openNewPiece() {
            guard canOpenNewPiece else { return }
            pieceSheet = PieceSheetState(pieceID: nil, form: PieceForm(unit: preferredPieceUnit))
        }

        func openPiece(_ id: String) {
            guard let piece = pieces.first(where: { $0.id == id }) else { return }
            var state = PieceSheetState(pieceID: id, form: PieceForm(piece: piece, unit: preferredPieceUnit))
            state.modelCheck = try? modelChecks[id]?.get()
            if case .failure(let error) = modelChecks[id] { state.modelProblem = error.description }
            if piece.modelFile != nil, case .failure(let problem) = pieceCatalog.modelURL(for: piece) {
                state.modelProblem = problem.description
            }
            pieceSheet = state
        }

        /// A new piece's sheet with `proposal` applied, as if a model had proposed it (`--piece-proposal`).
        func openNewPiece(proposing proposal: PieceFormProposal) {
            var form = PieceForm(unit: preferredPieceUnit)
            form.apply(proposal)
            pieceSheet = PieceSheetState(pieceID: nil, form: form, extractionNotes: proposal.dropped)
        }

        func updateForm(_ change: (inout PieceForm) -> Void) {
            guard var state = pieceSheet else { return }
            change(&state.form)
            state.saveProblem = nil
            pieceSheet = state
        }

        /// Closes the sheet and stops a Read Description call still running for it; a model imported for it and not
        /// saved is removed.
        func dismissPieceSheet() {
            if case .piece? = retexture?.target { dismissRetexture() }
            extractionTask?.cancel()
            extractionTask = nil
            if let pending = pieceSheet?.pendingModel {
                try? FileManager.default.removeItem(at: pending.workFolder)
            }
            let row = pieceSheet?.listingRowID
            pieceSheet = nil
            if let row { listingPlacingEnded(row, saved: false) }
        }

        /// Each piece's outline with the size it is fitted to, by ID.
        nonisolated static func outlines(of pieces: [Piece]) -> [String: PieceOutline] {
            var outlines: [String: PieceOutline] = [:]
            for piece in pieces {
                if let outline = PieceOutline(piece: piece) { outlines[piece.id] = outline }
            }
            return outlines
        }

        /// The unit the form opens in: the last one the owner chose.
        var preferredPieceUnit: PieceForm.Unit {
            get {
                PieceForm.Unit(rawValue: UserDefaults.standard.string(forKey: "pieceFormUnit") ?? "") ?? .inches
            }
            set { UserDefaults.standard.set(newValue.rawValue, forKey: "pieceFormUnit") }
        }

        /// Reads `text` with the model `modelName` off the main actor: one counted call; its proposal fills the form,
        /// marked, and what it dropped shows under the paste area.
        func proposeFromDescription(_ text: String, modelName: String) async {
            guard let extractor = pieceExtractor, var state = pieceSheet, !state.isExtracting else { return }
            let sheet = state.id
            state.isExtracting = true
            state.extractionNotes = []
            pieceSheet = state
            // A task of its own, so Cancel can stop the call (`dismissPieceSheet`).
            let task = Task { () -> Result<PieceFormProposal, PieceExtractionError> in
                do throws(PieceExtractionError) {
                    return .success(try await extractor.propose(from: text, modelName: modelName))
                } catch {
                    return .failure(error)
                }
            }
            extractionTask = task
            let result = await task.value
            // The answer belongs to the sheet that asked; a sheet closed or replaced since drops it. A canceled call
            // (a quit's stop) no longer counts as one being read.
            guard var current = pieceSheet, current.id == sheet, !task.isCancelled else {
                if extractionTask == task { extractionTask = nil }
                return
            }
            extractionTask = nil
            current.isExtracting = false
            switch result {
            case .success(let proposal):
                current.form.apply(proposal)
                current.extractionNotes = proposal.dropped
            case .failure(let error):
                current.extractionNotes = [error.description]
            }
            pieceSheet = current
        }

        /// Adds or updates the sheet's piece through `PieceCatalog`; throws, and says why in the sheet, when the form
        /// is not ready or the catalog refuses.
        func savePiece() throws {
            guard var state = pieceSheet, !state.isAttaching else { return }
            var draft: PieceDraft
            switch state.form.validated() {
            case .success(let valid): draft = valid
            case .failure(let problems):
                state.saveProblem = "Fix the fields marked before saving."
                pieceSheet = state
                throw problems
            }
            // A piece made from a product page keeps its catalog entry (decision 431).
            if let entryID = state.pendingModel?.listing?.entryID { draft.catalogEntryID = entryID }
            if state.pieceID == nil { draft.selection = state.selection }
            // A model mirrored to the hand chosen says so on the piece (decision 545).
            if state.pendingModel?.listing?.mirrored == true { draft.mirrored = true }
            // So do the finishes baked onto it (decision 547).
            if let applied = state.pendingModel?.listing?.applied, !applied.isEmpty { draft.finishes = applied }
            // A retexture kept in place of the finish says so, and the finish is gone (decision 568).
            if let record = state.pendingModel?.listing?.retexture {
                draft.retexture = record
                draft.finishes = nil
            }
            let saved: Piece
            do {
                if let id = state.pieceID, let stored = pieces.first(where: { $0.id == id }) {
                    var piece = stored
                    piece.name = draft.name
                    piece.maker = draft.maker
                    piece.productURL = draft.productURL
                    piece.kind = draft.kind
                    piece.size = draft.size
                    piece.notes = draft.notes
                    piece.status = draft.status
                    piece.price = draft.price
                    piece.heightUnconfirmed = state.form.heightUnconfirmed ? true : nil
                    if let entryID = draft.catalogEntryID { piece.catalogEntryID = entryID }
                    // A new model replaces what the old one's mirror and finishes said (decisions 545 and 547): a
                    // capture or a plain model clears them, a page's model sets its own.
                    if state.pendingModel != nil {
                        piece.mirrored = draft.mirrored
                        piece.finishes = draft.finishes
                        piece.retexture = draft.retexture
                    }
                    // A kind change is checked against the house as it is now, read here rather than from
                    // placements still being read off the main actor (the review's M6).
                    let placements =
                        piece.kind == stored.kind
                        ? [] : (PiecePlacements.read(house: house).byPiece[id] ?? [])
                    try pieceCatalog.update(piece, placements: placements)
                    saved = piece
                } else {
                    saved = try pieceCatalog.add(draft)
                }
            } catch {
                state.saveProblem = error.description
                pieceSheet = state
                throw error
            }
            preferredPieceUnit = state.form.unit
            pieceSheet = nil
            closePiecePicker()
            reloadPieces(readingPlacements: false)
            if let queued = state.queuedListingID { removeWaitingListing(queued) }
            if let row = state.listingRowID { listingPlacingEnded(row, saved: true) }
            if let pending = state.pendingModel {
                pendingAttach = Task { await attachPending(pending, to: saved) }
            }
        }

        /// Waits for a pending model being attached after a save, for tests and screenshots.
        func waitForPendingAttach() async {
            await pendingAttach?.value
        }

        func setStatus(_ status: Piece.Status, of id: String) throws {
            try pieceCatalog.setStatus(status, of: id)
            closePiecePicker()
            reloadPieces(readingPlacements: false)
        }

        /// Copies a dropped model in and checks it, both off the main actor (the plan review's M9).
        func attachModel(from url: URL, to id: String) async {
            let catalog = pieceCatalog
            if pieceSheet?.pieceID == id { pieceSheet?.isAttaching = true }
            let outcome = await Task.detached(priority: .userInitiated) {
                () -> Result<(Piece, Result<PieceModelCheck, PieceModelError>), PieceCatalogError> in
                do throws(PieceCatalogError) {
                    let piece = try catalog.attachModel(from: url, to: id)
                    guard case .success(let file) = catalog.modelURL(for: piece) else {
                        return .success((piece, .failure(.unreadable("the copied model could not be found"))))
                    }
                    do throws(PieceModelError) {
                        return .success(
                            (piece, .success(try PieceModelCheck.check(modelAt: file, against: piece.size))))
                    } catch {
                        return .success((piece, .failure(error)))
                    }
                } catch {
                    return .failure(error)
                }
            }.value
            if pieceSheet?.pieceID == id { pieceSheet?.isAttaching = false }
            switch outcome {
            case .success(let (_, check)):
                if pieceSheet?.pieceID == id {
                    pieceSheet?.modelCheck = try? check.get()
                    if case .failure(let error) = check {
                        pieceSheet?.modelProblem = error.description
                    } else {
                        pieceSheet?.modelProblem = nil
                    }
                }
            case .failure(let error):
                if pieceSheet?.pieceID == id {
                    pieceSheet?.modelProblem = error.description
                } else {
                    notice = Notice(message: error.description)
                }
            }
            reloadPieces(readingPlacements: false)
            await waitForModelChecks()
        }

        func detachModel(from id: String) throws {
            try pieceCatalog.detachModel(from: id)
            if pieceSheet?.pieceID == id {
                pieceSheet?.modelCheck = nil
                pieceSheet?.modelProblem = nil
            }
            reloadPieces(readingPlacements: false)
        }
    }
#endif
