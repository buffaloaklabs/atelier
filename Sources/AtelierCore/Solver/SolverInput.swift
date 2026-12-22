import Foundation

/// Everything the solver reads. The output depends on nothing else: `createdAt` and `model` are stamped on every
/// returned layout's `LayoutProvenance(path: .intent, model:, createdAt:, profileID:)`, and `seed` drives every random
/// choice.
public struct SolverInput: Sendable {
    public var room: PreparedRoom
    public var intent: DesignIntent
    /// The items the user keeps: placed, locked, never moved or resized.
    public var keptItems: [PlacedItem]
    public var seed: UInt64
    public var createdAt: Date
    /// The model that wrote the intent; `nil` for a hand-written one.
    public var model: String?
    public var options: SolverOptions
    /// The design profile the search works within, or `nil` for none. Every evaluation the search makes passes it, so
    /// its deferrals apply throughout, and its fit enters what the search maximizes as a bounded term
    /// (`LayoutSolver`); with `nil` the search is the one it was before profiles existed, byte for byte.
    public var profile: DesignProfile?
    /// The findings the layout being rearranged ignores, which every layout the search makes carries, so a kept item's
    /// ignored failure is judged as it is in that layout (decision 1409). `nil`, as in every design solve, ignores
    /// nothing, and the search is byte for byte the one it was before findings could be ignored.
    public var ignoredFindings: [IgnoredFinding]?

    public init(
        room: PreparedRoom,
        intent: DesignIntent,
        keptItems: [PlacedItem],
        seed: UInt64,
        createdAt: Date,
        model: String? = nil,
        options: SolverOptions = SolverOptions(),
        profile: DesignProfile? = nil,
        ignoredFindings: [IgnoredFinding]? = nil
    ) {
        self.room = room
        self.intent = intent
        self.keptItems = keptItems
        self.seed = seed
        self.createdAt = createdAt
        self.model = model
        self.options = options
        self.profile = profile
        self.ignoredFindings = ignoredFindings
    }
}
