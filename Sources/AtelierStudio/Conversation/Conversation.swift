import AtelierCore
import Foundation

/// One request of the owner's and what was answered.
public struct ConversationTurn: Sendable, Identifiable, Equatable {
    public enum Answer: Sendable, Equatable {
        case proposals([EditProposal])
        case question(String)
        case refusal(String)
        /// The request was not read, or was canceled (`ConversationText.canceled`), in words.
        case failed(String)
    }

    public var id: UUID
    /// The owner's words, whitespace folded.
    public var words: String
    public var answer: Answer
    /// The model that read the request; `nil` when none did.
    public var modelName: String?
    /// Whether the turn offers Settings, where a model can be chosen (decision 1214).
    public var offersModelChoice: Bool

    public init(
        id: UUID = UUID(), words: String, answer: Answer, modelName: String?, offersModelChoice: Bool = false
    ) {
        self.id = id
        self.words = words
        self.answer = answer
        self.modelName = modelName
        self.offersModelChoice = offersModelChoice
    }

    /// The answer as one line, for a later prompt's earlier turns. A name in it may come from a product's page, so each
    /// is cleaned as decision 1071 cleans a name: a product's by itself, so a long one cannot crowd out the rest, and
    /// then the whole title, question or refusal (decision 1204).
    public var summary: String {
        let text =
            switch answer {
            case .proposals(let proposals): "Proposed: \(proposals.map(Self.cleanTitle).joined(separator: "; "))."
            case .question(let words), .refusal(let words):
                QuotedName.clean(words, maximumLength: EditRequestRecord.maximumWords)
            case .failed(let words): "Not answered: \(words)"
            }
        return EditRequestRecord.cleaned(text)
    }

    private static func cleanTitle(_ proposal: EditProposal) -> String {
        var title = proposal.title
        if let name = proposal.suggestion?.product.name {
            title = title.replacingOccurrences(of: name, with: QuotedName.clean(name))
        }
        return QuotedName.clean(title, maximumLength: 200)
    }
}

/// What a follow-up needs of the turns before it (decision 1213): `EditRequestHistory`, which this module cannot see.
public struct FollowUp: Sendable, Equatable {
    /// The words of the requests the questions at the end of the conversation were asked about, oldest first.
    public var askedWords: [String]
    /// The distance the last proposal's moves asked, in meters, kept or not; `nil` when it holds no one distance.
    public var lastMoveDistance: Double?
    /// The one change of size the last proposal's resizes asked; `nil` when it holds none, or several.
    public var lastResize: ResizeRequest?

    public init(askedWords: [String] = [], lastMoveDistance: Double? = nil, lastResize: ResizeRequest? = nil) {
        self.askedWords = askedWords
        self.lastMoveDistance = lastMoveDistance
        self.lastResize = lastResize
    }
}

extension [ConversationTurn] {
    /// Read from the end: the questions still being answered, then the turn before them, whose move "do the same"
    /// repeats. A refusal or a proposal that moved nothing there leaves no distance, never an older one.
    public var followUp: FollowUp {
        var followUp = FollowUp()
        for turn in reversed() {
            switch turn.answer {
            case .question:
                followUp.askedWords.insert(turn.words, at: 0)
            case .proposals(let proposals):
                followUp.lastMoveDistance = proposals.first?.moveDistance
                followUp.lastResize = proposals.first?.resize
                return followUp
            case .refusal, .failed:
                return followUp
            }
        }
        return followUp
    }
}

/// The designer conversation's transcript (decision 1213): it lasts for the launch and is never written to the house. It
/// takes one request at a time and keeps the seed of each scope another arrangement was asked of.
public struct Conversation: Sendable {
    /// The most characters of a request, whitespace folded.
    public static let maximumWords = EditRequestRecord.maximumWords
    /// The most earlier turns a request sends: `EditParserPrompt.maximumTurns`, which this module cannot see; a test
    /// holds the two equal.
    public static let maximumRecentTurns = 6

    public private(set) var turns: [ConversationTurn] = []
    /// Whether a request is being answered.
    public private(set) var isBusy = false
    private var seeds: [AlternativeScope: UInt64] = [:]

    public init() {}

    /// Starts a request; `false`, changing nothing, while another is being answered.
    public mutating func begin() -> Bool {
        guard !isBusy else { return false }
        isBusy = true
        return true
    }

    /// Ends the request `begin` started with its turn.
    public mutating func finish(_ turn: ConversationTurn) {
        turns.append(turn)
        isBusy = false
    }

    /// The seed for the next search of `scope`: 1, then one more each time, so asking again searches anew.
    public mutating func seed(for scope: AlternativeScope) -> UInt64 {
        let next = seeds[scope, default: 0] + 1
        seeds[scope] = next
        return next
    }

    /// The last `maximumRecentTurns` turns that were answered and that `isWanted` takes, oldest first: a failed or
    /// canceled one tells a model nothing about the layout.
    public func recentTurns(where isWanted: (ConversationTurn) -> Bool = { _ in true }) -> [ConversationTurn] {
        let answered = turns.filter { turn in
            if case .failed = turn.answer { false } else { isWanted(turn) }
        }
        return Array(answered.suffix(Self.maximumRecentTurns))
    }

    /// `words` with each run of whitespace one space, trimmed: what is counted, sent and shown.
    static func folded(_ words: String) -> String {
        words.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    /// Why `words` makes no call: it is empty, or over `maximumWords` characters. `nil` when it may be sent.
    public static func refusalBeforeCall(_ words: String) -> String? {
        let count = folded(words).count
        if count == 0 { return ConversationText.emptyRequest }
        if count > maximumWords { return ConversationText.requestTooLong(count, most: maximumWords) }
        return nil
    }
}
