import Foundation
import Testing

@testable import AtelierCore

/// The two-tier thresholds from Panero and Zelnik (decision 272): the book's figure scores 1, today's figure
/// `twoTierKneeScore`, today's acceptable limit 0, linear in two pieces between.
struct TwoTierRuleTests {
    /// A room 3.66 × 3.96 m with only `items` in it, and the rule's single finding for `itemID`.
    static func finding(_ rule: any DesignRule, _ items: [PlacedItem], _ itemID: String) throws -> RuleFinding {
        let room = try fixtureCatalog.room("bedroom-rect")
        let layout = try Layout(
            schemaVersion: Layout.currentSchemaVersion, id: "two-tier", roomID: room.id, name: "Two tiers",
            items: items,
            zones: [], provenance: LayoutProvenance(path: .handAuthored, createdAt: Date(timeIntervalSince1970: 0))
        ).validated(in: room)
        return try #require(rule.evaluate(RuleContext(room: room, layout: layout)).first { $0.itemIDs == [itemID] })
    }

    /// A queen bed with its head on the left wall and `clear` of floor beside its side toward the far wall.
    static func bedSide(_ clear: Double) throws -> RuleFinding {
        let bed = makeItem(
            id: "bed-1", kind: .bed, size: ItemSize(width: 1.52, depth: 2.03, height: 1),
            position: Vec2(x: 1.015, z: 3.96 - clear - 0.76), yawDegrees: 90)
        return try finding(BedSideAccessRule(), [bed], "bed-1")
    }

    /// A piece of `kind` 0.45 m deep facing the far wall `clear` away.
    static func front(_ kind: FurnitureKind, _ clear: Double) throws -> RuleFinding {
        let item = makeItem(
            id: "piece-1", kind: kind, size: ItemSize(width: 0.9, depth: 0.45, height: 0.8),
            position: Vec2(x: 1.8, z: 3.96 - clear - 0.225))
        return try finding(FrontIsOpenRule(), [item], "piece-1")
    }

    static func expectScore(_ finding: RuleFinding, _ expected: Double, _ label: String) {
        #expect(isClose(finding.score ?? -1, expected, within: 2e-3), "\(label): \(finding.message)")
    }

    @Test(arguments: [(0.76, 1.0), (0.90, 1.0), (0.685, 0.9), (0.61, 0.8), (0.535, 0.4), (0.46, 0.0), (0.40, 0.0)])
    func aBedSideScoresInTwoTiers(clear: Double, expected: Double) throws {
        let finding = try Self.bedSide(clear)
        Self.expectScore(finding, expected, "side \(clear)")
        let side = try #require(finding.measurements.first { $0.key == "sideClearance" })
        #expect(side.knee == SoftScore.Knee(value: 0.61, score: 0.8))
        #expect(side.ideal == 0.76...Double.infinity && side.acceptable == 0.46...Double.infinity)
    }

    @Test(arguments: [(1.07, 1.0), (0.99, 0.9), (0.91, 0.8), (0.6825, 0.4), (0.455, 0.0)])
    func aDresserScoresInTwoTiers(clear: Double, expected: Double) throws {
        let finding = try Self.front(.dresser, clear)
        Self.expectScore(finding, expected, "dresser \(clear)")
        let measurement = try #require(finding.measurements.first)
        #expect(measurement.knee == SoftScore.Knee(value: 0.91, score: 0.8))
        #expect(measurement.ideal == 1.07...Double.infinity && measurement.acceptable == 0.455...Double.infinity)
    }

    @Test(arguments: [(0.76, 1.0), (0.685, 0.9), (0.61, 0.8), (0.4575, 0.4), (0.305, 0.0)])
    func shelvingScoresInTwoTiers(clear: Double, expected: Double) throws {
        let finding = try Self.front(.bookshelf, clear)
        Self.expectScore(finding, expected, "shelf \(clear)")
        let measurement = try #require(finding.measurements.first)
        #expect(measurement.knee == SoftScore.Knee(value: 0.61, score: 0.8))
        #expect(measurement.acceptable == 0.305...Double.infinity)
    }

    /// The kinds without a book figure keep their single ramp.
    @Test func aSideTableKeepsItsSingleRamp() throws {
        let finding = try Self.front(.sideTable, 0.30)
        Self.expectScore(finding, 0.5, "side table")
        #expect(finding.measurements.first?.knee == nil)
    }

    /// The thresholds a rule reports carry the knee, and name the constants it comes from.
    @Test func theThresholdReportShowsTheKnee() throws {
        let c = RuleConstants.standard
        #expect(c.twoTierKneeScore == 0.8)
        let side = try #require(BedSideAccessRule().thresholds(c).first { $0.key == "sideClearance" })
        #expect(side.knee == SoftScore.Knee(value: 0.61, score: 0.8))
        #expect(side.constants.contains("bedSideKnee") && side.constants.contains("twoTierKneeScore"))
        let front = FrontIsOpenRule().thresholds(c)
        #expect(front.first { $0.key == "clearAheadOfDresser" }?.knee == SoftScore.Knee(value: 0.91, score: 0.8))
        #expect(front.first { $0.key == "clearAheadOfShelf" }?.knee == SoftScore.Knee(value: 0.61, score: 0.8))
        #expect(front.first { $0.key == "clearAheadOfDrawer" }?.knee == nil)
        let text = String(decoding: try ContractCoding.encoder.encode(side), as: UTF8.self)
        #expect(text.contains(#""knee" : {"#) && text.contains(#""score" : 0.8"#))
    }
}
