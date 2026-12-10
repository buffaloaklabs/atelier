#if os(macOS)
    import AtelierStudio
    import Foundation

    extension StudioModel {
        /// Starts Send to Drawing Room's waiting list over `queue` (decisions 502 and 506): collects the inbox once,
        /// lists the waiting products, and watches the inbox for more. The reading runs off the main actor (decision
        /// 509); a problem becomes one notice, once while it lasts (decision 510), and so does a watcher that cannot
        /// start or stops (decision 513).
        func startWaitingListings(queue: ListingQueue) {
            startWaitingListings(store: WaitingListingStore(queue: queue))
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

        /// Whether a waiting product may open: the listing's services are set and no other sheet holds the window.
        var canOpenWaitingListing: Bool { canAddFromProductPage }

        /// Opens the listing sheet at its reading step; the page is read from its file off the main actor, never
        /// loaded from the site.
        func openWaitingListing(_ id: UUID) {
            guard canOpenWaitingListing, let store = waitingStore,
                let listing = waitingListings.first(where: { $0.id == id })
            else { return }
            let loader = SnapshotPageLoader { () async throws(PageLoadError) -> ProductPage in
                try await store.page(id)
            }
            startListing(url: listing.pageURL, pageLoader: loader, queuedID: id)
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
