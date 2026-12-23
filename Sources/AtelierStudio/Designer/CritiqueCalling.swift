import AtelierCore
import Foundation

/// One candidate for a critique: a layout of the room, named by its variant, judged under its profile.
public struct CritiqueCandidateInput: Sendable {
    /// The candidate's ID is its variant's name.
    public var variant: String
    public var layout: Layout
    public var profile: DesignProfile?
    /// The room's appearance as this layout would have it, which each review of it carries; `nil` leaves it out
    /// (decision 1271).
    public var appearance: AppearanceNotes?

    public init(variant: String, layout: Layout, profile: DesignProfile?, appearance: AppearanceNotes? = nil) {
        self.appearance = appearance
        self.variant = variant
        self.layout = layout
        self.profile = profile
    }
}

/// One critique: a critic reviews the candidates, revises them through the validator, and chooses one.
public struct CritiqueCall: Sendable {
    public var room: PreparedRoom
    public var brief: DesignBrief
    public var candidates: [CritiqueCandidateInput]
    public var modelName: String
    /// Rounds of reviews, 1 to 3.
    public var rounds: Int
    public var attachPlanImages: Bool
    public var playbook: Playbook?
    /// By locked item ID, its piece's style in words, which every review and the choice list (decision 1065).
    public var keptPieces: [String: KeptPieceStyle]
    /// The room's own appearance, which the choice's prompt carries; `nil` leaves it out (decision 1271).
    public var appearance: AppearanceNotes?

    public init(
        room: PreparedRoom, brief: DesignBrief, candidates: [CritiqueCandidateInput], modelName: String, rounds: Int,
        attachPlanImages: Bool, playbook: Playbook?, keptPieces: [String: KeptPieceStyle] = [:],
        appearance: AppearanceNotes? = nil
    ) {
        self.appearance = appearance
        self.keptPieces = keptPieces
        self.room = room
        self.brief = brief
        self.candidates = candidates
        self.modelName = modelName
        self.rounds = rounds
        self.attachPlanImages = attachPlanImages
        self.playbook = playbook
    }

    /// The most calls a critique of `candidates` over `rounds` makes: a review of each per round, and the choice.
    public static func mostCalls(candidates: Int, rounds: Int) -> Int {
        candidates * rounds + 1
    }
}

/// `CritiqueOutcome` in Foundation's terms: every number Core's, and each rationale the critic's own words
/// (decision 375).
public struct CritiqueSummary: Codable, Sendable, Equatable {
    /// One review of one candidate.
    public struct Review: Codable, Sendable, Equatable {
        public var candidate: String
        public var keep: Bool
        /// The critic's words.
        public var rationale: String
        /// Revisions proposed, applied, and each refusal's message.
        public var proposed: Int
        public var applied: Int
        public var refused: [String]
        /// Why each revision that made no operation was not applied, such as an add nowhere takes, in Core's words with
        /// any of the critic's quoted ones cleaned and capped (decision 1217); `nil` in a record written before.
        public var notApplied: [String]?
        /// The candidate's plain score before the review and the revised layout's after, Core's.
        public var plainScoreBefore: Double
        public var plainScoreAfter: Double?
        public var revisionKept: Bool
        public var failure: DesignFailure?

        public init(
            candidate: String, keep: Bool, rationale: String, proposed: Int, applied: Int, refused: [String],
            plainScoreBefore: Double, plainScoreAfter: Double?, revisionKept: Bool, failure: DesignFailure? = nil,
            notApplied: [String]? = nil
        ) {
            self.candidate = candidate
            self.keep = keep
            self.rationale = rationale
            self.proposed = proposed
            self.applied = applied
            self.refused = refused
            self.plainScoreBefore = plainScoreBefore
            self.plainScoreAfter = plainScoreAfter
            self.revisionKept = revisionKept
            self.failure = failure
            self.notApplied = notApplied
        }
    }

    public struct Round: Codable, Sendable, Equatable {
        public var number: Int
        public var reviews: [Review]

        public init(number: Int, reviews: [Review]) {
            self.number = number
            self.reviews = reviews
        }
    }

    public var rounds: [Round]
    /// The chosen candidate's variant.
    public var chosen: String?
    /// The chosen layout, revised or not, with its `CritiqueNote`.
    public var chosenLayout: Layout?
    /// The critic's words for its choice.
    public var rationale: String?
    /// Calls made.
    public var calls: Int
    /// Why nothing was chosen.
    public var stopped: String?
    /// The budget refused a call.
    public var refusal: String?

    public init(
        rounds: [Round] = [], chosen: String? = nil, chosenLayout: Layout? = nil, rationale: String? = nil,
        calls: Int = 0, stopped: String? = nil, refusal: String? = nil
    ) {
        self.rounds = rounds
        self.chosen = chosen
        self.chosenLayout = chosenLayout
        self.rationale = rationale
        self.calls = calls
        self.stopped = stopped
        self.refusal = refusal
    }
}

/// Where a critique is, for its card.
public enum CritiqueProgress: Sendable, Equatable {
    /// Call `number` is about to be made, of at most `ofAtMost`.
    case call(number: Int, ofAtMost: Int)
}

/// Runs one critique. The app passes the real one (`AtelierStudioModels`' `StudioCritic`); tests and screenshots pass
/// a stand-in.
public protocol CritiqueCalling: Sendable {
    /// Never throws; a canceled task returns promptly with nothing chosen, having ended every process it started.
    func critique(_ call: CritiqueCall, progress: @escaping @Sendable (CritiqueProgress) -> Void) async
        -> CritiqueSummary
}
