import FoundationModels

// The model-facing shape of a blind judge's answer. Nothing here is trusted until `JudgeAnswer.problem(letters:labels:)`
// has checked that it is a permutation.

/// A judge's assignment of one case's layouts to the design directions they were made under: one assignment per
/// layout, each label used once.
@Generable(description: "Which design direction each layout was made under")
public struct JudgeAnswer: Sendable, Equatable, Codable {
    @Guide(description: "One assignment per layout, every layout and every direction named exactly once")
    public var assignments: [JudgeAssignment]
    @Guide(description: "Two or three sentences on what in the plans gave each direction away")
    public var rationale: String

    public init(assignments: [JudgeAssignment], rationale: String) {
        self.assignments = assignments
        self.rationale = rationale
    }

    /// Why the answer is not a permutation of `letters` onto `labels`, or `nil` when it is: the same number of
    /// assignments as layouts, every letter and every label exactly once, each read with surrounding white space
    /// dropped and case ignored.
    public func problem(letters: [String], labels: [String]) -> String? {
        func key(_ text: String) -> String { text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
        guard assignments.count == letters.count else {
            return "The answer has \(assignments.count) assignments; there are \(letters.count) layouts, and each "
                + "needs exactly one."
        }
        let knownLetters = Set(letters.map(key))
        let knownLabels = Set(labels.map(key))
        var seenLetters: Set<String> = []
        var seenLabels: Set<String> = []
        for assignment in assignments {
            let letter = key(assignment.layout)
            let label = key(assignment.profile)
            guard knownLetters.contains(letter) else {
                return "The answer names layout '\(assignment.layout)', which is not one of "
                    + "\(letters.joined(separator: ", "))."
            }
            guard knownLabels.contains(label) else {
                return "The answer names direction '\(assignment.profile)', which is not one of "
                    + "\(labels.joined(separator: ", "))."
            }
            guard seenLetters.insert(letter).inserted else {
                return "The answer assigns layout '\(assignment.layout)' more than once."
            }
            guard seenLabels.insert(label).inserted else {
                return "The answer uses direction '\(assignment.profile)' more than once; each is used exactly once."
            }
        }
        return nil
    }
}

/// One layout and the direction the judge assigns it.
@Generable(description: "One layout and the design direction it was made under")
public struct JudgeAssignment: Sendable, Equatable, Codable {
    @Guide(description: "The layout's letter, such as A")
    public var layout: String
    @Guide(description: "The direction's ID, exactly as the list of directions gives it")
    public var profile: String

    public init(layout: String, profile: String) {
        self.layout = layout
        self.profile = profile
    }
}
