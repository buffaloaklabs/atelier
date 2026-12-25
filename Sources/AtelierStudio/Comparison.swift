import AtelierCore
import Foundation

/// One layout of a room to compare, with the profile it is judged under.
public struct ComparisonInput: Sendable {
    public var variant: String
    public var layout: Layout
    public var profile: DesignProfile?

    public init(variant: String, layout: Layout, profile: DesignProfile?) {
        self.variant = variant
        self.layout = layout
        self.profile = profile
    }
}

/// Every rule against every layout of a room: one row per rule in catalog order, one column per layout in the order
/// given, each cell the rule's status, score and worst measured value on that layout (decision 263).
public struct ComparisonTable: Sendable, Equatable {
    public struct Column: Sendable, Equatable, Identifiable {
        /// The variant.
        public var id: String
        public var profileID: String?
        public var isValid: Bool
        public var softScore: Double
        /// `softScoreWithoutDeferrals ?? softScore`: one scale across profiles.
        public var plainScore: Double
        /// The layout's `.full` report under its profile.
        public var report: RuleReport
    }

    public struct Cell: Sendable, Equatable {
        /// The summary's.
        public var status: RuleFinding.Status
        /// The summary's.
        public var score: Double?
        /// The worst finding's telling measurement (the first outside its acceptable range, else the first), in feet
        /// and inches (meters), whole degrees, or two decimals; nil when not applicable.
        public var value: String?
        public var failureCount: Int
        /// The worst finding: a failing hard finding first, else the lowest-scored soft finding, else the first
        /// applicable one, passing over deferred and ignored findings while there is another; nil when not
        /// applicable.
        public var finding: RuleFinding?
        /// The rule's findings with status `ignored`.
        public var ignoredCount: Int

        public init(
            status: RuleFinding.Status, score: Double?, value: String?, failureCount: Int, finding: RuleFinding? = nil,
            ignoredCount: Int = 0
        ) {
            self.status = status
            self.score = score
            self.value = value
            self.failureCount = failureCount
            self.finding = finding
            self.ignoredCount = ignoredCount
        }
    }

    public struct Row: Sendable, Equatable, Identifiable {
        public var id: RuleID
        /// The rule's name for people (`DesignRule.name`).
        public var name: String
        public var severity: Severity
        /// One per column, in column order.
        public var cells: [Cell]
        /// Highest score minus lowest among the columns with a score; 1 when the status differs between columns.
        public var spread: Double
    }

    public var columns: [Column]
    /// In catalog order.
    public var rows: [Row]

    /// Hard rows first, then by `spread`, largest first; catalog order breaks ties.
    public func sortedByDifference() -> ComparisonTable {
        let order = Dictionary(
            RuleCatalog.standard.rules.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { first, _ in first })
        var sorted = self
        sorted.rows = rows.enumerated().sorted { left, right in
            let (a, b) = (left.element, right.element)
            let (aHard, bHard) = (a.severity == .hard, b.severity == .hard)
            if aHard != bHard { return aHard }
            if a.spread != b.spread { return a.spread > b.spread }
            return (order[a.id] ?? left.offset) < (order[b.id] ?? right.offset)
        }.map(\.element)
        return sorted
    }

    /// The table with `other`'s columns after its own, `other` holding the same rules; a column already here is left as
    /// it is.
    public func adding(_ other: ComparisonTable) -> ComparisonTable {
        let new = other.columns.indices.filter { index in
            !columns.contains { $0.id == other.columns[index].id }
        }
        var table = self
        table.columns += new.map { other.columns[$0] }
        for index in table.rows.indices {
            guard let row = other.rows.first(where: { $0.id == table.rows[index].id }) else { continue }
            table.rows[index].cells += new.map { row.cells[$0] }
            table.rows[index].spread = Comparison.spread(of: table.rows[index].cells)
        }
        return table
    }

    /// `report` of `column` keeping only `rule`'s findings and summary (validity and scores as in the full report),
    /// for drawing one rule's overlays on every pinned plan; nil when no column has that ID.
    public func report(column: String, onlyRule rule: RuleID) -> RuleReport? {
        guard var report = columns.first(where: { $0.id == column })?.report else { return nil }
        report.findings = report.findings.filter { $0.ruleID == rule }
        report.summaries = report.summaries.filter { $0.ruleID == rule }
        report.deferrals = report.deferrals?.filter { $0.ruleID == rule }
        report.ignores = report.ignores?.filter { $0.identity.ruleID == rule }
        return report
    }
}

/// Builds the comparison table of a room's layouts.
public enum Comparison {
    /// Evaluates each input in full under its own profile and sets the reports side by side. Runs on the caller's
    /// thread; the studio calls it off the main actor. When the task running it is canceled, the inputs not yet
    /// evaluated are left out, so the table it returns is partial and the caller drops it.
    public static func build(room: PreparedRoom, inputs: [ComparisonInput]) -> ComparisonTable {
        let columns = inputs.compactMap { input -> ComparisonTable.Column? in
            guard !Task.isCancelled else { return nil }
            let report = RuleCatalog.standard.evaluate(
                prepared: room, layout: input.layout, mode: .full, profile: input.profile)
            return ComparisonTable.Column(
                id: input.variant, profileID: input.profile?.id, isValid: report.isValid, softScore: report.softScore,
                plainScore: report.softScoreWithoutDeferrals ?? report.softScore, report: report)
        }
        let rows = RuleCatalog.standard.rules.map { rule in
            let cells = columns.map { cell(rule.id, in: $0.report) }
            return ComparisonTable.Row(
                id: rule.id, name: rule.name, severity: rule.severity, cells: cells, spread: spread(of: cells))
        }
        return ComparisonTable(columns: columns, rows: rows)
    }

    private static func cell(_ rule: RuleID, in report: RuleReport) -> ComparisonTable.Cell {
        guard let summary = report.summaries.first(where: { $0.ruleID == rule }) else {
            return ComparisonTable.Cell(status: .notApplicable, score: nil, value: nil, failureCount: 0, finding: nil)
        }
        let findings = report.findings.filter { $0.ruleID == rule }
        let worst = summary.status == .notApplicable ? nil : worstFinding(findings)
        return ComparisonTable.Cell(
            status: summary.status, score: summary.score,
            value: worst.flatMap(FindingText.tellingMeasurement(of:)).map(FindingText.value),
            failureCount: summary.failureCount, finding: worst,
            ignoredCount: findings.filter { $0.status == .ignored }.count)
    }

    /// A failing hard finding first, else the lowest-scored soft finding, else the first applicable one. A deferred
    /// finding counts only when no other applicable finding is left, since the others are what the score reads (decision
    /// 265), and an ignored one only when every applicable finding is ignored (decision 1412).
    static func worstFinding(_ findings: [RuleFinding]) -> RuleFinding? {
        if let hard = findings.first(where: { $0.severity == .hard && $0.status == .fail }) { return hard }
        let applicable = findings.filter { $0.status != .notApplicable }
        let judged = applicable.filter { $0.status != .ignored }
        let counted = judged.filter { $0.status != .deferred }
        let candidates = [counted, judged, applicable].first { !$0.isEmpty } ?? []
        let scored = candidates.filter { $0.score != nil }
        if let lowest = scored.min(by: { ($0.score ?? 1) < ($1.score ?? 1) }) { return lowest }
        return candidates.first
    }

    /// 1 when the cells' statuses differ, else the highest score less the lowest among the cells with one.
    static func spread(of cells: [ComparisonTable.Cell]) -> Double {
        guard let first = cells.first else { return 0 }
        if cells.contains(where: { $0.status != first.status }) { return 1 }
        let scores = cells.compactMap(\.score)
        guard let high = scores.max(), let low = scores.min() else { return 0 }
        return high - low
    }
}
