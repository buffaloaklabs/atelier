#if os(macOS)
    import AtelierCore
    import AtelierStudio
    import Foundation

    /// What a run of reads on its own serves: the open Suggest… sheet over its item (decision 1130), or Products over a
    /// room's layout (decision 1232). Suggest… is off while Products is open, so the two never share a run.
    enum SizeReadScope: Hashable {
        case sheet(SuggestionTarget)
        case products(roomSlug: String, variant: String)
    }

    extension StudioModel {
        /// The open sheet's or Products' reads on their own (decisions 1130, 1131 and 1232).
        struct AutoSizeReadState {
            /// What this opening reads for; `nil` with no sheet up and Products closed.
            var scope: SizeReadScope?
            /// The run under way, one per opening at most.
            var task: Task<Void, Never>?
            /// Counts runs, so a stopped run's last steps change nothing.
            var run = 0
            /// The products this opening has planned, so no later run of the same opening plans them again.
            var considered: Set<String> = []
            /// Whether a page was loaded in this opening of Products, so a later run's first page waits its pause too.
            var hasLoaded = false
            /// The planned products not yet reached, given back to the opening when the run stops.
            var pending: [String] = []
            /// The hosts whose `robots.txt` could not be read this opening, whose pages are skipped.
            var failedHosts: Set<String> = []
            /// The product whose page the run is reading.
            var current: String?
            /// The product the run took from `pending` and is checking or pausing before, counted as still to find
            /// (decision 1144).
            var next: String?
            /// The product whose read stopped for a click, to be read again after it.
            var yielded: String?

            /// A fresh opening over `scope`, the run count kept.
            mutating func reset(scope: SizeReadScope?) {
                self = AutoSizeReadState(scope: scope, run: run)
            }

            /// A fresh opening of the sheet over `target`, or none.
            mutating func reset(for target: SuggestionTarget?) {
                reset(scope: target.map(SizeReadScope.sheet))
            }
        }

        /// Turns reading sizes on its own on or off, keeps the choice, and starts or stops the open sheet's or Products'
        /// run.
        func setAutoReadsSizes(_ on: Bool) {
            autoReadsSizes = on
            autoSizeReadSetting?.set(on)
            if on { startAutoSizeReads() } else { stopAutoSizeReads() }
        }

        /// Starts reading, one page at a time, the sizes of the open sheet's Size unknown products, in the order shown,
        /// every one an opening (decisions 1130 and 1170), or, while Products is open, of the plan's, gap rows first
        /// (decision 1232): only with the setting on, the list read, the listing services set and no run under way.
        /// Skips a product with a size kept from its page, one under way or failed this launch, one not https, and one
        /// expired or whose terms keep it out of the app.
        func startAutoSizeReads() {
            guard autoReadsSizes, autoSizeRead.task == nil, let scope = autoSizeRead.scope,
                let services = listingServices, suggestionStore != nil
            else { return }
            let considered = autoSizeRead.considered
            let reads = sizeReads
            let failures = sizeReadFailures
            let skipping: (String) -> Bool = { considered.contains($0) || reads[$0] != nil || failures.contains($0) }
            let queue: [SuggestionProduct]
            switch scope {
            case .sheet(let target):
                guard let state = suggestionSheet, state.target == target, !state.isLoading, state.problem == nil,
                    state.pageSizesProblem == nil
                else { return }
                queue = SuggestionAutoSizeRead.plan(
                    sizeUnknown: state.sizeUnknown, readable: state.autoReadable, skipping: skipping)
            case .products(let roomSlug, let variant):
                // With no session, as for a moment while the room changes, there is no item to read for.
                guard session != nil, let state = products, state.roomSlug == roomSlug, state.variant == variant,
                    !state.isBuilding, state.problem == nil, state.pageSizesProblem == nil, let plan = state.plan
                else { return }
                queue = SuggestionAutoSizeRead.plan(across: plan, readable: state.autoReadable, skipping: skipping)
                    .map(\.product)
            }
            guard !queue.isEmpty else { return }
            autoSizeRead.considered.formUnion(queue.map(\.id))
            autoSizeRead.pending = queue.map(\.id)
            autoSizeRead.run += 1
            let run = autoSizeRead.run
            let transport = services.transport
            isAutoReadingSizes = true
            autoSizeRead.task = Task { [weak self] in
                await self?.runAutoSizeReads(queue, scope: scope, transport: transport, run: run)
            }
        }

        /// Stops the run and the page it is reading, quietly; the products it had not reached go back to the opening.
        func stopAutoSizeReads() {
            autoSizeRead.task?.cancel()
            autoSizeRead.task = nil
            autoSizeRead.run += 1
            if let current = autoSizeRead.current {
                cancelSizeRead(current)
                autoSizeRead.considered.remove(current)
                autoSizeRead.current = nil
            }
            autoSizeRead.considered.subtract(autoSizeRead.pending)
            autoSizeRead.pending = []
            autoSizeRead.next = nil
            autoSizeRead.yielded = nil
            isAutoReadingSizes = false
        }

        /// A click on Read Size from Page takes priority: the page read on its own stops, and is read again after the
        /// click's read ends.
        func yieldAutoSizeRead(to productID: String) {
            guard let current = autoSizeRead.current, current != productID else { return }
            autoSizeRead.yielded = current
            cancelSizeRead(current)
        }

        /// How many products the open sheet is still finding sizes for, on its own or by a click (decision 1144): the
        /// count the ranked list's last row shows while it is above zero.
        var sizesBeingFound: Int {
            guard let state = suggestionSheet else { return 0 }
            let clicked = sizeReads.values.filter { $0.isReading && $0.target == state.target }.map(\.productID)
            let queued = autoSizeRead.scope == .sheet(state.target) ? queuedAutoSizeReads : []
            return SuggestionAutoSizeRead.remaining(queued: queued, reading: clicked)
        }

        /// How many of a Products row's size-unknown products are still being found, on their own or by a click, for
        /// the row's last line (decisions 1144 and 1232).
        func sizesBeingFound(inRow rowID: String) -> Int {
            guard let state = products, let row = productRow(rowID) else { return 0 }
            let clicked = sizeReads.values.filter {
                $0.isReading && $0.target.roomSlug == state.roomSlug && $0.target.variant == state.variant
            }.map(\.productID)
            let scope = SizeReadScope.products(roomSlug: state.roomSlug, variant: state.variant)
            // The run's queue is not observed; `isAutoReadingSizes` is, so a run that ends by skipping redraws the row.
            let queued = isAutoReadingSizes && autoSizeRead.scope == scope ? queuedAutoSizeReads : []
            return SuggestionAutoSizeRead.remaining(in: row, queued: queued, reading: clicked)
        }

        /// Whether any of a Products row's size-unknown products will be read while the view stays open, or is being read:
        /// what the gap's words promise (decision 1233).
        func readsSizes(inRow rowID: String) -> Bool {
            guard autoReadsSizes, listingServices != nil, let state = products, state.pageSizesProblem == nil,
                let row = productRow(rowID)
            else { return false }
            if sizesBeingFound(inRow: rowID) > 0 { return true }
            let considered = autoSizeRead.considered
            let reads = sizeReads
            let failures = sizeReadFailures
            return row.sizeUnknown.contains {
                SuggestionAutoSizeRead.isEligible(
                    $0, readable: state.autoReadable,
                    skipping: { considered.contains($0) || reads[$0] != nil || failures.contains($0) })
            }
        }

        /// The products the run has queued, is checking or pausing before, or is reading.
        private var queuedAutoSizeReads: [String] {
            autoSizeRead.pending + [autoSizeRead.next, autoSizeRead.current].compactMap { $0 }
        }

        /// Waits for the open sheet's or Products' run to end, a run started at its end included, for tests and
        /// screenshots.
        func waitForAutoSizeReads() async {
            while let task = autoSizeRead.task { await task.value }
        }

        /// Waits until the run reads its first page or ends, for a screenshot over a page that never loads.
        func waitForAutoSizeReadToStart() async {
            while autoSizeRead.task != nil, autoSizeRead.current == nil {
                try? await Task.sleep(for: .milliseconds(20))
            }
        }

        private func runAutoSizeReads(
            _ queue: [SuggestionProduct], scope: SizeReadScope, transport: any HTTPTransport, run: Int
        ) async {
            var pending = queue
            var isProducts = false
            if case .products = scope { isProducts = true }
            var loaded = isProducts && autoSizeRead.hasLoaded
            var retried: Set<String> = []
            reading: while autoSizeRead.run == run, !Task.isCancelled, !pending.isEmpty {
                let product = pending.removeFirst()
                autoSizeRead.pending = pending.map(\.id)
                autoSizeRead.next = product.id
                defer { if autoSizeRead.run == run { autoSizeRead.next = nil } }
                guard isAutoReadable(product.id, scope: scope) else {
                    passOver(product.id, scope: scope)
                    continue
                }
                guard let url = URL(string: product.pageURL),
                    let host = url.host()?.lowercased(), !autoSizeRead.failedHosts.contains(host)
                else { continue }
                let verdict = await sizeReadRobots.verdict(for: url, transport: transport)
                guard autoSizeRead.run == run, !Task.isCancelled else { break }
                switch verdict {
                case .allowed: break
                case .disallowed: continue reading
                case .unavailable:
                    // Conservative: no page of a host whose rules could not be read, for this opening.
                    autoSizeRead.failedHosts.insert(host)
                    continue reading
                }
                await waitForOtherSizeReads()
                if loaded {
                    do {
                        try await autoSizeReadSleep(SuggestionAutoSizeRead.pause)
                    } catch {
                        break reading
                    }
                    await waitForOtherSizeReads()
                }
                guard autoSizeRead.run == run, !Task.isCancelled else { break }
                guard isAutoReadable(product.id, scope: scope),
                    readSuggestionSize(product.id, automatic: true)
                else {
                    passOver(product.id, scope: scope)
                    continue
                }
                loaded = true
                autoSizeRead.hasLoaded = true
                autoSizeRead.current = product.id
                await sizeReadTasks[product.id]?.value
                guard autoSizeRead.run == run else { break }
                autoSizeRead.current = nil
                if autoSizeRead.yielded == product.id {
                    autoSizeRead.yielded = nil
                    if retried.insert(product.id).inserted {
                        pending.insert(product, at: 0)
                        autoSizeRead.pending = pending.map(\.id)
                    }
                }
            }
            guard autoSizeRead.run == run else { return }
            autoSizeRead.considered.subtract(pending.map(\.id))
            autoSizeRead.pending = []
            autoSizeRead.task = nil
            isAutoReadingSizes = false
            // What an edit added to Products' plan during the run is read next; a product read, disallowed or failed
            // stays considered, so nothing is read twice (decision 1232).
            if isProducts { startAutoSizeReads() }
        }

        /// Gives back to Products' opening a product the run could not read because the plan or the layout no longer
        /// holds it, so it is read once an edit or an undo brings it back (decision 1232). The sheet keeps its own.
        private func passOver(_ productID: String, scope: SizeReadScope) {
            guard case .products = scope, sizeReadSubject(productID) == nil else { return }
            autoSizeRead.considered.remove(productID)
        }

        /// Whether the open sheet or Products, over `scope`, still lists `productID` as one a read on its own may load.
        private func isAutoReadable(_ productID: String, scope: SizeReadScope) -> Bool {
            let candidate: SuggestionCandidate?
            let readable: Set<String>
            switch scope {
            case .sheet(let target):
                guard let state = suggestionSheet, state.target == target, state.pageSizesProblem == nil else {
                    return false
                }
                candidate = state.sizeUnknown.first { $0.product.id == productID }
                readable = state.autoReadable
            case .products(let roomSlug, let variant):
                guard let state = products, state.roomSlug == roomSlug, state.variant == variant,
                    state.pageSizesProblem == nil, let plan = state.plan
                else { return false }
                candidate = plan.rows.lazy.compactMap { $0.sizeUnknown.first { $0.product.id == productID } }.first
                readable = state.autoReadable
            }
            guard let candidate else { return false }
            let reads = sizeReads
            let failures = sizeReadFailures
            return SuggestionAutoSizeRead.isEligible(
                candidate, readable: readable, skipping: { reads[$0] != nil || failures.contains($0) })
        }

        /// Waits while a read the owner clicked is under way, so a read on its own never loads beside it.
        private func waitForOtherSizeReads() async {
            while let (id, task) = sizeReadTasks.first(where: { $0.key != autoSizeRead.current }) {
                await task.value
                if sizeReadTasks[id] == task { sizeReadTasks[id] = nil }
            }
        }
    }
#endif
