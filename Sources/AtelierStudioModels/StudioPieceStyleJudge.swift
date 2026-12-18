#if os(macOS)
    import AtelierCore
    import AtelierDesigner
    import AtelierDevModels
    import AtelierStudio
    import Foundation
    import FoundationModels
    import ImageIO

    /// The style judge as the studio runs it (decision 1063): the model looked up by name among the subscription CLIs
    /// the budget offers (the app has no Private Cloud Compute entitlement), the image read with ImageIO, and
    /// `StyleJudge`'s one call at prompt version 2 counted against the launch's budget and in the ledger, so the views see
    /// only `PieceStyleJudging` and link no model.
    public struct StudioPieceStyleJudge: PieceStyleJudging {
        private let budget: StudioCallBudget
        private let now: @Sendable () -> Date

        /// The judge over `budget`; the app passes `.shared`, the one count of the launch.
        public init(budget: StudioCallBudget, now: @escaping @Sendable () -> Date = { Date() }) {
            self.budget = budget
            self.now = now
        }

        public var modelNames: [String] { budget.modelChoices.map(\.name) }

        /// Version 2, the stricter typical the suggestion index judges under (decisions 855 and 869).
        public var promptVersion: Int { 2 }

        public func judge(
            _ request: PieceStyleRequest, profiles: [DesignProfile], modelName: String
        ) async -> PieceStyleOutcome {
            let descriptor: ModelDescriptor
            let model: any LanguageModel
            do {
                descriptor = try budget.descriptor(named: modelName)
                model = try descriptor.make()
            } catch {
                return PieceStyleOutcome(
                    judged: nil, errorKind: .setup, refusal: "There is no model named \(modelName).")
            }
            let photo = CGImageSourceCreateWithURL(request.imageFile as CFURL, nil).flatMap {
                CGImageSourceCreateImageAtIndex($0, 0, nil)
            }
            let product = JudgeProduct(
                itemID: request.pieceID, name: request.name, brand: request.maker, bulletText: request.text,
                photo: photo)
            let outcome = await StyleJudge.judge(
                product, profiles: profiles, withPhoto: photo != nil, model: model, modelName: descriptor.name,
                billing: descriptor.billing, promptVersion: promptVersion, accounting: budget.accounting,
                classifyFailure: descriptor.classifyFailure)
            if let refusal = outcome.refusal {
                return PieceStyleOutcome(judged: nil, errorKind: .setup, refusal: refusal)
            }
            guard let judgment = outcome.judgment else {
                return PieceStyleOutcome(judged: nil, errorKind: outcome.errorKind ?? .other)
            }
            return PieceStyleOutcome(
                judged: PieceStyle.Judged(
                    origin: request.origin, judgment: judgment, model: descriptor.name, promptVersion: promptVersion,
                    profileVersions: Dictionary(profiles.map { ($0.id, $0.version) }, uniquingKeysWith: { a, _ in a }),
                    sourceSHA256: request.sourceSHA256, date: now()))
        }
    }
#endif
