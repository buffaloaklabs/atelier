import AtelierCore
import Foundation

/// How a designer call places items: the solver places a design intent the model states (the default), or the model
/// places every item itself.
public enum DesignPath: String, Codable, Sendable, CaseIterable {
    case intent
    case direct
}

/// One designer call: one style's layout for a brief in a room.
public struct DesignCall: Sendable {
    /// The room, validated.
    public var room: Room
    /// The brief; its `profileID` is this call's style.
    public var brief: DesignBrief
    public var modelName: String
    public var path: DesignPath
    /// Whether the plan's image goes to a model that can see it.
    public var attachPlanImage: Bool
    /// Whether to ask the model to propose window coverings.
    public var includeCoverings: Bool
    /// The design playbook whose selection and profile go into the prompt.
    public var playbook: Playbook?
    /// By kept item ID, its piece's style in words, which the prompt lists (decision 1065).
    public var keptPieces: [String: KeptPieceStyle]
    /// The room's appearance in words, which the call's prompt carries; `nil` leaves it out (decision 1271) unless
    /// `suggestFinishes` is on (decision 1268).
    public var appearance: AppearanceNotes?
    /// Whether to ask the model to propose wall and floor finishes.
    public var suggestFinishes: Bool

    public init(
        room: Room, brief: DesignBrief, modelName: String, path: DesignPath, attachPlanImage: Bool,
        playbook: Playbook?, includeCoverings: Bool = false, keptPieces: [String: KeptPieceStyle] = [:],
        appearance: AppearanceNotes? = nil, suggestFinishes: Bool = false
    ) {
        self.keptPieces = keptPieces
        self.appearance = appearance
        self.suggestFinishes = suggestFinishes
        self.room = room
        self.brief = brief
        self.modelName = modelName
        self.path = path
        self.attachPlanImage = attachPlanImage
        self.playbook = playbook
        self.includeCoverings = includeCoverings
    }
}

/// Where a call is, for its card.
public enum DesignStage: Sendable, Equatable {
    case waitingForModel
    case solving
}

/// Why a call gave no layout.
public struct DesignFailure: Codable, Sendable, Equatable {
    /// `answer`, `timeout`, `setup`, `transport` and `limit` as the generators classify a call's failure
    /// (`GenerationRecord.Failure.Kind`), or `canceled` when the run was stopped.
    public enum Kind: String, Codable, Sendable {
        case answer
        case timeout
        case setup
        case transport
        case limit
        case canceled
    }

    public var kind: Kind
    public var message: String

    public init(kind: Kind, message: String) {
        self.kind = kind
        self.message = message
    }

    /// What went wrong in a few words, for a card with room for no more; `message` has the reason.
    public var summary: String {
        switch kind {
        case .answer: "unusable answer"
        case .timeout: "took too long"
        case .setup: isSignedOut ? "signed out" : "could not start"
        case .transport: "call cut off"
        case .limit: "usage limit"
        case .canceled: "stopped"
        }
    }

    /// Whether the model's program said no account is signed in, or that its sign-in ran out, in the words the `claude`,
    /// `codex` and `agy` programs use (decision 1827).
    public var isSignedOut: Bool {
        guard kind == .setup else { return false }
        let text = message.lowercased()
        return [
            "not logged in", "please run /login", "authentication_error", "401 unauthorized",
            "oauth token has expired", "not signed in",
        ].contains(where: text.contains)
    }

    /// What to do about the failure, when the person can do something; `nil` otherwise.
    public var remedy: String? {
        isSignedOut
            ? "Sign in to the model's program in Terminal, then start the run again; Settings > Accounts shows Claude's."
            : nil
    }

    /// The failure of a call the run's stop ended.
    public static let stopped = DesignFailure(kind: .canceled, message: "Stopped.")
}

/// What a person may want to know of one call, every field Core's or the call's own: no number a model gave.
public struct DesignCallRecord: Codable, Sendable, Equatable {
    public var model: String
    public var startedAt: Date
    public var latencySeconds: Double
    public var inputTokens: Int
    public var outputTokens: Int
    /// The solve's time, on the intent path.
    public var solverSeconds: Double?
    /// The conversion's and the solver's notes, as `ValidationIssue.description` gives them.
    public var issues: [String]
    /// The IDs of proposed items the conversion left out.
    public var droppedItemIDs: [String]
    /// The IDs of the intent's items the solver left out.
    public var solverDroppedItemIDs: [String]?
    /// The model's answer as it came, for the record only; never shown.
    public var rawAnswer: String

    public init(
        model: String, startedAt: Date, latencySeconds: Double, inputTokens: Int = 0, outputTokens: Int = 0,
        solverSeconds: Double? = nil, issues: [String] = [], droppedItemIDs: [String] = [],
        solverDroppedItemIDs: [String]? = nil, rawAnswer: String = ""
    ) {
        self.model = model
        self.startedAt = startedAt
        self.latencySeconds = latencySeconds
        self.inputTokens = inputTokens
        self.outputTokens = outputTokens
        self.solverSeconds = solverSeconds
        self.issues = issues
        self.droppedItemIDs = droppedItemIDs
        self.solverDroppedItemIDs = solverDroppedItemIDs
        self.rawAnswer = rawAnswer
    }
}

/// One call's result.
public struct DesignCallResult: Sendable {
    /// The layout as the model or the solver made it, validated in the room; `nil` with `failure` or `refusal`.
    public var layout: Layout?
    public var failure: DesignFailure?
    /// Why no call was made: the launch's count, or the ledger cannot be used.
    public var refusal: String?
    /// Whether the call reached the model, or may have.
    public var counted: Bool
    public var record: DesignCallRecord?

    public init(
        layout: Layout? = nil, failure: DesignFailure? = nil, refusal: String? = nil, counted: Bool,
        record: DesignCallRecord? = nil
    ) {
        self.layout = layout
        self.failure = failure
        self.refusal = refusal
        self.counted = counted
        self.record = record
    }
}

/// Makes one designer call. The app passes the real one (`AtelierStudioModels`' `StudioDesigner`); tests and
/// screenshots pass a stand-in, so the studio's logic never links a model.
public protocol DesignCalling: Sendable {
    /// How many calls to `modelName` may run at once.
    func concurrency(forModel modelName: String) -> Int
    /// One call. Never throws. When the task is canceled it returns promptly with a `canceled` failure, having ended
    /// every process it started.
    func design(_ call: DesignCall, progress: @escaping @Sendable (DesignStage) -> Void) async -> DesignCallResult
}
