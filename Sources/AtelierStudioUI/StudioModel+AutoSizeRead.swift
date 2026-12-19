#if os(macOS)
    import AtelierCore
    import AtelierStudio
    import Foundation

    extension StudioModel {
        /// The open sheet's reads on their own (decisions 1130 and 1131).
        struct AutoSizeReadState {
            /// The sheet's item this opening reads for; `nil` with no sheet up.
            var target: SuggestionTarget?
            /// The run under way, one per sheet at most.
            var task: Task<Void, Never>?
            /// Counts runs, so a stopped run's last steps change nothing.
            var run = 0
            /// The products this opening has planned, counted against `SuggestionAutoSizeRead.maximumPerOpening`.
            var considered: Set<String> = []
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

            /// A fresh opening over `target`, the run count kept.
            mutating func reset(for target: SuggestionTarget?) {
                self = AutoSizeReadState(target: target, run: run)
            }
        }

        /// Turns reading sizes on its own on or off, keeps the choice, and starts or stops the open sheet's run.
        func setAutoReadsSizes(_ on: Bool) {
            autoReadsSizes = on
            autoSizeReadSetting?.set(on)
            if on { startAutoSizeReads() } else { stopAutoSizeReads() }
        }

        /// Starts reading, one page at a time, the sizes of the open sheet's Size unknown products, in the order shown,
        /// at most 12 an opening (decision 1130): only with the setting on, the sheet's list read, the listing services
        /// set and no run under way. Skips a product with a size kept from its page, one under way or failed this
        /// launch, one not https, and one expired or whose terms keep it out of the app.
        func startAutoSizeReads() {
            guard autoReadsSizes, autoSizeRead.task == nil, let state = suggestionSheet,
                autoSizeRead.target == state.target, !state.isLoading, state.problem == nil,
                state.pageSizesProblem == nil, let services = listingServices, suggestionStore != nil
            else { return }
            let considered = autoSizeRead.considered
            let reads = sizeReads
            let failures = sizeReadFailures
            let queue = SuggestionAutoSizeRead.plan(
                sizeUnknown: state.sizeUnknown, readable: state.autoReadable,
                skipping: { considered.contains($0) || reads[$0] != nil || failures.contains($0) },
                limit: SuggestionAutoSizeRead.maximumPerOpening - considered.count)
            guard !queue.isEmpty else { return }
            autoSizeRead.considered.formUnion(queue.map(\.id))
            autoSizeRead.pending = queue.map(\.id)
            autoSizeRead.run += 1
            let run = autoSizeRead.run
            let target = state.target
            let transport = services.transport
            isAutoReadingSizes = true
            autoSizeRead.task = Task { [weak self] in
                await self?.runAutoSizeReads(queue, target: target, transport: transport, run: run)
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
            var queued: [String] = []
            if autoSizeRead.target == state.target {
                queued = autoSizeRead.pending + [autoSizeRead.next, autoSizeRead.current].compactMap { $0 }
            }
            return SuggestionAutoSizeRead.remaining(queued: queued, reading: clicked)
        }

        /// Waits for the open sheet's run to end, for tests and screenshots.
        func waitForAutoSizeReads() async {
            await autoSizeRead.task?.value
        }

        /// Waits until the run reads its first page or ends, for a screenshot over a page that never loads.
        func waitForAutoSizeReadToStart() async {
            while autoSizeRead.task != nil, autoSizeRead.current == nil {
                try? await Task.sleep(for: .milliseconds(20))
            }
        }

        private func runAutoSizeReads(
            _ queue: [SuggestionProduct], target: SuggestionTarget, transport: any HTTPTransport, run: Int
        ) async {
            var pending = queue
            var loaded = false
            var retried: Set<String> = []
            reading: while autoSizeRead.run == run, !Task.isCancelled, !pending.isEmpty {
                let product = pending.removeFirst()
                autoSizeRead.pending = pending.map(\.id)
                autoSizeRead.next = product.id
                defer { if autoSizeRead.run == run { autoSizeRead.next = nil } }
                guard isAutoReadable(product.id, target: target), let url = URL(string: product.pageURL),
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
                guard isAutoReadable(product.id, target: target),
                    readSuggestionSize(product.id, automatic: true)
                else { continue }
                loaded = true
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
        }

        /// Whether the open sheet over `target` still lists `productID` as one a read on its own may load.
        private func isAutoReadable(_ productID: String, target: SuggestionTarget) -> Bool {
            guard let state = suggestionSheet, state.target == target, state.pageSizesProblem == nil,
                let candidate = state.sizeUnknown.first(where: { $0.product.id == productID })
            else { return false }
            let reads = sizeReads
            let failures = sizeReadFailures
            return SuggestionAutoSizeRead.isEligible(
                candidate, readable: state.autoReadable, skipping: { reads[$0] != nil || failures.contains($0) })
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
