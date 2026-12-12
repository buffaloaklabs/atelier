#if os(macOS)
    import AtelierCore
    import AtelierDesigner
    import AtelierDevModels
    import AtelierEvals
    import AtelierStudio
    import Foundation
    import FoundationModels
    import os

    /// The piece extraction as the studio makes it: a model looked up in `ModelRegistry` by name, `PieceExtractor`'s
    /// one call counted against the launch's budget and in the ledger (`StudioCallBudget`, decisions 310 and 371), and
    /// the checked proposal handed back as a `PieceFormProposal`, so the studio's views see only `PieceExtracting` and
    /// link no model.
    public struct StudioPieceExtractor: PieceExtracting {
        private let budget: StudioCallBudget

        /// The extraction over `budget`; the app passes `.shared`, the one count of the launch.
        public init(budget: StudioCallBudget) {
            self.budget = budget
        }

        /// The subscription-billed names of `ModelRegistry.knownNames`: the CLIs the Mac runs.
        public var modelNames: [String] { budget.modelChoices.map(\.name) }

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
                model = try budget.descriptor(named: modelName)
                languageModel = try model.make()
            } catch {
                throw .unknownModel(modelName)
            }
            let result = await PieceExtractor.extract(
                description: description, model: languageModel, modelName: model.name, billing: model.billing,
                accounting: budget.accounting, classifyFailure: model.classifyFailure)
            if let refusal = result.refusal { throw .refused(refusal) }
            guard let proposal = result.proposal else {
                let failure = result.record.failure
                // The whole reply goes to the log, never the sheet: a model answering in prose writes pages of it
                // (decision 802).
                Self.log.error(
                    "Piece extraction with \(model.name, privacy: .public) failed: \(failure?.message ?? "no answer", privacy: .public)"
                )
                if failure?.kind == .answer { throw .unexpectedAnswer }
                throw .failed(failure?.message ?? "The model gave no answer.")
            }
            return StudioPieceExtractor.formProposal(proposal)
        }

        private static var log: Logger { Logger(subsystem: "com.buffaloak.Atelier", category: "extraction") }

        static func formProposal(_ proposal: PieceProposal) -> PieceFormProposal {
            func dimension(_ value: PieceProposal.Dimension?) -> PieceFormProposal.Dimension? {
                value.map { PieceFormProposal.Dimension(meters: $0.meters, quote: $0.quote) }
            }
            return PieceFormProposal(
                name: proposal.name, maker: proposal.maker, kind: proposal.kind, width: dimension(proposal.width),
                depth: dimension(proposal.depth), height: dimension(proposal.height), productURL: proposal.productURL,
                notes: proposal.notes,
                price: proposal.price.map { PieceFormProposal.Price(money: $0.money, quote: $0.quote) },
                dropped: proposal.dropped)
        }
    }
#endif
