import ArgumentParser
import AtelierCore
import AtelierDesigner
import Foundation

/// `atelier rules`: lists the standard design rules, as text, as the Markdown tables the docs carry, or as JSON with
/// each rule's thresholds and the constants it reads.
public struct RulesCommand: ParsableCommand {
    public static let configuration = CommandConfiguration(
        commandName: "rules",
        abstract: "List the design rules, in catalog order."
    )

    @Flag(help: "Print the rule table and the threshold table as Markdown, as ARCHITECTURE.md carries them.")
    var markdown = false

    @Flag(help: "Print the rules as JSON, with their thresholds and the RuleConstants properties each reads.")
    var json = false

    public init() {}

    public func validate() throws {
        guard !(markdown && json) else { throw ArgumentParser.ValidationError("Pass --markdown or --json, not both.") }
    }

    public func run() throws {
        var output = StandardOutput()
        run(output: &output)
    }

    func run(output: inout some TextOutputStream) {
        if markdown {
            print(RulesCommand.markdown(), terminator: "", to: &output)
            return
        }
        if json {
            print(RulesCommand.json(), to: &output)
            return
        }
        for rule in RuleCatalog.standard.rules {
            print("\(rule.id)  \(RulesCommand.severity(rule.severity))  \(rule.name)", to: &output)
        }
    }

    /// One rule as `--json` prints it.
    struct RuleEntry: Codable, Equatable {
        var id: String
        var name: String
        var severity: Severity
        var rationale: String
        var thresholds: [RuleThreshold]
        var constantsRead: [String]
    }

    /// Every rule of `RuleCatalog.standard` with its thresholds under `RuleConstants.standard`, as sorted,
    /// pretty-printed JSON.
    static func json() -> String {
        let entries = RuleCatalog.standard.rules.map { rule in
            RuleEntry(
                id: rule.id.rawValue, name: rule.name, severity: rule.severity, rationale: rule.rationale,
                thresholds: rule.thresholds(.standard), constantsRead: rule.constantsRead)
        }
        // Encoding plain values cannot fail.
        let data = (try? ContractCoding.encoder.encode(entries)) ?? Data()
        return String(decoding: data, as: UTF8.self)
    }

    /// Two tables for `RuleCatalog.standard`: one row per rule (ID, name, severity, rationale), then one row per
    /// threshold (rule, key, unit, ideal range, the knee of a two-tier threshold, acceptable range, the constants they
    /// come from).
    static func markdown() -> String {
        var lines = ["| ID | Name | Severity | Rationale |", "|---|---|---|---|"]
        for rule in RuleCatalog.standard.rules {
            let rationale = rule.rationale.replacingOccurrences(of: "|", with: "\\|")
            lines.append("| `\(rule.id)` | \(rule.name) | \(severity(rule.severity)) | \(rationale) |")
        }
        lines += [
            "", "| Rule | Key | Unit | Ideal | Knee | Acceptable | Constants |", "|---|---|---|---|---|---|---|",
        ]
        for rule in RuleCatalog.standard.rules {
            for threshold in rule.thresholds(.standard) {
                let constants = threshold.constants.map { "`\($0)`" }.joined(separator: ", ")
                let cells = [
                    "`\(rule.id)`", "`\(threshold.key)`", threshold.unit.rawValue,
                    threshold.ideal.map(describe) ?? "",
                    threshold.knee.map { "\(number($0.value)) scores \(number($0.score))" } ?? "",
                    threshold.acceptable.map(describe) ?? "", constants,
                ]
                lines.append("|" + cells.map { $0.isEmpty ? " |" : " \($0) |" }.joined())
            }
        }
        return lines.joined(separator: "\n") + "\n"
    }

    static func severity(_ severity: Severity) -> String {
        switch severity {
        case .hard: "hard"
        case .soft(let weight): "soft, weight \(ReportFormatter.number(weight))"
        }
    }

    /// A range in words: "at least 0.61", "at most 0.01", "0.41 to 0.46", "exactly 0" or "any".
    private static func describe(_ range: ClosedRange<Double>) -> String {
        let lower = range.lowerBound
        let upper = range.upperBound
        switch (lower.isFinite, upper.isFinite) {
        case (true, true) where lower == upper: return "exactly \(number(lower))"
        case (true, true) where lower == 0: return "at most \(number(upper))"
        case (true, true): return "\(number(lower)) to \(number(upper))"
        case (true, false): return "at least \(number(lower))"
        case (false, true): return "at most \(number(upper))"
        case (false, false): return "any"
        }
    }

    /// A number to four decimals at most, without trailing zeros.
    private static func number(_ value: Double) -> String {
        var text = String(format: "%.4f", value)
        while text.hasSuffix("0") { text.removeLast() }
        if text.hasSuffix(".") { text.removeLast() }
        return text
    }
}
