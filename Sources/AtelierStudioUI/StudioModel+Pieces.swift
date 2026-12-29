#if os(macOS)
    import AtelierCore
    import AtelierStudio
    import AtelierUSD
    import Foundation

    /// Why Save stopped short of writing, for a reason the sheet states and the next Save gets past (decision 835).
    enum PieceSheetSaveRefusal: Error, Equatable {
        case gainedModel
        /// The kind changed and where the piece stands was not read yet: `savePieceSheet()` reads it and saves again.
        case kindChanged
        /// A field the form changed was changed on another Mac too (decision 1564).
        case changedMeanwhile
        /// The house is being moved (decision 1935).
        case houseMoving
    }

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
            /// A rug's image, stored when entered and written to the piece on Save (decision 827).
            var surfaceImage: SurfaceImage?
            /// Why the last image entered could not be stored.
            var imageProblem: String?
            /// A wall art photo and its proposed crop, held in memory and stored, cropped, only on Save (decision
            /// 1198).
            var art: ArtCropState?
            /// Save is cropping and storing `art`, or reading where the piece stands after a change of kind.
            var isSaving = false
            /// The latest photo being read for `art`, or for a rug's `surfaceImage`: a slower, older read that finishes
            /// after it is dropped, and Save waits for it (decision 2009).
            var artRequest: UUID?
            /// The photo `artRequest` reads, so a read the capture set aside is read again (decision 1199).
            var artSource: SurfaceImageSource?
            /// Why Read Page did not start (decision 2008).
            var pageProblem: String?
            /// The catalog entry the piece is linked to, when it has a model the piece lacks: Use the Saved Model…
            /// places it (decision 835).
            var savedModel: CatalogEntry?
            /// The piece as the sheet opened over it, or as a refused Save last read it, so Save writes only what the
            /// form changed from it (decision 1564); `nil` for a new piece.
            var openedPiece: Piece?
            /// The piece's model file as the sheet opened, so a model another Mac or sheet gave it meanwhile is not
            /// replaced without asking (decision 835).
            var modelFileWhenOpened: String?
            /// Save was told the piece gained a model meanwhile; the next Save replaces it.
            var replaceConfirmed = false
        }

        /// Whether the piece sheet offers the paste area: an extractor was given to the app.
        var canExtract: Bool { pieceExtractor != nil }

        /// The models the paste area may use, by registry name.
        var extractionModelNames: [String] { pieceExtractor?.modelNames ?? [] }

        var pieceCatalog: PieceCatalog { PieceCatalog(house: house) }

        // MARK: Reading

        /// Reads the catalog again and checks its models off the main actor; the placements are read off it too.
        func reloadPieces(readingPlacements: Bool = true) {
            let before = pieces
            do {
                pieces = try pieceCatalog.pieces()
                anchoredPiecesChanged()
            } catch {
                pieces = []
                notice = Notice(unread: error)
            }
            let drawing = PlanPieces.Drawing(of: pieces)
            if drawing != pieceDrawing {
                pieceDrawing = drawing
                refreshThumbnails()
            }
            refreshModelChecks()
            pieceThumbnails.invalidate(keeping: Set(pieces.map(\.id)))
            if readingPlacements { readPlacements() }
            // A piece's price is in the products' total and its maker in their ranking (decision 1231).
            if pieces != before {
                rebuildProductPlan()
                rebuildCardProducts()
            }
        }

        /// Every room's placements, read off the main actor (the plan review's M10), one reading at a time: a reading
        /// this replaces stops at its next room, and the rooms waiting to be read again are in this one (decision 2037).
        func readPlacements() {
            let house = house
            let previous = placementsTask
            previous?.cancel()
            roomsAwaitingPlacements = []
            placementsTask = Task {
                await previous?.value
                guard !Task.isCancelled else { return }
                let reading = Task.detached(priority: .utility) { PiecePlacements.read(house: house) }
                let read = await withTaskCancellationHandler {
                    await reading.value
                } onCancel: {
                    reading.cancel()
                }
                guard !Task.isCancelled else { return }
                piecePlacements = read.byPiece
            }
        }

        /// Waits for the placements being read, for tests and screenshots.
        func waitForPlacements() async {
            await placementsTask?.value
        }

        /// The placements of one room read again, after an edit in it or another Mac's change to it, the others kept.
        /// One already waiting to be read again is not asked for twice.
        func refreshPlacements(ofRoom slug: String) {
            guard roomsAwaitingPlacements.insert(slug).inserted else { return }
            let house = house
            let previous = placementsTask
            placementsTask = Task {
                await previous?.value
                // Canceled by a reading of every room, which has this one in it.
                guard !Task.isCancelled else { return }
                roomsAwaitingPlacements.remove(slug)
                let read = await Task.detached(priority: .utility) { () -> [String: [PiecePlacement]]? in
                    guard (try? house.manifest().rooms.contains(slug)) == true else { return nil }
                    return PiecePlacements.read(room: house.room(listedAs: slug), in: house).byPiece
                }.value
                guard let read, !Task.isCancelled else { return }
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
                let results = await Task.detached(executorPreference: USDWork.executor, priority: .utility) {
                    StudioModel.checkModels(pieces, catalog: catalog, cached: cached)
                }.value
                guard !Task.isCancelled else { return }
                modelCheckCache = results.entries
                modelChecks = results.checks
                fillSheetsModelCheck()
            }
        }

        /// Gives a sheet opened before its piece's model was checked the check, so that it shows the model's size and
        /// notes too (decision 1782). A sheet that has one, or a problem, keeps it.
        private func fillSheetsModelCheck() {
            guard let sheet = pieceSheet, let id = sheet.pieceID, !sheet.isAttaching, sheet.modelCheck == nil,
                sheet.modelProblem == nil
            else { return }
            switch modelChecks[id] {
            case .success(let check): pieceSheet?.modelCheck = check
            case .failure(let error): pieceSheet?.modelProblem = error.description
            case nil: break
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

        /// Whether New Piece… may open its sheet: no piece sheet is up, nor the Send, finish, covering or closet
        /// sheet (decisions 398, 767, 888 and 1440).
        var canOpenNewPiece: Bool {
            pieceSheet == nil && sendState == nil && finishSheet == nil && coveringSheet == nil && closetSheet == nil
                && builtInSheet == nil && !isMovingHouse
        }

        func openNewPiece() {
            guard canOpenNewPiece else { return }
            pieceSheet = PieceSheetState(pieceID: nil, form: PieceForm(unit: preferredPieceUnit))
        }

        func openPiece(_ id: String) {
            guard let piece = pieces.first(where: { $0.id == id }) else { return }
            pieceSheet = pieceSheetState(for: piece)
            lookUpSavedModel()
        }

        /// Piece `piece`'s sheet as opened: its fields, image and model check, and the saved model it lacks.
        func pieceSheetState(for piece: Piece) -> PieceSheetState {
            let id = piece.id
            var state = PieceSheetState(pieceID: id, form: PieceForm(piece: piece, unit: preferredPieceUnit))
            state.openedPiece = piece
            state.surfaceImage = piece.surfaceImage
            state.modelCheck = try? modelChecks[id]?.get()
            if case .failure(let error) = modelChecks[id] { state.modelProblem = error.description }
            if piece.modelFile != nil, case .failure(let problem) = pieceCatalog.modelURL(for: piece) {
                state.modelProblem = problem.description
            }
            state.modelFileWhenOpened = piece.modelFile
            return state
        }

        /// The catalog entry the piece is linked to, when the entry has a model and the piece has none: a piece
        /// whose model failed to attach, which Use the Saved Model… repairs (decision 835). Read off the main actor.
        nonisolated static func savedModel(for piece: Piece, in catalog: (any ProductCatalogStoring)?) async
            -> CatalogEntry?
        {
            guard piece.modelFile == nil, let entryID = piece.catalogEntryID, let catalog else { return nil }
            return await Task.detached(priority: .userInitiated) { () -> CatalogEntry? in
                guard let entry = (try? catalog.entries())?.first(where: { $0.id == entryID }),
                    catalog.modelURL(for: entry) != nil
                else { return nil }
                return entry
            }.value
        }

        /// Looks up, off the main actor, the saved model the open sheet's piece lacks, and offers it in the sheet.
        func lookUpSavedModel() {
            guard let state = pieceSheet, let id = state.pieceID, let piece = pieces.first(where: { $0.id == id })
            else { return }
            let sheet = state.id
            let catalog = listingServices?.catalog
            savedModelLookup = Task {
                let entry = await StudioModel.savedModel(for: piece, in: catalog)
                guard pieceSheet?.id == sheet else { return }
                pieceSheet?.savedModel = entry
            }
        }

        /// Waits for the saved model's lookup, for tests.
        func waitForSavedModelLookup() async {
            await savedModelLookup?.value
        }

        /// Whether a double-click on the canvas may open a piece's sheet or the picker: the edited plan is shown, its
        /// edits are on (`editsAreOff`), no sheet is up (`isPresentingSheet`), and no drag, mounted add, room finding,
        /// repair or improvement is under way (decision 833).
        var canEditPieceOnCanvas: Bool {
            mode == .edit && !editsAreOff && !isPresentingSheet && !isDragging && pendingMountedKind == nil
                && findingRoom == nil && !isRepairing && !isImproving
        }

        /// A double-click on the edited plan at `roomPoint` (room meters): selects the topmost item there
        /// (`ItemHitTest`, as a click does) and opens the sheet of the piece it names, or, when it names none the
        /// catalog holds, the piece picker for it (decision 833). Empty floor, a wall or an opening does nothing, and
        /// nothing here edits the layout.
        func editPiece(at roomPoint: Vec2) {
            guard canEditPieceOnCanvas, let layout = displayedLayout,
                let itemID = ItemHitTest.item(at: roomPoint, in: layout), let item = layout.item(itemID)
            else { return }
            selectedItemID = itemID
            if let pieceID = item.pieceID, pieces.contains(where: { $0.id == pieceID }) {
                openPiece(pieceID)
            } else {
                openPiecePicker()
            }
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
            // Back to its row, ready to place again (decisions 610 and 700).
            importSheetWentDown(.setAside, row: row)
            pieceSheet = nil
            // A wall art photo held for the sheet is let go, never stored (decision 1198).
            clearPieceSheetArtImages()
            if let row { listingPlacingEnded(row, saved: false) }
        }

        /// The unit the form opens in: the last one the owner chose.
        var preferredPieceUnit: PieceForm.Unit {
            get {
                PieceForm.Unit(rawValue: settings.string(forKey: "pieceFormUnit") ?? "") ?? .inches
            }
            set { settings.set(newValue.rawValue, forKey: "pieceFormUnit") }
        }

        /// Reads `text` with the model `modelName` off the main actor: one counted call; its proposal fills the form,
        /// marked, and what it dropped shows under the paste area.
        func proposeFromDescription(_ text: String, modelName: String) async {
            guard !isStoppingToQuit, let extractor = pieceExtractor, var state = pieceSheet, !state.isExtracting
            else { return }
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
        /// is not ready or the catalog refuses. A change of kind needs `placements`, where the piece stands now
        /// (`PiecePlacements`), and without them throws `kindChanged`, saving nothing and saying nothing:
        /// `savePieceSheet()` reads them off the main actor (decision 1539).
        func savePiece(placements: [PiecePlacement]? = nil) throws {
            guard var state = pieceSheet, !state.isAttaching else { return }
            guard !isMovingHouse else {
                pieceSheet?.saveProblem = StudioModel.houseMoving
                throw PieceSheetSaveRefusal.houseMoving
            }
            var draft: PieceDraft
            switch state.form.validated() {
            case .success(let valid): draft = valid
            case .failure(let problems):
                state.saveProblem = "Fix the fields marked before saving."
                pieceSheet = state
                throw problems
            }
            // A page's model is scaled to the piece's size once the piece is saved; a size that would stretch it past
            // the bound is refused here, before the piece is written, rather than after, which left a piece linked to
            // the saved model without it (decision 835).
            if let pending = state.pendingModel, pending.listing != nil,
                let stretch = PieceModelNormalizer.stretch(from: pending.size, to: draft.size)
            {
                state.saveProblem = PieceSheetText.stretchedSave(stretch)
                pieceSheet = state
                throw PieceModelNormalizeError.distorted(stretch)
            }
            // A piece made from a product page keeps its catalog entry (decision 431).
            if let entryID = state.pendingModel?.listing?.entryID { draft.catalogEntryID = entryID }
            if state.pieceID == nil { draft.selection = state.selection }
            draft.surfaceImage = state.surfaceImage
            // A model mirrored to the hand chosen says so on the piece (decision 545).
            if state.pendingModel?.listing?.mirrored == true { draft.mirrored = true }
            // So do the finishes baked onto it (decision 547).
            if let applied = state.pendingModel?.listing?.applied, !applied.isEmpty { draft.finishes = applied }
            // A retexture kept in place of the finish says so, and the finish is gone (decision 568).
            if let record = state.pendingModel?.listing?.retexture {
                draft.retexture = record
                draft.finishes = nil
            }
            // The piece as it is on disk now, not as the sheet or the sidebar last read it (decision 835).
            var stored: Piece?
            if let id = state.pieceID {
                do {
                    try pieceCatalog.checkHouse()
                    stored = try pieceCatalog.piece(id)
                } catch {
                    state.saveProblem = Notice.words(saving: error)
                    pieceSheet = state
                    throw error
                }
                guard let current = stored else {
                    // Deleted meanwhile: never added again silently. The sheet becomes a new piece's, which the next
                    // Save adds.
                    state.pieceID = nil
                    state.modelFileWhenOpened = nil
                    state.saveProblem = PieceSheetText.deletedMeanwhile
                    pieceSheet = state
                    throw PieceCatalogError.unknownPiece(id)
                }
                if state.pendingModel != nil, current.modelFile != nil,
                    current.modelFile != state.modelFileWhenOpened, !state.replaceConfirmed
                {
                    state.replaceConfirmed = true
                    state.saveProblem = PieceSheetText.gainedModelMeanwhile
                    pieceSheet = state
                    throw PieceSheetSaveRefusal.gainedModel
                }
                // What another Mac changed and the form did not is taken; what both changed is asked about once.
                let conflicts = state.takeChanges(to: current)
                if !conflicts.isEmpty {
                    state.saveProblem = PieceSheetText.changedMeanwhile(conflicts)
                    pieceSheet = state
                    throw PieceSheetSaveRefusal.changedMeanwhile
                }
                // A size taken from the other Mac must not stretch a page's model either.
                if let pending = state.pendingModel, pending.listing != nil,
                    let stretch = PieceModelNormalizer.stretch(
                        from: pending.size, to: state.form.applied(draft, to: current).size)
                {
                    state.saveProblem = PieceSheetText.stretchedSave(stretch)
                    pieceSheet = state
                    throw PieceModelNormalizeError.distorted(stretch)
                }
            }
            if let stored, stored.kind != draft.kind, placements == nil { throw PieceSheetSaveRefusal.kindChanged }
            let saved: Piece
            do {
                if let stored {
                    var piece = state.form.applied(draft, to: stored)
                    piece.surfaceImage = state.surfaceImage
                    if let entryID = draft.catalogEntryID { piece.catalogEntryID = entryID }
                    // A new model replaces what the old one's mirror and finishes said (decisions 545 and 547): a
                    // capture or a plain model clears them, a page's model sets its own.
                    if state.pendingModel != nil {
                        piece.mirrored = draft.mirrored
                        piece.finishes = draft.finishes
                        piece.retexture = draft.retexture
                    }
                    try pieceCatalog.update(piece, placements: placements ?? [])
                    saved = piece
                } else {
                    saved = try pieceCatalog.add(draft)
                }
            } catch {
                state.saveProblem = Notice.words(saving: error)
                pieceSheet = state
                throw error
            }
            preferredPieceUnit = state.form.unit
            pieceSheet = nil
            clearPieceSheetArtImages()
            closePiecePicker()
            reloadPieces(readingPlacements: false)
            // A piece just saved is never hidden by an earlier search (decision 1416).
            if !PieceSearch.matches(saved, pieceSearch) { pieceSearch = "" }
            if let queued = state.queuedListingID { removeWaitingListing(queued) }
            if let row = state.listingRowID { listingPlacingEnded(row, saved: true, piece: saved) }
            if let pending = state.pendingModel {
                // The owner's turn and outline go back to the catalog entry now that the piece is saved (decision 835).
                if let listing = pending.listing, let catalog = listingServices?.catalog {
                    let bounds = pending.outlineBounds.map { (min: $0.min, max: $0.max) }
                    StudioModel.saveFront(
                        listing, yaw: listing.yawDegrees, outline: pending.outline, bounds: bounds, catalog: catalog)
                }
                startAttach(pending, to: saved)
            }
            // A new piece is judged once, after its model lands, when the owner has chosen the judge's model
            // (decisions 1062 and 1069).
            judgeStyleAfterSave(saved.id, isNew: state.pieceID == nil, modelChanged: state.pendingModel != nil)
        }

        /// Waits for a pending model being attached after a save, for tests and screenshots.
        func waitForPendingAttach() async {
            await pendingAttach?.value
        }

        func setStatus(_ status: Piece.Status, of id: String) throws {
            guard !refusesWhileHouseMoves() else { return }
            try pieceCatalog.setStatus(status, of: id)
            closePiecePicker()
            reloadPieces(readingPlacements: false)
        }

        /// Copies a dropped model in and checks it, both off the main actor (the plan review's M9). It is not a page's
        /// model, so what the piece said of the earlier one's finish and mirror goes (decision 2010). Refused while a model
        /// is still being added to the piece, which would replace this one when it lands (decision 2012).
        func attachModel(from url: URL, to id: String) async {
            // A save under way would stop at a sheet that is attaching (decision 1539).
            if pieceSheet?.pieceID == id, pieceSheet?.isSaving == true {
                notice = Notice(message: "The piece is being saved; drop the model again in a moment.")
                return
            }
            guard !refusesWhileHouseMoves() else { return }
            guard !isAttachingModel(to: id), pieceSheet?.pieceID != id || pieceSheet?.isAttaching != true else {
                notice = Notice(message: PieceSheetText.stillAttaching)
                return
            }
            if pieceSheet?.pieceID == id { pieceSheet?.isAttaching = true }
            await attach(to: id) { [self] in await copyDroppedModel(from: url, to: id) }.value
        }

        private func copyDroppedModel(from url: URL, to id: String) async {
            let catalog = pieceCatalog
            let outcome = await Task.detached(executorPreference: USDWork.executor, priority: .userInitiated) {
                () -> Result<(Piece, Result<PieceModelCheck, PieceModelError>), PieceCatalogError> in
                do throws(PieceCatalogError) {
                    let piece = try catalog.attachModel(from: url, to: id, clearingFinishes: true)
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
                attachProblems[id] = nil
                discardAttachRetry(of: id)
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
            if case .success = outcome { judgeStyleAfterSave(id, isNew: false, modelChanged: true) }
            await waitForModelChecks()
        }

        // MARK: Deleting (decisions 660 to 665)

        /// Whether the piece may be deleted now: it is in the catalog, no deletion is under way, the window is editing
        /// (not Compare All or an import, and no piece picker or Send sheet is up), no item or piece is being dragged
        /// and Add to Room is not searching, no capture, listing, retexture, designer or critique sheet is up, and the
        /// only piece sheet up, if any, is this piece's own with nothing being read or attached (decision 664).
        func canDeletePiece(_ id: String) -> Bool {
            guard !isDeletingPiece, pieces.contains(where: { $0.id == id }), !editsAreOff, !isDragging,
                draggedPieceID == nil, findingRoom == nil, captureSheet == nil, listingSheet == nil, retexture == nil,
                designerSheet == nil, critiqueSheet == nil
            else { return false }
            if let sheet = pieceSheet {
                // Not while Save stores a crop, which a sheet gone would leave unnamed (decision 1198).
                return sheet.pieceID == id && !sheet.isAttaching && !sheet.isExtracting && !sheet.isSaving
            }
            return true
        }

        /// Asks to delete the piece: the confirmation comes up, naming it and where it is placed.
        func requestPieceDeletion(_ id: String) {
            guard canDeletePiece(id), let piece = pieces.first(where: { $0.id == id }) else { return }
            pieceDeletionHasSavedModel = hasSavedModel(for: piece)
            pendingPieceDeletion = id
        }

        /// The confirmation's question and message for the piece asked about; `nil` when none is.
        var pieceDeletionText: (question: String, message: String)? {
            guard let id = pendingPieceDeletion, let piece = pieces.first(where: { $0.id == id }) else { return nil }
            return (
                PieceDeletionText.question(piece),
                PieceDeletionText.message(
                    piece, placements: piecePlacements[id] ?? [], hasSavedModel: pieceDeletionHasSavedModel)
            )
        }

        /// Whether this Mac's product catalog has the model of the product `piece` was made from. The catalog is each
        /// Mac's own, while the house may be shared (decision 2013).
        private func hasSavedModel(for piece: Piece) -> Bool {
            guard let entryID = piece.catalogEntryID, let catalog = listingServices?.catalog,
                let entry = (try? catalog.entries())?.first(where: { $0.id == entryID })
            else { return false }
            return catalog.modelURL(for: entry) != nil
        }

        /// Deletes the piece (decision 660): each open layout that names it is cleared through its own session as one
        /// undoable step, "Clear <name>"; then, off the main actor, every other layout of the house is cleared with its
        /// history, and the piece and its models leave the catalog. When a layout cannot be cleared the piece is kept
        /// and the notice names the layout. A model still being added to the piece lands first.
        func deletePiece(_ id: String) async {
            pendingPieceDeletion = nil
            guard canDeletePiece(id), let piece = pieces.first(where: { $0.id == id }) else { return }
            isDeletingPiece = true
            defer { isDeletingPiece = false }
            while let attach = attaches[id] { await attach.task.value }
            if pieceSheet?.pieceID == id { dismissPieceSheet() }
            await waitForQueuedCommits()
            let name = PieceDeletion.stepName(pieceName: piece.name)
            var kept: [String] = []
            for key in sessions.keys.sorted() {
                guard let session = sessions[key], session.layout.items.contains(where: { $0.pieceID == id }) else {
                    continue
                }
                let parts = key.split(separator: "/", maxSplits: 1).map(String.init)
                guard parts.count == 2 else { continue }
                await commit(to: CommitTarget(room: parts[0], variant: parts[1]), source: .other) {
                    session throws(EditSessionError) in
                    try session.replace(
                        with: PieceDeletion.clearing(id, from: session.layout), named: name, actor: .user)
                }
                if sessions[key]?.layout.items.contains(where: { $0.pieceID == id }) == true {
                    kept.append("\(parts[0]) · \(parts[1])")
                }
            }
            if !kept.isEmpty {
                notice = Notice(
                    message: "“\(piece.name)” was kept: \(kept.joined(separator: ", ")) could not be changed.")
                readPlacements()
                return
            }
            let house = house
            let skipping = Set(sessions.keys)
            let profiles = StudioModel.profiles(in: playbook)
            let outcome = await Task.detached(priority: .userInitiated) {
                PieceDeletion.delete(id, house: house, skipping: skipping, profiles: profiles)
            }.value
            if !outcome.failures.isEmpty {
                notice = Notice(
                    message: "“\(piece.name)” was kept: " + outcome.failures.joined(separator: "; ")
                        + ". The other layouts no longer name it.")
            } else if let problem = outcome.catalogProblem {
                notice = Notice(message: "“\(piece.name)” was not deleted: \(problem)")
            } else {
                discardAttachRetry(of: id)
                attachProblems[id] = nil
            }
            closePiecePicker()
            reloadPieces()
            // The strip's layouts not open were changed on disk; draw them again.
            if let selectedRoom, outcome.cleared.contains(where: { $0.hasPrefix("\(selectedRoom)/") }) {
                refreshThumbnails()
            }
        }

        func detachModel(from id: String) throws {
            guard !refusesWhileHouseMoves() else { return }
            try pieceCatalog.detachModel(from: id)
            if pieceSheet?.pieceID == id {
                pieceSheet?.modelCheck = nil
                pieceSheet?.modelProblem = nil
            }
            reloadPieces(readingPlacements: false)
        }
    }

    extension StudioModel.PieceSheetState {
        /// Why Read Page may not take this new piece's sheet away: a finished capture's model or a picture would go with it
        /// (decision 2008). `nil` when it may.
        var readPageBlock: String? {
            if pendingModel != nil { return PieceSheetText.pageWouldReplaceModel }
            if art != nil || artRequest != nil || surfaceImage != nil { return PieceSheetText.pageWouldReplacePicture }
            return nil
        }

        /// Takes from `stored`, the piece as it is on disk, what changed since the sheet opened and the sheet did not
        /// change, and returns, in words, what both changed to different values. The sheet then stands over `stored`,
        /// so the next Save writes its own values for those (decision 1564).
        fileprivate mutating func takeChanges(to stored: Piece) -> [String] {
            guard let opened = openedPiece else { return [] }
            var conflicts = form.conflicts(from: opened, with: stored).map(\.words)
            form.takeChanges(from: opened, to: stored)
            if surfaceImage == opened.surfaceImage {
                surfaceImage = stored.surfaceImage
            } else if stored.surfaceImage != opened.surfaceImage, stored.surfaceImage != surfaceImage {
                conflicts.append("image")
            }
            openedPiece = stored
            return conflicts
        }
    }
#endif
