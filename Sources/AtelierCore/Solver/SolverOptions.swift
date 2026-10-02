import Foundation

/// How hard the solver searches and how many layouts it returns. A missing key decodes to its default.
public struct SolverOptions: Codable, Sendable, Equatable {
    /// How many layouts to return, at most.
    public var count: Int = 3
    /// How many partial layouts the beam search keeps at each step.
    public var beamWidth: Int = 24
    /// How many poses the proposer offers for each item.
    public var posesPerItem: Int = 40
    /// How many random moves each hill-climb draws before it widens to judging every move of every item; the widened
    /// search runs whatever this is, until a local optimum or the budget, so 0 does not turn refinement off.
    public var hillClimbSteps: Int = 200
    /// The most evaluations of the whole rule catalog the solver makes in one search, a repair counting as the
    /// evaluations it made (the repairs share what is left equally as their caps); when they are spent it stops and
    /// returns its best. A retry (`retryBudgetFactor`) is a second search with a budget of its own.
    public var evaluationBudget: Int = 4000
    /// When a search returns no valid layout, it runs once more with this many times `evaluationBudget` before it gives
    /// up, unless the search ended at an item no pose was proposed for while the beam had budget left; 1 or less turns
    /// the retry off. Source: interpretation (the controller's ruling of 2026-10-01 on the Task 12
    /// re-review's finding N2: four of the five failing re-solves stopped with 1,000 to 1,400 of 4,000 evaluations spent
    /// and solved at 16,000).
    public var retryBudgetFactor: Int = 4
    /// How different two returned layouts must be, in meters: the mean distance between their items' centers plus 1 m
    /// for each anchor against a different wall (`Diversity.difference`).
    public var minimumDifference: Double = 0.5
    /// How many evaluations run at once; 0 means the active processor count. The output never depends on it.
    public var workers: Int = 0

    public init(
        count: Int = 3, beamWidth: Int = 24, posesPerItem: Int = 40, hillClimbSteps: Int = 200,
        evaluationBudget: Int = 4000, minimumDifference: Double = 0.5, workers: Int = 0, retryBudgetFactor: Int = 4
    ) {
        self.count = count
        self.beamWidth = beamWidth
        self.posesPerItem = posesPerItem
        self.hillClimbSteps = hillClimbSteps
        self.evaluationBudget = evaluationBudget
        self.minimumDifference = minimumDifference
        self.workers = workers
        self.retryBudgetFactor = retryBudgetFactor
    }

    private enum CodingKeys: String, CodingKey {
        case count, beamWidth, posesPerItem, hillClimbSteps, evaluationBudget, minimumDifference, workers
        case retryBudgetFactor
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = SolverOptions()
        count = try container.decodeIfPresent(Int.self, forKey: .count) ?? defaults.count
        beamWidth = try container.decodeIfPresent(Int.self, forKey: .beamWidth) ?? defaults.beamWidth
        posesPerItem = try container.decodeIfPresent(Int.self, forKey: .posesPerItem) ?? defaults.posesPerItem
        hillClimbSteps = try container.decodeIfPresent(Int.self, forKey: .hillClimbSteps) ?? defaults.hillClimbSteps
        evaluationBudget =
            try container.decodeIfPresent(Int.self, forKey: .evaluationBudget) ?? defaults.evaluationBudget
        minimumDifference =
            try container.decodeIfPresent(Double.self, forKey: .minimumDifference) ?? defaults.minimumDifference
        workers = try container.decodeIfPresent(Int.self, forKey: .workers) ?? defaults.workers
        retryBudgetFactor =
            try container.decodeIfPresent(Int.self, forKey: .retryBudgetFactor) ?? defaults.retryBudgetFactor
    }
}
