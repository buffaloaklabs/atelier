import AtelierCore
import Foundation
import Testing

@testable import AtelierCLIKit

struct RulesCommandTests {
    @Test func markdownHasOneRowPerRule() throws {
        let markdown = RulesCommand.markdown()
        #expect(markdown.hasPrefix("| ID | Name | Severity | Rationale |\n|---|---|---|---|\n"))
        #expect(markdown.contains("| `doorSwingClear` |"))
        let tables = markdown.components(separatedBy: "\n\n")
        #expect(tables.count == 2)
        #expect(tables[0].split(separator: "\n").count == 2 + RuleCatalog.standard.rules.count)
    }

    @Test func markdownListsEveryThreshold() throws {
        let tables = RulesCommand.markdown().components(separatedBy: "\n\n")
        let thresholds = try #require(tables.last)
        #expect(
            thresholds.hasPrefix(
                "| Rule | Key | Unit | Ideal | Knee | Acceptable | Constants |\n|---|---|---|---|---|---|---|\n"))
        let count = RuleCatalog.standard.rules.map { $0.thresholds(.standard).count }.reduce(0, +)
        #expect(thresholds.split(separator: "\n").count == 2 + count)
        #expect(
            thresholds.contains(
                "| `passageConnectivity` | `walkwayWidth` | meters | | | at least 0.61 | `minimumPassageWidth` |"))
        #expect(
            thresholds.contains(
                "| `bedSideAccess` | `sideClearance` | meters | at least 0.76 | 0.61 scores 0.8 | at least 0.46 |"))
    }

    @Test func rulesJSONListsThresholds() throws {
        var command = try RulesCommand.parse(["--json"])
        command.markdown = false
        var output = ""
        command.run(output: &output)
        let rules = try JSONDecoder().decode([RulesCommand.RuleEntry].self, from: Data(output.utf8))
        #expect(rules.map(\.id) == RuleCatalog.standard.rules.map(\.id.rawValue))
        let passage = try #require(rules.first { $0.id == "passageConnectivity" })
        #expect(passage.severity == .hard)
        #expect(passage.thresholds.map(\.key) == ["walkwayWidth", "stepWidth"])
        #expect(passage.constantsRead.contains("minimumPassageWidth") && passage.constantsRead.contains("gridCellSize"))
        let walkway = try #require(passage.thresholds.first)
        #expect(walkway.acceptable == 0.61...Double.infinity && walkway.ideal == nil)
        #expect(output.contains(#""min" : 0.61"#))
    }

    @Test func architectureDocHasTheCurrentRuleTable() throws {
        let doc = fixturesRoot.deletingLastPathComponent().appendingPathComponent("ARCHITECTURE.md")
        let text = try String(contentsOf: doc, encoding: .utf8)
        #expect(text.contains(RulesCommand.markdown()), "Run `swift run atelier rules --markdown` and paste the table.")
    }
}
