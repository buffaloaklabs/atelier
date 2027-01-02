#if os(macOS)
    import AtelierCore
    import AtelierDesigner
    import AtelierDevModels
    import AtelierStudio
    import Foundation
    import FoundationModels

    /// Interviews the owner with the model chosen in the Designer sheet (decision 2154): one call a step, counted
    /// against the launch's budget and in the ledger. An answer that cannot be used is asked for once more.
    public struct StudioInterviewer: InterviewAsking {
        private let budget: StudioCallBudget
        private let limit: Duration

        public init(budget: StudioCallBudget, limit: Duration = .seconds(120)) {
            self.budget = budget
            self.limit = limit
        }

        public func next(_ input: InterviewInput, modelName: String) async -> InterviewReply {
            let descriptor: ModelDescriptor
            let model: any LanguageModel
            do {
                descriptor = try budget.descriptor(named: modelName)
                model = try descriptor.make()
            } catch {
                return .failed("\(ModelNameText.readable(modelName)) could not be started: \(error)")
            }
            let accounting = budget.accounting
            let limit = limit
            return await withTaskGroup(of: InterviewReply.self) { group in
                group.addTask {
                    await ProcessGroups.withNewScope {
                        var outcome = await Self.ask(input, model, descriptor, accounting)
                        if outcome.step == nil, outcome.record.failure?.kind == .answer, !Task.isCancelled {
                            outcome = await Self.ask(input, model, descriptor, accounting)
                        }
                        if let step = outcome.step { return .step(step) }
                        return .failed(
                            outcome.refusal ?? outcome.record.failure?.message ?? "The model gave no answer.")
                    }
                }
                group.addTask {
                    try? await Task.sleep(for: limit)
                    return .failed("\(ModelNameText.readable(modelName)) took too long to answer.")
                }
                let first = await group.next() ?? .failed("The model gave no answer.")
                group.cancelAll()
                return first
            }
        }

        private static func ask(
            _ input: InterviewInput, _ model: any LanguageModel, _ descriptor: ModelDescriptor,
            _ accounting: CallAccounting
        ) async -> InterviewOutcome {
            await Interviewer.next(
                input, model: model, modelName: descriptor.name, billing: descriptor.billing, accounting: accounting,
                classifyFailure: descriptor.classifyFailure)
        }
    }
#endif
