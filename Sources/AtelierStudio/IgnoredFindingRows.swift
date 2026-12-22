import AtelierCore
import Foundation

/// One of a layout's ignored findings as the Ignored group lists it (decision 1412).
public struct IgnoredFindingRow: Sendable, Equatable, Identifiable {
    public enum State: Sendable, Equatable {
        /// The finding is there, no worse than when it was ignored.
        case ignored
        /// The finding came back because it got worse; the text says how, as a clause (`RuleIgnore.reason`).
        case worse(String)
        /// The ignore matches no finding now. It stays with the layout and holds again if the finding returns.
        case dormant
    }

    public var id: FindingIdentity { ignore.identity }
    public var ignore: IgnoredFinding
    /// The finding as the report has it; `nil` when dormant, since there is nothing to ignore right now.
    public var finding: RuleFinding?
    public var state: State

    public init(ignore: IgnoredFinding, finding: RuleFinding?, state: State) {
        self.ignore = ignore
        self.finding = finding
        self.state = state
    }
}

public enum IgnoredFindingRows {
    /// One row per ignore the layout holds: those that match a finding first, in report order, then the dormant ones in
    /// the layout's order. A `worse` one is listed here and also stands wherever its own status puts it, among the
    /// failures when it fails.
    ///
    /// `report` is `layout`'s own, evaluated with its ignores read; an ignore with no record in `RuleReport.ignores` is
    /// dormant.
    public static func rows(layout: Layout, report: RuleReport) -> [IgnoredFindingRow] {
        guard let ignores = layout.ignoredFindings, !ignores.isEmpty else { return [] }
        let records = report.ignores ?? []
        let matched = records.compactMap { record -> IgnoredFindingRow? in
            guard let ignore = ignores.first(where: { $0.identity == record.identity }) else { return nil }
            let state: IgnoredFindingRow.State =
                switch record.outcome {
                case .ignored: .ignored
                case .worse: .worse(record.reason ?? "it got worse")
                }
            return IgnoredFindingRow(ignore: ignore, finding: report.finding(record.identity), state: state)
        }
        let live = Set(records.map(\.identity))
        let dormant = ignores.filter { !live.contains($0.identity) }
            .map { IgnoredFindingRow(ignore: $0, finding: nil, state: .dormant) }
        return matched + dormant
    }
}
