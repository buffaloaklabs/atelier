import AtelierCore
import Foundation

/// What the style judge is shown of one product: its own text and photo, nothing of the owner's (the suggestions
/// design, 5.3).
public struct ProductJudgingRequest: Sendable, Equatable {
    public var productID: String
    public var name: String
    public var maker: String
    /// The description; the judge cuts it to its own length.
    public var text: String
    /// The downloaded photo, when there is one.
    public var photoFile: URL?

    public init(productID: String, name: String, maker: String, text: String, photoFile: URL?) {
        self.productID = productID
        self.name = name
        self.maker = maker
        self.text = text
        self.photoFile = photoFile
    }
}

/// One call's result: the judgment, or why there is none.
public struct ProductJudgingOutcome: Sendable, Equatable {
    public var judgment: StyleJudgment?
    public var errorKind: JudgeErrorKind?
    /// The failure's message, for the pass log (decision 1110).
    public var errorMessage: String?
    public var latencySeconds: Double
    /// Whether the model declined to answer, a refusal or a guardrail violation: the pass asks the next judge in its
    /// chain about this product alone (decision 1180).
    public var refused: Bool

    public init(
        judgment: StyleJudgment?, errorKind: JudgeErrorKind?, latencySeconds: Double = 0, errorMessage: String? = nil,
        refused: Bool = false
    ) {
        self.judgment = judgment
        self.errorKind = errorKind
        self.errorMessage = errorMessage
        self.latencySeconds = latencySeconds
        self.refused = refused
    }
}

/// The style judge behind a seam (decision 869): `StyleJudge` over `pcc` in the signed CLI, `StandInProductJudge` in
/// tests and screenshots. A pass may hold more, the fallbacks, asked once the judges before them reach their usage
/// limit, or about one product they refused (decision 1180); every judge of a pass judges under the same prompt hash. The studio never judges a suggestion; it judges the owner's pieces through
/// `PieceStyleJudging` (decision 1063).
public protocol ProductJudging: Sendable {
    var modelName: String { get }
    var promptVersion: Int { get }
    /// The prompt's hash over its version, text and the profiles' IDs and versions: a judgment under another hash is
    /// judged again.
    var promptHash: String { get }
    /// Each profile's `version`, by ID, recorded with every judgment.
    var profileVersions: [String: Int] { get }
    func judge(_ request: ProductJudgingRequest) async -> ProductJudgingOutcome
}

/// The kind proposer's answer for a product the category table does not map.
public struct KindProposalOutcome: Sendable, Equatable {
    /// A kind or `notFurniture`, never `unmapped`; nil when the call failed.
    public var reading: SuggestionKindReading?
    public var errorKind: JudgeErrorKind?
    /// The failure's message, for the pass log (decision 1110).
    public var errorMessage: String?
    public var latencySeconds: Double
    /// Whether the model declined to answer, a refusal or a guardrail violation, as opposed to an answer that did not
    /// validate or a transport, throttle or setup failure: only a refusal sends the product on to the next kind model
    /// and then the keyword table (decisions 1120 and 1121).
    public var refused: Bool

    public init(
        reading: SuggestionKindReading?, errorKind: JudgeErrorKind?, latencySeconds: Double = 0,
        errorMessage: String? = nil, refused: Bool = false
    ) {
        self.reading = reading
        self.errorKind = errorKind
        self.errorMessage = errorMessage
        self.latencySeconds = latencySeconds
        self.refused = refused
    }
}

/// The kind proposer behind a seam (decision 869): `KindProposer` over the on-device model in the CLI, a stand-in in
/// tests. It picks a kind from `FurnitureKind`'s cases or "not furniture", never a number. A pass may hold more,
/// the fallbacks, asked in turn about a product the ones before refused (decision 1120).
public protocol KindProposing: Sendable {
    var modelName: String { get }
    func propose(name: String, category: String?, text: String) async -> KindProposalOutcome
}

/// A made-up judge for tests and screenshots: `answer` gives each product's outcome.
public struct StandInProductJudge: ProductJudging {
    public var modelName: String
    public var promptVersion: Int
    public var promptHash: String
    public var profileVersions: [String: Int]
    private let answer: @Sendable (ProductJudgingRequest) async -> ProductJudgingOutcome

    public init(
        modelName: String = "stand-in", promptVersion: Int = 2, promptHash: String = "stand-in-hash",
        profileVersions: [String: Int] = [:],
        answer: @escaping @Sendable (ProductJudgingRequest) async -> ProductJudgingOutcome
    ) {
        self.modelName = modelName
        self.promptVersion = promptVersion
        self.promptHash = promptHash
        self.profileVersions = profileVersions
        self.answer = answer
    }

    public func judge(_ request: ProductJudgingRequest) async -> ProductJudgingOutcome {
        await answer(request)
    }
}

/// A made-up kind proposer for tests.
public struct StandInKindProposer: KindProposing {
    public var modelName: String
    private let answer: @Sendable (String, String?) async -> KindProposalOutcome

    public init(
        modelName: String = "stand-in-kinds",
        answer: @escaping @Sendable (_ name: String, _ category: String?) async -> KindProposalOutcome
    ) {
        self.modelName = modelName
        self.answer = answer
    }

    public func propose(name: String, category: String?, text: String) async -> KindProposalOutcome {
        await answer(name, category)
    }
}
