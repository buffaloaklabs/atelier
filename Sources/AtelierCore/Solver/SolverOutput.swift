import Foundation

/// What the solver returns: up to `SolverOptions.count` valid layouts, best first, and what it could not do.
public struct SolverOutput: Codable, Sendable, Equatable {
    public var layouts: [ScoredLayout]
    /// Items the solver could not place, with why.
    public var unplaced: [UnplacedItem]
    /// Relations whose sense no returned layout meets, by their index in the intent.
    public var failedRelationships: [FailedRelationship]
    /// Why no layout in this room can be valid whatever it holds, such as a room with no door or passage
    /// (decisions-log entries 38 and 50); `nil` otherwise.
    public var roomProblem: String?
    /// Why the intent cannot be solved as written: each problem `DesignIntent.validated(in:keptItems:)` reports, with
    /// its JSON Pointer path. Empty for an intent that validates.
    public var intentProblems: [String]
    /// How many evaluations of the whole rule catalog (`.scores` or `.full`) the solver made, a repair counting as the
    /// evaluations it made, and both searches' when the search ran again (`SolverOptions.retryBudgetFactor`).
    public var evaluations: Int
    public var seed: UInt64
    /// What a person should know about the result, such as fewer layouts than asked for because the rest were alike,
    /// or a spent evaluation budget.
    public var notes: [String]
    /// Complete layouts the beam search built that the evaluation budget left no evaluation for, dropped unjudged.
    public var unjudgedCompleteLayouts: Int

    public init(
        layouts: [ScoredLayout],
        unplaced: [UnplacedItem],
        failedRelationships: [FailedRelationship],
        roomProblem: String?,
        intentProblems: [String] = [],
        evaluations: Int,
        seed: UInt64,
        notes: [String] = [],
        unjudgedCompleteLayouts: Int = 0
    ) {
        self.layouts = layouts
        self.unplaced = unplaced
        self.failedRelationships = failedRelationships
        self.roomProblem = roomProblem
        self.intentProblems = intentProblems
        self.evaluations = evaluations
        self.seed = seed
        self.notes = notes
        self.unjudgedCompleteLayouts = unjudgedCompleteLayouts
    }
}

/// One returned layout with its full rule report and what the solver did to reach it.
public struct ScoredLayout: Codable, Sendable, Equatable {
    public var layout: Layout
    public var report: RuleReport
    public var repairLog: [RepairEntry]
    /// Optional items of the intent left out so the rest would fit.
    public var droppedItemIDs: [String]
    /// How many of the intent's relation preferences the layout meets, of `preferencesTotal`.
    public var preferencesMet: Int
    public var preferencesTotal: Int
    /// Items the end-of-solve wiggle stepped (at most 0.05 m) off a reading of the objective that jumps under a 1 mm
    /// move or a 0.1° turn.
    public var steppedItemIDs: [String]
    /// Items that still move the objective (the soft score, less the profile's term under a profile) by more than 0.02
    /// under that wiggle; a layout with any ranks after every layout with none.
    public var unsteadyItemIDs: [String]
    /// The layout's fit to the solve's profile; `nil` with no profile, and then left out of the JSON.
    public var fit: ProfileFit?
    /// What the search maximized: the soft score less `RuleConstants.profileTermWeight` × the fit's graded miss
    /// (`ProfileFit.searchMiss`); `nil` with no profile, when it is the soft score, and then left out of the JSON.
    public var objective: Double?

    public init(
        layout: Layout,
        report: RuleReport,
        repairLog: [RepairEntry],
        droppedItemIDs: [String],
        preferencesMet: Int,
        preferencesTotal: Int,
        steppedItemIDs: [String] = [],
        unsteadyItemIDs: [String] = [],
        fit: ProfileFit? = nil,
        objective: Double? = nil
    ) {
        self.layout = layout
        self.report = report
        self.repairLog = repairLog
        self.droppedItemIDs = droppedItemIDs
        self.preferencesMet = preferencesMet
        self.preferencesTotal = preferencesTotal
        self.steppedItemIDs = steppedItemIDs
        self.unsteadyItemIDs = unsteadyItemIDs
        self.fit = fit
        self.objective = objective
    }
}

/// An item the solver could not place.
public struct UnplacedItem: Codable, Sendable, Equatable {
    public var itemID: String
    /// Why, for a person, in feet and inches.
    public var reason: String
    /// The largest size of the item's kind that would fit, when one would.
    public var largestFit: ItemSize?

    public init(itemID: String, reason: String, largestFit: ItemSize? = nil) {
        self.itemID = itemID
        self.reason = reason
        self.largestFit = largestFit
    }
}

/// A relation whose sense could not be met.
public struct FailedRelationship: Codable, Sendable, Equatable {
    /// The relation's index in the intent's `relationships`.
    public var index: Int
    /// Why, for a person, in feet and inches.
    public var reason: String

    public init(index: Int, reason: String) {
        self.index = index
        self.reason = reason
    }
}
