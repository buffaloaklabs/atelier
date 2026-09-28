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

    /// Placeholders from the bake-off, until the eval summary under `docs/evals/` replaces them: a frontier model
    /// plans and critiques, and Private Cloud Compute parses edits.
    public static let provisional = ModelRoles(
        planner: "claude-code:claude-opus-5-5", critic: "claude-code:claude-opus-5-5", editParser: "pcc")
}
