import AtelierCore
import Foundation

/// One way to do what the owner asked, ready to show beside the layout and to keep (decision 1206): the operations
/// Keep applies through `EditSession` as one step, the layout they make from `baseLayout` through `EditApplier` and the
/// validator, and its full rule report with the change from the layout's own. Nothing is applied until the owner keeps
/// it.
public struct EditProposal: Sendable, Identifiable, Equatable {
    public enum Action: Sendable, Equatable {
        /// Operations `EditApplier` applies, in order, as one step.
        case apply([EditOperation])
        /// An index product: Keep starts its import with the item remembered (decision 873); nothing is applied.
        case importSuggestion(productID: String, target: SuggestionTarget)
    }

    public var id: UUID
    /// What the proposal does in words: "Move sofa-1 6″ toward wall-2".
    public var title: String
    /// The Edit menu's name for the step Keep makes: "Move sofa-1", "Swap sofa-1".
    public var stepName: String
    /// Core's words about it: "Stopped at wall-2, 1′ 0″ short of what was asked.", a refused edit, a dropped request.
    public var notes: [String]
    /// The layout the proposal was made from; Keep writes nothing when the session's layout is no longer this one.
    public var baseLayout: Layout
    public var layout: Layout
    /// `layout`'s full report under its profile.
    public var report: RuleReport
    /// From the base layout's report to `report`.
    public var delta: ReportDelta
    public var action: Action
    /// The edit asked for, in the contract's terms, for the step's `EditRequestRecord`.
    public var requested: EditOperation
    /// For an import, the index product as it was matched, at the size chosen, so the import records that entry
    /// (decision 1142); `nil` otherwise.
    public var suggestion: SuggestionCandidate?
    /// The distance its moves asked, in meters, before any wall stopped one, which "do the same" repeats (decision
    /// 1213); `nil` when it moves nothing by a distance, or by several.
    public var moveDistance: Double?
    /// The one change of size its resizes asked, which "do the same" repeats too; `nil` with none, or several.
    public var resize: ResizeRequest?

    public var isValid: Bool { report.isValid }

    /// The item it adds that is no real piece yet, only a kind at a usual size, for which products can be looked for
    /// (decision 1890); `nil` when it adds none, several, or a piece of the house's.
    public var plainAddedItemID: String? {
        guard case .apply(let operations) = action else { return nil }
        let added = operations.compactMap { operation in
            if case .place(let item) = operation, baseLayout.item(item.id) == nil { item } else { nil }
        }
        return added.count == 1 && added[0].pieceID == nil ? added[0].id : nil
    }

    public init(
        id: UUID = UUID(), title: String, stepName: String, notes: [String], baseLayout: Layout, layout: Layout,
        report: RuleReport, delta: ReportDelta, action: Action, requested: EditOperation,
        suggestion: SuggestionCandidate? = nil, moveDistance: Double? = nil, resize: ResizeRequest? = nil
    ) {
        self.id = id
        self.title = title
        self.stepName = stepName
        self.notes = notes
        self.baseLayout = baseLayout
        self.layout = layout
        self.report = report
        self.delta = delta
        self.action = action
        self.requested = requested
        self.suggestion = suggestion
        self.moveDistance = moveDistance
        self.resize = resize
    }
}

/// What a request resolves to: proposals to choose among, a question back to the owner, or a refusal in words.
public enum EditResolution: Sendable, Equatable {
    case proposals([EditProposal])
    case question(String)
    case refusal(String)
}

/// Everything the resolver reads, gathered by the caller on the main actor and handed over whole.
public struct EditResolverContext: Sendable {
    public var room: PreparedRoom
    /// The session's layout, validated, and its full report under `profile`.
    public var layout: Layout
    public var report: RuleReport
    public var roomSlug: String
    public var variant: String
    /// The profile the layout names, when the playbook holds it.
    public var profile: DesignProfile?
    /// Every loaded profile.
    public var profiles: [DesignProfile]
    /// The house's catalog.
    public var pieces: [Piece]
    /// The pieces a swap's products are ranked toward (decision 2121); nil for `pieces`.
    public var tastePieces: [Piece]?
    /// The suggestion index, for a swap; `nil` when it is not loaded.
    public var suggestions: SuggestionSnapshot?
    /// Whether there is an index that could not be read, which a swap then says.
    public var suggestionsUnreadable = false
    /// The seed another arrangement is searched with.
    public var alternativeSeed: UInt64
    public var solverOptions: SolverOptions
    public var now: Date
    /// The owner's request, for whether it names a piece the model chose (decision 1890); `nil` when not known.
    public var words: String?

    public init(
        room: PreparedRoom, layout: Layout, report: RuleReport, roomSlug: String, variant: String,
        profile: DesignProfile?, profiles: [DesignProfile], pieces: [Piece], suggestions: SuggestionSnapshot? = nil,
        alternativeSeed: UInt64 = 1, solverOptions: SolverOptions = SolverOptions(count: 6), now: Date,
        words: String? = nil
    ) {
        self.room = room
        self.layout = layout
        self.report = report
        self.roomSlug = roomSlug
        self.variant = variant
        self.profile = profile
        self.profiles = profiles
        self.pieces = pieces
        self.suggestions = suggestions
        self.alternativeSeed = alternativeSeed
        self.solverOptions = solverOptions
        self.now = now
        self.words = words
    }
}
