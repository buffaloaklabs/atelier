import Foundation

/// How much of the rule catalog to run, and how much of each finding to build.
///
/// - `full`: every rule, with messages and overlays. What `atelier check` and the plans use.
/// - `hardOnly`: the hard rules alone, with messages and overlays. The report's `softScore` is 0 and its `summaries`
///   hold the hard rules only.
/// - `firstHardFailure`: the hard rules in catalog order, stopping at the first failing finding, which is the report's
///   last. The findings of the rules before it are kept; `softScore` is 0 and `summaries` hold the rules run. For
///   pruning a candidate that only has to be rejected.
/// - `scores`: every rule, with the same statuses, scores and measurements as `full`, but no messages and no overlays,
///   and no routes drawn for them. For ranking candidates.
public enum EvaluationMode: String, Sendable, CaseIterable, Codable {
    case full
    case hardOnly
    case firstHardFailure
    case scores

    /// Whether the soft rules run.
    public var runsSoftRules: Bool {
        self == .full || self == .scores
    }

    /// Whether findings carry messages and overlays.
    public var buildsDetail: Bool {
        self != .scores
    }
}
