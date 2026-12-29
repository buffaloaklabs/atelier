#if os(macOS)
    import AtelierCore
    import AtelierStudio
    import AtelierUSD
    import Foundation

    /// See the Room with These (decisions 1891 to 1896): the products Products proposes, shown in the room in 3D. One
    /// question covers the whole room; then models are fetched or made, the 3D view draws each as it arrives, and
    /// nothing is written to the house until Keep.
    extension StudioModel {
        /// A model being paid for, from the question or Try Again, or one paid for being downloaded again, until it ends.
        /// It outlives the preview: a model being made when the preview closes is finished and saved.
        struct PreviewGeneration {
            enum Work {
                case make(GenerationConsent)
                /// Paid for already, so it takes no place in the line.
                case download(PendingGeneration)
            }

            var previewID: UUID
            var rowID: String
            /// The product's identifier keys, by which an import of it waits (`productBusyElsewhere`; decision 1900).
            var productKeys: Set<String>
            var name: String
            var job: ListingJob
            var work: Work
            /// The offer it was asked for with, which Try Again asks again.
            var offer: ProductPreview.Offer?
            var folder: URL
        }

        /// What the 3D view draws in place of the layout's own pieces while a preview is up.
        struct PreviewDrawing: Equatable {
            var models: [String: URL] = [:]
            var imageFiles: [String: URL] = [:]
            var pieceImages: [String: SurfaceImage] = [:]
        }

        /// The rows See the Room with These would show: each with a product proposed.
        private var previewableRows: [(row: ProductPlanRow, proposal: ProductProposal)] {
            guard let state = products, let plan = state.plan, !state.awaitsPlan else { return [] }
            return plan.rows.compactMap { row in
                if case .proposal(let proposal) = row.content { return (row, proposal) }
                return nil
            }
        }

        var canPreviewProducts: Bool {
            listingServices != nil && productPreview == nil && !isStoppingToQuit && !previewableRows.isEmpty
        }

        // MARK: The question

        /// The button in Products: opens the sheet and looks for each product's model, asking no model and paying for
        /// nothing (decision 1892).
        func startProductPreview() {
            guard canPreviewProducts, let services = listingServices, let state = products,
                let layout = session?.layout
            else { return }
            let items = ProductPreview.items(
                of: previewableRows.map { ($0.row.itemIDs, $0.proposal.chosen) }, in: layout)
            guard !items.isEmpty else { return }
            let preview = ProductPreview(roomSlug: state.roomSlug, variant: state.variant, items: items)
            let folder = Self.newListingFolder()
            previewFolder = folder
            previewServices = services
            previewThumbnails = state.thumbnails
            productPreview = preview
            let rows = items.map(\.rowID)
            previewFindTask = Task { [weak self] in
                // Three pages at a time, as Import All reads them (decision 1231).
                await withTaskGroup(of: Void.self) { group in
                    var next = rows.makeIterator()
                    for _ in 0..<GenerationLine<String>.pageLimit {
                        guard let row = next.next() else { break }
                        group.addTask { await self?.findPreviewLook(row, of: preview.id) }
                    }
                    while await group.next() != nil {
                        guard !Task.isCancelled, let row = next.next() else { continue }
                        group.addTask { await self?.findPreviewLook(row, of: preview.id) }
                    }
                }
            }
        }

        /// Changes row `rowID` of preview `id`; nothing once that preview is closed.
        private func updatePreview(_ rowID: String, of id: UUID, _ change: (inout ProductPreview.Item) -> Void) {
            guard productPreview?.id == id else { return }
            productPreview?.update(rowID, change)
        }

        /// Whether the product's own page may be loaded on the owner's click: its store allows some automated access
        /// (a store read only through pages the owner sends never does), and the address is a web page's.
        private func previewPage(of product: SuggestionProduct) -> Result<URL, PreviewRefusal> {
            guard let url = URL(string: product.pageURL), url.scheme == "https" || url.scheme == "http" else {
                return .failure(PreviewRefusal(reason: ProductPreviewText.noPage))
            }
            if let source = product.shownEntry?.source,
                let terms = sourceRegistry().source(id: source)?.terms, terms.automatedAccess == .none
            {
                return .failure(PreviewRefusal(reason: ProductPreviewText.pagesNotRead))
            }
            return .success(url)
        }

        struct PreviewRefusal: Error {
            var reason: String
        }

        /// Looks for row `rowID`'s look, free ways first: a model saved on this Mac, a picture for a rug or wall art,
        /// the page's own model, and last a generation, only offered.
        private func findPreviewLook(_ rowID: String, of id: UUID) async {
            guard !Task.isCancelled, productPreview?.id == id, let item = productPreview?.item(rowID),
                let services = previewServices, let folder = previewFolder
            else { return }
            func box(_ reason: String?) { updatePreview(rowID, of: id) { $0.state = .ready(.box(reason)) } }
            let product = item.candidate.product
            var identifiers = product.identifiers
            identifiers += ProductIdentifier.canonicalURL(product.pageURL).map { [$0] } ?? []
            if services.generations.isUnderWay(identifiers) {
                return waitForPreviewModel(identifiers, in: rowID, of: id)
            }
            let catalog = services.catalog
            let saved = await Task.detached { [identifiers] in catalog.savedEntries(matching: identifiers) }.value
            var passing: Set<String> = []
            for entry in saved {
                guard await !placePreviewModel(entry, source: .saved, in: rowID, of: id) else { return }
                passing.insert(entry.id)
            }
            // A model paid for is never paid for again unasked, whatever its shape (decision 1903).
            if saved.contains(where: \.isPaidFor) {
                return box(ProductPreviewText.box(ProductPreviewText.paidAnotherShape))
            }
            var misfit = saved.isEmpty ? nil : ProductPreviewText.misfit(.saved)

            let url: URL
            switch previewPage(of: product) {
            case .success(let page): url = page
            case .failure(let refusal): return box(refusal.reason)
            }
            updatePreview(rowID, of: id) { $0.state = .reading }
            let work = folder.appending(path: "page-\(rowID)", directoryHint: .isDirectory)
            try? FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
            let job = ListingJob(url: url, services: services, workFolder: work)
            do throws(ListingFailure) {
                _ = try await job.read(extractionModel: nil)
            } catch {
                return box(ProductPreviewText.box(error.description))
            }
            guard !Task.isCancelled, productPreview?.id == id else { return }
            if item.isFlat { return await findPreviewPicture(item, job: job, folder: folder, of: id) }
            // The page may name the product better than its listing does.
            let named = await job.identifiers
            if services.generations.isUnderWay(named) { return waitForPreviewModel(named, in: rowID, of: id) }
            while true {
                let search = await job.findModel(passing: passing)
                guard !Task.isCancelled, productPreview?.id == id else { return }
                let found: (entry: CatalogEntry, source: ProductPreview.Source)
                switch search.result {
                case .inCatalog(let entry), .generatedEarlier(let entry), .generated(let entry): found = (entry, .saved)
                case .samePageEntry(let entry): found = (entry, .samePage)
                case .fromPage(let entry): found = (entry, .page)
                case .offerGeneration(let offer):
                    guard !offer.photos.isEmpty else { return box(ProductPreviewText.noPhotos) }
                    previewJobs[rowID] = job
                    productPreview?.offer(
                        ProductPreview.Offer(
                            photos: offer.photos, photo: offer.preselected ?? 0, price: offer.estimate,
                            isSure: offer.preselected != nil),
                        for: rowID, month: ProductPreview.Month(spent: offer.monthToDate, cap: offer.cap),
                        misfit: misfit)
                    return
                case .libraryMatch: return box(ProductPreviewText.inLibrary)
                case .pendingGeneration(let pending, let reason):
                    guard pending.canRetry else {
                        return box(
                            ProductPreviewText.box("\(reason) \(ProductPreviewText.discardByImporting)"))
                    }
                    previewJobs[rowID] = job
                    return updatePreview(rowID, of: id) {
                        $0.state = .ready(.box(ProductPreviewText.paidEarlier))
                        $0.retry = .download(pending)
                    }
                case .wallArt: return box(ProductPreviewText.noFlatPicture)
                case .none(let reason):
                    return box(ProductPreviewText.box(misfit == nil ? reason : ProductPreviewText.anotherShape))
                }
                if await placePreviewModel(found.entry, source: found.source, in: rowID, of: id) { return }
                if found.entry.isPaidFor {
                    return box(ProductPreviewText.box(ProductPreviewText.paidAnotherShape))
                }
                // The same entry again would be found for good.
                guard passing.insert(found.entry.id).inserted else {
                    return box(ProductPreviewText.box(ProductPreviewText.anotherShape))
                }
                if misfit == nil || found.source == .page { misfit = ProductPreviewText.misfit(found.source) }
            }
        }

        /// Row `rowID`'s model is being made by another job: an import, a preview closed since, or another row of this
        /// one. When that ends the row looks again, and finds what was made (decision 1900).
        private func waitForPreviewModel(_ identifiers: [ProductIdentifier], in rowID: String, of id: UUID) {
            guard productPreview?.id == id, let services = previewServices else { return }
            updatePreview(rowID, of: id) { $0.state = .madeElsewhere }
            previewWaits[rowID] = Task { [weak self] in
                await services.generations.waitUntilFree(identifiers)
                guard !Task.isCancelled, let self, self.productPreview?.id == id else { return }
                self.updatePreview(rowID, of: id) { $0.state = .waiting }
                self.previewWaits[rowID] = nil
                await self.findPreviewLook(rowID, of: id)
                self.refreshPreviewRoom()
            }
        }

        /// A rug's or wall art's picture from its page's photos (decision 1893), kept in the preview's folder.
        private func findPreviewPicture(
            _ item: ProductPreview.Item, job: ListingJob, folder: URL, of id: UUID
        ) async {
            func box(_ reason: String) { updatePreview(item.rowID, of: id) { $0.state = .ready(.box(reason)) } }
            guard case .wallArt(let photos) = await job.findArtPhotos().result else {
                return box(ProductPreviewText.noPhotos)
            }
            let size = item.piece.size
            let height = item.piece.kind == .rug ? size.depth : size.height
            let kind = item.piece.kind
            let reader = ArtImageReader(preparer: surfaceImagePreparer, coder: swatchCoder)
            let look = await Task.detached(priority: .userInitiated) { () -> ProductPreview.Look? in
                let candidates = await reader.candidates(files: photos, width: size.width, height: height)
                guard
                    let chosen = ProductPreviewPicture.choose(
                        candidates, kind: kind, width: size.width, height: height),
                    case .success(let picture) = reader.cropped(chosen.candidate, to: chosen.candidate.finding.crop)
                else { return nil }
                let name = "\(SHA256Digest.hex(of: picture.bytes)).\(picture.fileExtension.rawValue)"
                let file = folder.appending(path: name)
                guard (try? picture.bytes.write(to: file, options: .atomic)) != nil else { return nil }
                return .picture(picture, quarterTurns: chosen.quarterTurns, file: file)
            }.value
            guard let look else { return box(ProductPreviewText.noFlatPicture) }
            updatePreview(item.rowID, of: id) { $0.state = .ready(look) }
        }

        /// Uses the offer's next photo, on the owner's click.
        func useNextPreviewPhoto(of rowID: String) {
            guard productPreview?.phase == .asking else { return }
            productPreview?.useNextPhoto(of: rowID)
        }

        func setPreviewChecked(_ checked: Bool, row rowID: String) {
            guard productPreview?.phase == .asking else { return }
            productPreview?.update(rowID) { $0.isChecked = checked }
        }

        /// The question answered: the models checked are paid for at the price shown, up to eight at once with any
        /// other generation of the window's (decisions 611 and 1897), and the room opens in 3D at once, each product a box until its
        /// model arrives.
        func showProductPreview() async {
            guard var preview = productPreview, preview.canShow, !isStoppingToQuit, let folder = previewFolder,
                products != nil
            else { return }
            let offers = Dictionary(uniqueKeysWithValues: preview.checked.map { ($0.rowID, $0) })
            let rows = preview.startShowing()
            productPreview = preview
            // Showing before the mode changes, which forgets Products and any preview still asking.
            mode = .edit
            showRoom3D()
            guard showsRoom3D else { return endProductPreview() }
            refreshPreviewRoom()
            for rowID in rows {
                guard let offer = offers[rowID]?.offer else { continue }
                await makePreviewModel(offer, in: rowID, of: preview.id, folder: folder)
                guard productPreview?.id == preview.id, !isStoppingToQuit else { return }
            }
        }

        // MARK: Making models

        /// Try Again on a box: the press is the owner's yes to the price on it, or downloads for nothing a model paid for
        /// (decision 1904).
        func retryPreviewModel(row rowID: String) async {
            guard !isStoppingToQuit, let preview = productPreview, let item = preview.item(rowID),
                let folder = previewFolder, let job = previewJobs[rowID],
                let retry = productPreview?.takeRetry(of: rowID)
            else { return }
            switch retry {
            case .make(let offer): await makePreviewModel(offer, in: rowID, of: preview.id, folder: folder)
            case .download(let pending):
                let id = UUID()
                let keys = Set(pending.identifiers)
                previewGenerations[id] = PreviewGeneration(
                    previewID: preview.id, rowID: rowID, productKeys: keys, name: item.name, job: job,
                    work: .download(pending),
                    folder: folder)
                startPreviewGeneration(id)
            }
        }

        /// Pays for the model of a row the owner said yes to, at `offer`'s price and never more, once the line has a
        /// place for it.
        private func makePreviewModel(
            _ offer: ProductPreview.Offer, in rowID: String, of id: UUID, folder: URL
        ) async {
            guard let name = productPreview?.item(rowID)?.name, let job = previewJobs[rowID] else { return }
            let consent = await job.confirm(photo: offer.photo)
            guard productPreview?.id == id, !isStoppingToQuit else { return }
            guard let consent, consent.estimate.currency == offer.price.currency,
                consent.estimate.amount <= offer.price.amount
            else {
                var asked = offer
                if let consent { asked.price = consent.estimate }
                return previewItemEnded(
                    rowID, of: id, .box(ProductPreviewText.box(ProductPreviewText.priceChanged)),
                    retry: consent == nil ? nil : .make(asked))
            }
            let keys = Set(await job.identifiers.map(\.key))
            guard productPreview?.id == id, !isStoppingToQuit else { return }
            let generation = UUID()
            previewGenerations[generation] = PreviewGeneration(
                previewID: id, rowID: rowID, productKeys: keys, name: name, job: job, work: .make(consent),
                offer: offer, folder: folder)
            if generationLine.request(generation) { startGeneration(generation) }
        }

        /// Starts a preview's generation, which has a place in the window's line (`startGeneration` hands it over), or
        /// its download, which needs none.
        func startPreviewGeneration(_ id: UUID) {
            guard let generation = previewGenerations[id] else { return }
            let row = generation.rowID
            let preview = generation.previewID
            if case .make = generation.work {
                updatePreview(row, of: preview) {
                    $0.state = .generating(GenerationProgress(fraction: 0, status: "Submitting"))
                }
            }
            previewTasks[id] = Task { [weak self] in
                guard let self else { return }
                var made: CatalogEntry?
                let show: @Sendable (GenerationProgress) -> Void = { [weak self] progress in
                    Task { @MainActor in
                        self?.updatePreview(row, of: preview) {
                            if case .generating = $0.state { $0.state = .generating(progress) }
                        }
                    }
                }
                do throws(ListingFailure) {
                    // The quit may have begun since this task was made.
                    if self.isStoppingToQuit || Task.isCancelled { throw .canceled }
                    switch generation.work {
                    case .make(let consent): made = try await generation.job.generate(consent, progress: show)
                    case .download(let pending):
                        made = try await generation.job.retryPending(pending, progress: show)
                    }
                } catch {
                    await self.previewGenerationFailed(generation, error)
                }
                self.previewGenerations[id] = nil
                self.productLeft(generation.productKeys, by: id)
                for next in self.generationLine.finish(id) { self.startGeneration(next) }
                if let made, await !self.placePreviewModel(made, source: .generated, in: row, of: preview) {
                    self.previewItemEnded(
                        row, of: preview, .box(ProductPreviewText.box(ProductPreviewText.paidAnotherShape)))
                }
                self.previewTasks[id] = nil
                self.removePreviewFolder(generation.folder)
            }
        }

        /// A generation or a download gave no model: the product is a box that says why, with Try Again when nothing
        /// was charged or the model can still be downloaded. Once the preview is closed a notice says so.
        private func previewGenerationFailed(_ generation: PreviewGeneration, _ failure: ListingFailure) async {
            let row = generation.rowID
            if failure == .alreadyGenerating {
                // Another job pays, or paid since: its model is this product's.
                let identifiers = await generation.job.identifiers
                return waitForPreviewModel(identifiers, in: row, of: generation.previewID)
            }
            var reason = failure.description
            var retry: ProductPreview.Retry?
            switch failure {
            case .canceled, .canceledAfterCharge: break
            case .capReached, .generation(.busy), .generation(.noKey), .generation(.rejected):
                retry = generation.offer.map { .make($0) }
            default:
                switch await generation.job.afterFailedGeneration(failure) {
                case .nothingCharged: retry = generation.offer.map { .make($0) }
                case .pending(let search):
                    guard case .pendingGeneration(let pending, _) = search.result else { break }
                    if pending.canRetry {
                        retry = .download(pending)
                    } else {
                        reason += " " + ProductPreviewText.discardByImporting
                    }
                case .unknown: break
                }
            }
            if productPreview?.id == generation.previewID {
                previewItemEnded(row, of: generation.previewID, .box(ProductPreviewText.box(reason)), retry: retry)
            } else if !isStoppingToQuit {
                if case .download? = retry { reason += " " + ProductPreviewText.importToDownload }
                notice = Notice(message: ProductPreviewText.failedLater(generation.name, reason))
            }
        }

        private func previewItemEnded(
            _ rowID: String, of id: UUID, _ look: ProductPreview.Look, retry: ProductPreview.Retry? = nil
        ) {
            updatePreview(rowID, of: id) {
                $0.state = .ready(look)
                $0.retry = retry
            }
            refreshPreviewRoom()
        }

        /// Writes `entry`'s model at the product's size into the preview's folder and draws it. A model whose shape
        /// cannot be that size at its turn is tried a quarter turn round, since a store's model may lie either way.
        /// `false` when it cannot be drawn at that size, which leaves the row as it was; `true` too once the preview is
        /// closed, when nothing more is to be tried.
        private func placePreviewModel(
            _ entry: CatalogEntry, source: ProductPreview.Source, in rowID: String, of id: UUID
        ) async -> Bool {
            guard productPreview?.id == id, let item = productPreview?.item(rowID), let folder = previewFolder else {
                return true
            }
            guard let model = previewServices?.catalog.modelURL(for: entry) else { return false }
            let turn = Self.startingYaw(for: entry)
            let size = item.piece.size
            let written = await Task.detached(executorPreference: USDWork.executor, priority: .userInitiated) {
                Self.writePreviewModel(model, turn: turn, trying: [0, 90], size: size, row: rowID, in: folder)
            }.value
            guard productPreview?.id == id else { return true }
            guard case .success(let written) = written else { return false }
            previewEntries[entry.id] = entry
            previewItemEnded(
                rowID, of: id, .model(entryID: entry.id, source: source, turn: written.turn, file: written.file))
            return true
        }

        /// `source` turned by `turn` (squared up to its walls with `nil`) plus the first of `steps` at which it can be
        /// `size` without being stretched out of shape, written into `folder` under a name of its own.
        nonisolated static func writePreviewModel(
            _ source: URL, turn: Double?, trying steps: [Double], size: ItemSize, row: String, in folder: URL
        ) -> Result<(file: URL, turn: Double), PreviewRefusal> {
            var start = turn ?? 0
            if turn == nil, let shape = try? PieceModelCheck.shape(modelAt: source) {
                start = shape.footprint.startingTurn()
            }
            var reason = "its model could not be read."
            for step in steps {
                let turn = Angle.normalized(start + step)
                let file = folder.appending(path: "model-\(row)-\(UUID().uuidString).usdz")
                do throws(PieceModelNormalizeError) {
                    _ = try PieceModelNormalizer.write(modelAt: source, turnedBy: turn, scaledTo: size, to: file)
                    return .success((file, turn))
                } catch {
                    reason = error.description
                    guard case .distorted = error else { break }
                    reason = ProductPreviewText.anotherShape
                }
            }
            return .failure(PreviewRefusal(reason: reason))
        }

        /// Turn in the panel: the model a quarter turn further, or the next turn its shape allows. The turn is saved
        /// with the model, so a later import or preview starts from it.
        func turnPreviewModel(row rowID: String) async {
            guard let preview = productPreview, preview.phase == .showing, turningPreviewRow == nil,
                let item = preview.item(rowID),
                case .model(let entryID, let source, let turn, _)? = item.look, let folder = previewFolder,
                let entry = previewEntries[entryID], let catalog = previewServices?.catalog,
                let model = catalog.modelURL(for: entry)
            else { return }
            turningPreviewRow = rowID
            defer { turningPreviewRow = nil }
            let size = item.piece.size
            let written = await Task.detached(executorPreference: USDWork.executor, priority: .userInitiated) {
                let written = Self.writePreviewModel(
                    model, turn: turn, trying: [90, 180, 270], size: size, row: rowID, in: folder)
                if case .success(let written) = written, let shape = try? PieceModelCheck.shape(modelAt: model) {
                    let turned = shape.triangles.map {
                        (
                            $0.0.rotated(byDegrees: written.turn), $0.1.rotated(byDegrees: written.turn),
                            $0.2.rotated(byDegrees: written.turn)
                        )
                    }
                    let bounds = shape.footprint.bounds(turnedBy: written.turn)
                    try? catalog.setFront(
                        turn: written.turn, outline: PlanOutline.trace(triangles: turned),
                        bounds: OutlineBounds(min: bounds.min, max: bounds.max), of: entryID)
                }
                return written
            }.value
            guard productPreview?.id == preview.id, case .success(let model) = written else { return }
            previewItemEnded(
                rowID, of: preview.id, .model(entryID: entryID, source: source, turn: model.turn, file: model.file))
        }

        // MARK: The room

        /// A click on a product in the panel: its items are selected, those still in the layout (decision 1905).
        func selectPreviewProduct(row rowID: String) {
            guard let item = productPreview?.item(rowID), let layout = session?.layout else { return }
            let present = item.itemIDs.filter { layout.item($0) != nil }
            if !present.isEmpty { selection = ItemSelection(present) }
        }

        /// The panel's rows whose items are selected.
        var selectedPreviewRows: Set<String> { productPreview?.rows(selected: selection.itemIDs) ?? [] }

        func setPreviewIncluded(_ included: Bool, row rowID: String) {
            guard productPreview?.phase == .showing else { return }
            productPreview?.update(rowID) { $0.isIncluded = included }
            refreshPreviewRoom()
        }

        /// The layout or its room changed, or another layout is shown: a preview of this one is worked out again, and
        /// one of another is closed.
        func productPreviewLayoutChanged() {
            guard let preview = productPreview, preview.phase != .keeping else { return }
            guard openRoom?.slug == preview.roomSlug, activeVariant == preview.variant, session != nil else {
                return endProductPreview()
            }
            refreshPreviewRoom()
        }

        /// Works out the room with the products in it, off the main actor; the latest asked for lands. Only what is
        /// placed is compared, so a model arriving draws at once without the rules running again.
        func refreshPreviewRoom() {
            guard let preview = productPreview, preview.phase == .showing, let session else { return }
            let placed = preview.items.filter(\.isIncluded)
            let key = PreviewRoomKey(layout: session.layout, room: session.room.room, rows: placed.map(\.rowID))
            guard key != previewRoomKey else { return }
            previewRoomKey = key
            let layout = session.layout
            let room = session.room
            let profile = session.profile
            previewRoomTask = Task { [weak self] in
                let made = await Task.detached(priority: .userInitiated) {
                    ProductPreviewRoom.make(placing: placed, in: layout, room: room, profile: profile)
                }.value
                guard let self, self.productPreview?.id == preview.id, self.previewRoomKey == key else { return }
                self.previewRoom = made
            }
        }

        struct PreviewRoomKey: Equatable {
            var layout: Layout
            var room: Room
            var rows: [String]
        }

        /// Waits until nothing of the preview is under way; for tests and screenshots.
        func waitForProductPreview() async {
            await previewFindTask?.value
            while let task = previewTasks.values.first ?? previewWaits.values.first { await task.value }
            while let task = previewRoomTask {
                await task.value
                if previewRoomTask == task { break }
            }
        }

        /// The models and pictures the 3D view draws for the products, by the previewed pieces' IDs.
        var previewDrawing: PreviewDrawing {
            var drawing = PreviewDrawing()
            for item in productPreview?.items ?? [] {
                switch item.look {
                case .model(_, _, _, let file): drawing.models[item.piece.id] = file
                case .picture(let picture, let quarterTurns, let file):
                    let image = SurfaceImage(
                        digest: SHA256Digest.hex(of: picture.bytes), fileExtension: picture.fileExtension,
                        quarterTurns: quarterTurns)
                    drawing.imageFiles[image.fileName] = file
                    drawing.pieceImages[item.piece.id] = image
                case .box, nil: break
                }
            }
            return drawing
        }

        // MARK: Ending

        /// Discard in the panel: back to Products, the layout as it was.
        func discardProductPreview() {
            guard productPreview?.phase == .showing else { return }
            hideRoom3D()
            enterProducts()
        }

        /// Closes the preview: pages being read stop, and generations not started leave the line unpaid. Those being
        /// made are paid for, so they finish and are saved.
        func endProductPreview() {
            // Keep is reading its files; it ends the preview itself.
            guard let preview = productPreview, preview.phase != .keeping else { return }
            productPreview = nil
            previewFindTask?.cancel()
            previewFindTask = nil
            for task in previewWaits.values { task.cancel() }
            previewWaits = [:]
            previewRoomTask = nil
            previewRoom = nil
            previewRoomKey = nil
            previewJobs = [:]
            previewEntries = [:]
            previewThumbnails = [:]
            previewServices = nil
            let folder = previewFolder
            previewFolder = nil
            for (id, generation) in previewGenerations where generation.previewID == preview.id {
                guard previewTasks[id] == nil else { continue }
                previewGenerations[id] = nil
                productLeft(generation.productKeys, by: id)
                for next in generationLine.finish(id) { startGeneration(next) }
            }
            if let folder { removePreviewFolder(folder) }
        }

        /// Removes a closed preview's folder once no generation of it still works there.
        private func removePreviewFolder(_ folder: URL) {
            guard folder != previewFolder, !previewGenerations.values.contains(where: { $0.folder == folder }) else {
                return
            }
            try? FileManager.default.removeItem(at: folder)
        }

        // MARK: Keep

        /// What Keep writes for one product.
        private struct KeptProduct: Sendable {
            var transientID: String
            var draft: PieceDraft
            var origin: SuggestionOrigin?
            var look: ProductPreview.Look?
            var fullModel: URL?
            /// A piece the house has already of this model and size, put on the items instead of a second one.
            var existingID: String?
        }

        private struct KeptPieces: Sendable {
            /// The saved piece for each previewed one.
            var ids: [String: String] = [:]
            var added: [String] = []
        }

        /// Keep: each product in the room becomes a piece of the house with its model or picture, and all go on their
        /// items in one step that Undo takes back. When any cannot be written, or the layout changed meanwhile, the
        /// pieces added are removed and nothing changes.
        func keepProductPreview() async {
            guard let preview = productPreview, preview.canKeep, turningPreviewRow == nil, let room = previewRoom,
                let layout = session?.layout, room.basis == layout, !room.placedRows.isEmpty,
                !isMovingHouse
            else { return }
            productPreview?.phase = .keeping
            let registry = sourceRegistry()
            let now = Date()
            let housePieces = pieces
            let products = preview.items.filter { room.placedRows.contains($0.rowID) }.map { item in
                let product = item.candidate.product
                var entryID: String?
                var full: URL?
                if case .model(let id, _, _, _)? = item.look {
                    entryID = id
                    full = previewEntries[id].flatMap { previewServices?.catalog.fullModelURL(for: $0) }
                }
                let existing = entryID.flatMap { id in
                    housePieces.first {
                        $0.catalogEntryID == id && $0.modelFile != nil && $0.kind == item.piece.kind
                            && $0.size == item.piece.size
                    }
                }
                return KeptProduct(
                    transientID: item.piece.id,
                    draft: PieceDraft(
                        name: product.name, maker: product.maker, productURL: product.pageURL, kind: item.piece.kind,
                        size: item.piece.size, price: product.latestPrice?.price, catalogEntryID: entryID),
                    origin: SuggestionOrigin.make(from: item.candidate, registry: registry, now: now),
                    look: item.look, fullModel: full, existingID: existing?.id)
            }
            let catalog = pieceCatalog
            let library = surfaceImageLibrary
            let saved = await Task.detached(executorPreference: USDWork.executor, priority: .userInitiated) {
                Self.saveKept(products, in: catalog, images: library)
            }.value
            let kept: KeptPieces
            switch saved {
            case .success(let pieces): kept = pieces
            case .failure(let refusal):
                keptNothing(preview.id)
                notice = Notice(message: refusal.reason)
                return
            }
            reloadPieces(readingPlacements: false)
            notice = nil
            let next = room.kept(as: kept.ids)
            let outcome = await commit(to: CommitTarget(room: preview.roomSlug, variant: preview.variant)) {
                session throws(EditSessionError) in
                guard session.layout == layout else { return nil }
                return try session.replace(
                    with: next, named: ProductPreviewText.keepStep(products.count), actor: .user)
            }
            guard case .applied? = outcome else {
                let added = kept.added
                await Task.detached { for id in added { _ = try? catalog.remove(id) } }.value
                reloadPieces(readingPlacements: false)
                keptNothing(preview.id)
                // A write that failed has said so itself.
                if outcome == nil, notice == nil { notice = Notice(message: ProductPreviewText.layoutChanged) }
                return
            }
            productPreview?.phase = .showing
            endProductPreview()
            notice = Notice(message: ProductPreviewText.kept(products.count))
            for id in kept.added {
                guard let piece = pieces.first(where: { $0.id == id }) else { continue }
                recordUse(of: piece)
                judgeStyleAfterSave(id, isNew: true, modelChanged: false)
            }
        }

        /// Keep wrote nothing: the room is worked out again, or the preview closed when its 3D view was meanwhile.
        private func keptNothing(_ id: UUID) {
            guard productPreview?.id == id else { return }
            productPreview?.phase = .showing
            guard showsRoom3D else { return endProductPreview() }
            productPreviewLayoutChanged()
        }

        /// Writes each product's piece, with its model, outline and full model or its picture. The first that cannot be
        /// written removes those written before it.
        nonisolated private static func saveKept(
            _ products: [KeptProduct], in catalog: PieceCatalog, images: SurfaceImageLibrary
        ) -> Result<KeptPieces, PreviewRefusal> {
            var kept = KeptPieces()
            for product in products {
                if let id = product.existingID {
                    kept.ids[product.transientID] = id
                    continue
                }
                do {
                    var draft = product.draft
                    if case .picture(let picture, let quarterTurns, _)? = product.look {
                        var image = try images.store(picture)
                        image.quarterTurns = quarterTurns
                        draft.surfaceImage = image
                    }
                    var piece = try catalog.add(draft)
                    kept.added.append(piece.id)
                    kept.ids[product.transientID] = piece.id
                    if let origin = product.origin {
                        piece.suggestedFrom = origin
                        try catalog.update(piece)
                    }
                    if case .model(_, _, let turn, let file)? = product.look {
                        _ = try catalog.attachModel(from: file, to: piece.id)
                        // Without an outline the plan draws the box, and without a full model the working one serves.
                        if let shape = try? PieceModelCheck.shape(modelAt: file) {
                            try? catalog.setPlanOutline(shape.planOutline(fittedTo: draft.size), of: piece.id)
                        }
                        if let source = product.fullModel {
                            let full = file.deletingPathExtension().appendingPathExtension("full.usdz")
                            if (try? PieceModelNormalizer.write(
                                modelAt: source, turnedBy: turn, scaledTo: draft.size, to: full)) != nil
                            {
                                _ = try? catalog.attachFullModel(from: full, to: piece.id)
                            }
                        }
                    }
                } catch {
                    for id in kept.added { _ = try? catalog.remove(id) }
                    return .failure(
                        PreviewRefusal(
                            reason: "\(product.draft.name) could not be saved, so nothing was kept. "
                                + HouseFileProblem(saving: error).words))
                }
            }
            return .success(kept)
        }
    }
#endif
