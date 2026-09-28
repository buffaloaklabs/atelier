import Foundation
import Testing

@testable import AtelierCLIKit

struct RulesCommandTests {
    @Test func markdownHasOneRowPerRule() throws {
        let markdown = RulesCommand.markdown()
        #expect(markdown.hasPrefix("| ID | Name | Severity | Rationale |\n|---|---|---|---|\n"))
        #expect(markdown.contains("| `doorSwingClear` |"))
        #expect(markdown.split(separator: "\n").count == 2 + 26)
    }

    @Test func architectureDocHasTheCurrentRuleTable() throws {
        let doc = fixturesRoot.deletingLastPathComponent().appendingPathComponent("ARCHITECTURE.md")
        let text = try String(contentsOf: doc, encoding: .utf8)
        #expect(text.contains(RulesCommand.markdown()), "Run `swift run atelier rules --markdown` and paste the table.")
    }
}
