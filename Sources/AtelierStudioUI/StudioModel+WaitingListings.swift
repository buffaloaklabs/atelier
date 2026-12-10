#if os(macOS)
    import AtelierStudio
    import Foundation

    extension StudioModel {
        /// Starts Send to Drawing Room's waiting list over `queue` (decisions 502 and 506): collects the inbox once,
        /// lists the waiting products, and watches the inbox for more. A collection's problems become one notice.
        func startWaitingListings(queue: ListingQueue) {
            inboxWatcher?.stop()
            inboxWatcher = nil
            listingQueue = queue
            refreshWaitingListings()
            if let inbox = queue.inbox {
                inboxWatcher = try? ListingInboxWatcher(folder: inbox) { [weak self] in
                    self?.refreshWaitingListings()
                }
            }
        }

        /// Collects the inbox and reloads `waitingListings`.
        func refreshWaitingListings() {
            guard let queue = listingQueue else { return }
            let collection = queue.collect()
            let listed = queue.items()
            waitingListings = listed.items
            let problems = collection.problems + listed.problems
            if !problems.isEmpty {
                notice = Notice(message: problems.joined(separator: " "))
            }
        }

        /// Whether a waiting product may open: the listing's services are set and no other sheet holds the window.
        var canOpenWaitingListing: Bool { canAddFromProductPage }

        /// Opens the listing sheet at its reading step over the waiting product's page; never loads the page.
        func openWaitingListing(_ id: UUID) {
            guard canOpenWaitingListing, let queued = waitingListings.first(where: { $0.id == id }),
                let url = queued.pageURL
            else { return }
            startListing(url: url, page: queued.page, queuedID: id)
        }

        /// Deletes the waiting product without importing it; a removal that fails says why.
        func removeWaitingListing(_ id: UUID) {
            guard let queue = listingQueue else { return }
            do {
                try queue.remove(id: id)
            } catch {
                notice = Notice(message: "The waiting product could not be removed: \(error.description)")
            }
            waitingListings = queue.items().items
        }
    }
#endif
