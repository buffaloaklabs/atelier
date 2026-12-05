#if os(macOS)
    import AtelierCore
    import AtelierDesigner
    import AtelierDevModels
    import AtelierEvals
    import AtelierStudio
    import Foundation
    import FoundationModels
    import Synchronization

    /// The piece extraction as the studio makes it: a model looked up in `ModelRegistry` by name, `PieceExtractor`'s
    /// one call counted in `ATELIER_DATA_DIR/evals/ledger.json`, and the checked proposal handed back as a
    /// `PieceFormProposal`, so the studio's views see only `PieceExtracting` and link no model (decision 310).
    ///
    /// Every call is recorded in the ledger as the CLI records one, but the ledger's lifetime cap does not apply: the
    /// studio caps the calls of one launch instead, at `ATELIER_EVAL_CALL_CAP` when the environment sets it to a whole
    /// number, else `defaultLaunchCap`. A call the accounting releases (it never reached the model) takes its count
    /// back.
    public struct StudioPieceExtractor: PieceExtracting {
        /// The most calls one launch makes when `ATELIER_EVAL_CALL_CAP` is not set: 100, the CLI's default cap.
        public static let defaultLaunchCap = 100

        /// The calls made since the app started, shared by every extractor of the process.
        private static let launchCount = LaunchCount()

        /// The subscription-billed names of `ModelRegistry.knownNames`: the CLIs the Mac runs.
        public var modelNames: [String]
        private let descriptor: @Sendable (String) throws -> ModelDescriptor
        private let ledger: BudgetLedger
        private let cap: Int
        private let count: LaunchCount

        public init(environment: [String: String] = ProcessInfo.processInfo.environment) {
            let names = ModelRegistry.knownNames.filter {
                (try? ModelRegistry.descriptor(named: $0, environment: environment))?.billing == .subscription
            }
            self.init(
                modelNames: names,
                descriptor: { name in try ModelRegistry.descriptor(named: name, environment: environment) },
                ledgerURL: StudioPieceExtractor.ledgerURL(environment: environment),
                cap: StudioPieceExtractor.cap(environment: environment), count: StudioPieceExtractor.launchCount)
        }

        /// For tests: the descriptor to use for a name, the ledger's file, the launch's cap and its own count.
        init(
            modelNames: [String], descriptor: @escaping @Sendable (String) throws -> ModelDescriptor, ledgerURL: URL,
            cap: Int = StudioPieceExtractor.defaultLaunchCap, count: LaunchCount = LaunchCount()
        ) {
            self.modelNames = modelNames
            self.descriptor = descriptor
            ledger = BudgetLedger(url: ledgerURL, cap: nil)
            self.cap = cap
            self.count = count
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

        public func propose(
            from description: String, modelName: String
        ) async throws(PieceExtractionError) -> PieceFormProposal {
            if description.count > PieceExtractor.maximumDescriptionLength {
                throw .tooLong(characters: description.count, limit: PieceExtractor.maximumDescriptionLength)
            }
            if description.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { throw .empty }
            let model: ModelDescriptor
            let languageModel: any LanguageModel
            do {
                model = try descriptor(modelName)
                languageModel = try model.make()
            } catch {
                throw .unknownModel(modelName)
            }
            let result = await PieceExtractor.extract(
                description: description, model: languageModel, modelName: model.name, billing: model.billing,
                accounting: accounting(), classifyFailure: model.classifyFailure)
            if let refusal = result.refusal { throw .refused(refusal) }
            guard let proposal = result.proposal else {
                throw .failed(result.record.failure?.message ?? "The model gave no answer.")
            }
            return StudioPieceExtractor.formProposal(proposal)
        }

        /// The ledger's accounting, refused once this launch has made `cap` calls; a released call takes its count
        /// back.
        private func accounting() -> CallAccounting {
            let ledger = CallAccounting.counted(in: ledger)
            let count = count
            let cap = cap
            return CallAccounting { model, billing in
                guard count.take(below: cap) else {
                    throw LaunchCapReached(made: cap)
                }
                let settle: CallAccounting.Settle
                do {
                    settle = try await ledger.begin(model, billing)
                } catch {
                    count.giveBack()
                    throw error
                }
                return { succeeded in
                    if succeeded == nil { count.giveBack() }
                    await settle(succeeded)
                }
            }
        }

        static func formProposal(_ proposal: PieceProposal) -> PieceFormProposal {
            func dimension(_ value: PieceProposal.Dimension?) -> PieceFormProposal.Dimension? {
                value.map { PieceFormProposal.Dimension(meters: $0.meters, quote: $0.quote) }
            }
            return PieceFormProposal(
                name: proposal.name, maker: proposal.maker, kind: proposal.kind, width: dimension(proposal.width),
                depth: dimension(proposal.depth), height: dimension(proposal.height), productURL: proposal.productURL,
                notes: proposal.notes, dropped: proposal.dropped)
        }
    }

    /// The calls one launch has made, behind a lock.
    final class LaunchCount: Sendable {
        private let made = Mutex(0)

        init() {}

        var value: Int { made.withLock { $0 } }

        /// Counts one call when fewer than `cap` are made; `false` when `cap` are.
        func take(below cap: Int) -> Bool {
            made.withLock { made in
                guard made < cap else { return false }
                made += 1
                return true
            }
        }

        func giveBack() {
            made.withLock { $0 = max(0, $0 - 1) }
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
