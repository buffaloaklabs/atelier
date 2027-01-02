import AtelierCore

/// The interview's words (decision 2153).
public enum InterviewText {
    public static let button = "Interview Me…"
    public static let resume = "Continue Interview…"
    public static let buttonHelp = "Answer a few questions, and get a brief and styles from your answers"
    public static let title = "Interview"
    public static let asking = "Thinking of a question…"
    public static let summing = "Writing up what you said…"
    public static let enough = "That's Enough"
    public static let enoughHelp = "Stop here and see the brief from what you have said so far"
    public static let neither = "Neither"
    public static let noneOfThese = "None of These"
    public static let pickBoth = "Choose more than one if they both appeal."
    public static let note = "Anything to add? (optional)"
    public static let noPhotos = "No photos to show for this one. Its colors are below."
    public static let summaryCaption = "This is what the designer understood. Change anything that is not right."
    public static let addLasting = "Add to About This Room"
    public static let lastingCaption = "Kept with the room and included in every design of it."
    public static let use = "Use This Brief"
    public static let gone = "The room this interview was about is no longer open."

    /// "Question 3 of at most 8 · one model call each".
    public static func progress(_ number: Int) -> String {
        "Question \(number) of at most \(InterviewLimits.maximumQuestions) · one model call each"
    }

    /// "Option A".
    public static func side(_ index: Int) -> String {
        "Option \(index < 26 ? String(UnicodeScalar(UInt8(65 + index))) : "\(index + 1)")"
    }

    /// `text` with a capital first letter, for a side's caption.
    public static func sentence(_ text: String) -> String { text.prefix(1).uppercased() + text.dropFirst() }

    /// What About This Room says once `lasting` is added after what it says already.
    public static func about(_ existing: String?, adding lasting: String) -> String {
        [RoomAbout.tidied(existing), RoomAbout.tidied(lasting)].compactMap { $0 }.joined(separator: "\n")
    }
}
