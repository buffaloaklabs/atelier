import AtelierCore
import AtelierDesigner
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
                RuleMeasurement(
                    key: "walkwayToZone", name: "widest path", value: 0.51, unit: .meters, ideal: 0.91...(.infinity),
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

    /// For a model, every length is in meters and no finding's message, with its feet and inches, is printed: over every
    /// fixture layout, terse and verbose.
    @Test func metersModeHasNoFeetAndInches() throws {
        let catalog = FixtureCatalog(root: fixturesRoot)
        for roomName in catalog.rooms() {
            let room = try catalog.room(roomName)
            for variant in catalog.layouts(forRoom: roomName) {
                let layout = try catalog.layout(room: roomName, variant: variant)
                let report = RuleCatalog.standard.evaluate(room: room, layout: layout)
                for verbose in [false, true] {
                    let text = ReportFormatter.text(
                        report, room: room, layout: layout, verbose: verbose, units: .meters)
                    #expect(!text.contains("′") && !text.contains("″"), "\(roomName)/\(variant)")
                }
            }
        }
        let (room, layout, report) = try fixture("living-rect", "walkway-20-inches")
        let text = ReportFormatter.text(report, room: room, layout: layout, verbose: false, units: .meters)
        #expect(text.contains("FAIL passageConnectivity (") && text.contains("): on "), "\(text)")
        #expect(text.contains(" m; ideal at least 0.91 m"), "\(text)")
        // The default, for a person, is unchanged.
        #expect(ReportFormatter.text(report, room: room, layout: layout, verbose: false).contains("′"))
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
        // Soft rules appear in order of weighted loss, weight × (1 − score), taken from the report itself.
        let losing = report.summaries.compactMap { summary -> (rule: String, lost: Double)? in
            guard let weight = summary.severity.weight, let score = summary.score, score < 1 else { return nil }
            return (summary.ruleID.rawValue, weight * (1 - score))
        }
        #expect(losing.count >= 2)
        let expected = losing.sorted { $0.lost > $1.lost }.map(\.rule)
        let order = expected.compactMap { rule in lines.firstIndex { $0.hasPrefix("  \(rule)") } }
        #expect(order.count == expected.count)
        #expect(order == order.sorted())
    }

    @Test func goodLayoutSaysNothingIsLost() throws {
        // `bedroom-bay/good` scores 1.0; `living-rect/good` loses a little to its TV stand beside the door (Task 6).
        let (room, layout, report) = try fixture("bedroom-bay", "good")
        let text = ReportFormatter.text(report, room: room, layout: layout, verbose: false)
        #expect(text.contains("Every hard rule passes."))
        #expect(text.contains("No soft rule lost score."))
    }

    @Test func verboseSaysAnAllDeferredRuleIsDeferred() throws {
        let catalog = FixtureCatalog(root: fixturesRoot)
        let room = try catalog.room("living-rect")
        let layout = try catalog.layout(room: "living-rect", variant: "everything-on-one-side")
        let shipped = fixturesRoot.deletingLastPathComponent().appendingPathComponent("Playbook")
        // Classical symmetry's target with its minimum at 0, which every layout meets, so `balance` defers in full.
        var profile = try #require(try Playbook.load(from: shipped).profile(id: "classical-symmetry"))
        profile.tendencies = profile.tendencies.map { tendency in
            tendency.measure == .symmetry ? Tendency(measure: .symmetry, minimum: 0, maximum: nil) : tendency
        }
        let report = RuleCatalog.standard.evaluate(room: room, layout: layout, profile: profile)
        #expect(report.summaries.first { $0.ruleID == "balance" }?.status == .deferred)
        let text = ReportFormatter.text(report, room: room, layout: layout, verbose: true)
        let line = try #require(text.split(separator: "\n").first { $0.hasPrefix("  balance  ") })
        #expect(line == "  balance  Visual balance: deferred × weight 1, lost 0.00", "\(line)")
        #expect(text.contains("    deferred (0.00) "), "\(text)")
        let plain = ReportFormatter.text(
            RuleCatalog.standard.evaluate(room: room, layout: layout), room: room, layout: layout, verbose: true)
        #expect(!plain.contains("deferred"))
    }

    /// A `balance` finding deferred in part is shown with its share, and counts at its weight times the rest:
    /// `living-l-shaped/good` reads symmetry 0.75, inside classical symmetry's scale below its 0.85 minimum.
    @Test func aPartlyDeferredRuleShowsItsShare() throws {
        let catalog = FixtureCatalog(root: fixturesRoot)
        let room = try catalog.room("living-l-shaped")
        let layout = try catalog.layout(room: "living-l-shaped", variant: "good")
        let shipped = fixturesRoot.deletingLastPathComponent().appendingPathComponent("Playbook")
        let profile = try #require(try Playbook.load(from: shipped).profile(id: "classical-symmetry"))
        let report = RuleCatalog.standard.evaluate(room: room, layout: layout, profile: profile)
        let deferral = try #require(report.deferrals?.first { $0.ruleID == "balance" })
        let share = try #require(deferral.share)
        #expect(share > 0 && share < 1)
        let percent = "\(Int((share * 100).rounded()))%"
        let text = ReportFormatter.text(report, room: room, layout: layout, verbose: true)
        #expect(text.contains("balance deferred \(percent)"), "\(text)")
        let line = try #require(text.split(separator: "\n").first { $0.hasPrefix("  balance  ") })
        #expect(line.contains("deferred \(percent) × weight 1"), "\(line)")
    }
}
