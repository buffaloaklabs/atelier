#if os(macOS)
    import AtelierCore
    import AtelierDesigner
    import AtelierDevModels
    import AtelierEvals
    import AtelierStudio
    import Foundation
    import Synchronization

    /// One count of the model calls the studio makes in a launch, shared by the piece extraction, the designer and the
    /// critic, with every call recorded in `ATELIER_DATA_DIR/evals/ledger.json` as the CLI records one (decisions 310
    /// and 371).
    ///
    /// The ledger is opened with no lifetime cap, since the CLI's cap of 100 counts every call ever recorded; the
    /// launch's count is capped instead, at `ATELIER_EVAL_CALL_CAP` when the environment sets it to a whole number, else
    /// `defaultLaunchCap`. A call the accounting releases (it never reached the model) takes its count back.
    public final class StudioCallBudget: CallLedgerReading, Sendable {
        /// The most calls one launch makes when `ATELIER_EVAL_CALL_CAP` is not set: 100, the CLI's default cap.
        public static let defaultLaunchCap = 100

        /// One per process, read from the process's environment: the app's services share it. Tests never name it,
        /// since it reads the owner's ledger (`StudioServicesImportTests`).
        public static let shared = StudioCallBudget(environment: ProcessInfo.processInfo.environment)

        public let modelChoices: [ModelChoice]
        /// The ledger's file.
        public let ledgerURL: URL
        /// The launch's cap.
        public let launchCap: Int
        private let ledger: BudgetLedger
        private let count = Mutex(0)
        private let makeDescriptor: @Sendable (String) throws -> ModelDescriptor
        /// A test's accounting in place of the ledger's.
        private let accountingOverride: CallAccounting?

        /// A budget over the ledger and cap `environment` names, offering the subscription-billed models of
        /// `ModelRegistry.knownNames`: the `claude`, `codex` and `agy` CLIs the Mac runs.
        public convenience init(environment: [String: String]) {
            let descriptor: @Sendable (String) throws -> ModelDescriptor = { name in
                try ModelRegistry.descriptor(named: name, environment: environment)
            }
            self.init(
                ledgerURL: StudioCallBudget.ledgerURL(environment: environment),
                launchCap: StudioCallBudget.cap(environment: environment), descriptor: descriptor,
                modelNames: ModelRegistry.knownNames.filter { (try? descriptor($0))?.billing == .subscription })
        }

        /// For tests: its own count, the ledger at `ledgerURL`, the cap, the descriptors, and an accounting in place of
        /// the ledger's when given.
        init(
            ledgerURL: URL, launchCap: Int, descriptor: @escaping @Sendable (String) throws -> ModelDescriptor,
            modelNames: [String], accounting: CallAccounting? = nil
        ) {
            accountingOverride = accounting
            self.ledgerURL = ledgerURL
            self.launchCap = launchCap
            ledger = BudgetLedger(url: ledgerURL, cap: nil)
            makeDescriptor = descriptor
            modelChoices = modelNames.compactMap { name in
                guard let model = try? descriptor(name) else { return nil }
                return ModelChoice(name: name, billing: model.billing.words, concurrency: model.concurrency)
            }
        }

        /// `DataDirectory.url(environment:)/evals/ledger.json`, the ledger the CLI keeps.
        static func ledgerURL(environment: [String: String]) -> URL {
            DataDirectory.url(environment: environment).appending(path: "evals/ledger.json")
        }

        /// `ATELIER_EVAL_CALL_CAP` when it is a whole number, else `defaultLaunchCap`.
        static func cap(environment: [String: String]) -> Int {
            if let text = environment["ATELIER_EVAL_CALL_CAP"], let cap = Int(text), cap >= 0 { return cap }
            return defaultLaunchCap
        }

        /// The descriptor of the model named `name`; throws when the registry knows no such name.
        public func descriptor(named name: String) throws -> ModelDescriptor {
            try makeDescriptor(name)
        }

        /// The calls this launch has made, released ones given back.
        public var sinceLaunch: Int { count.withLock { $0 } }

        /// The ledger's accounting: refuses with the launch cap's words once the count reaches the cap, else counts one
        /// and reserves in the ledger; a released call takes its one back, and so does a reservation the ledger
        /// refuses.
        public var accounting: CallAccounting {
            if let accountingOverride { return accountingOverride }
            let ledger = CallAccounting.counted(in: ledger)
            let cap = launchCap
            return CallAccounting { [self] model, billing in
                let taken = count.withLock { made in
                    guard made < cap else { return false }
                    made += 1
                    return true
                }
                guard taken else { throw LaunchCapReached(made: cap) }
                let settle: CallAccounting.Settle
                do {
                    settle = try await ledger.begin(model, billing)
                } catch {
                    giveBack()
                    throw error
                }
                return { succeeded in
                    if succeeded == nil { self.giveBack() }
                    await settle(succeeded)
                }
            }
        }

        private func giveBack() {
            count.withLock { $0 = max(0, $0 - 1) }
        }

        public func tally() async throws(CallTallyError) -> CallTally {
            do {
                let entries = try await ledger.entries
                // A pass's summary entry stands for its calls (decision 781).
                func count(_ billing: Billing) -> Int {
                    entries.filter { $0.billing == billing }.reduce(0) { $0 + ($1.calls ?? 1) }
                }
                return CallTally(
                    subscription: count(.subscription), privateCloudCompute: count(.privateCloudCompute),
                    api: count(.api), sinceLaunch: sinceLaunch, launchCap: launchCap)
            } catch {
                throw CallTallyError(String(describing: error))
            }
        }
    }

    /// The refusal once a launch has made its cap of calls.
    struct LaunchCapReached: Error, CustomStringConvertible {
        var made: Int

        var description: String {
            "The studio has made \(made) model calls since it started, its limit; quit and reopen it, or set "
                + "ATELIER_EVAL_CALL_CAP."
        }
    }
#endif
