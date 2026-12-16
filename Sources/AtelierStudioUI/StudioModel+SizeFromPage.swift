#if os(macOS)
    import AtelierCore
    import AtelierStudio
    import Foundation

    extension StudioModel {
        /// Whether Read Size from Page may start for `productID`: the listing services and the index are set, and no
        /// read of the product is under way.
        func canReadSize(_ productID: String) -> Bool {
            listingServices != nil && suggestionStore != nil && sizeReads[productID]?.isReading != true
        }

        /// Read Size from Page (decisions 981 and 982): the product's page, never its affiliate link, read by Add from
        /// Product Page…'s first step with no extraction model, so Core alone reads the size. The read goes on when the
        /// sheet goes down; a size found is kept in the index (decision 983) and the sheet over the same item is read
        /// again, else a notice says what was read. `services` stands in for the model's own, for a scripted launch.
        @discardableResult
        func readSuggestionSize(_ productID: String, services given: ListingServices? = nil) -> Bool {
            guard let state = suggestionSheet, let store = suggestionStore,
                let candidate = state.sizeUnknown.first(where: { $0.product.id == productID })
            else { return false }
            guard let services = given ?? listingServices else {
                notice = Notice(message: "Reading a page needs Drawing Room's listing services.")
                return false
            }
            guard sizeReads[productID]?.isReading != true else { return false }
            let product = candidate.product
            let target = state.target
            let item = state.item
            guard let url = URL(string: product.pageURL), url.scheme == "https" || url.scheme == "http",
                url.host() != nil
            else {
                sizeReads[productID] = SuggestionSizeRead(
                    productID: productID, name: product.name, target: target,
                    status: .failed(
                        hint: "Not a web address", reason: PageLoadError.notAWebAddress.description))
                return false
            }
            sizeReads[productID] = SuggestionSizeRead(productID: productID, name: product.name, target: target)
            suggestionSheet?.sizeReadMessage = nil
            let folder = Self.newListingFolder()
            let job = ListingJob(url: url, services: services, workFolder: folder)
            sizeReadTasks[productID] = Task { [weak self] in
                let outcome: Result<PageSizeRecord, SizeReadFailure>
                do throws(ListingFailure) {
                    let review = try await job.read(extractionModel: nil)
                    if let record = SuggestionPageSizeReading.record(
                        from: review.listing.dimensions, product: product, readAt: Date())
                    {
                        outcome = await Self.keep(record, in: store)
                    } else {
                        outcome = .failure(.status(SuggestionSizeRead.noSize))
                    }
                } catch {
                    outcome = .failure(.status(SuggestionSizeRead.failed(error)))
                }
                try? FileManager.default.removeItem(at: folder)
                self?.sizeReadEnded(product, item: item, target: target, outcome: outcome)
            }
            return true
        }

        /// Why a read ended without a size kept.
        enum SizeReadFailure: Error {
            case status(ImportRowStatus)
        }

        /// Writes `record` off the main actor.
        nonisolated private static func keep(
            _ record: PageSizeRecord, in store: SuggestionStore
        ) async -> Result<PageSizeRecord, SizeReadFailure> {
            await Task.detached(priority: .userInitiated) { () -> Result<PageSizeRecord, SizeReadFailure> in
                do throws(SuggestionStoreError) {
                    try store.recordPageSize(record)
                    return .success(record)
                } catch {
                    return .failure(
                        .status(.failed(hint: "Couldn't keep the size", reason: error.description)))
                }
            }.value
        }

        private func sizeReadEnded(
            _ product: SuggestionProduct, item: PlacedItem, target: SuggestionTarget,
            outcome: Result<PageSizeRecord, SizeReadFailure>
        ) {
            sizeReadTasks[product.id] = nil
            let sheetUp = suggestionSheet?.target == target
            switch outcome {
            case .success(let record):
                sizeReads[product.id] = nil
                let size = SuggestionPageSizeReading.size(of: record, kind: product.kind)
                let message = SuggestionText.pageSizeRead(
                    record, name: product.name, itemID: target.itemID,
                    listed: SuggestionMatcher.isWithinTolerance(size, item: item), heldOut: size.heldOut)
                if sheetUp {
                    suggestionSheet?.sizeReadMessage = message
                    refreshSuggestions()
                } else {
                    notice = Notice(message: message)
                }
            case .failure(.status(let status)):
                sizeReads[product.id]?.status = status
                if !sheetUp, case .failed(_, let reason) = status {
                    notice = Notice(message: "The size of \(product.name) could not be read: \(reason)")
                }
            }
        }

        /// Waits for every Read Size from Page under way, for tests and screenshots.
        func waitForSizeReads() async {
            while let (id, task) = sizeReadTasks.first {
                await task.value
                if sizeReadTasks[id] == task { sizeReadTasks[id] = nil }
            }
        }
    }
#endif
