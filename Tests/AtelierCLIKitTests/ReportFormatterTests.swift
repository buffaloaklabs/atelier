import AtelierCore
import Foundation
import Testing

@testable import AtelierCLIKit

struct ReportFormatterTests {
    private func fixture(_ room: String, _ variant: String) throws -> (Room, Layout, RuleReport) {
        let catalog = FixtureCatalog(root: fixturesRoot)
        let validRoom = try catalog.room(room)
        let layout = try catalog.layout(room: room, variant: variant)
        return (validRoom, layout, RuleCatalog.standard.evaluate(room: validRoom, layout: layout))
    }

    @Test func formatterShowsBothUnits() throws {
        let (room, layout, _) = try fixture("office-small", "good")
        let finding = RuleFinding(
            ruleID: "primaryWalkway", status: .fail, severity: .soft(weight: 3),
            measurements: [
                AtelierCore.Measurement(
                    name: "widest path", value: 0.51, unit: .meters, ideal: 0.91...(.infinity),
                    acceptable: 0.61...(.infinity))
            ], score: 0, message: "Too narrow.")
        let report = RuleReport(
            findings: [finding], isValid: true, hardFailureCount: 0, softScore: 0,
            summaries: [
                RuleSummary(
                    ruleID: "primaryWalkway", name: "Primary walkway", severity: .soft(weight: 3), status: .fail,
                    score: 0, findingCount: 1, failureCount: 1)
            ])
        let text = ReportFormatter.text(report, room: room, layout: layout, verbose: false)
        #expect(text.contains("1′ 8″ (0.51 m)"))
        #expect(text.contains("ideal at least 3′ 0″ (0.91 m)"))
        #expect(text.contains("acceptable at least 2′ 0″ (0.61 m)"))
    }

    @Test func hardFailuresComeFirstThenSoftRulesByLostScore() throws {
        let (room, layout, report) = try fixture("living-rect", "walkway-20-inches")
        let text = ReportFormatter.text(report, room: room, layout: layout, verbose: false)
        let lines = text.split(separator: "\n").map(String.init)
        #expect(lines[0].hasPrefix("INVALID · soft score"))
        let hard = try #require(lines.firstIndex { $0.contains("passageConnectivity") })
        let soft = lines.indices.filter { index in
            ["primaryWalkway", "conversationDistance", "windowBlocking"].contains { lines[index].contains($0) }
        }
        #expect(soft.allSatisfy { $0 > hard })
        // Weighted loss: conversationDistance 2 × 1.0 = 2.0, primaryWalkway 3 × 0.5 = 1.5, windowBlocking 2 × 0.5 = 1.
        let order = ["conversationDistance", "primaryWalkway", "windowBlocking"].compactMap { rule in
            lines.firstIndex { $0.hasPrefix("  \(rule)") }
        }
        #expect(order.count == 3)
        #expect(order == order.sorted())
    }

    @Test func goodLayoutSaysNothingIsLost() throws {
        let (room, layout, report) = try fixture("office-small", "good")
        let text = ReportFormatter.text(report, room: room, layout: layout, verbose: false)
        #expect(text.contains("Every hard rule passes."))
        #expect(text.contains("No soft rule lost score."))
    }
}
