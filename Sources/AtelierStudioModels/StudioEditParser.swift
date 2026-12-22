#if os(macOS)
    import AtelierCore
    import AtelierDesigner
    import AtelierDevModels
    import AtelierStudio
    import Foundation

    /// Reads a request as the studio does (decision 1212): the on-device model first, which bills nothing, then the
    /// subscription CLI the owner chose, each call counted against the launch's budget and in the ledger under its own
    /// model's name. The app has no Private Cloud Compute entitlement, so `pcc` is never in the chain.
    public struct StudioEditParser: EditParsing {
        /// The registry's name for Apple's on-device model.
        private static let onDeviceName = "on-device"

        private let budget: StudioCallBudget
        private let onDevice: @Sendable () throws -> ModelDescriptor
        /// The budget's subscription CLIs, for Settings.
        public let choices: [String]

        /// The parser over `budget`, whose descriptors are `ModelRegistry`'s in the app. `onDevice` stands in for the
        /// budget's `on-device`.
        public init(budget: StudioCallBudget, onDevice: (@Sendable () throws -> ModelDescriptor)? = nil) {
            self.budget = budget
            self.onDevice = onDevice ?? { try budget.descriptor(named: Self.onDeviceName) }
            choices = budget.modelChoices.map(\.name).filter { name in
                (try? budget.descriptor(named: name))?.billing == .subscription
            }
        }

        public func chain(chosen: String?) -> [String] {
            models(chosen: chosen).map(\.name)
        }

        private func models(chosen: String?) -> [ModelDescriptor] {
            let fallback = usable(chosen).flatMap { try? budget.descriptor(named: $0) }
            return [try? onDevice(), fallback].compactMap(\.self)
        }

        /// The owner's choice when it is one of `choices`.
        private func usable(_ chosen: String?) -> String? {
            chosen.flatMap { choices.contains($0) ? $0 : nil }
        }

        public func parse(_ request: EditParseRequest, chosen: String?) async -> EditParseResult {
            let followUp = request.turns.followUp
            let input = EditParserInput(
                room: request.room.room, layout: request.layout, selectedItemID: request.selectedItemID,
                profiles: request.profiles, housePieces: request.housePieces,
                turns: request.turns.map { (words: $0.words, answer: $0.summary) }, words: request.words,
                history: EditRequestHistory(
                    askedWords: followUp.askedWords, lastMoveDistance: followUp.lastMoveDistance,
                    lastResize: followUp.lastResize))
            let outcome = await ProcessGroups.withNewScope {
                let outcome = await EditParserChain.parse(
                    input, models: models(chosen: chosen), accounting: budget.accounting)
                // However the call ended, no CLI it started outlives it, as for a designer call (decision 374).
                await ProcessGroups.terminateAll()
                return outcome
            }
            return EditParseResult(
                parsed: outcome.parsed, modelName: outcome.modelName,
                attempts: outcome.attempts.map { EditParseAttempt(modelName: $0.modelName, outcome: $0.outcome) },
                failure: outcome.parsed == nil ? failure(outcome, chosen: chosen) : nil,
                offersModelChoice: usable(chosen) == nil && !outcome.isCanceled && outcome.refusal == nil
                    && (outcome.parsed == nil || outcome.isFallbackQuestion))
        }

        private func failure(_ outcome: EditParserChain.Outcome, chosen: String?) -> String {
            if outcome.isCanceled { return ConversationText.canceled }
            if let refusal = outcome.refusal { return refusal }
            guard usable(chosen) != nil else { return ConversationText.chooseAModel }
            return "\(outcome.failureWords) Try again, or choose another model in Settings."
        }
    }
#endif
