import AtelierCore
import Foundation

/// What one step of an interview came to.
public enum InterviewReply: Sendable, Equatable {
    case step(InterviewStep)
    /// Why there is no step, a sentence for the owner.
    case failed(String)
}

/// The seam to the model that interviews the owner (decision 2154), which `AtelierStudioModels` fills.
public protocol InterviewAsking: Sendable {
    /// The next question or the summary, from the model named. Never throws.
    func next(_ input: InterviewInput, modelName: String) async -> InterviewReply
}

/// A made-up interviewer for tests and screenshots: its steps in turn, by how many questions were answered, and its
/// last, the summary, when asked to finish. No model is called.
public struct ScriptedInterviewer: InterviewAsking {
    public var steps: [InterviewStep]

    public init(steps: [InterviewStep]) {
        self.steps = steps
    }

    public func next(_ input: InterviewInput, modelName: String) async -> InterviewReply {
        guard let last = steps.last else { return .failed("The made-up interview has no steps.") }
        let step = input.mustFinish || input.turns.count >= steps.count ? last : steps[input.turns.count]
        return .step(step)
    }

    /// The screenshots' interview of a living room, `--interview`.
    public static func madeUp(contrast: InterviewContrast?) -> ScriptedInterviewer {
        var steps: [InterviewStep] = [
            .question(
                InterviewQuestion(
                    text: "Think of a good evening in this room. Who is there, and what are you all doing?",
                    form: .open)),
            .question(
                InterviewQuestion(
                    text: "What gets in the way most today?",
                    form: .choice(
                        options: [
                            "Nowhere good to read", "Seats too far apart to talk", "Glare on the screen",
                            "No place to set a drink",
                        ], several: true))),
            .question(
                InterviewQuestion(
                    text: "Which of these sofas would you rather come home to?",
                    form: .looks(
                        InterviewLooks(profileIDs: ["japandi", "mid-century-modern"], kind: .sofa)))),
        ]
        if let contrast {
            steps.append(
                .question(InterviewQuestion(text: "Which of these rooms feels right to you?", form: .layouts(contrast)))
            )
        }
        steps.append(
            .summary(
                InterviewSummary(
                    brief: "I want a calm room for reading and for talking with friends. Seats should be close enough "
                        + "to talk, each with a place to set a drink, and there should be a good chair to read in.",
                    lasting: "Two adults read here most evenings, and friends come over on weekends.",
                    profileIDs: ["japandi"])))
        return ScriptedInterviewer(steps: steps)
    }
}
