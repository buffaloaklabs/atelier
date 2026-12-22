import AtelierCore
import Foundation

/// What reading one request takes: the room and layout it is about, what it may name, the conversation so far and the
/// owner's words.
public struct EditParseRequest: Sendable {
    public var room: PreparedRoom
    public var layout: Layout
    public var selectedItemID: String?
    /// Every loaded profile, for a restyle.
    public var profiles: [DesignProfile]
    /// The house's catalog.
    public var housePieces: [Piece]
    /// The earlier turns to send, oldest first (`Conversation.recentTurns()`).
    public var turns: [ConversationTurn]
    public var words: String

    public init(
        room: PreparedRoom, layout: Layout, selectedItemID: String?, profiles: [DesignProfile], housePieces: [Piece],
        turns: [ConversationTurn], words: String
    ) {
        self.room = room
        self.layout = layout
        self.selectedItemID = selectedItemID
        self.profiles = profiles
        self.housePieces = housePieces
        self.turns = turns
        self.words = words
    }
}

/// One model asked, and what came of it in words: "read the request", "declined to answer".
public struct EditParseAttempt: Sendable, Equatable {
    public var modelName: String
    public var outcome: String

    public init(modelName: String, outcome: String) {
        self.modelName = modelName
        self.outcome = outcome
    }
}

/// A request read by the first model of the chain that could, else the first question that says what could not be read,
/// or why there is neither.
public struct EditParseResult: Sendable, Equatable {
    public var parsed: ParsedRequest?
    /// The model whose answer `parsed` is.
    public var modelName: String?
    /// Every model asked, in order.
    public var attempts: [EditParseAttempt]
    /// Why nothing was read, a sentence for the owner; `nil` when `parsed` is set.
    public var failure: String?
    /// Whether choosing a model in Settings may read what this could not: none was chosen, and `parsed` is only Core's
    /// fallback question or nothing (decision 1214).
    public var offersModelChoice: Bool

    public init(
        parsed: ParsedRequest?, modelName: String?, attempts: [EditParseAttempt], failure: String?,
        offersModelChoice: Bool = false
    ) {
        self.parsed = parsed
        self.modelName = modelName
        self.attempts = attempts
        self.failure = failure
        self.offersModelChoice = offersModelChoice
    }
}

/// The seam to the models that read a request (decision 1212), which `AtelierStudioModels` fills, so the studio links no
/// model.
public protocol EditParsing: Sendable {
    /// The models `parse` asks, in order, with the owner's choice; empty when none is usable.
    func chain(chosen: String?) -> [String]
    /// The models the owner may choose in Settings.
    var choices: [String] { get }
    /// Asks each model of the chain until one reads the request. Never throws. Canceling the task ends the call in
    /// flight and asks no other model.
    func parse(_ request: EditParseRequest, chosen: String?) async -> EditParseResult
}

/// A made-up parser replayed from a script, for screenshots and tests: no model call and no ledger entry. It answers the
/// first entry whose words are the request's, trimmed and with case folded, else a question saying there is none.
public struct ScriptedEditParser: EditParsing {
    /// The question for a request the script does not hold.
    public static let noAnswer = "(No scripted answer.)"

    private let script: ConversationScript

    public init(script: ConversationScript) {
        self.script = script
    }

    public var choices: [String] { [ScriptedDesignService.modelName] }

    public func chain(chosen: String?) -> [String] { choices }

    public func parse(_ request: EditParseRequest, chosen: String?) async -> EditParseResult {
        let words = Self.folded(request.words)
        let entry = script.entries.first { Self.folded($0.words) == words }
        let name = ScriptedDesignService.modelName
        return EditParseResult(
            parsed: entry?.parsed ?? .question(Self.noAnswer), modelName: name,
            attempts: [EditParseAttempt(modelName: name, outcome: "read the request")], failure: nil)
    }

    private static func folded(_ words: String) -> String {
        words.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }
}
