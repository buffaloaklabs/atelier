#if os(macOS)
    import AtelierCore
    import AtelierStudio
    import AtelierUSD
    import Foundation

    extension StudioModel {
        /// Add from Product Page… (decision 448): the page read, its model found or made, then the capture sheet's
        /// placing step and the piece sheet with the page's proposal.
        struct ListingSheetState: Equatable {
            enum Phase: Equatable {
                /// Waiting for the product page's address.
                case entering
                case reading
                /// The page read, and the model search's result once it is done.
                case review(ListingReview, ModelSearch?)
                case findingModel(String)
                /// A paid generation offered: the photo chosen, `nil` when none is.
                case offer(GenerationOffer, selected: Int?)
                case generating(GenerationProgress, canCancel: Bool)
                case failed(String)
            }

            var id = UUID()
            var url: URL
            var phase: Phase
            /// The page's review, kept through the later phases.
            var review: ListingReview?
            /// The entry whose model the piece takes.
            var entry: CatalogEntry?
            /// The search's notes and the generation's, shown under the model line.
            var notes: [String] = []
            var workFolder: URL
            var problem: String?
            /// The waiting product the sheet reads, from Send to Drawing Room's queue; `nil` for a pasted address.
            var queuedID: UUID?
        }

        /// What a piece made from a listing keeps of it: the catalog entry, its models and the owner's turn; the house
        /// copies are written from these, scaled to the piece's size, when the piece is saved (decision 439).
        struct ListingAttachment: Equatable {
            var entryID: String
            /// The models placed and copied into the house: the catalog's, or their finished copies (decision 545).
            var sourceWorking: URL
            var sourceFull: URL?
            var yawDegrees: Double
            /// The catalog's models, which Mirror finishes again from, so mirroring twice is the original.
            var originalWorking: URL
            var originalFull: URL?
            /// The catalog entry's turn, the frame the mirror is made in.
            var frontTurnDegrees: Double
            var mirrored = false
            /// The hand the page chose, the hand the catalog's model shows, and the kind, for the hand line.
            var selection: ProductSelection?
            var modelHand: Handedness?
            var kind: FurnitureKind?
            /// The entry and the page, which finishing again reads (decision 547).
            var entry: CatalogEntry
            var listing: ProductListing?
            /// The finishes the page's selection asks for, the parts that can be turned on and off, those turned on,
            /// and the finishes baked, which the piece saves.
            var choice = FinishPlan.Choice(sentences: [])
            var available: Set<AppliedFinish.Part> = []
            var parts = Set(AppliedFinish.Part.allCases)
            var applied: [AppliedFinish] = []
            /// The paid retexture kept in place of the Mac's finish (decision 568), which the piece saves.
            var retexture: RetextureRecord?
        }

        /// The prefix of every listing's work folder in the temporary directory, removed and swept as a capture's are.
        nonisolated static let listingFolderPrefix = "DrawingRoom-listing-"

        /// Whether Add from Product Page… may start: services are set and no other sheet holds the window.
        var canAddFromProductPage: Bool {
            listingServices != nil && listingSheet == nil && canImportCapture && pieceSheet == nil
        }

        /// Opens the listing sheet, asking for the product page's address.
        func openListing() {
            guard canAddFromProductPage else { return }
            let folder = FileManager.default.temporaryDirectory
                .appending(path: StudioModel.listingFolderPrefix + UUID().uuidString, directoryHint: .isDirectory)
            listingSheet = ListingSheetState(
                url: URL(string: "https://example.com")!, phase: .entering, workFolder: folder)
        }

        /// Reads the address typed into the sheet; one that is not a web address says so.
        func readListing(address: String) {
            let trimmed = address.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let url = URL(string: trimmed), url.scheme == "https" || url.scheme == "http", url.host() != nil
            else {
                listingSheet?.problem = PageLoadError.notAWebAddress.description
                return
            }
            if case .entering? = listingSheet?.phase { listingSheet = nil }
            startListing(url: url)
        }

        /// The piece sheet's Read Page: closes the sheet and reads the page, whose proposal fills a new one.
        func readListingFromPieceSheet(address: String) {
            guard listingServices != nil, pieceSheet?.pieceID == nil else { return }
            readListing(address: address)
        }

        /// Opens the listing sheet over `url` and reads the page; given a `pageLoader` for a page captured in Safari
        /// (`SnapshotPageLoader`), reads that page and never loads it again, keeping the waiting product's `queuedID`
        /// (decision 506).
        func startListing(url: URL, pageLoader: (any ProductPageLoading)? = nil, queuedID: UUID? = nil) {
            guard var services = listingServices, listingSheet == nil, captureSheet == nil else { return }
            if let pageLoader { services.pageLoader = pageLoader }
            guard url.scheme == "https" || url.scheme == "http", url.host() != nil else {
                notice = Notice(message: PageLoadError.notAWebAddress.description)
                return
            }
            if pieceSheet != nil { dismissPieceSheet() }
            let folder = FileManager.default.temporaryDirectory
                .appending(path: StudioModel.listingFolderPrefix + UUID().uuidString, directoryHint: .isDirectory)
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let state = ListingSheetState(url: url, phase: .reading, workFolder: folder, queuedID: queuedID)
            listingSheet = state
            let job = ListingJob(url: url, services: services, workFolder: folder)
            listingJob = job
            let id = state.id
            let model = pieceExtractor?.modelNames.first
            listingTask = Task {
                do throws(ListingFailure) {
                    let review = try await job.read(extractionModel: model)
                    guard listingSheet?.id == id else { return }
                    listingSheet?.review = review
                    listingSheet?.phase = .findingModel("Looking for a model…")
                    let search = await job.findModel { [weak self] step in
                        Task { @MainActor in
                            guard let self, self.listingSheet?.id == id, case .findingModel = self.listingSheet?.phase
                            else { return }
                            self.listingSheet?.phase = .findingModel(step)
                        }
                    }
                    guard listingSheet?.id == id else { return }
                    show(search, review: review)
                } catch {
                    guard listingSheet?.id == id else { return }
                    listingSheet?.phase = .failed(error.description)
                }
                if listingSheet?.id == id { listingTask = nil }
            }
        }

        private func show(_ search: ModelSearch, review: ListingReview) {
            // The page's reading and the search may say the same thing ("The page has no 3D model."): once each.
            var seen: Set<String> = []
            listingSheet?.notes = (review.notes + search.notes).filter { seen.insert($0).inserted }
            listingSheet?.entry = search.entry
            if case .offerGeneration(let offer) = search.result {
                listingSheet?.phase = .offer(offer, selected: offer.preselected)
            } else {
                listingSheet?.phase = .review(review, search)
            }
        }

        /// Takes the catalog's entry from the same page as this product's model, as the owner judged it the same; its
        /// identifiers are not merged (decision 453).
        func useSamePageEntry() {
            guard let sheet = listingSheet, let review = sheet.review, case .review(_, let search?) = sheet.phase,
                case .samePageEntry(let entry) = search.result
            else { return }
            listingSheet?.entry = entry
            listingSheet?.phase = .review(review, ModelSearch(result: .inCatalog(entry), notes: search.notes))
        }

        /// Passes over the catalog's entry from the same page and goes on looking.
        func lookPastSamePageEntry() {
            guard let job = listingJob, let sheet = listingSheet, let review = sheet.review,
                case .review(_, let search?) = sheet.phase, case .samePageEntry = search.result
            else { return }
            let id = sheet.id
            listingSheet?.phase = .findingModel("Looking for a model…")
            listingTask = Task {
                let search = await job.findModel(pastSamePage: true)
                guard listingSheet?.id == id else { return }
                show(search, review: review)
                if listingSheet?.id == id { listingTask = nil }
            }
        }

        /// Downloads the pending generation the search stopped at again (decision 453).
        func retryPendingGeneration() {
            guard let job = listingJob, let sheet = listingSheet, let review = sheet.review,
                case .review(_, let search?) = sheet.phase, case .pendingGeneration(let pending, _) = search.result,
                pending.canRetry
            else { return }
            let id = sheet.id
            listingSheet?.phase = .generating(GenerationProgress(fraction: 0, status: "Downloading"), canCancel: true)
            listingTask = Task {
                do throws(ListingFailure) {
                    let entry = try await job.retryPending(pending) { [weak self] progress in
                        Task { @MainActor in
                            guard let self, self.listingSheet?.id == id, case .generating = self.listingSheet?.phase
                            else { return }
                            self.listingSheet?.phase = .generating(progress, canCancel: true)
                        }
                    }
                    guard listingSheet?.id == id else { return }
                    listingSheet?.entry = entry
                    listingSheet?.phase = .review(review, ModelSearch(result: .generatedEarlier(entry), notes: []))
                } catch {
                    guard listingSheet?.id == id else { return }
                    if error == .canceledAfterCharge || error == .canceled {
                        closeListingSheet()
                        return
                    }
                    var still = pending
                    if case .modelUnusable = error { still.settled = true }
                    let reason = await job.pendingReason(still, "It could not be finished: \(error.description)")
                    guard listingSheet?.id == id else { return }
                    listingSheet?.phase = .review(
                        review,
                        ModelSearch(
                            result: .pendingGeneration(still, reason: reason),
                            notes: []))
                }
                if listingSheet?.id == id { listingTask = nil }
            }
        }

        /// Discards the pending generation the search stopped at, counted as charged unless already settled, and
        /// looks for a model again (decision 453).
        func discardPendingGeneration() {
            guard let job = listingJob, let sheet = listingSheet, let review = sheet.review,
                case .review(_, let search?) = sheet.phase, case .pendingGeneration(let pending, _) = search.result
            else { return }
            let id = sheet.id
            listingSheet?.phase = .findingModel("Looking for a model…")
            listingTask = Task {
                await job.discardPending(pending)
                let search = await job.findModel()
                guard listingSheet?.id == id else { return }
                show(search, review: review)
                if listingSheet?.id == id { listingTask = nil }
            }
        }

        /// Chooses photo `index` of the offer to generate from.
        func selectListingPhoto(_ index: Int) {
            guard case .offer(let offer, _)? = listingSheet?.phase, offer.photos.indices.contains(index) else { return }
            listingSheet?.phase = .offer(offer, selected: index)
        }

        /// The owner's own photos, dropped on the sheet when the page gave none or could not be read: offered for a
        /// generation.
        func dropListingPhotos(_ urls: [URL]) {
            guard let job = listingJob, let id = listingSheet?.id else { return }
            listingTask = Task {
                let offer = await job.offer(droppedPhotos: urls)
                guard listingSheet?.id == id else { return }
                if let offer {
                    listingSheet?.problem = nil
                    listingSheet?.phase = .offer(offer, selected: offer.preselected ?? 0)
                } else {
                    listingSheet?.problem = "None of the dropped files could be used to generate a model."
                }
                listingTask = nil
            }
        }

        /// Generates from the chosen photo at the offer's price: the owner's consent.
        func confirmGeneration() {
            guard let job = listingJob, let sheet = listingSheet, case .offer(_, let selected?) = sheet.phase else {
                return
            }
            let id = sheet.id
            listingSheet?.phase = .generating(GenerationProgress(fraction: 0, status: "Submitting"), canCancel: true)
            listingTask = Task {
                guard let consent = await job.confirm(photo: selected) else {
                    // The offer no longer holds the photo: back to the offer, so the sheet is never left submitting.
                    if listingSheet?.id == id { listingSheet?.phase = sheet.phase }
                    if listingSheet?.id == id { listingTask = nil }
                    return
                }
                do throws(ListingFailure) {
                    let entry = try await job.generate(consent) { [weak self] progress in
                        Task { @MainActor in
                            guard let self, self.listingSheet?.id == id, case .generating = self.listingSheet?.phase
                            else { return }
                            self.listingSheet?.phase = .generating(progress, canCancel: true)
                        }
                    }
                    guard listingSheet?.id == id else { return }
                    listingSheet?.entry = entry
                    if let review = listingSheet?.review {
                        listingSheet?.phase = .review(review, ModelSearch(result: .generated(entry), notes: []))
                    } else {
                        listingSheet?.phase = .review(
                            ListingReview(
                                listing: ProductListing(productURL: sheet.url.absoluteString),
                                proposal: PieceFormProposal(productURL: sheet.url.absoluteString), notes: []),
                            ModelSearch(result: .generated(entry), notes: []))
                    }
                } catch {
                    guard listingSheet?.id == id else { return }
                    if error == .canceledAfterCharge {
                        closeListingSheet()
                        notice = Notice(message: error.description)
                    } else if error == .canceled {
                        closeListingSheet()
                    } else {
                        listingSheet?.phase = .failed(error.description)
                    }
                }
                if listingSheet?.id == id { listingTask = nil }
            }
        }

        /// Downloads the library's model the owner accepted.
        func acceptLibraryOffer() {
            guard let job = listingJob, let sheet = listingSheet,
                case .review(let review, let search?) = sheet.phase, case .libraryMatch(let offer) = search.result
            else { return }
            let id = sheet.id
            listingSheet?.phase = .findingModel("Downloading the library's model…")
            listingTask = Task {
                do throws(ListingFailure) {
                    let entry = try await job.acceptLibrary(offer)
                    guard listingSheet?.id == id else { return }
                    listingSheet?.entry = entry
                    listingSheet?.phase = .review(review, ModelSearch(result: .fromPage(entry), notes: search.notes))
                } catch {
                    guard listingSheet?.id == id else { return }
                    listingSheet?.phase = .failed(error.description)
                }
                if listingSheet?.id == id { listingTask = nil }
            }
        }

        /// Cancel: stops what runs (a generation already submitted stays pending and is charged, P8) and closes the
        /// sheet, removing its files.
        func cancelListing() {
            let task = listingTask
            task?.cancel()
            if let sheet = listingSheet, case .generating = sheet.phase {
                // The generation's own task says what was kept, once the cancel reaches it.
                return
            }
            closeListingSheet()
        }

        func closeListingSheet() {
            guard let sheet = listingSheet else { return }
            listingSheet = nil
            listingJob = nil
            listingTask = nil
            if FileManager.default.fileExists(atPath: sheet.workFolder.path) {
                try? FileManager.default.removeItem(at: sheet.workFolder)
            }
        }

        /// Waits for the listing's work under way, for tests and screenshots.
        func waitForListing() async {
            while let task = listingTask {
                await task.value
                if listingTask == task { break }
            }
        }

        /// The piece sheet with the page's proposal applied, and the product page; it keeps the waiting product the
        /// listing read, which saving the piece removes (decision 506).
        private func pieceSheetProposing(_ review: ListingReview?, url: URL, queuedID: UUID?) -> PieceSheetState {
            var form = PieceForm(unit: preferredPieceUnit)
            if let review { form.apply(review.proposal) }
            if form.text(.productURL).isEmpty {
                form.set(.productURL, to: review?.listing.productURL ?? url.absoluteString)
            }
            return PieceSheetState(
                pieceID: nil, form: form, extractionNotes: review?.proposal.dropped ?? [], queuedListingID: queuedID,
                selection: review?.listing.selection)
        }

        /// Confirm Fields…: with a model, the capture sheet's placing step over the entry's models at its turn,
        /// finished first to the page's selection (mirrored to the hand chosen; decision 545); without one, the piece
        /// sheet with the proposal.
        func continueToPlacing() {
            guard let sheet = listingSheet else { return }
            let returnTo = pieceSheetProposing(sheet.review, url: sheet.url, queuedID: sheet.queuedID)
            guard let entry = sheet.entry, let services = listingServices,
                let working = services.catalog.modelURL(for: entry)
            else {
                closeListingSheet()
                pieceSheet = returnTo
                return
            }
            let full = services.catalog.fullModelURL(for: entry)
            let folder = sheet.workFolder
            listingSheet = nil
            listingJob = nil
            listingTask = nil
            let selection = sheet.review?.listing.selection
            let kind = returnTo.form.kind
            let attachment = ListingAttachment(
                entryID: entry.id, sourceWorking: working, sourceFull: full, yawDegrees: entry.frontTurnDegrees,
                originalWorking: working, originalFull: full, frontTurnDegrees: entry.frontTurnDegrees,
                selection: selection, modelHand: entry.modelHand, kind: kind, entry: entry,
                listing: sheet.review?.listing)
            captureSheet = CaptureSheetState(
                source: .model(working), phase: .finishing, returnTo: returnTo, workFolder: folder, listing: attachment)
            refinishPlacingModel(mirror: nil, parts: attachment.parts, yaw: Self.startingYaw(for: entry))
        }

        /// Mirror in the placing step: the catalog's models finished again with the mirror turned over, so mirroring
        /// twice is the original; the turn and the finishes turned on are kept.
        func mirrorPlacingModel() {
            guard let listing = captureSheet?.listing, listingServices?.finisher != nil, listing.retexture == nil,
                case .placing(let placing)? = captureSheet?.phase
            else { return }
            refinishPlacingModel(mirror: !listing.mirrored, parts: listing.parts, yaw: placing.yawDegrees)
        }

        /// A finish's toggle in the placing step (decision 547): the catalog's models finished again with `part`
        /// turned over, the fallback for a part the split got wrong; the turn and the mirror are kept.
        func toggleFinish(_ part: AppliedFinish.Part) {
            guard let listing = captureSheet?.listing, listing.available.contains(part),
                case .placing(let placing)? = captureSheet?.phase
            else { return }
            var parts = listing.parts
            if parts.contains(part) { parts.remove(part) } else { parts.insert(part) }
            refinishPlacingModel(mirror: listing.mirrored, parts: parts, yaw: placing.yawDegrees)
        }

        /// Finishes the catalog's models again for the page's selection, mirrored as `mirror` says (`nil`: as the
        /// hands say) with `parts` baked, and places the result at `yaw`.
        private func refinishPlacingModel(mirror: Bool?, parts: Set<AppliedFinish.Part>, yaw: Double?) {
            guard let sheet = captureSheet, let listing = sheet.listing, let services = listingServices else { return }
            let id = sheet.id
            let folder = sheet.workFolder
            captureSheet?.phase = .finishing
            capturePreview = nil
            captureBeforePreview = nil
            capturePlacingTask = Task {
                let finish = await ListingJob.finish(
                    listing.entry, selection: listing.selection, listing: listing.listing, kind: listing.kind,
                    mirror: mirror, parts: parts, services: services, workFolder: folder)
                guard captureSheet?.id == id else { return }
                placeListingModel(finish, parts: parts, yaw: yaw)
            }
        }

        /// Places a listing's model, finished or (when it was not) the catalog's, at `yaw`, and says the finishing's
        /// notes under the model.
        private func placeListingModel(_ finish: ListingFinish, parts: Set<AppliedFinish.Part>, yaw: Double?) {
            guard var listing = captureSheet?.listing else { return }
            let finished = finish.model
            listing.sourceWorking = finished?.working ?? listing.originalWorking
            listing.sourceFull = finished == nil ? listing.originalFull : finished?.full
            listing.mirrored = finished?.mirrored ?? false
            listing.yawDegrees = yaw ?? listing.yawDegrees
            listing.choice = finish.choice
            // A part found missing once stays off; the toggles show only those that can be baked.
            listing.available = finish.available.intersection(
                listing.available.isEmpty ? finish.available : listing.available)
            listing.parts = parts.intersection(listing.available)
            listing.applied = finish.applied
            captureSheet?.listing = listing
            captureSheet?.source = .model(listing.sourceWorking)
            captureSheet?.notes = finish.notes
            beginPlacing(
                working: listing.sourceWorking, full: listing.sourceFull, isPhoneModel: false, skippedPhotos: 0,
                startingYaw: yaw, before: listing.available.isEmpty ? nil : listing.originalWorking)
        }

        /// The turn the placing step opens at (decision 599): `nil`, so the footprint's own `startingTurn()` squares the
        /// model up, for a page's or a library's model never placed (no plan outline yet), which may be drawn at any
        /// angle, as Article's side table is, diagonally; else the entry's saved turn, which the owner set, or for a
        /// generated model the generator's front (decision 441).
        nonisolated static func startingYaw(for entry: CatalogEntry) -> Double? {
            if case .generated = entry.provenance { return entry.frontTurnDegrees }
            return entry.planOutline == nil ? nil : entry.frontTurnDegrees
        }

        /// Saves the owner's turn and the outline traced in the turned frame back to the listing's entry.
        /// A mirrored model's turn and outline are mirrored back first, so the entry keeps its own model's (decision
        /// 545): mirrored across the plane of the entry's front, a turn θ is the original's 2F − θ, and in the turned
        /// frame the outline's x is negated, its order reversed to keep its winding.
        nonisolated static func saveFront(
            _ attachment: ListingAttachment, yaw: Double, outline: [Vec2]?, bounds: (min: Vec2, max: Vec2)?,
            catalog: any ProductCatalogStoring
        ) {
            var yaw = yaw
            var outline = outline
            var bounds = bounds
            if attachment.mirrored {
                yaw = Angle.normalized(2 * attachment.frontTurnDegrees - yaw)
                outline = outline.map { $0.map { Vec2(x: -$0.x, z: $0.z) }.reversed() }
                bounds = bounds.map {
                    (min: Vec2(x: -$0.max.x, z: $0.min.z), max: Vec2(x: -$0.min.x, z: $0.max.z))
                }
            }
            try? catalog.setFront(
                turn: yaw, outline: outline,
                bounds: bounds.map { OutlineBounds(min: $0.min, max: $0.max) }, of: attachment.entryID)
        }

        /// The house copies of a listing's models, written from the entry's models turned by the owner's turn and
        /// scaled to `size`, into `folder` (decision 439).
        nonisolated static func scaledCopies(
            of attachment: ListingAttachment, size: ItemSize, into folder: URL
        ) throws(PieceModelNormalizeError) -> (working: URL, full: URL?) {
            let working = folder.appending(path: "listing-piece.usdz")
            _ = try PieceModelNormalizer.write(
                modelAt: attachment.sourceWorking, turnedBy: attachment.yawDegrees, scaledTo: size, to: working)
            var full: URL?
            if let source = attachment.sourceFull {
                let target = folder.appending(path: "listing-piece-full.usdz")
                if (try? PieceModelNormalizer.write(
                    modelAt: source, turnedBy: attachment.yawDegrees, scaledTo: size, to: target)) != nil
                {
                    full = target
                }
            }
            return (working, full)
        }
    }
#endif
