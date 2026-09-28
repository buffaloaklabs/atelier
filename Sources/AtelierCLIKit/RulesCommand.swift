import ArgumentParser
import AtelierCore

/// `atelier rules`: lists the standard design rules, as text or as the Markdown table the docs carry.
public struct RulesCommand: ParsableCommand {
    public static let configuration = CommandConfiguration(
        commandName: "rules",
        abstract: "List the design rules, in catalog order."
    )

    @Flag(help: "Print a Markdown table, as ARCHITECTURE.md carries it.")
    var markdown = false

    public init() {}

    public func run() throws {
        var output = StandardOutput()
        run(output: &output)
    }

    func run(output: inout some TextOutputStream) {
        if markdown {
            print(RulesCommand.markdown(), terminator: "", to: &output)
            return
        }
        for rule in RuleCatalog.standard.rules {
            print("\(rule.id)  \(RulesCommand.severity(rule.severity))  \(rule.name)", to: &output)
        }
    }

    /// One row per rule of `RuleCatalog.standard`: ID, name, severity, rationale.
    static func markdown() -> String {
        var lines = ["| ID | Name | Severity | Rationale |", "|---|---|---|---|"]
        for rule in RuleCatalog.standard.rules {
            let rationale = rule.rationale.replacingOccurrences(of: "|", with: "\\|")
            lines.append("| `\(rule.id)` | \(rule.name) | \(severity(rule.severity)) | \(rationale) |")
        }
        return lines.joined(separator: "\n") + "\n"
    }

    static func severity(_ severity: Severity) -> String {
        switch severity {
        case .hard: "hard"
        case .soft(let weight): "soft, weight \(ReportFormatter.number(weight))"
        }
    }
}
