#if os(macOS)
    import AtelierCore
    import AtelierStudio
    import AtelierUSD
    import CoreGraphics
    import Foundation

    extension StudioModel {
        /// Retexture with Tripo… (decision 568): a paid retexture of a piece's original model, offered beside the Mac's own
        /// finish in the placing step or a page-finished piece's sheet, shown in place of that sheet's content: its
        /// price asked first, then its progress, then the two results side by side, one of which the owner keeps.
        struct RetextureState: Equatable {
            enum Target: Equatable {
                /// The listing's placing step.
                case placing
                /// A saved piece's sheet.
                case piece(String)
            }

            enum Phase: Equatable {
                /// Reading the price and the month's spend.
                case asking
                case offering(RetextureOffer)
                case running(GenerationProgress)
                case comparing(Comparison)
                case failed(String)
            }

            /// The two results: the Mac's finish and the service's, each drawn at the piece's turn.
            struct Comparison: Equatable {
                /// The retextured model, mirrored as the Mac's finish is.
                var working: URL
                var full: URL?
                var record: RetextureRecord
                /// The pending record, kept until the owner chooses (decision 1610).
                var pending: PendingGeneration
                var local: CGImage?
                var retextured: CGImage?

                static func == (lhs: Comparison, rhs: Comparison) -> Bool {
                    lhs.working == rhs.working && lhs.full == rhs.full && lhs.record == rhs.record
                        && lhs.pending == rhs.pending && lhs.local === rhs.local && lhs.retextured === rhs.retextured
                }
            }

            var id = UUID()
            var target: Target
            var entry: CatalogEntry
            var prompt: RetexturePrompt
            /// Whether the Mac's finish is mirrored, which the service's then is too.
            var mirrored: Bool
            /// The turn both are drawn at and the service's model is placed at.
            var yawDegrees: Double
            /// The Mac's result, drawn beside the service's, and the turn it is drawn at.
            var local: URL
            var localYawDegrees: Double
            /// Where the retexture's files are written: inside the placing step's work folder, or a folder of its own
            /// for a piece's sheet, which becomes the pending model's.
            var workFolder: URL
            var phase: Phase = .asking
        }

        /// Whether the retexture on screen, one from a piece's sheet, is with Tripo; an import's runs on its row.
        var isRetexturingOpenModel: Bool {
            if case .running? = retexture?.phase { true } else { false }
        }

        /// Whether the placing step offers Retexture with Tripo…: the Mac's finish is shown and a retexturer is set.
        var canRetexturePlacing: Bool {
            guard listingServices?.retexturer != nil, let listing = captureSheet?.listing,
                case .placing = captureSheet?.phase
            else { return false }
            return !listing.applied.isEmpty
        }

        /// Whether piece `id`'s sheet offers Retexture with Tripo…: its model has a page finish, or a retexture kept
        /// earlier, and its catalog entry is known.
        func canRetexturePiece(_ id: String) -> Bool {
            guard listingServices?.retexturer != nil, let piece = pieces.first(where: { $0.id == id }),
                piece.catalogEntryID != nil, piece.modelFile != nil, pieceSheet?.pendingModel == nil,
                pieceSheet?.isAttaching != true, !isAttachingModel(to: id)
            else { return false }
            return !(piece.finishes ?? []).isEmpty || piece.retexture != nil
        }

        /// Retexture with Tripo… in the placing step: the prompt from the finishes shown, the swatch or photo they used.
        func retexturePlacingModel() {
            guard canRetexturePlacing, let sheet = captureSheet, let listing = sheet.listing,
                case .placing(let placing) = sheet.phase
            else { return }
            startRetexture(
                RetextureState(
                    target: .placing, entry: listing.entry,
                    prompt: RetexturePrompt.make(finishes: listing.applied, kind: listing.kind),
                    mirrored: listing.mirrored, yawDegrees: placing.yawDegrees, local: listing.sourceWorking,
                    localYawDegrees: placing.yawDegrees,
                    workFolder: sheet.workFolder.appending(path: "retexture-\(UUID().uuidString)")),
                finishes: listing.applied)
        }

        /// Retexture with Tripo… in piece `id`'s sheet: the prompt from the finishes it was saved with, or the words of
        /// the retexture kept earlier; the piece's own model, already turned, drawn beside the service's.
        func retexturePiece(_ id: String) {
            guard canRetexturePiece(id), let services = listingServices,
                let piece = pieces.first(where: { $0.id == id }), let entryID = piece.catalogEntryID,
                case .success(let local) = pieceCatalog.modelURL(for: piece)
            else { return }
            guard let entry = (try? services.catalog.entries())?.first(where: { $0.id == entryID }) else {
                pieceSheet?.modelProblem =
                    "The piece's catalog entry could not be found, so its model cannot be retextured."
                return
            }
            let finishes = piece.finishes ?? []
            var prompt = RetexturePrompt.make(finishes: finishes, kind: piece.kind)
            if finishes.isEmpty, let earlier = piece.retexture {
                prompt = RetexturePrompt(
                    text: earlier.prompt,
                    imageRole: earlier.imageURL == nil ? nil : (earlier.imageRole == .view ? .view : .style),
                    imageSource: earlier.imageURL)
            }
            let folder = FileManager.default.temporaryDirectory
                .appending(path: StudioModel.listingFolderPrefix + "retexture-" + UUID().uuidString)
            startRetexture(
                RetextureState(
                    target: .piece(id), entry: entry, prompt: prompt, mirrored: piece.mirrored == true,
                    yawDegrees: entry.frontTurnDegrees, local: local, localYawDegrees: 0, workFolder: folder),
                finishes: finishes)
        }

        /// Downloads the image the prompt names (the page's swatch or photo, cached where the Mac's finish left it)
        /// and asks for the price.
        private func startRetexture(_ state: RetextureState, finishes: [AppliedFinish]) {
            guard let services = listingServices else { return }
            retexture = state
            let id = state.id
            retextureTask = Task {
                var prompt = state.prompt
                if let source = prompt.imageSource, let url = URL(string: source) {
                    let cache =
                        state.target == .placing
                        ? state.workFolder.deletingLastPathComponent() : state.workFolder
                    if let file = await ListingJob.finishSource(url, services: services, workFolder: cache) {
                        prompt.image = file
                    } else {
                        // Without the image the words alone go.
                        prompt = RetexturePrompt(text: prompt.text)
                    }
                    if prompt.image != nil, prompt.imageRole == nil { prompt.imageRole = .style }
                }
                let job = RetextureJob(
                    entry: state.entry, prompt: prompt, services: services, workFolder: state.workFolder)
                guard retexture?.id == id else { return }
                retexture?.prompt = prompt
                retextureJob = job
                if isRetexturedInAnImport(state.entry, prompt: prompt) {
                    retexture?.phase = .failed(RetextureText.underWayLine)
                    return
                }
                do throws(ListingFailure) {
                    var offer = try await job.offer()
                    // One dismissed a moment ago may still be sending: its record says more once it has ended.
                    if offer.earlier?.isConfirmed == false, !endingRetextures.isEmpty {
                        for ending in endingRetextures.values { await ending.value }
                        offer = try await job.offer()
                    }
                    guard retexture?.id == id else { return }
                    retexture?.phase = .offering(offer)
                } catch {
                    guard retexture?.id == id else { return }
                    retexture?.phase = .failed(error.description)
                }
            }
        }

        /// Whether an import is retexturing `entry` with `prompt`'s words, or waits for the owner to compare the result:
        /// it is that import's to finish, so it is neither offered nor discarded elsewhere (decision 1616).
        private func isRetexturedInAnImport(_ entry: CatalogEntry, prompt: RetexturePrompt) -> Bool {
            listingRows.contains { row in
                guard let other = row.stashedRetexture, other.entry.id == entry.id, other.prompt.text == prompt.text
                else { return false }
                switch row.phase {
                case .retexturing: return true
                case .retextured: if case .comparing = other.phase { return true } else { return false }
                default: return false
                }
            }
        }

        /// Discards the earlier retexture the offer shows, counted as charged unless already settled, and asks
        /// for the price again (decision 600).
        func discardEarlierRetexture() {
            guard let state = retexture, case .offering(let offer) = state.phase, let earlier = offer.earlier,
                let job = retextureJob
            else { return }
            let id = state.id
            retexture?.phase = .asking
            retextureTask = Task {
                if !(await job.discard(earlier)) {
                    // Gone already, and settled when it went: nothing is settled again (decision 1613).
                    notice = Notice(message: "The earlier retexture is gone already; nothing more is counted.")
                }
                do throws(ListingFailure) {
                    let again = try await job.offer(quality: offer.quality)
                    guard retexture?.id == id else { return }
                    retexture?.phase = .offering(again)
                } catch {
                    guard retexture?.id == id else { return }
                    retexture?.phase = .failed(error.description)
                }
            }
        }

        /// The owner's consent to the price shown: the retexture paid for (or the earlier one downloaded), mirrored as
        /// the Mac's finish is, and both drawn side by side. From an import's placing step it runs in the background:
        /// the placing step is set aside on the import's row, which shows the progress and asks for the comparison
        /// when it is back (decision 615). Nothing starts once the app is quitting (decision 1341).
        func confirmRetexture() {
            guard !isStoppingToQuit else { return }
            guard let state = retexture, case .offering(let offer) = state.phase, let job = retextureJob else { return }
            if RetextureText.overCap(offer) || RetextureText.mustDiscard(offer) { return }
            if isRetexturedInAnImport(state.entry, prompt: offer.prompt) {
                retexture?.phase = .failed(RetextureText.underWayLine)
                return
            }
            if state.target == .placing, let rowID = captureSheet?.returnTo?.listingRowID, listingRow(rowID) != nil {
                retextureInBackground(state, offer: offer, job: job, row: rowID)
                return
            }
            let id = state.id
            retexture?.phase = .running(GenerationProgress(fraction: 0, status: "submitting"))
            let finisher = listingServices?.finisher
            retextureTask = Task {
                let phase = await Self.performRetexture(state, offer: offer, job: job, finisher: finisher) { progress in
                    Task { @MainActor [weak self] in
                        guard let self, self.retexture?.id == id, case .running = self.retexture?.phase else { return }
                        self.retexture?.phase = .running(progress)
                    }
                }
                guard retexture?.id == id else { return }
                retexture?.phase = phase
            }
        }

        /// Runs the retexture of an import's placing step as row `rowID`'s work: the placing step and the retexture
        /// are set aside on the row, the sheet goes down, and the row shows Tripo's progress (decision 615).
        private func retextureInBackground(
            _ state: RetextureState, offer: RetextureOffer, job: RetextureJob, row rowID: UUID
        ) {
            var running = state
            running.phase = .running(GenerationProgress(fraction: 0, status: "submitting"))
            let stashed = captureSheet
            updateListingRow(rowID) {
                $0.stashedCapture = stashed
                $0.stashedRetexture = running
                $0.phase = .retexturing(GenerationProgress(fraction: 0, status: "submitting"))
            }
            // The sheet goes down into the row (decision 700); its work folder stays, since the placing step comes back.
            importSheetWentDown(.setAside, row: rowID)
            capturePlacingTask?.cancel()
            capturePreviewTask?.cancel()
            captureSheet = nil
            capturePreview = nil
            captureBeforePreview = nil
            retexture = nil
            retextureJob = nil
            retextureTask = nil
            let finisher = listingServices?.finisher
            runListing(rowID) { studio in
                let phase = await Self.performRetexture(state, offer: offer, job: job, finisher: finisher) {
                    [weak studio] progress in
                    Task { @MainActor in
                        guard let studio, case .retexturing? = studio.listingRow(rowID)?.phase else { return }
                        studio.updateListingRow(rowID) { $0.phase = .retexturing(progress) }
                    }
                }
                guard studio.listingRow(rowID) != nil else { return }
                if studio.listingStopping.contains(rowID) {
                    studio.endListingRow(rowID)
                    // What was paid for is said, and found by the next try (decision 1610).
                    let kept =
                        (try? studio.listingServices?.catalog.pendingRetextures(of: state.entry.id, now: Date()))?
                        .first { $0.prompt == offer.prompt.text }
                    if let kept {
                        studio.showChargeNotice(
                            kept.canRetry ? RetextureText.canceledLine : RetextureJob.unfinishableReason(kept),
                            in: rowID)
                    }
                    return
                }
                studio.updateListingRow(rowID) {
                    $0.stashedRetexture?.phase = phase
                    $0.phase = .retextured
                }
            }
        }

        /// Opens row `rowID`'s retexture once it is back: the placing step it was set aside from, with the comparison,
        /// or why it failed, over it (decision 615).
        func reopenRetexture(_ rowID: UUID) {
            guard let row = listingRow(rowID), case .retextured = row.phase, let stash = row.stashedCapture,
                let state = row.stashedRetexture
            else { return }
            updateListingRow(rowID) {
                $0.stashedCapture = nil
                $0.stashedRetexture = nil
                $0.phase = .placing
            }
            captureSheet = stash
            retexture = state
            retextureJob = nil
            if case .placing(let placing) = stash.phase, let listing = stash.listing {
                beginPlacing(
                    working: listing.sourceWorking, full: listing.sourceFull, isPhoneModel: false, skippedPhotos: 0,
                    startingYaw: placing.yawDegrees, before: listing.available.isEmpty ? nil : listing.originalWorking)
            }
        }

        /// The retexture run, mirrored as the Mac's finish is, and both drawn: the comparison, or why it failed.
        private static func performRetexture(
            _ state: RetextureState, offer: RetextureOffer, job: RetextureJob, finisher: (any ModelFinishing)?,
            progress: @escaping @Sendable (GenerationProgress) -> Void
        ) async -> RetextureState.Phase {
            let model: RetexturedModel
            do throws(ListingFailure) {
                model = try await job.run(offer, progress: progress)
            } catch {
                return .failed(error == .canceledAfterCharge ? RetextureText.canceledLine : error.description)
            }
            var working = model.working
            var full = model.full
            if state.mirrored, let finisher {
                do throws(ModelFinishError) {
                    let mirrored = try await finisher.finish(
                        working: working, full: full,
                        request: FinishRequest(mirror: true, frontTurnDegrees: model.frontTurnDegrees),
                        workFolder: state.workFolder)
                    working = mirrored.working
                    full = mirrored.full
                } catch {
                    return .failed("Tripo's model could not be mirrored: \(error.description)")
                }
            }
            let (local, retextured) = await drawComparison(state, retextured: working)
            return .comparing(
                RetextureState.Comparison(
                    working: working, full: full, record: model.record, pending: model.pending, local: local,
                    retextured: retextured))
        }

        /// The Mac's result and the service's, stood up and drawn at the piece's turn, off the main actor.
        private nonisolated static func drawComparison(_ state: RetextureState, retextured: URL) async -> (
            CGImage?, CGImage?
        ) {
            await Task.detached(executorPreference: USDWork.executor, priority: .userInitiated) {
                () -> (CGImage?, CGImage?) in
                func draw(_ model: URL, yaw: Double) async -> CGImage? {
                    guard let preview = ModelPreview.upright(modelAt: model, in: state.workFolder) else { return nil }
                    return await preview.image(turnedBy: yaw, size: CGSize(width: 230, height: 190), scale: 2)
                }
                return (
                    await draw(state.local, yaw: state.localYawDegrees), await draw(retextured, yaw: state.yawDegrees)
                )
            }.value
        }

        /// Keep Tripo's: in the placing step, the service's model placed at the same turn in place of the Mac's
        /// finish, which is cleared; in a piece's sheet, the service's model becomes the pending model, scaled to the
        /// piece's size when the piece is saved. Its pending record goes only once the piece has the model, so a sheet
        /// closed without saving, or a model that cannot be read, loses nothing (decision 1610). The sheet is attaching
        /// until the model is ready, so Save waits for it (decision 2011).
        func keepRetexture() async {
            guard let state = retexture, case .comparing(let comparison) = state.phase else { return }
            retexture = nil
            retextureJob = nil
            switch state.target {
            case .placing:
                guard var listing = captureSheet?.listing else { return }
                listing.sourceWorking = comparison.working
                listing.sourceFull = comparison.full
                listing.mirrored = state.mirrored
                listing.applied = []
                listing.parts = []
                listing.available = []
                listing.retexture = comparison.record
                listing.retexturePending = comparison.pending
                captureSheet?.listing = listing
                captureSheet?.source = .model(comparison.working)
                captureSheet?.notes = [RetextureText.keptLine(comparison.record)]
                beginPlacing(
                    working: comparison.working, full: comparison.full, isPhoneModel: false, skippedPhotos: 0,
                    startingYaw: state.yawDegrees)
            case .piece(let id):
                let sheet = pieceSheet?.id
                let folder = state.workFolder
                guard let services = listingServices, let original = services.catalog.modelURL(for: state.entry)
                else {
                    try? FileManager.default.removeItem(at: folder)
                    pieceSheet?.modelProblem = RetextureText.originalGoneLine
                    return
                }
                pieceSheet?.isAttaching = true
                var attachment = ListingAttachment(
                    entryID: state.entry.id, sourceWorking: comparison.working, sourceFull: comparison.full,
                    yawDegrees: state.yawDegrees, originalWorking: original,
                    originalFull: services.catalog.fullModelURL(for: state.entry),
                    frontTurnDegrees: state.entry.frontTurnDegrees, selection: state.entry.selection,
                    modelHand: state.entry.modelHand, kind: pieces.first { $0.id == id }?.kind, entry: state.entry,
                    listing: nil)
                attachment.mirrored = state.mirrored
                attachment.retexture = comparison.record
                attachment.retexturePending = comparison.pending
                let pending = await Task.detached(executorPreference: USDWork.executor, priority: .userInitiated) {
                    () -> PendingModel? in
                    let working = folder.appending(path: "piece.usdz")
                    guard
                        let measured = try? PieceModelNormalizer.write(
                            modelAt: comparison.working, turnedBy: state.yawDegrees, to: working)
                    else { return nil }
                    let shape = try? PieceModelCheck.shape(modelAt: working)
                    return PendingModel(
                        working: working, full: nil, size: measured.bounds,
                        outline: shape.flatMap { PlanOutline.trace(triangles: $0.triangles) },
                        outlineBounds: shape.map { PendingModel.BoundsBox(min: $0.bounds.min, max: $0.bounds.max) },
                        isPhoneModel: false, workFolder: folder, triangles: shape?.triangles.count ?? 0,
                        listing: attachment)
                }.value
                guard let sheet, pieceSheet?.id == sheet else {
                    try? FileManager.default.removeItem(at: folder)
                    notice = Notice(message: RetextureText.sheetClosedLine)
                    return
                }
                pieceSheet?.isAttaching = false
                guard let pending else {
                    try? FileManager.default.removeItem(at: folder)
                    pieceSheet?.modelProblem =
                        "Tripo's model could not be read. Retexture with Tripo… downloads it again without paying again."
                    return
                }
                pieceSheet?.pendingModel = pending
            }
        }

        /// Keep Drawing Room's: the owner gives up the service's model, so its pending record goes too.
        func declineRetexture() {
            if case .comparing(let comparison)? = retexture?.phase {
                listingServices?.catalog.forgetPending(comparison.pending)
            }
            dismissRetexture()
        }

        /// Cancel or Close, or the sheet under it closed: a retexture already sent stays pending, its result not yet
        /// chosen included, and is downloaded by the next try of the same, without paying again. A step under way still
        /// uses the work folder, so the folder goes when the step ends (decision 1610): the task returned, or `nil` when
        /// none ran.
        @discardableResult
        func dismissRetexture() -> Task<Void, Never>? {
            guard let state = retexture else { return nil }
            let task = retextureTask
            retextureTask = nil
            retextureJob = nil
            retexture = nil
            guard let task else {
                try? FileManager.default.removeItem(at: state.workFolder)
                return nil
            }
            task.cancel()
            let ending = Task {
                await task.value
                try? FileManager.default.removeItem(at: state.workFolder)
                endingRetextures[state.id] = nil
            }
            endingRetextures[state.id] = ending
            return ending
        }

        /// Waits for the retexture's step under way, for tests and screenshots.
        func waitForRetexture() async {
            while let task = retextureTask {
                await task.value
                if retextureTask == task { break }
            }
            for ending in endingRetextures.values { await ending.value }
        }
    }

    /// The retexture's words.
    enum RetextureText {
        static let explanation =
            "Tripo paints new textures onto the piece's original model, which is kept. You see its result beside "
            + "Drawing Room's and keep one."

        static func askLine(_ prompt: RetexturePrompt) -> String {
            switch prompt.imageRole {
            case .style?: "Asks for: \(prompt.text) With the page's swatch of the fabric."
            case .view?: "Asks for: the page's photo of the fabric, in place of words."
            case nil: "Asks for: \(prompt.text)"
            }
        }

        /// What is said of a retexture paid for and not kept yet, stopped or canceled.
        static let canceledLine =
            "Tripo charges for this retexture; Drawing Room downloads it the next time you retexture this piece the same "
            + "way, within 7 days."

        /// What is said when the piece's sheet closed while the model kept was being prepared (decision 2011).
        static let sheetClosedLine =
            "The piece's sheet closed before Tripo's model was ready, so the piece was not changed. Retexture with "
            + "Tripo… in the piece's sheet downloads the model again without paying again, within 7 days of paying for it."

        /// What the piece's sheet says when the product's saved model is gone, so the retexture kept cannot be placed.
        static let originalGoneLine =
            "The product's saved model could not be found, so Tripo's model was not used. Once the saved model is back, "
            + "Retexture with Tripo… downloads Tripo's again without paying again, within 7 days of paying for it."

        /// Why the same retexture is not offered beside an import's (decision 1616).
        static let underWayLine =
            "This model is being retextured the same way in another import. Compare the result there."

        static func priceLine(_ offer: RetextureOffer) -> String {
            if let earlier = offer.earlier, !earlier.canRetry {
                return RetextureJob.unfinishableReason(earlier) + " Discard it to retexture again for "
                    + "\(offer.estimate.words); this month: \(offer.monthToDate.words) of the \(offer.cap.words) cap."
            }
            if let earlier = offer.earlier {
                return
                    "A retexture of this piece paid for earlier (\((earlier.chargedCost ?? earlier.estimate).words)) "
                    + "is waiting to be downloaded. Downloading it costs nothing more."
            }
            return
                "Costs \(offer.estimate.words). This month: \(offer.monthToDate.words) of the \(offer.cap.words) cap."
        }

        static func overCap(_ offer: RetextureOffer) -> Bool {
            offer.earlier?.canRetry != true && offer.monthToDate.amount + offer.estimate.amount > offer.cap.amount
        }

        /// Whether the offer waits on the owner discarding an earlier retexture that cannot be downloaded.
        static func mustDiscard(_ offer: RetextureOffer) -> Bool {
            offer.earlier.map { !$0.canRetry } ?? false
        }

        static func keptLine(_ record: RetextureRecord) -> String {
            "Textured by \(record.service == "tripo" ? "Tripo" : record.service) for \(record.cost.words), in place of "
                + "Drawing Room's finish."
        }
    }
#endif
