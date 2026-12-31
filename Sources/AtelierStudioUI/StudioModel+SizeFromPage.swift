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

        /// The product a read loads and the item it is read for: from the open sheet, else from Products' plan, under
        /// the first row that lists it in the plan's read order, its first item still in the layout the target
        /// (decision 1232).
        func sizeReadSubject(
            _ productID: String
        ) -> (candidate: SuggestionCandidate, target: SuggestionTarget, item: PlacedItem)? {
            if let state = suggestionSheet {
                guard let candidate = state.sizeUnknown.first(where: { $0.product.id == productID }) else { return nil }
                return (candidate, state.target, state.item)
            }
            guard let state = products, let plan = state.plan, let layout = session?.layout,
                openRoom?.slug == state.roomSlug, activeVariant == state.variant
            else { return nil }
            for row in SuggestionAutoSizeRead.readOrder(of: plan) {
                guard let candidate = row.sizeUnknown.first(where: { $0.product.id == productID }) else { continue }
                // The plan may be a moment older than the layout: the items gone since are left out.
                let present = row.itemIDs.compactMap { layout.item($0) }
                guard let item = present.first else { continue }
                let target = SuggestionTarget(
                    roomSlug: state.roomSlug, variant: state.variant, itemID: item.id,
                    otherItemIDs: present.dropFirst().map(\.id))
                return (candidate, target, item)
            }
            return nil
        }

        /// Read Size from Page (decisions 981 and 982): the product's `https` page, never its affiliate link, read by Add
        /// from Product Page…'s first step with no extraction model and no dataset lookup, so Core alone reads the size
        /// and the read is not counted as an import (decision 989). The read goes on when the sheet goes down; a size
        /// found is kept in the index while a product still lists it (decisions 983 and 987), any open sheet is read
        /// again (or Products' plan built again, decision 1232), and the line or a notice says what was read. Not
        /// Interested on the product cancels the read. `services` stands in for the model's own, for a scripted launch.
        /// An `automatic` read is one Suggest… or Products started on its own (decisions 1130 and 1232): it ends
        /// quietly, never in a notice. A click takes priority over it: the read on its own under way stops, to be tried
        /// again after the click's (`StudioModel+AutoSizeRead`).
        @discardableResult
        func readSuggestionSize(
            _ productID: String, services given: ListingServices? = nil, automatic: Bool = false
        ) -> Bool {
            guard let store = suggestionStore, let (candidate, target, item) = sizeReadSubject(productID) else {
                return false
            }
            guard var services = given ?? listingServices else {
                notice = Notice(message: "Reading a page needs Drawing Room's listing services.")
                return false
            }
            guard sizeReads[productID]?.isReading != true else { return false }
            let product = candidate.product
            guard let url = URL(string: product.pageURL), url.host() != nil, url.scheme == "https" else {
                sizeReads[productID] = SuggestionSizeRead(
                    productID: productID, name: product.name, target: target,
                    status: SuggestionSizeRead.notSecure(product.pageURL))
                sizeReadFailures.insert(productID)
                return false
            }
            if !automatic { yieldAutoSizeRead(to: productID) }
            // A size read imports nothing, so the dataset-match measurement does not count it (decision 989).
            services.datasets = nil
            sizeReads[productID] = SuggestionSizeRead(productID: productID, name: product.name, target: target)
            suggestionSheet?.sizeReadMessage = nil
            let folder = Self.newListingFolder()
            let job = ListingJob(url: url, services: services, workFolder: folder)
            sizeReadSerial += 1
            let serial = sizeReadSerial
            sizeReadSerials[productID] = serial
            sizeReadTasks[productID] = Task { [weak self] in
                let outcome: Result<PageSizeRecord, SizeReadFailure>
                do throws(ListingFailure) {
                    let review = try await job.read(extractionModel: nil)
                    // Not Interested canceled it: nothing is kept and nothing is said.
                    guard !Task.isCancelled else {
                        try? FileManager.default.removeItem(at: folder)
                        self?.sizeReadCanceled(productID, serial: serial)
                        return
                    }
                    if let record = SuggestionPageSizeReading.record(
                        from: review.listing, product: product, readAt: Date())
                    {
                        outcome = await Self.keep(record, in: store)
                    } else {
                        outcome = .failure(.status(SuggestionSizeRead.noSize(review.listing)))
                    }
                } catch {
                    if Task.isCancelled {
                        try? FileManager.default.removeItem(at: folder)
                        self?.sizeReadCanceled(productID, serial: serial)
                        return
                    }
                    outcome = .failure(.status(SuggestionSizeRead.failed(error)))
                }
                try? FileManager.default.removeItem(at: folder)
                self?.sizeReadEnded(
                    product, serial: serial, item: item, target: target, outcome: outcome, automatic: automatic)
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
                    guard try store.recordPageSize(record) else {
                        return .failure(.status(SuggestionSizeRead.notListed))
                    }
                    return .success(record)
                } catch {
                    return .failure(
                        .status(.failed(hint: "Couldn't keep the size", reason: error.description)))
                }
            }.value
        }

        private func sizeReadEnded(
            _ product: SuggestionProduct, serial: Int, item: PlacedItem, target: SuggestionTarget,
            outcome: Result<PageSizeRecord, SizeReadFailure>, automatic: Bool
        ) {
            guard sizeReadSerials[product.id] == serial else {
                // Canceled as its size was being kept, and a newer read is under way: that one's state stays.
                guard case .success = outcome else { return }
                if suggestionSheet != nil { refreshSuggestions() }
                if products != nil { rebuildProductPlan(after: .sizeRead) }
                return
            }
            sizeReadTasks[product.id] = nil
            let sheetUp = suggestionSheet?.target == target
            switch outcome {
            case .success(let record):
                sizeReads[product.id] = nil
                let sizes =
                    [SuggestionPageSizeReading.size(of: record, kind: product.kind)]
                    + (record.options ?? []).map { SuggestionPageSizeReading.size(of: $0, kind: product.kind) }
                let message = SuggestionText.pageSizeRead(
                    record, name: product.name, itemID: target.itemID,
                    listed: SuggestionPageSizeReading.isListed(record, kind: product.kind, item: item),
                    heldOut: sizes.allSatisfy(\.heldOut),
                    isPartial: !sizes.contains { $0.isMatchable(as: product.kind) })
                if sheetUp {
                    suggestionSheet?.sizeReadMessage = message
                } else if !automatic {
                    notice = Notice(message: message)
                }
                // Any sheet up, over this item or another, is read again, so none offers the read twice (decision 989);
                // Products' plan is built again, so the product moves out of its size-unknown list (decision 1232).
                if suggestionSheet != nil { refreshSuggestions() }
                if products != nil { rebuildProductPlan(after: .sizeRead) }
            case .failure(.status(let status)):
                sizeReads[product.id]?.status = status
                sizeReadFailures.insert(product.id)
                // A read on its own fails quietly, on its row alone (decision 1130).
                if !sheetUp, !automatic, case .failed(_, let reason) = status {
                    notice = Notice(message: "The size of \(product.name) could not be read: \(reason)")
                }
            }
        }

        /// Cancels the read of `productID`, as Not Interested does (decision 989).
        func cancelSizeRead(_ productID: String) {
            sizeReadTasks[productID]?.cancel()
            sizeReads[productID] = nil
        }

        /// Forgets the canceled read `serial`, unless a newer read of the product has taken its place.
        private func sizeReadCanceled(_ productID: String, serial: Int) {
            guard sizeReadSerials[productID] == serial else { return }
            sizeReadTasks[productID] = nil
            sizeReads[productID] = nil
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
