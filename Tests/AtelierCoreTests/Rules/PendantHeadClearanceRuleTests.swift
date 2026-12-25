import Foundation
import Testing

@testable import AtelierCore

/// `pendantHeadClearance`: a ceiling light clears the heads of people walking under it (decision 275).
struct PendantHeadClearanceRuleTests {
    static let rule = PendantHeadClearanceRule()

    /// `living-rect/good`'s light, hung with its bottom at `elevation` and centered at `position` (by default where it
    /// hangs, over the open floor between the sofa's coffee table and the TV).
    static func finding(elevation: Double, position: Vec2? = nil) throws -> RuleFinding {
        let (room, layout) = try FourRulesTests.layout("living-rect", "good", "ceiling-light-1") { light in
            light.elevation = elevation
            if let position { light.position = position }
        }
        return try #require(rule.evaluate(RuleContext(room: room, layout: layout)).first)
    }

    @Test(arguments: [(2.5, 1.0), (2.13, 1.0), (2.08, 0.75), (2.03, 0.5), (1.98, 0.25), (1.93, 0.0), (1.80, 0.0)])
    func overAWalkwayItScoresByItsHeight(elevation: Double, expected: Double) throws {
        let finding = try Self.finding(elevation: elevation)
        #expect(isClose(finding.score ?? -1, expected, within: 1e-6), "\(elevation): \(finding.message)")
        #expect(finding.status == (expected > 0 ? .pass : .fail))
        #expect(finding.measurements.map(\.key) == ["bottomHeight"])
    }

    /// Over the coffee table, where nobody walks, a light may hang low.
    @Test func overACoffeeTableItIsExempt() throws {
        let finding = try Self.finding(elevation: 1.5, position: Vec2(x: 1.8, z: 3.2))
        #expect(finding.score == 1, "\(finding.message)")
        #expect(finding.itemIDs == ["ceiling-light-1", "coffee-table-1"])
        #expect(finding.measurements.first { $0.key == "overFurniture" }?.value == 1)
    }

    /// Half over the table, half over the floor, the light is judged by half.
    @Test func halfOverATableItIsHalfJudged() throws {
        let finding = try Self.finding(elevation: 1.5, position: Vec2(x: 1.8, z: 2.9))
        #expect(isClose(finding.score ?? -1, 0.5, within: 1e-6), "\(finding.message)")
        #expect(isClose(finding.measurements.first { $0.key == "overFurniture" }?.value ?? -1, 0.5, within: 1e-6))
    }

    /// Sliding a low light from the floor onto the coffee table in 1 mm steps fades the exemption in with no step.
    @Test func theExemptionHasNoStep() throws {
        var previous: Double?
        var largest = 0.0
        for step in 0...800 {
            let score = try #require(
                try Self.finding(elevation: 1.8, position: Vec2(x: 1.8, z: 2.4 + Double(step) * 0.001)).score)
            if let previous { largest = max(largest, abs(score - previous)) }
            previous = score
        }
        #expect(previous == 1)
        #expect(largest <= 0.01, "\(largest)")
    }

    /// The book's loft note names a desk as a use that lets the clearance drop (the review's M4); a sideboard is not
    /// exempt.
    @Test func theExemptKindsIncludeADesk() {
        for kind in [FurnitureKind.diningTable, .coffeeTable, .desk, .bed, .sofa, .armchair, .deskChair, .ottoman] {
            #expect(PendantHeadClearanceRule.exempts(kind), "\(kind)")
        }
        for kind in [FurnitureKind.sideboard, .consoleTable, .bookshelf, .rug] {
            #expect(!PendantHeadClearanceRule.exempts(kind), "\(kind)")
        }
    }

    @Test func noCeilingLightIsNotApplicable() throws {
        let room = try fixtureCatalog.room("living-rect")
        var layout = try fixtureCatalog.layout(room: "living-rect", variant: "good")
        layout.items.removeAll { $0.kind == .ceilingLight }
        let findings = Self.rule.evaluate(RuleContext(room: room, layout: layout))
        #expect(findings.count == 1 && findings[0].status == .notApplicable)
    }

    /// The broken fixture hangs the light low over the walkway; every good fixture's lights clear it.
    @Test func theFixturesAreJudged() throws {
        let broken = try fixtureReport("living-rect", "pendant-too-low")
        #expect(broken.isValid, "\(broken.failingHardRules)")
        #expect(broken.failures("pendantHeadClearance").map(\.itemIDs) == [["ceiling-light-1"]])
        for room in [
            "bedroom-bay", "bedroom-closet-shelves", "bedroom-closets", "bedroom-rect", "dining-cabinets",
            "dining-rect", "living-dining-open", "living-l-shaped", "living-narrow", "living-rect", "office-small",
        ] {
            let report = try fixtureReport(room, "good")
            for finding in report.findings("pendantHeadClearance") where finding.status != .notApplicable {
                #expect(finding.score == 1, "\(room): \(finding.message)")
            }
        }
    }

    @Test func itFollowsCeilingLightCentered() {
        let ids = RuleCatalog.standard.rules.map(\.id)
        let index = ids.firstIndex(of: "pendantHeadClearance")
        #expect(index != nil && index == ids.firstIndex(of: "ceilingLightCentered").map { $0 + 1 })
        #expect(Self.rule.severity == .soft(weight: 1))
    }
}
