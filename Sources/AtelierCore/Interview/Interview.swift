import Foundation

/// The designer's interview (decisions 2153 to 2157): questions that narrow down what the owner wants for a room, asked
/// one at a time before a design. Held in memory only; no rule, score, solver or plan reads it.
public enum InterviewLimits {
    /// The most questions one interview asks. The coordinator's, changeable.
    public static let maximumQuestions = 8
    /// How many answers a multiple-choice question offers.
    public static let optionRange = 2...6
    /// How many styles a question about looks compares.
    public static let styleRange = 2...3
    /// The most characters of a question, of an option and of one answer's words.
    public static let maximumQuestionLength = 300
    public static let maximumOptionLength = 120
    public static let maximumAnswerLength = 600
    /// The most characters of the brief a summary writes.
    public static let maximumBriefLength = 1_500
}

/// A question about looks: pieces of one kind, a side for each style, shown as photos.
public struct InterviewLooks: Sendable, Equatable {
    /// The profiles compared, by ID, one a side.
    public var profileIDs: [String]
    public var kind: FurnitureKind

    public init(profileIDs: [String], kind: FurnitureKind) {
        self.profileIDs = profileIDs
        self.kind = kind
    }
}

/// Two arrangements of the owner's own room, each placed by the solver, in words: what a question about layouts shows.
public struct InterviewContrast: Sendable, Equatable, Identifiable {
    public var id: String
    /// What each side is, in the words a prompt and a brief use: "the seats face each other".
    public var sides: [String]

    public init(id: String, sides: [String]) {
        self.id = id
        self.sides = sides
    }
}

public struct InterviewQuestion: Sendable, Equatable {
    public enum Form: Sendable, Equatable {
        case open
        case choice(options: [String], several: Bool)
        case looks(InterviewLooks)
        case layouts(InterviewContrast)
    }

    public var text: String
    public var form: Form

    public init(text: String, form: Form) {
        self.text = text
        self.form = form
    }

    /// How many things it offers to choose from; 0 for an open one.
    public var sideCount: Int {
        switch form {
        case .open: 0
        case .choice(let options, _): options.count
        case .looks(let looks): looks.profileIDs.count
        case .layouts(let contrast): contrast.sides.count
        }
    }

    /// Whether it asks which of some things appeals more.
    public var isComparison: Bool {
        switch form {
        case .open, .choice: false
        case .looks, .layouts: true
        }
    }

    /// Whether more than one of what it offers may be chosen: several answers, or both sides of a comparison.
    public var takesSeveral: Bool {
        if case .choice(_, let several) = form { return several }
        return isComparison
    }
}

public struct InterviewAnswer: Sendable, Equatable {
    /// The offered things chosen, by index, in order.
    public var chosen: [Int]
    /// None of what was compared appeals.
    public var neither: Bool
    /// The owner's own words: an open question's answer, or a note on a choice.
    public var words: String
    public var skipped: Bool

    public init(chosen: [Int] = [], neither: Bool = false, words: String = "", skipped: Bool = false) {
        self.chosen = chosen
        self.neither = neither
        self.words = words
        self.skipped = skipped
    }

    public static let skip = InterviewAnswer(skipped: true)

    /// Whether it answers `question`.
    public func answers(_ question: InterviewQuestion) -> Bool {
        if skipped { return true }
        if !words.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return true }
        if neither { return question.isComparison }
        return !chosen.isEmpty && chosen.allSatisfy { (0..<question.sideCount).contains($0) }
            && (question.takesSeveral || chosen.count == 1)
    }
}

public struct InterviewTurn: Sendable, Equatable {
    public var question: InterviewQuestion
    public var answer: InterviewAnswer

    public init(question: InterviewQuestion, answer: InterviewAnswer) {
        self.question = question
        self.answer = answer
    }

    /// The answer in words, as the next prompt quotes it. `title` names a profile.
    public func answerWords(title: (String) -> String) -> String {
        if answer.skipped { return "Skipped." }
        var parts: [String] = []
        if answer.neither {
            parts.append("None of them.")
        } else if !answer.chosen.isEmpty {
            let names = answer.chosen.compactMap { side($0, title: title) }
            parts.append("Chose: \(names.joined(separator: "; ")).")
        }
        let words = answer.words.trimmingCharacters(in: .whitespacesAndNewlines)
        if !words.isEmpty { parts.append(question.form == .open ? words : "In their words: \(words)") }
        return parts.joined(separator: " ")
    }

    private func side(_ index: Int, title: (String) -> String) -> String? {
        guard (0..<question.sideCount).contains(index) else { return nil }
        return switch question.form {
        case .open: nil
        case .choice(let options, _): options[index]
        case .looks(let looks): title(looks.profileIDs[index])
        case .layouts(let contrast): contrast.sides[index]
        }
    }
}

/// What an interview came to, which the owner edits before any of it is used.
public struct InterviewSummary: Sendable, Equatable {
    public var brief: String
    /// What is true of the room whatever its design, for `Room.about`; empty with none.
    public var lasting: String
    /// The styles that suit the answers, by profile ID, best first.
    public var profileIDs: [String]

    public init(brief: String, lasting: String = "", profileIDs: [String] = []) {
        self.brief = brief
        self.lasting = lasting
        self.profileIDs = profileIDs
    }
}

/// One step of an interview.
public enum InterviewStep: Sendable, Equatable {
    case question(InterviewQuestion)
    case summary(InterviewSummary)
}

/// What one step of an interview is asked with (decision 2154).
public struct InterviewInput: Sendable {
    public var room: Room
    /// The pieces that stay, in the owner's words: "Harbor Sofa (sofa)".
    public var keptPieces: [String]
    /// What the Brief box already says.
    public var brief: String
    public var profiles: [DesignProfile]
    /// The kinds of furniture with photos to compare, by profile ID.
    public var photoKinds: [String: Set<FurnitureKind>]
    /// The pairs of layouts ready to show and not yet shown.
    public var contrasts: [InterviewContrast]
    public var turns: [InterviewTurn]
    /// Whether this step must be the summary.
    public var mustFinish: Bool

    public init(
        room: Room, keptPieces: [String] = [], brief: String = "", profiles: [DesignProfile],
        photoKinds: [String: Set<FurnitureKind>] = [:], contrasts: [InterviewContrast] = [],
        turns: [InterviewTurn] = [], mustFinish: Bool = false
    ) {
        self.room = room
        self.keptPieces = keptPieces
        self.brief = brief
        self.profiles = profiles
        self.photoKinds = photoKinds
        self.contrasts = contrasts
        self.turns = turns
        self.mustFinish = mustFinish || turns.count >= InterviewLimits.maximumQuestions
    }

    /// The kinds with photos for at least two styles, which are the ones a question may compare.
    public var comparableKinds: [FurnitureKind] {
        FurnitureKind.allCases.filter { kind in photoKinds.values.filter { $0.contains(kind) }.count >= 2 }
    }
}
