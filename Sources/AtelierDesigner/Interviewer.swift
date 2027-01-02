import AtelierCore
import Foundation
import FoundationModels

/// What one call of an interview came to.
public struct InterviewOutcome: Sendable {
    /// The next question or the summary; nil when there is no answer to use.
    public var step: InterviewStep?
    /// The call's record; its failure says why there is no step.
    public var record: GenerationRecord
    /// Why the accounting refused the call, so none was made.
    public var refusal: String?
}

/// Asks a model for an interview's next step: one call, counted by `accounting` (decision 2154).
public enum Interviewer {
    public static let path = "interview"

    public static func next(
        _ input: InterviewInput, model: any LanguageModel, modelName: String, billing: Billing,
        accounting: CallAccounting = .uncounted,
        classifyFailure: (@Sendable (any Error) -> GenerationRecord.Failure.Kind?)? = nil
    ) async -> InterviewOutcome {
        let call = await accounting.call(
            InterviewStepWire.self, modelName: modelName, model: model, billing: billing,
            classifyFailure: classifyFailure, path: path, instructions: InterviewPrompt.instructions,
            text: InterviewPrompt.request(input), images: [],
            validate: { wire in
                if case .failure(let problem) = converted(wire, input: input) { problem.message } else { nil }
            })
        guard let wire = call.answer, case .success(let step) = converted(wire, input: input) else {
            return InterviewOutcome(step: nil, record: call.record, refusal: call.refusal)
        }
        return InterviewOutcome(step: step, record: call.record)
    }

    struct Problem: Error, Equatable {
        var message: String
    }

    /// The step the answer means. A comparison of something not listed refuses it; so does a question when the
    /// interview must end.
    static func converted(_ wire: InterviewStepWire, input: InterviewInput) -> Result<InterviewStep, Problem> {
        func refused(_ message: String) -> Result<InterviewStep, Problem> { .failure(Problem(message: message)) }
        switch wire.action {
        case "finish":
            let brief = paragraphs(wire.brief, InterviewLimits.maximumBriefLength)
            guard !brief.isEmpty else { return refused("The summary has no brief.") }
            var suited: [String] = []
            for id in wire.suitedStyles.compactMap({ profileID($0, in: input) }) where !suited.contains(id) {
                suited.append(id)
            }
            return .success(
                .summary(
                    InterviewSummary(
                        brief: brief, lasting: paragraphs(wire.lasting, RoomAbout.maximumLength),
                        profileIDs: Array(suited.prefix(3)))))
        case "ask":
            if input.mustFinish { return refused("The answer asks another question when the interview must end.") }
            let text = line(wire.question, InterviewLimits.maximumQuestionLength)
            guard !text.isEmpty else { return refused("The question is empty.") }
            return form(wire, input: input).map { .question(InterviewQuestion(text: text, form: $0)) }
        default:
            return refused("\(wire.action) is not ask or finish.")
        }
    }

    private static func form(
        _ wire: InterviewStepWire, input: InterviewInput
    ) -> Result<InterviewQuestion.Form, Problem> {
        func refused(_ message: String) -> Result<InterviewQuestion.Form, Problem> {
            .failure(Problem(message: message))
        }
        switch wire.form {
        case "open": return .success(.open)
        case "chooseOne", "chooseSeveral":
            var options: [String] = []
            for option in wire.options.map({ line($0, InterviewLimits.maximumOptionLength) })
            where !option.isEmpty && !options.contains(option) { options.append(option) }
            guard InterviewLimits.optionRange.contains(options.count) else {
                return refused("The question offers \(options.count) answers, not two to six.")
            }
            return .success(.choice(options: options, several: wire.form == "chooseSeveral"))
        case "looks":
            guard let kind = FurnitureKind(rawValue: wire.furniture) else {
                return refused("\(wire.furniture) is not a listed kind of furniture.")
            }
            var ids: [String] = []
            for label in wire.styles {
                guard let id = profileID(label, in: input), input.photoKinds[id]?.contains(kind) == true else {
                    return refused("\(label) has no photos of \(kind.rawValue).")
                }
                if !ids.contains(id) { ids.append(id) }
            }
            guard InterviewLimits.styleRange.contains(ids.count) else {
                return refused("The question compares \(ids.count) styles, not two or three.")
            }
            return .success(.looks(InterviewLooks(profileIDs: ids, kind: kind)))
        case "layouts":
            guard let index = input.contrasts.indices.first(where: { InterviewPrompt.layoutLabel($0) == wire.layouts })
            else { return refused("\(wire.layouts) is not a listed pair of layouts.") }
            return .success(.layouts(input.contrasts[index]))
        default: return refused("\(wire.form) is not a form a question takes.")
        }
    }

    private static func profileID(_ label: String, in input: InterviewInput) -> String? {
        input.profiles.indices.first { InterviewPrompt.styleLabel($0) == label }.map { input.profiles[$0].id }
    }

    private static func line(_ text: String, _ maximum: Int) -> String {
        QuotedName.clean(text, maximumLength: maximum, dropping: [])
    }

    private static func paragraphs(_ text: String, _ maximum: Int) -> String {
        String((RoomAbout.tidied(text) ?? "").prefix(maximum))
    }
}
