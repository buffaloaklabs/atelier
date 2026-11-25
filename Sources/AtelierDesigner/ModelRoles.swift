/// Which model plays each designer role, by registry name (spec section 8).
public struct ModelRoles: Codable, Sendable, Equatable {
    public var planner: String
    public var critic: String
    public var editParser: String

    public init(planner: String, critic: String, editParser: String) {
        self.planner = planner
        self.critic = critic
        self.editParser = editParser
    }

    /// The owner's choice of 2026-11-25 (decisions-log entry 193): Fable 5.2 plans, on direct placement with repair,
    /// since it passed every direct case (`docs/evals/2026-11-24-latest-models-direct.md`); Opus 5.5 critiques, so it
    /// can judge the planner's layouts without labeling its own; Private Cloud Compute parses edits.
    public static let provisional = ModelRoles(
        planner: "claude-code:claude-fable-5-2", critic: "claude-code:claude-opus-5-5", editParser: "pcc")
}
