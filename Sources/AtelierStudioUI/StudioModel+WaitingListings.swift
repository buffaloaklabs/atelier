#if os(macOS)
    import AtelierStudio
    import Foundation

    extension StudioModel {
        /// Starts Send to Drawing Room's waiting list over `queue` (decisions 502 and 506): collects the inbox once,
        /// lists the waiting products, and watches the inbox for more. The reading runs off the main actor (decision
        /// 509); a problem becomes one notice, once while it lasts (decision 510), and so does a watcher that cannot
        /// start or stops (decision 513).
        func startWaitingListings(queue: ListingQueue) {
            // `catalog/queue/` sits in the data directory's `catalog/`; pages sent from a site a catalog plugin reads go
            // to that plugin's catalog with no request (decision 999).
            let data = queue.queue.deletingLastPathComponent().deletingLastPathComponent()
            startWaitingListings(
                store: WaitingListingStore(
                    queue: queue, route: { pages, now in SentPageRouter.route(pages, dataDirectory: data, now: now) }))
        }

        func startWaitingListings(store: WaitingListingStore) {
            inboxWatcher?.stop()
            inboxWatcher = nil
            waitingStore = store
            refreshWaitingListings()
            guard let inbox = store.queue.inbox else { return }
            do {
                inboxWatcher = try ListingInboxWatcher(
                    folder: inbox,
                    onChange: { [weak self] in self?.refreshWaitingListings() },
                    onFailure: { [weak self] reason in self?.notice = Notice(message: reason) })
            } catch {
                notice = Notice(
                    message: "Drawing Room cannot watch for products sent from Safari, so they appear when it is next "
                        + "brought to the front: \(error.localizedDescription)")
            }
        }

        /// Collects the inbox and reloads `waitingListings` off the main actor. A request while one is queued joins
        /// it; one while a refresh runs queues the next. Nothing is published when nothing changed, so the watcher's
        /// event for the app's own deletes from the inbox redraws nothing.
        func refreshWaitingListings() {
            guard waitingStore != nil, !waitingRefreshQueued else { return }
            waitingRefreshQueued = true
            enqueueWaitingWork { model, store in
                model.waitingRefreshQueued = false
                model.apply(await store.refresh())
            }
        }

        /// Waits for the waiting list's refreshes and removals, for tests, screenshots and `--open-waiting`.
        func waitForWaitingListings() async {
            while let work = waitingWork {
                await work.value
                if waitingWork == work { waitingWork = nil }
            }
        }

        /// Whether a waiting product may start: the listing's services are set.
        var canOpenWaitingListing: Bool { listingServices != nil }

        /// Starts a waiting product as a row (decision 610), reading its page from its file off the main actor, never
        /// loading it from the site; no sheet opens. Returns the row.
        @discardableResult
        func openWaitingListing(_ id: UUID) -> UUID? {
            guard canOpenWaitingListing, let store = waitingStore,
                let listing = waitingListings.first(where: { $0.id == id })
            else { return nil }
            let loader = SnapshotPageLoader { () async throws(PageLoadError) -> ProductPage in
                try await store.page(id)
            }
            return startListing(url: listing.pageURL, pageLoader: loader, queuedID: id, name: listing.name)
        }

        // MARK: The list's rows (decision 610)

        /// One row of "Waiting to import": an import under way or stopped (`rowID`), or a waiting product from Safari
        /// not started (`waiting` alone).
        struct ImportItem: Identifiable, Equatable {
            var id: UUID
            var name: String
            var status: ImportRowStatus
            var rowID: UUID?
            /// The waiting product from Safari, when the row is one.
            var waiting: WaitingListing?
            var queuedID: UUID? { waiting?.id }
            /// When it was sent or added, which orders the list, newest first.
            var date: Date
        }

        /// Every import, pasted or sent from Safari, newest first: a waiting product that has started shows its row.
        var importItems: [ImportItem] {
            var items: [ImportItem] = []
            var started: Set<UUID> = []
            for row in listingRows {
                let waiting = row.queuedID.flatMap { id in waitingListings.first { $0.id == id } }
                if let queued = row.queuedID { started.insert(queued) }
                items.append(
                    ImportItem(
                        id: row.id, name: row.name, status: importStatus(row), rowID: row.id, waiting: waiting,
                        date: waiting?.sentAt ?? row.createdAt))
            }
            for waiting in waitingListings where !started.contains(waiting.id) {
                items.append(
                    ImportItem(
                        id: waiting.id, name: waiting.name, status: .waiting, waiting: waiting, date: waiting.sentAt))
            }
            return items.sorted { $0.date != $1.date ? $0.date > $1.date : $0.id.uuidString > $1.id.uuidString }
        }

        /// Whether a row may open: its sheet, or for a waiting product its start, needs no other sheet up.
        func canOpenImport(_ item: ImportItem) -> Bool {
            guard listingServices != nil else { return false }
            if item.status == .placing { return false }
            return !isAnySheetOpen
        }

        /// A click on a row: a waiting product starts; any other row opens its sheet at its step.
        func openImport(_ item: ImportItem) {
            guard canOpenImport(item) else { return }
            if let id = item.rowID {
                openListingRow(id)
            } else if let waiting = item.waiting {
                openWaitingListing(waiting.id)
            }
        }

        /// The x on a row: a waiting product is removed without importing; any other row is stopped.
        func removeImport(_ item: ImportItem) {
            if let id = item.rowID {
                stopListingRow(id)
            } else if let waiting = item.waiting {
                removeWaitingListing(waiting.id)
            }
        }

        /// Deletes the waiting product without importing it; it leaves the list at once, and a removal that fails
        /// says why.
        func removeWaitingListing(_ id: UUID) {
            guard waitingStore != nil else { return }
            waitingRemovals.insert(id)
            waitingListings.removeAll { $0.id == id }
            enqueueWaitingWork { model, store in
                let (snapshot, failures) = await store.remove([id])
                model.waitingRemovals.remove(id)
                model.apply(snapshot)
                if !failures.isEmpty {
                    model.notice = Notice(
                        message: "The waiting product could not be removed: " + failures.joined(separator: " "))
                }
            }
        }

        /// Deletes every file set aside as unreadable (decision 510).
        func removeUnreadableWaitingFiles() {
            guard waitingStore != nil else { return }
            unreadableWaitingCount = 0
            enqueueWaitingWork { model, store in
                let (snapshot, failure) = await store.removeUnreadableFiles()
                model.apply(snapshot)
                if let failure {
                    model.notice = Notice(message: "The unreadable files could not be removed: \(failure)")
                }
            }
        }

        /// Publishes a refresh, touching only what changed; a product whose removal is pending stays out, so a refresh
        /// queued before the removal does not bring its row back.
        private func apply(_ snapshot: WaitingListingStore.Snapshot) {
            let items = snapshot.items.filter { !waitingRemovals.contains($0.id) }
            if waitingListings != items { waitingListings = items }
            if unreadableWaitingCount != snapshot.unreadableCount { unreadableWaitingCount = snapshot.unreadableCount }
            if !snapshot.newProblems.isEmpty { notice = Notice(message: snapshot.newProblems.joined(separator: " ")) }
        }

        /// Runs `work` after the waiting list's earlier work, so refreshes and removals never overlap.
        private func enqueueWaitingWork(
            _ work: @escaping @MainActor @Sendable (StudioModel, WaitingListingStore) async -> Void
        ) {
            guard let store = waitingStore else { return }
            let previous = waitingWork
            waitingWork = Task { [weak self] in
                await previous?.value
                guard let self else { return }
                await work(self, store)
            }
        }
    }
#endif
