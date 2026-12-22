import AtelierStudio

/// The models a command asks after its first one, shared by `atelier suggestions index`'s judges (decision 1180) and
/// `atelier edit` (decision 1215).
enum ModelFallbacks {
    /// The other vendor's model a default chain ends with: Claude through its subscription (decision 1391).
    static let otherVendor = "claude-code:claude-sonnet-5-6"

    /// The models asked after `first`, in order: those `named`, else `otherVendor`. A stand-in's default chain is
    /// empty, so a stand-in run reaches no real model. A model is listed once, and `first` never.
    static func chain(after first: String, named: [String]) -> [String] {
        let wanted = !named.isEmpty ? named : first == SuggestionJudgmentLine.standInModel ? [] : [otherVendor]
        var chain: [String] = []
        for name in wanted where name != first && !chain.contains(name) { chain.append(name) }
        return chain
    }
}
