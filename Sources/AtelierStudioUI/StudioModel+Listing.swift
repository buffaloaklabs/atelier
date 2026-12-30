#if os(macOS)
    import AtelierCore
    import AtelierStudio
    import AtelierUSD
    import Foundation

    extension StudioModel {
        /// One import from a product page, a row of "Waiting to import" (decision 610): the page read, its model found
        /// or made, each step running in the background, and the sheet opened only for the owner's decisions.
        struct ListingRow: Identifiable, Equatable {
            enum Phase: Equatable {
                /// Started by Import All, and waiting for a place among the pages being read (decision 1231).
                case waitingToRead
                case reading
                /// The page read, and the model search's result once it is done.
                case review(ListingReview, ModelSearch?)
                case findingModel(String)
                /// A paid generation offered: the photo chosen, `nil` when none is.
                case offer(GenerationOffer, selected: Int?)
                /// Confirmed, and waiting for a place in the generation line (decision 611).
                case waitingToGenerate
                /// Waiting for another row working on the same product (decision 612).
                case waitingForOther
                case generating(GenerationProgress)
                /// Tripo retexturing the placing step's model in the background (decision 615).
                case retexturing(GenerationProgress)
                /// Tripo's retexture is back, for the owner to compare in the placing step.
                case retextured
                /// The placing step or the piece sheet is open on the row.
                case placing
                case failed(hint: String, reason: String)
            }

            /// An offer set aside while its import is taken as wall art, with the review and notes shown over it.
            struct OfferBeforeArt: Equatable {
                var phase: Phase
                var review: ListingReview?
                var notes: [String]
            }

            var id = UUID()
            /// The product's page; `nil` for the owner's photos (decision 2103).
            var url: URL?
            /// The product's name once the page is read, else the waiting product's, else the page's site.
            var name: String
            /// When the row was added, which orders pasted rows among the waiting products.
            var createdAt = Date()
            var phase: Phase
            /// The page's review, kept through the later phases.
            var review: ListingReview?
            /// The entry whose model the piece takes.
            var entry: CatalogEntry?
            /// The search's notes and the generation's, shown under the model line.
            var notes: [String] = []
            var workFolder: URL
            var problem: String?
            /// The waiting product the row reads, from Send to Drawing Room's queue; `nil` for a pasted address.
            var queuedID: UUID?
            /// The product's identifier keys, which tell two rows of one product apart (decision 612).
            var productKeys: Set<String> = []
            /// The phase the row returns to when placing ends without a piece saved.
            var readyPhase: Phase?
            /// The offer whose generation the owner confirmed, which a busy service brings back (decision 1341).
            var confirmedOffer: Phase?
            /// The offer This Is Wall Art was pressed on, which Look for a Model Instead brings back (decision 1493).
            var offerBeforeArt: OfferBeforeArt?
            /// Whether the page's own model could not be downloaded and may be tried again (decision 1867).
            var pageModelMayPass = false
            /// The offer of the owner's photos an earlier or a finished model took the place of, which Back to the
            /// Photos makes again (decision 2103).
            var photoOffer: Phase?
            /// The offer shown while the page's model is tried again, which comes back when it fails.
            var offerBeforeRetry: Phase?
            /// The placing step and the retexture, set aside while Tripo retextures (decision 615).
            var stashedCapture: CaptureSheetState?
            var stashedRetexture: RetextureState?
            /// The item a suggestion's import is for, offered Use for… once its piece is saved (decision 873).
            var target: SuggestionTarget?
            /// The source and terms of that suggestion, written to the piece once it is saved (decision 953).
            var origin: SuggestionOrigin?
            /// That suggestion's thumbnail as Suggest… asked for it, shown on the saved piece's row (decision 1032).
            var thumbnail: SuggestionThumbnailRequest?
            /// The additions of the owner's photos under way, during which Generate waits (decision 1280).
            var addingOwnPhotos = 0
            /// Wall art's photos read and ranked, best first, held in memory for the piece sheet's crop; empty when
            /// none could be read, `nil` for any other product (decision 1199).
            var artCandidates: [ArtCandidate]?

            /// Whether the row is of the owner's photos, with no product page (decision 2103).
            var isFromPhotos: Bool { url == nil }

            /// Whether the row waits on the owner or has stopped: nothing runs for it.
            var isIdle: Bool {
                switch phase {
                case .review(_, _?), .offer, .failed, .retextured, .placing: true
                default: false
                }
            }
        }

        /// The address sheet of Add from Product Page… (decision 610): only the address, and why one is refused.
        struct ListingAddressState: Equatable {
            var problem: String?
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
            /// The kept retexture's pending record, removed once the piece has the model (decision 1610).
            var retexturePending: PendingGeneration?
        }

        /// The prefix of every listing's work folder in the temporary directory, removed and swept as a capture's are.
        nonisolated static let listingFolderPrefix = "DrawingRoom-listing-"

        // MARK: Rows

        /// The row the listing sheet shows; `nil` when the sheet is down.
        var listingSheet: ListingRow? {
            openListingRowID.flatMap { id in listingRows.first { $0.id == id } }
        }

        func listingRow(_ id: UUID) -> ListingRow? {
            listingRows.first { $0.id == id }
        }

        /// Changes row `id`, when it is still there.
        func updateListingRow(_ id: UUID, _ change: (inout ListingRow) -> Void) {
            guard let index = listingRows.firstIndex(where: { $0.id == id }) else { return }
            change(&listingRows[index])
        }

        /// Whether any sheet holds the window, so a row's sheet or the address sheet waits.
        var isAnySheetOpen: Bool {
            openListingRowID != nil || listingAddress != nil || photoPiece != nil
                || captureSheet != nil || pieceSheet != nil
                || retexture != nil
        }

        /// Whether Add from Product Page… may start: services are set and no sheet holds the window.
        var canAddFromProductPage: Bool {
            listingServices != nil && !isAnySheetOpen && canImportCapture
        }

        /// What row `id` is doing, for its icon and hint (decision 610).
        func importStatus(_ row: ListingRow) -> ImportRowStatus {
            switch row.phase {
            case .waitingToRead: return .waitingToRead
            case .reading: return .working("Reading the page…")
            case .findingModel(let step): return .working(step)
            case .review(let review, nil):
                return .working(review.isWallArt ? "Finding the artwork…" : "Looking for a model…")
            case .review(let review, let search?):
                return .needsYou(ImportDecision(search.result, isWallArt: review.isWallArt))
            case .offer:
                if isEditWaiting(in: row.id) { return .waitingToEdit }
                return listingPrompts[row.id]?.edit == nil
                    ? .needsYou(.choosePhoto) : .working(PhotoInstructionText.editingLine)
            case .waitingToGenerate: return .waitingToGenerate
            case .waitingForOther: return .working("Waiting for other work on this product…")
            case .generating(let progress):
                return .generating(fraction: progress.fraction > 0 ? progress.fraction : nil)
            case .retexturing(let progress):
                return .retexturing(fraction: progress.fraction > 0 ? progress.fraction : nil)
            case .retextured: return .needsYou(.compareRetexture)
            case .placing: return .placing
            case .failed(let hint, let reason): return .failed(hint: hint, reason: reason)
            }
        }

        /// Opens the address sheet.
        func openListing() {
            guard canAddFromProductPage else { return }
            listingAddress = ListingAddressState()
        }

        /// Reads the address typed into the address sheet, which closes, and adds its row; one that is not a web address
        /// says so in the sheet.
        @discardableResult
        func readListing(address: String) -> UUID? {
            guard let url = Self.webAddress(address) else {
                if listingAddress != nil {
                    listingAddress?.problem = PageLoadError.notAWebAddress.description
                } else {
                    notice = Notice(message: PageLoadError.notAWebAddress.description)
                }
                return nil
            }
            let id = startListing(url: url)
            // Shrunk while the address sheet is still up, so its picture can be taken (decision 700).
            importSheetWentDown(.added, row: id)
            listingAddress = nil
            return id
        }

        /// The web address typed as `text`; `nil` when it is not one.
        private static func webAddress(_ text: String) -> URL? {
            guard let url = URL(string: text.trimmingCharacters(in: .whitespacesAndNewlines)),
                url.scheme == "https" || url.scheme == "http", url.host() != nil
            else { return nil }
            return url
        }

        func cancelListingAddress() {
            listingAddress = nil
        }

        /// The piece sheet's Read Page, on a new piece: adds the page's row and closes the sheet, whose fields the
        /// import replaces. A sheet with a model or picture not saved yet, or an address that is not one, keeps the sheet
        /// and says why (decision 2008).
        func readListingFromPieceSheet(address: String) {
            guard listingServices != nil, let sheet = pieceSheet, sheet.pieceID == nil else { return }
            if let reason = sheet.readPageBlock {
                pieceSheet?.pageProblem = reason
                return
            }
            guard let url = Self.webAddress(address) else {
                pieceSheet?.pageProblem = PageLoadError.notAWebAddress.description
                return
            }
            guard let row = startListing(url: url) else { return }
            // Shrunk while the sheet is still up, as the address sheet is (decision 700).
            importSheetWentDown(.added, row: row)
            dismissPieceSheet()
        }

        /// Adds a row for `url` and reads the page in the background; given a `pageLoader` for a page captured in
        /// Safari (`SnapshotPageLoader`), reads that page and never loads it again, keeping the waiting product's
        /// `queuedID` (decision 506). A waiting product already started is not started twice. `services` stands in for
        /// the model's own, for a scripted launch's rows (decision 616). `inLine`, Import All's, waits for a place in
        /// `pageReadLine` before the page is read (decision 1231).
        @discardableResult
        func startListing(
            url: URL, pageLoader: (any ProductPageLoading)? = nil, queuedID: UUID? = nil, name: String? = nil,
            services given: ListingServices? = nil, inLine: Bool = false
        ) -> UUID? {
            // A row started now would go with the window once the house has moved.
            guard !refusesWhileHouseMoves() else { return nil }
            guard !isStoppingToQuit, var services = given ?? listingServices else { return nil }
            if let pageLoader { services.pageLoader = pageLoader }
            guard url.scheme == "https" || url.scheme == "http", url.host() != nil else {
                notice = Notice(message: PageLoadError.notAWebAddress.description)
                return nil
            }
            if let queuedID, let existing = listingRows.first(where: { $0.queuedID == queuedID }) { return existing.id }
            let folder = Self.newListingFolder()
            var row = ListingRow(
                url: url, name: name ?? url.host() ?? url.absoluteString, phase: .reading, workFolder: folder,
                queuedID: queuedID)
            let reads = !inLine || pageReadLine.request(row.id)
            if !reads { row.phase = .waitingToRead }
            listingRows.insert(row, at: 0)
            listingRowServices[row.id] = services
            listingJobs[row.id] = ListingJob(url: url, services: services, workFolder: folder)
            if reads { readListingPage(row.id) }
            return row.id
        }

        /// Reads row `id`'s page, then looks for its model. Its place in `pageReadLine`, if it had one, goes to the
        /// next row in line once the page is read.
        private func readListingPage(_ id: UUID) {
            guard let job = listingJobs[id], let url = listingRow(id)?.url else { return }
            updateListingRow(id) { $0.phase = .reading }
            let model = pieceExtractor?.modelNames.first
            runListing(id) { studio in
                do throws(ListingFailure) {
                    let review = try await job.read(extractionModel: model)
                    studio.leavePageReadLine(id)
                    guard studio.listingRow(id) != nil else { return }
                    studio.updateListingRow(id) {
                        $0.review = review
                        $0.name = review.proposal.name ?? review.listing.name ?? $0.name
                        $0.productKeys = Self.keys(review: review, url: url)
                    }
                    await studio.searchListing(id)
                } catch {
                    studio.leavePageReadLine(id)
                    studio.fail(id, error)
                }
            }
        }

        /// Whether row `id` failed before its page was read, so reading the page again may do better: not a page sent from
        /// Safari, whose captured file reads the same every time, nor a row whose generation failed (decision 1821).
        func canReadListingAgain(_ id: UUID) -> Bool {
            guard !isStoppingToQuit, let row = listingRow(id), case .failed = row.phase, row.review == nil,
                row.confirmedOffer == nil, listingJobs[id] != nil, let services = listingRowServices[id]
            else { return false }
            return !services.pageLoader.isCapturedPage
        }

        /// Try Again, on a page that could not be read: row `id`'s page is read again, its address and the suggestion it
        /// was imported for kept (decision 1821).
        func readListingAgain(_ id: UUID) {
            guard canReadListingAgain(id) else { return }
            readListingPage(id)
        }

        private func leavePageReadLine(_ id: UUID) {
            for next in pageReadLine.finish(id) { readListingPage(next) }
        }

        nonisolated static func newListingFolder() -> URL {
            let folder = FileManager.default.temporaryDirectory
                .appending(path: StudioModel.listingFolderPrefix + UUID().uuidString, directoryHint: .isDirectory)
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            return folder
        }

        /// The identifier keys a row's product is known by: the page's, else the address's canonical form.
        nonisolated static func keys(review: ListingReview?, url: URL) -> Set<String> {
            if let found = review?.listing.identifiers, !found.isEmpty { return Set(found.map(\.key)) }
            return Set(ProductIdentifier.canonicalURL(url.absoluteString).map { [$0.key] } ?? [])
        }

        /// Runs `work` as row `id`'s task, in place of any before it; the task is forgotten when it ends.
        func runListing(_ id: UUID, _ work: @escaping @MainActor (StudioModel) async -> Void) {
            listingTaskSerial += 1
            let serial = listingTaskSerial
            listingTaskSerials[id] = serial
            listingTasks[id] = Task { [weak self] in
                guard let self else { return }
                await work(self)
                if self.listingTaskSerials[id] == serial {
                    self.listingTasks[id] = nil
                    self.listingTaskSerials[id] = nil
                }
            }
        }

        /// Whether another row is working on, or generating, the same product as row `id` (decision 612), or See the
        /// Room with These is making its model or has it in line (decision 1900).
        private func productBusyElsewhere(_ id: UUID) -> Bool {
            guard let row = listingRow(id), !row.productKeys.isEmpty else { return false }
            if previewGenerations.values.contains(where: { !$0.productKeys.isDisjoint(with: row.productKeys) }) {
                return true
            }
            return listingRows.contains { other in
                guard other.id != id, !other.productKeys.isDisjoint(with: row.productKeys) else { return false }
                // A row whose offer is confirmed holds a consent until its generation starts (decision 642).
                if listingConsents[other.id] != nil { return true }
                switch other.phase {
                case .findingModel, .waitingToGenerate, .generating: return true
                case .review(_, nil): return true
                default: return false
                }
            }
        }

        /// Looks for row `id`'s model; when another row works on the same product, the row waits for it and looks
        /// again when it is done (decision 612).
        func searchListing(_ id: UUID, pastSamePage: Bool = false) async {
            guard let job = listingJobs[id], let row = listingRow(id) else { return }
            _ = row
            if productBusyElsewhere(id) {
                updateListingRow(id) { $0.phase = .waitingForOther }
                return
            }
            if let review = row.review, review.isWallArt {
                await findArtPhotos(id, job: job, review: review)
                return
            }
            updateListingRow(id) { $0.phase = .findingModel("Looking for a model…") }
            let search = await job.findModel(
                pastSamePage: pastSamePage,
                progress: { [weak self] step in
                    Task { @MainActor in
                        guard let self, case .findingModel? = self.listingRow(id)?.phase else { return }
                        self.updateListingRow(id) { $0.phase = .findingModel(step) }
                    }
                },
                generationProgress: { [weak self] progress in
                    Task { @MainActor in
                        guard let self, let phase = self.listingRow(id)?.phase else { return }
                        switch phase {
                        case .findingModel, .generating: self.updateListingRow(id) { $0.phase = .generating(progress) }
                        default: break
                        }
                    }
                })
            guard let row = listingRow(id) else { return }
            if listingStopping.contains(id) {
                // Stopped while it downloaded an earlier generation: the row ends and the pending record stays, to be
                // downloaded by the next import of the product (decision 641).
                if case .pendingGeneration = search.result {
                    showChargeNotice(ListingFailure.canceledAfterCharge.description, in: id)
                }
                endListingRow(id)
                return
            }
            show(search, review: row.review ?? Self.minimalReview(url: row.url, name: row.name), in: id)
            rowLeftWork(id)
        }

        /// Wall art's photos (decision 1199): the page's photos downloaded, then read and ranked off the main actor by
        /// `ArtImageReader`, and kept on the row for the piece sheet's crop. No model is looked for and nothing is
        /// offered; photos downloaded that none of which can be read say so, as a page with no photo does.
        private func findArtPhotos(_ id: UUID, job: ListingJob, review: ListingReview) async {
            updateListingRow(id) { $0.phase = .findingModel("Downloading the photos…") }
            var search = await job.findArtPhotos()
            var candidates: [ArtCandidate] = []
            if case .wallArt(let photos) = search.result {
                guard listingRow(id) != nil else { return }
                updateListingRow(id) { $0.phase = .findingModel("Finding the artwork…") }
                candidates = await rankedArtCandidates(photos, review: review)
                if candidates.isEmpty {
                    search = ModelSearch(result: .none(reason: ListingJob.noArtPhotoReadReason), notes: search.notes)
                }
            }
            guard listingRow(id) != nil else { return }
            updateListingRow(id) { $0.artCandidates = candidates }
            show(search, review: review, in: id)
            rowLeftWork(id)
        }

        /// The most wall art candidates a row keeps in memory, best first (decision 1199).
        nonisolated static let maximumArtCandidates = 4

        /// `files` read and ranked off the main actor by `ArtImageReader`, the best `maximumArtCandidates` kept.
        private func rankedArtCandidates(_ files: [URL], review: ListingReview) async -> [ArtCandidate] {
            let reader = ArtImageReader(preparer: surfaceImagePreparer, coder: swatchCoder)
            let width = review.proposal.width?.meters
            let height = review.proposal.height?.meters
            let ranked = await Task.detached(priority: .userInitiated) {
                await reader.candidates(files: files, width: width, height: height)
            }.value
            return Array(ranked.prefix(Self.maximumArtCandidates))
        }

        /// Photos dropped on a wall art row's sheet (decision 1199): at most `ListingJob.maximumPhotos`, read and ranked
        /// as the page's are, never offered for generation, so no price or spend is read.
        private func dropWallArtPhotos(_ dropped: [URL], in id: UUID) {
            guard let review = listingRow(id)?.review else { return }
            let urls = Array(dropped.prefix(ListingJob.maximumPhotos))
            runListing(id) { studio in
                let candidates = await studio.rankedArtCandidates(urls, review: review)
                // Look for a Model Instead, chosen while the drop was ranked, wins.
                guard let current = studio.listingRow(id)?.review, current.isWallArt else { return }
                guard !candidates.isEmpty else {
                    studio.updateListingRow(id) { $0.problem = "None of the dropped files could be read as a photo." }
                    return
                }
                studio.updateListingRow(id) {
                    $0.problem = nil
                    $0.artCandidates = candidates
                }
                studio.show(ModelSearch(result: .wallArt(photos: urls), notes: []), review: current, in: id)
            }
        }

        /// Whether the open import's offer can be set aside to try the page's own model again (decision 1867): not while
        /// the owner's photos are being added or a paid edit is waiting or under way.
        var canRetryPageModel: Bool {
            guard let sheet = listingSheet, case .offer = sheet.phase, sheet.pageModelMayPass else { return false }
            return sheet.addingOwnPhotos == 0 && listingPrompts[sheet.id]?.edit == nil && listingJobs[sheet.id] != nil
                && !isStoppingToQuit
        }

        /// Try Again, beside an offer to generate a model for a page whose own could not be downloaded (decision 1867):
        /// only that download is run again, for nothing. The model takes the offer's place; a failure brings the offer
        /// back as it was, with its photos, its instructions and any edit paid for.
        func retryPageModel() {
            guard canRetryPageModel, let sheet = listingSheet, let job = listingJobs[sheet.id] else { return }
            let id = sheet.id
            updateListingRow(id) {
                $0.offerBeforeRetry = sheet.phase
                $0.problem = nil
                $0.phase = .findingModel("Fetching the page's model…")
            }
            runListing(id) { studio in
                let fetch = await job.fetchPageModel { [weak studio] step in
                    Task { @MainActor in
                        guard let studio, case .findingModel? = studio.listingRow(id)?.phase else { return }
                        studio.updateListingRow(id) { $0.phase = .findingModel(step) }
                    }
                }
                guard let row = studio.listingRow(id), let offer = row.offerBeforeRetry else { return }
                studio.updateListingRow(id) { $0.offerBeforeRetry = nil }
                switch fetch {
                case .found(let entry, let notes):
                    let review = row.review ?? Self.minimalReview(url: row.url, name: row.name)
                    studio.show(ModelSearch(result: .fromPage(entry), notes: notes), review: review, in: id)
                case .failed(let sentences, let mayPass):
                    studio.updateListingRow(id) {
                        $0.phase = offer
                        $0.pageModelMayPass = mayPass
                        $0.problem = sentences.joined(separator: " ")
                    }
                    studio.listingPhotoChosen(in: id)
                }
                studio.rowLeftWork(id)
            }
        }

        /// Whether the open import's offer can be taken as wall art: not while the owner's photos are being added.
        var canTakeListingAsWallArt: Bool {
            guard let sheet = listingSheet, case .offer = sheet.phase else { return false }
            return sheet.addingOwnPhotos == 0
        }

        /// This Is Wall Art, on an offer (decision 1493): the import takes wall art's path (decision 1199) from the
        /// photos the offer holds, the owner's own alone when any were added. Nothing is downloaded, asked of a model
        /// or spent, and an edit still waiting its turn is not sent. The offer is kept for Look for a Model Instead.
        func takeListingAsWallArt() {
            guard canTakeListingAsWallArt, let sheet = listingSheet, let job = listingJobs[sheet.id],
                case .offer(let offer, _) = sheet.phase
            else { return }
            let id = sheet.id
            if withdrawWaitingEdit(in: id) { showChargeNotice(PhotoInstructionText.editNotSentLine, in: id) }
            let own = offer.photos.indices.filter(offer.isOwnPhoto).map { offer.photos[$0] }
            let photos = own.isEmpty ? offer.photos : own
            let review = sheet.review ?? Self.minimalReview(url: sheet.url, name: sheet.name)
            importSheetWentDown(.continued, row: id)
            openListingRowID = nil
            updateListingRow(id) {
                $0.offerBeforeArt = .init(phase: sheet.phase, review: sheet.review, notes: sheet.notes)
                $0.problem = nil
                $0.phase = .findingModel("Finding the artwork…")
            }
            runListing(id) { studio in
                let art = await job.wallArtReview(of: review)
                let candidates = await studio.rankedArtCandidates(photos, review: art)
                guard studio.listingRow(id) != nil else { return }
                studio.updateListingRow(id) {
                    $0.review = art
                    $0.artCandidates = candidates
                }
                let result: ModelSearch.Result =
                    candidates.isEmpty ? .none(reason: ListingJob.noArtPhotoReadReason) : .wallArt(photos: photos)
                studio.show(ModelSearch(result: result, notes: []), review: art, in: id)
                studio.rowLeftWork(id)
            }
        }

        /// Look for a Model Instead, on a wall art review (decision 1199): the page is taken as not wall art, its photos
        /// let go, and the model search runs for the row, so a page misread as art can still get a model. An offer
        /// taken as wall art comes back as it was, with no search (decision 1493).
        func lookForModelInstead() {
            guard let sheet = listingSheet, sheet.review?.isWallArt == true, case .review = sheet.phase else { return }
            let id = sheet.id
            if let before = sheet.offerBeforeArt {
                updateListingRow(id) {
                    $0.phase = before.phase
                    $0.review = before.review
                    $0.notes = before.notes
                    $0.artCandidates = nil
                    $0.offerBeforeArt = nil
                    $0.problem = nil
                }
                listingPhotoChosen(in: id)
                return
            }
            importSheetWentDown(.continued, row: id)
            openListingRowID = nil
            updateListingRow(id) {
                $0.review?.isWallArt = false
                $0.artCandidates = nil
                $0.phase = .findingModel("Looking for a model…")
            }
            runListing(id) { studio in await studio.searchListing(id) }
        }

        func show(_ search: ModelSearch, review: ListingReview, in id: UUID) {
            updateListingRow(id) { row in
                // Wall art's line is the sheet's own, so it is not said again among the notes.
                row.notes = Self.notes(review: review, search: search).filter {
                    !review.isWallArt || $0 != ArtText.reviewLine
                }
                row.entry = search.entry
                row.pageModelMayPass = search.pageModelMayPass
                if case .offerGeneration(let offer) = search.result {
                    // Of the owner's own photos one is always chosen (decision 2103).
                    row.phase = .offer(offer, selected: offer.preselected ?? (row.isFromPhotos ? 0 : nil))
                } else {
                    row.phase = .review(review, search)
                }
            }
            listingPhotoChosen(in: id)
        }

        /// The notes under the model line: the page's reading and the search's, each once, since both may say the
        /// same thing ("The page has no 3D model.").
        nonisolated static func notes(review: ListingReview, search: ModelSearch) -> [String] {
            ListingNotes.shown(review: review, search: search)
        }

        /// A review made from what a pending generation or a waiting product says, for a row with no page read.
        nonisolated static func minimalReview(
            url: URL?, name: String?, maker: String? = nil, identifiers: [ProductIdentifier] = []
        ) -> ListingReview {
            ListingReview(
                listing: ProductListing(
                    name: name, maker: maker, identifiers: identifiers, productURL: url?.absoluteString ?? ""),
                proposal: PieceFormProposal(name: name, maker: maker, productURL: url?.absoluteString), notes: [])
        }

        /// Row `id` stopped with `failure`: a short hint on the row, the whole reason in the sheet.
        func fail(_ id: UUID, _ failure: ListingFailure) {
            guard listingRow(id) != nil else { return }
            updateListingRow(id) {
                $0.phase = .failed(hint: ImportRowText.failureHint(failure), reason: failure.description)
            }
            rowLeftWork(id)
        }

        /// Called when row `id` stops working on its product: rows waiting for the same product look again.
        func rowLeftWork(_ id: UUID) {
            productLeft(listingRow(id)?.productKeys ?? [], by: id)
        }

        /// Rows waiting for a product with one of `keys`, or for any with none given, look again: row `id`, or a
        /// preview's generation, is done with it.
        func productLeft(_ keys: Set<String>, by id: UUID) {
            for row in listingRows where row.id != id {
                guard row.phase == .waitingForOther,
                    keys.isEmpty || !row.productKeys.isDisjoint(with: keys)
                else { continue }
                let waiting = row.id
                runListing(waiting) { studio in await studio.searchListing(waiting) }
            }
        }

        // MARK: Opening and stopping rows

        /// Opens row `id`'s sheet at its step: a decision, its progress or its failure (decision 610). A row placing
        /// has its own sheet open already; one retextured brings back the placing step with the comparison.
        func openListingRow(_ id: UUID) {
            guard let row = listingRow(id), !isAnySheetOpen else { return }
            switch row.phase {
            case .placing: return
            // Stopped, and waiting for its paid edit to say what was charged (decision 1339).
            case .offer where listingStopping.contains(id): return
            case .retextured: reopenRetexture(id)
            default:
                openListingRowID = id
                listingPhotoChosen(in: id)
                refreshListingMonth()
            }
        }

        /// Reads the month's spend and cap again for the offer the sheet shows, so its line is right after the owner
        /// changes the cap in Settings (decision 1820).
        func refreshListingMonth() {
            guard let sheet = listingSheet, case .offer = sheet.phase, let job = listingJobs[sheet.id] else { return }
            let id = sheet.id
            listingMonthTask = Task { [weak self] in
                guard let month = await job.refreshedMonth() else { return }
                self?.updateListingRow(id) { $0.phase = $0.phase.withMonth(month) }
                // What was made from the owner's photos since the offer was (decision 2102).
                guard let earlier = await job.refreshedEarlierModels() else { return }
                self?.updateListingRow(id) { $0.phase = $0.phase.withEarlierModels(earlier) }
            }
        }

        /// Close: the sheet goes down and the row goes on.
        func closeListingSheet() {
            importSheetWentDown(.closed, row: openListingRowID)
            openListingRowID = nil
        }

        /// Cancel in the sheet: stops the row the sheet shows.
        func cancelListing() {
            guard let id = openListingRowID else { return }
            stopListingRow(id)
        }

        /// Stops row `id` (decision 610): its work canceled (a generation already submitted stays pending and is
        /// charged, P8), its files removed, and the row gone; a waiting product from Safari is waiting again.
        func stopListingRow(_ id: UUID) {
            guard let row = listingRow(id) else { return }
            if case .placing = row.phase { return }
            if openListingRowID == id { openListingRowID = nil }
            if withdrawWaitingEdit(in: id) { showChargeNotice(PhotoInstructionText.editNotSentLine, in: id) }
            let task = listingTasks[id]
            task?.cancel()
            switch row.phase {
            case .generating, .retexturing:
                // The generation's own task says what was kept, once the cancel reaches it.
                if task != nil {
                    listingStopping.insert(id)
                    return
                }
            case .offer where listingPrompts[id]?.edit != nil:
                // The paid edit's own task ends the row, once it has accounted for the charge (decision 1339).
                listingPromptWork[id]?.edit?.cancel()
                listingStopping.insert(id)
                return
            default: break
            }
            endListingRow(id)
            // The comparison is dropped, not what was paid for (decision 1610).
            if case .retextured = row.phase, case .comparing? = row.stashedRetexture?.phase {
                showChargeNotice(RetextureText.canceledLine, in: id)
            }
        }

        /// Forgets row `id` and removes its work folder, unless the placing step or the piece sheet holds it.
        func endListingRow(_ id: UUID) {
            guard let row = listingRow(id) else { return }
            listingRows.removeAll { $0.id == id }
            if openListingRowID == id { openListingRowID = nil }
            listingJobs[id] = nil
            listingTasks[id] = nil
            listingTaskSerials[id] = nil
            listingConsents[id] = nil
            listingRowServices[id] = nil
            listingStopping.remove(id)
            endListingPrompt(id)
            for next in generationLine.finish(id) { startGeneration(next) }
            leavePageReadLine(id)
            if row.phase != .placing, FileManager.default.fileExists(atPath: row.workFolder.path) {
                try? FileManager.default.removeItem(at: row.workFolder)
            }
            rowLeftWork(id)
        }

        /// Waits for every row's work under way, for tests and screenshots.
        func waitForListing() async {
            while let (id, task) = listingTasks.first {
                await task.value
                if listingTasks[id] == task {
                    listingTasks[id] = nil
                    listingTaskSerials[id] = nil
                }
            }
        }

        /// Waits for row `id`'s work under way.
        func waitForListing(_ id: UUID) async {
            while let task = listingTasks[id] {
                await task.value
                if listingTasks[id] == task { break }
            }
        }

        // MARK: Decisions

        /// Whether the open import's search stopped at something that may be fixed by now (decision 1823).
        var canLookAgain: Bool {
            guard let sheet = listingSheet, case .review(_, let search?) = sheet.phase else { return false }
            return listingJobs[sheet.id] != nil && !isStoppingToQuit && ListingJob.mayFindMore(search)
        }

        /// Look Again: the search run again for the open import, which may offer a generation and never starts one
        /// (decision 1823).
        func lookForModelAgain() {
            guard canLookAgain, let id = openListingRowID else { return }
            updateListingRow(id) {
                $0.problem = nil
                $0.phase = .findingModel("Looking again…")
            }
            runListing(id) { studio in await studio.searchListing(id) }
        }

        /// Takes the catalog's entry from the same page as this product's model, as the owner judged it the same; its
        /// identifiers are not merged (decision 453).
        func useSamePageEntry() {
            guard let sheet = listingSheet, let review = sheet.review, case .review(_, let search?) = sheet.phase,
                case .samePageEntry(let entry) = search.result
            else { return }
            updateListingRow(sheet.id) {
                $0.entry = entry
                $0.phase = .review(review, ModelSearch(result: .inCatalog(entry), notes: search.notes))
            }
        }

        /// Passes over the catalog's entry from the same page and goes on looking, in the background.
        func lookPastSamePageEntry() {
            guard let sheet = listingSheet, case .review(_, let search?) = sheet.phase,
                case .samePageEntry = search.result
            else { return }
            let id = sheet.id
            importSheetWentDown(.continued, row: sheet.id)
            openListingRowID = nil
            updateListingRow(id) { $0.phase = .findingModel("Looking for a model…") }
            runListing(id) { studio in await studio.searchListing(id, pastSamePage: true) }
        }

        /// Downloads the pending generation the search stopped at again (decision 453), in the background.
        func retryPendingGeneration() {
            guard let sheet = listingSheet, case .review(_, let search?) = sheet.phase,
                case .pendingGeneration(let pending, _) = search.result, pending.canRetry
            else { return }
            importSheetWentDown(.continued, row: sheet.id)
            openListingRowID = nil
            resumePending(pending, in: sheet.id)
        }

        /// Waits for a pending generation's model in row `id`, paying nothing (decisions 453 and 613). A generation that
        /// ended without a model or expired is gone, settled once by `ListingJob`: a row added at launch ends saying so,
        /// and a row with its page read looks for a model again (decision 640).
        func resumePending(_ pending: PendingGeneration, in id: UUID, atLaunch: Bool = false) {
            guard let job = listingJobs[id], let row = listingRow(id) else { return }
            let review = row.review ?? Self.minimalReview(url: row.url, name: row.name)
            updateListingRow(id) { $0.phase = .generating(GenerationProgress(fraction: 0, status: "Downloading")) }
            runListing(id) { studio in
                do throws(ListingFailure) {
                    let entry = try await job.retryPending(pending) { [weak studio] progress in
                        Task { @MainActor in studio?.showGenerationProgress(progress, in: id) }
                    }
                    let isThisProducts = await job.isThisProducts(pending)
                    guard studio.listingRow(id) != nil else { return }
                    let notes = isThisProducts ? [] : [ListingJob.perhapsAnotherVariant]
                    studio.updateListingRow(id) {
                        $0.entry = entry
                        $0.notes += notes
                        $0.phase = .review(review, ModelSearch(result: .generatedEarlier(entry), notes: notes))
                    }
                } catch {
                    guard studio.listingRow(id) != nil else { return }
                    if error == .canceledAfterCharge || error == .canceled {
                        studio.endListingRow(id)
                        return
                    }
                    if Self.isGone(error) {
                        let gone = "The model generated earlier is gone: \(error.description)"
                        if atLaunch || studio.listingStopping.contains(id) {
                            studio.notice = Notice(message: "\(studio.listingRow(id)?.name ?? "An import"): \(gone)")
                            studio.endListingRow(id)
                        } else {
                            await studio.searchListing(id)
                            studio.updateListingRow(id) { $0.notes.append(gone) }
                        }
                        return
                    }
                    var still = pending
                    if case .modelUnusable = error { still.settled = true }
                    let reason = await job.pendingReason(still, "It could not be finished: \(error.description)")
                    studio.updateListingRow(id) {
                        $0.phase = .review(
                            review, ModelSearch(result: .pendingGeneration(still, reason: reason), notes: []))
                    }
                }
                studio.rowLeftWork(id)
            }
        }

        /// Whether `error` says a pending generation is gone: ended without a model, or expired.
        nonisolated static func isGone(_ error: ListingFailure) -> Bool {
            switch error {
            case .generation(.ended), .generation(.expired): true
            default: false
            }
        }

        private func showGenerationProgress(_ progress: GenerationProgress, in id: UUID) {
            guard case .generating? = listingRow(id)?.phase else { return }
            updateListingRow(id) { $0.phase = .generating(progress) }
        }

        /// Discards the pending generation the search stopped at, counted as charged unless already settled, and
        /// looks for a model again in the background (decision 453).
        func discardPendingGeneration() {
            guard let sheet = listingSheet, let job = listingJobs[sheet.id], case .review(_, let search?) = sheet.phase,
                case .pendingGeneration(let pending, _) = search.result
            else { return }
            let id = sheet.id
            importSheetWentDown(.continued, row: sheet.id)
            openListingRowID = nil
            updateListingRow(id) { $0.phase = .findingModel("Looking for a model…") }
            runListing(id) { studio in
                if !(await job.discardPending(pending)) {
                    // Gone already, and settled when it went: nothing is settled again (decision 640).
                    studio.notice = Notice(message: "The earlier generation is gone already; nothing more is counted.")
                }
                await studio.searchListing(id)
            }
        }

        /// Chooses photo `index` of the offer to generate from.
        func selectListingPhoto(_ index: Int) {
            guard let sheet = listingSheet, case .offer(let offer, _) = sheet.phase,
                offer.photos.indices.contains(index)
            else { return }
            updateListingRow(sheet.id) { $0.phase = .offer(offer, selected: index) }
            listingPhotoChosen(in: sheet.id)
        }

        /// The owner's own photos, dropped anywhere on the sheet: wall art's go to its crop (decision 1199), any other
        /// product's are added to the offer's photos, never in their place (decision 1280).
        func dropListingPhotos(_ urls: [URL]) {
            if let id = openListingRowID, let row = listingRow(id), row.review?.isWallArt == true {
                // While the page is read or searched the kind is not known yet, so a drop is ignored (decision 1199).
                switch row.phase {
                case .reading, .findingModel: return
                default: return dropWallArtPhotos(urls, in: id)
                }
            }
            _ = addOwnListingPhotos(urls)
        }

        /// Generates from the chosen photo at the offer's price: the owner's consent. The sheet closes, and the
        /// generation starts when the line has a place for it (decision 611).
        func confirmGeneration() {
            // Generate waits for an addition of the owner's photos under way (decision 1280).
            guard let sheet = listingSheet, sheet.addingOwnPhotos == 0, let job = listingJobs[sheet.id],
                case .offer(_, let selected?) = sheet.phase,
                // Words in the box are carried out and shown before anything is paid for (decision 1335).
                case .generate = listingOfferButton
            else { return }
            let id = sheet.id
            let prepared = preparedListingPhoto(in: id)
            let offerPhase = sheet.phase
            importSheetWentDown(.continued, row: sheet.id)
            openListingRowID = nil
            if sheet.isFromPhotos {
                // The photo chosen now says which model this is, once the consent is made (decision 2102).
                updateListingRow(id) {
                    $0.productKeys = []
                    $0.photoOffer = offerPhase
                }
            }
            if productBusyElsewhere(id) {
                // Another row of the product is generating or about to: this one waits for its model (decision 642).
                updateListingRow(id) { $0.phase = .waitingForOther }
                return
            }
            updateListingRow(id) {
                $0.phase = .waitingToGenerate
                $0.confirmedOffer = offerPhase
                $0.problem = nil
            }
            runListing(id) { studio in
                guard let consent = await job.confirm(photo: selected, prepared: prepared) else {
                    // The offer no longer holds the photo: back to the offer, so the row is never left waiting.
                    studio.updateListingRow(id) { $0.phase = offerPhase }
                    return
                }
                if sheet.isFromPhotos {
                    let keys = Set(await job.identifiers.map(\.key))
                    studio.updateListingRow(id) { $0.productKeys = keys }
                }
                guard studio.listingRow(id) != nil, !studio.isStoppingToQuit else { return }
                if studio.productBusyElsewhere(id) {
                    studio.updateListingRow(id) { $0.phase = .waitingForOther }
                    return
                }
                studio.listingConsents[id] = consent
                if studio.generationLine.request(id) { studio.startGeneration(id) }
            }
        }

        /// Starts row `id`'s consented generation, which has a place in the line; nothing once the app is quitting.
        func startGeneration(_ id: UUID) {
            guard !isStoppingToQuit else { return }
            // A generation of See the Room with These (decision 1895).
            if previewGenerations[id] != nil { return startPreviewGeneration(id) }
            guard let job = listingJobs[id], let consent = listingConsents[id], let row = listingRow(id) else {
                for next in generationLine.finish(id) { startGeneration(next) }
                return
            }
            let url = row.url
            if productBusyElsewhere(id) {
                listingConsents[id] = nil
                updateListingRow(id) { $0.phase = .waitingForOther }
                for next in generationLine.finish(id) { startGeneration(next) }
                return
            }
            updateListingRow(id) { $0.phase = .generating(GenerationProgress(fraction: 0, status: "Submitting")) }
            runListing(id) { studio in
                defer {
                    studio.listingConsents[id] = nil
                    for next in studio.generationLine.finish(id) { studio.startGeneration(next) }
                }
                // The quit may have begun since this task was made.
                guard !studio.isStoppingToQuit else { return }
                do throws(ListingFailure) {
                    let entry = try await job.generate(consent) { [weak studio] progress in
                        Task { @MainActor in studio?.showGenerationProgress(progress, in: id) }
                    }
                    guard let row = studio.listingRow(id) else { return }
                    let review =
                        row.review
                        ?? ListingReview(
                            listing: ProductListing(productURL: url?.absoluteString ?? ""),
                            proposal: PieceFormProposal(productURL: url?.absoluteString), notes: [])
                    studio.updateListingRow(id) {
                        $0.entry = entry
                        $0.phase = .review(review, ModelSearch(result: .generated(entry), notes: []))
                    }
                    if studio.listingStopping.contains(id) { studio.listingStopping.remove(id) }
                    studio.rowLeftWork(id)
                } catch {
                    guard studio.listingRow(id) != nil else { return }
                    switch error {
                    case .canceledAfterCharge:
                        studio.endListingRow(id)
                        studio.showChargeNotice(error.description, in: id)
                    case .canceled:
                        studio.endListingRow(id)
                    case .capReached, .generation(.busy), .generation(.noKey), .generation(.rejected):
                        await studio.returnToOffer(id, after: error, job: job)
                    case .alreadyGenerating:
                        // Another row paid first: give up the place in line, then wait for its model (decisions 611,
                        // 612 and 643).
                        studio.listingConsents[id] = nil
                        for next in studio.generationLine.finish(id) { studio.startGeneration(next) }
                        await studio.searchListing(id)
                    default:
                        switch await job.afterFailedGeneration(error) {
                        case .nothingCharged: await studio.returnToOffer(id, after: error, job: job)
                        case .pending(let search): studio.showPaidGeneration(search, after: error, in: id)
                        case .unknown: studio.fail(id, error)
                        }
                    }
                }
            }
        }

        /// Brings row `id` back to the offer it was confirmed from, its photo, words and prepared image as they were, so
        /// Generate can be pressed again after a refusal that started and charged nothing: a busy service (decision
        /// 1341), the month's cap, a missing key or the service's own refusal (decision 1820), or after a generation
        /// that ended without a model, which is not charged (decision 1822).
        private func returnToOffer(_ id: UUID, after failure: ListingFailure, job: ListingJob) async {
            let month = await job.refreshedMonth()
            guard let row = listingRow(id) else { return }
            if listingStopping.contains(id) { return endListingRow(id) }
            guard let offer = row.confirmedOffer else { return fail(id, failure) }
            updateListingRow(id) {
                $0.phase = month.map(offer.withMonth) ?? offer
                $0.problem = failure.description
            }
            showChargeNotice(failure.description, in: id)
            rowLeftWork(id)
        }

        /// Row `id`'s generation was paid for, or perhaps, and `failure` kept its model away: the row stops at the
        /// record as a later import of the product would, to be downloaded again for nothing or discarded (decisions
        /// 453 and 1822).
        private func showPaidGeneration(_ search: ModelSearch, after failure: ListingFailure, in id: UUID) {
            guard let row = listingRow(id) else { return }
            showChargeNotice(failure.description, in: id)
            if listingStopping.contains(id) { return endListingRow(id) }
            show(search, review: row.review ?? Self.minimalReview(url: row.url, name: row.name), in: id)
            rowLeftWork(id)
        }

        /// Downloads the library's model the owner accepted, in the background.
        func acceptLibraryOffer() {
            guard let sheet = listingSheet, let job = listingJobs[sheet.id],
                case .review(let review, let search?) = sheet.phase, case .libraryMatch(let offer) = search.result
            else { return }
            let id = sheet.id
            importSheetWentDown(.continued, row: sheet.id)
            openListingRowID = nil
            updateListingRow(id) { $0.phase = .findingModel("Downloading the library's model…") }
            runListing(id) { studio in
                do throws(ListingFailure) {
                    let entry = try await job.acceptLibrary(offer)
                    guard studio.listingRow(id) != nil else { return }
                    studio.updateListingRow(id) {
                        $0.entry = entry
                        $0.phase = .review(review, ModelSearch(result: .fromPage(entry), notes: search.notes))
                    }
                    studio.rowLeftWork(id)
                } catch {
                    studio.fail(id, error)
                }
            }
        }

        // MARK: Durability

        /// Every generation pending in the catalog, not a retexture or a photo's edit, which wait for their piece's sheet
        /// and their product's next offer (decision 1791), becomes a row at launch (decision 613): one
        /// whose task is known resumes as Generating and pays nothing; one that cannot be finished asks for Retry
        /// Download or Discard. A row already waiting on the task is not added twice.
        func resumePendingGenerations(now: Date = Date()) {
            guard let services = listingServices else { return }
            for pending in services.catalog.pendingGenerations(now: now) where pending.isGeneration {
                guard !listingRows.contains(where: { $0.productKeys.contains(where: pending.identifiers.contains) })
                else { continue }
                let identifiers = pending.identifiers.compactMap(ProductIdentifier.init(key:))
                let url = URL(string: pending.productURL).flatMap {
                    $0.scheme == "https" || $0.scheme == "http" ? $0 : nil
                }
                // A model made from the owner's photo has no page, and its piece is not named yet (decision 2103).
                guard url != nil || identifiers.contains(where: { $0.photoSHA256 != nil }) else { continue }
                let folder = Self.newListingFolder()
                let review = Self.minimalReview(
                    url: url, name: url == nil ? nil : pending.name, maker: pending.maker, identifiers: identifiers)
                var row = ListingRow(url: url, name: pending.name, phase: .reading, workFolder: folder)
                row.review = review
                row.productKeys = Set(pending.identifiers)
                listingRows.insert(row, at: 0)
                listingRowServices[row.id] = services
                listingJobs[row.id] = Self.newJob(for: row, services: services)
                if pending.canRetry && services.generator != nil {
                    resumePending(pending, in: row.id, atLaunch: true)
                } else {
                    let reason = ListingJob.unfinishableReason(pending)
                    updateListingRow(row.id) {
                        $0.phase = .review(
                            review, ModelSearch(result: .pendingGeneration(pending, reason: reason), notes: []))
                    }
                }
            }
        }

        // MARK: Placing

        /// The piece sheet with the page's proposal applied, and the product page; it keeps the waiting product the
        /// listing read, which saving the piece removes (decision 506), and the row, which saving ends (decision 610).
        func pieceSheetProposing(_ row: ListingRow) -> PieceSheetState {
            var form = PieceForm(unit: preferredPieceUnit)
            if let review = row.review { form.apply(review.proposal) }
            // A suggestion's chosen size fills what the page left empty, proposed (decision 1142).
            if let proposal = row.origin?.sizeProposal(missingFrom: form) { form.apply(proposal) }
            if form.text(.productURL).isEmpty, let url = row.url {
                form.set(.productURL, to: row.review?.listing.productURL ?? url.absoluteString)
            }
            var state = PieceSheetState(
                pieceID: nil, form: form, extractionNotes: row.review?.proposal.dropped ?? [],
                queuedListingID: row.queuedID, selection: row.review?.listing.selection)
            state.listingRowID = row.id
            return state
        }

        /// The house's piece linked to catalog entry `entryID`, one without a model first, so an import gives it the
        /// model; `nil` when none links it (decision 835).
        func housePiece(linkedTo entryID: String) -> Piece? {
            let linked = pieces.filter { $0.catalogEntryID == entryID }
            return linked.first { $0.modelFile == nil } ?? linked.first
        }

        /// The house's piece linked to the open import's entry, which the review names (decision 835).
        var listingHousePiece: Piece? {
            listingSheet?.entry.flatMap { housePiece(linkedTo: $0.id) }
        }

        /// Confirm Fields…: with a model, the capture sheet's placing step over the entry's models at its turn,
        /// finished first to the page's selection (mirrored to the hand chosen; decision 545); without one, the piece
        /// sheet with the proposal. The row shows Placing… until the piece is saved or the sheets are canceled. When the
        /// house already has a piece linked to the entry (decision 835), the default makes no second piece: one with
        /// its model opens, and one without it is the piece the placing step returns to, so saving gives it the model,
        /// finished to that piece's own selection. `asNewPiece` (Add as New Piece) makes a new piece regardless, for a
        /// second of the same product or a variant reached through the same page's entry.
        func continueToPlacing(asNewPiece: Bool = false) {
            guard let sheet = listingSheet else { return }
            if sheet.review?.isWallArt == true {
                openWallArtSheet(sheet)
                return
            }
            let linked = asNewPiece ? nil : sheet.entry.flatMap { housePiece(linkedTo: $0.id) }
            if let linked, linked.modelFile != nil {
                openLinkedPiece(linked.id, from: sheet)
                return
            }
            var returnTo = pieceSheetProposing(sheet)
            if let linked {
                var existing = pieceSheetState(for: linked)
                existing.listingRowID = sheet.id
                existing.queuedListingID = sheet.queuedID
                existing.selection = linked.selection ?? sheet.review?.listing.selection
                returnTo = existing
            }
            // The mirror and finishes follow the piece's own selection when it has one (decision 835).
            let selection = linked?.selection ?? sheet.review?.listing.selection
            let id = sheet.id
            openListingRowID = nil
            updateListingRow(id) {
                $0.readyPhase = $0.phase
                $0.phase = .placing
            }
            let services = listingRowServices[id] ?? listingServices
            guard let entry = sheet.entry, let services, services.catalog.modelURL(for: entry) != nil else {
                pieceSheet = returnTo
                return
            }
            placeSavedModel(
                entry, services: services, returnTo: returnTo, workFolder: sheet.workFolder, selection: selection,
                listing: sheet.review?.listing)
        }

        /// Wall art's Confirm Picture… (decision 1199): the piece sheet with the page's proposal and the crop proposed on
        /// the best photo, never the placing step. With no photo, the sheet says why and asks for one. Saving the piece
        /// ends the row and removes its waiting page, as for any import (decisions 506 and 610).
        private func openWallArtSheet(_ row: ListingRow) {
            openListingRowID = nil
            updateListingRow(row.id) {
                $0.readyPhase = $0.phase
                $0.phase = .placing
            }
            var state = pieceSheetProposing(row)
            let candidates = row.artCandidates ?? []
            if candidates.isEmpty {
                var reason = ArtText.dropThePhoto
                if case .review(_, let search?) = row.phase, case .none(let why) = search.result { reason = why }
                state.extractionNotes.append(reason)
            }
            pieceSheet = state
            proposePieceSheetArt(candidates)
        }

        /// The import's product is a piece the house has with its model: the import ends, its waiting page with it,
        /// and the piece opens (decision 835).
        private func openLinkedPiece(_ pieceID: String, from row: ListingRow) {
            openListingRowID = nil
            if let queued = row.queuedID { removeWaitingListing(queued) }
            endListingRow(row.id)
            openPiece(pieceID)
        }

        /// Use the Saved Model… in the sheet of a piece linked to a catalog entry whose model it lacks (decision 835):
        /// the placing step over the entry's model, returning to the piece's sheet, whose Save attaches it.
        func useSavedModel() {
            guard canImportCapture, let state = pieceSheet, let id = state.pieceID, state.pendingModel == nil,
                !isAttachingModel(to: id),
                let entry = state.savedModel, let services = listingServices,
                services.catalog.modelURL(for: entry) != nil
            else { return }
            let piece = pieces.first { $0.id == id }
            let returnTo = closePieceSheetForCapture() ?? state
            let folder = StudioModel.newListingFolder()
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            placeSavedModel(
                entry, services: services, returnTo: returnTo, workFolder: folder, selection: piece?.selection,
                listing: nil)
        }

        /// Opens the placing step over catalog entry `entry`'s models, finished to `selection`, returning to
        /// `returnTo`.
        private func placeSavedModel(
            _ entry: CatalogEntry, services: ListingServices, returnTo: PieceSheetState, workFolder: URL,
            selection: ProductSelection?, listing: ProductListing?
        ) {
            guard let working = services.catalog.modelURL(for: entry) else { return }
            let full = services.catalog.fullModelURL(for: entry)
            let attachment = ListingAttachment(
                entryID: entry.id, sourceWorking: working, sourceFull: full, yawDegrees: entry.frontTurnDegrees,
                originalWorking: working, originalFull: full, frontTurnDegrees: entry.frontTurnDegrees,
                selection: selection, modelHand: entry.modelHand, kind: returnTo.form.kind, entry: entry,
                listing: listing)
            captureSheet = CaptureSheetState(
                source: .model(working), phase: .finishing, returnTo: returnTo, workFolder: workFolder,
                listing: attachment)
            refinishPlacingModel(mirror: nil, parts: attachment.parts, yaw: Self.startingYaw(for: entry))
        }

        /// The placing step and the piece sheet over row `id` ended: with a piece saved the row is done, and a
        /// suggestion's import offers its `piece` for its item (decision 873); otherwise it is ready to place again, in a fresh work folder, since the sheets removed theirs (decision 610).
        func listingPlacingEnded(_ id: UUID, saved: Bool, piece: Piece? = nil) {
            guard let row = listingRow(id), row.phase == .placing else { return }
            if saved {
                if let origin = row.origin, var piece {
                    // The piece keeps where it came from; a failure to write it leaves the piece as it was saved.
                    piece.suggestedFrom = origin
                    try? pieceCatalog.update(piece)
                    reloadPieces(readingPlacements: false)
                }
                if let target = row.target, let piece {
                    suggestionPieceSaved(
                        piece, target: target, source: row.origin?.source, thumbnail: row.thumbnail)
                }
                endListingRow(id)
                return
            }
            let folder = Self.newListingFolder()
            updateListingRow(id) {
                $0.phase = $0.readyPhase ?? .review(Self.minimalReview(url: $0.url, name: $0.name), nil)
                $0.readyPhase = nil
                $0.workFolder = folder
            }
            if let job = listingJobs[id] {
                // The job keeps the page it read, in the new folder (decision 644).
                job.moveWork(to: folder)
            } else if let services = listingRowServices[id] ?? listingServices {
                var row = row
                row.workFolder = folder
                listingJobs[id] = Self.newJob(for: row, services: services)
            }
        }

        /// A job for `row` in its work folder: its page's, or its photos', known by the photo it was made from.
        private static func newJob(for row: ListingRow, services: ListingServices) -> ListingJob {
            guard let url = row.url else {
                return ListingJob(
                    photosNamed: row.name, identity: row.productKeys.compactMap(ProductIdentifier.init(key:)),
                    services: services, workFolder: row.workFolder)
            }
            return ListingJob(url: url, services: services, workFolder: row.workFolder)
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
        ) throws(PieceModelNormalizeError) -> (working: URL, full: URL?, fullProblem: String?) {
            let working = folder.appending(path: "listing-piece.usdz")
            _ = try PieceModelNormalizer.write(
                modelAt: attachment.sourceWorking, turnedBy: attachment.yawDegrees, scaledTo: size, to: working)
            var full: URL?
            var fullProblem: String?
            if let source = attachment.sourceFull {
                let target = folder.appending(path: "listing-piece-full.usdz")
                do throws(PieceModelNormalizeError) {
                    _ = try PieceModelNormalizer.write(
                        modelAt: source, turnedBy: attachment.yawDegrees, scaledTo: size, to: target)
                    full = target
                } catch {
                    // Said, not dropped in silence (decision 835).
                    fullProblem = error.description
                }
            }
            return (working, full, fullProblem)
        }
    }
#endif
