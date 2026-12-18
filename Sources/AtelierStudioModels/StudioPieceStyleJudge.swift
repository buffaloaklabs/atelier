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
    enum StudioPieceStyleJudgeError: Error {
        case cannotSee
    }

    public struct StudioPieceStyleJudge: PieceStyleJudging {
        private let budget: StudioCallBudget
        private let now: @Sendable () -> Date
        /// The budget's models that can see an image, the only ones offered (decision 1073): a text-only model such as
        /// Antigravity's would fail every judgment.
        public let modelNames: [String]

        /// The judge over `budget`; the app passes `.shared`, the one count of the launch.
        public init(budget: StudioCallBudget, now: @escaping @Sendable () -> Date = { Date() }) {
            self.budget = budget
            self.now = now
            modelNames = budget.modelChoices.map(\.name).filter { name in
                (try? budget.descriptor(named: name).make())?.capabilities.contains(.vision) == true
            }
        }

        /// Version 2, the stricter typical the suggestion index judges under (decisions 855 and 869).
        public var promptVersion: Int { 2 }

        public func judge(
            _ request: PieceStyleRequest, profiles: [DesignProfile], modelName: String
        ) async -> PieceStyleOutcome {
            let descriptor: ModelDescriptor
            let model: any LanguageModel
            do {
                guard modelNames.contains(modelName) else { throw StudioPieceStyleJudgeError.cannotSee }
                descriptor = try budget.descriptor(named: modelName)
                model = try descriptor.make()
            } catch {
                return PieceStyleOutcome(
                    judged: nil, errorKind: .setup,
                    refusal: "\(modelName) is not a model that can judge a style from a photo; choose another in "
                        + "Settings.")
            }
            // An image that does not decode makes no call: a reading is never made from the text alone (decision 1072).
            guard
                let photo = CGImageSourceCreateWithURL(request.imageFile as CFURL, nil).flatMap({
                    CGImageSourceCreateImageAtIndex($0, 0, nil)
                })
            else { return .unreadableImage }
            let product = JudgeProduct(
                itemID: request.pieceID, name: request.name, brand: request.maker, bulletText: request.text,
                photo: photo)
            let outcome = await StyleJudge.judge(
                product, profiles: profiles, withPhoto: true, model: model, modelName: descriptor.name,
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
