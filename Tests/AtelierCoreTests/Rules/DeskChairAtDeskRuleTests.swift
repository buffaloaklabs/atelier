import Foundation
import Testing

@testable import AtelierCore

/// `deskChairAtDesk`: a desk chair pulled up to its desk and facing it.
struct DeskChairAtDeskRuleTests {
    static let rule = DeskChairAtDeskRule()

    static func finding(_ report: RuleReport, chair: String) throws -> RuleFinding {
        try #require(report.findings("deskChairAtDesk").first { $0.itemIDs.first == chair })
    }

    static func value(_ finding: RuleFinding, _ key: String) throws -> Double {
        try #require(finding.measurements.first { $0.key == key }).value
    }

    /// `office-small/good` with its items changed by `change`.
    static func office(_ change: (inout Layout) -> Void) throws -> RuleReport {
        let room = try fixtureCatalog.room("office-small")
        var layout = try fixtureCatalog.layout(room: "office-small", variant: "good")
        change(&layout)
        return RuleCatalog.standard.evaluate(room: room, layout: try layout.validated(in: room))
    }

    static func deskChair(_ id: String, x: Double, z: Double, yaw: Double, zoneID: String? = "work") -> PlacedItem {
        makeItem(
            id: id, kind: .deskChair, size: ItemSize(width: 0.6, depth: 0.6, height: 1.0), position: Vec2(x: x, z: z),
            yawDegrees: yaw, zoneID: zoneID)
    }

    @Test func aChairPulledUpToItsDeskScoresOne() throws {
        let report = try fixtureReport("office-small", "good")
        let finding = try Self.finding(report, chair: "desk-chair-1")
        #expect(finding.itemIDs == ["desk-chair-1", "desk-1"])
        #expect(isClose(try Self.value(finding, "chairDistance"), 0.05, within: 1e-6))
        #expect(isClose(try Self.value(finding, "chairAngle"), 0, within: 1e-6))
        #expect(finding.score == 1)
    }

    @Test func theDegenerateOfficeFailsDeskChairAtDesk() throws {
        let room = try fixtureCatalog.room("office-small")
        let url = fixturesRoot.deletingLastPathComponent()
            .appending(path: "Tests/AtelierEvalsTests/Degenerate/office-small--video-calls--degenerate-1.layout.json")
        let layout = try ContractCoding.decoder.decode(Layout.self, from: Data(contentsOf: url)).validated(in: room)
        let report = RuleCatalog.standard.evaluate(room: room, layout: layout)
        // Task 9: its lamp hangs over bare floor, which `surfaceSupported` fails; nothing else is invalid.
        let hardFailures = report.findings.filter { $0.severity == .hard && $0.status == .fail }
        #expect(hardFailures.map(\.ruleID) == ["surfaceSupported"] && hardFailures.map(\.itemIDs) == [["lamp-1"]])
        let finding = try Self.finding(report, chair: "chair-1")
        #expect(isClose(try Self.value(finding, "chairDistance"), 1.58, within: 0.01))
        #expect(isClose(try Self.value(finding, "chairAngle"), 90, within: 1e-6))
        #expect(finding.score == 0 && finding.status == .fail)
        #expect(report.score("deskChairAtDesk") == 0)
    }

    @Test func theTurnedAwayVariantScoresZero() throws {
        let report = try fixtureReport("office-small", "desk-chair-turned-away")
        #expect(report.isValid, "\(report.failingHardRules)")
        let finding = try Self.finding(report, chair: "desk-chair-1")
        #expect(finding.score == 0 && finding.status == .fail)
        #expect(finding.message.contains("from Writing desk's seat"), "\(finding.message)")
        #expect(finding.overlays.contains { $0.kind == .measurement })
    }

    @Test func aChairAnywhereAlongTheSeatLineScoresOne() throws {
        // The 1.4 m desk's seat line is 0.8 m long (the desk less the chair's width), from z 1.15 to 1.95.
        for z in [1.15, 1.3, 1.55, 1.8, 1.95] {
            let report = try Self.office { layout in
                layout.items[1].position = Vec2(x: 1.0, z: z)
            }
            let finding = try Self.finding(report, chair: "desk-chair-1")
            #expect(isClose(try Self.value(finding, "chairDistance"), 0, within: 1e-6), "\(z)")
            #expect(finding.score == 1, "\(z)")
        }
        // Past the seat line's end, the distance grows.
        let beyond = try Self.office { layout in layout.items[1].position = Vec2(x: 1.0, z: 2.2) }
        #expect(
            isClose(
                try Self.value(try Self.finding(beyond, chair: "desk-chair-1"), "chairDistance"), 0.25, within: 1e-6))
    }

    @Test func theSeatLineIsTheDesksFrontMovedOutAndShortened() {
        let desk = makeItem(
            id: "desk-1", kind: .desk, size: ItemSize(width: 1.4, depth: 0.7, height: 0.75),
            position: Vec2(x: 0.35, z: 1.55),
            yawDegrees: 90)
        let chair = Self.deskChair("chair-1", x: 1.05, z: 1.55, yaw: 270)
        let line = DeskChairAtDeskRule.seatLine(of: desk, for: chair)
        #expect(isClose(line.a.x, 1.0, within: 1e-9) && isClose(line.b.x, 1.0, within: 1e-9))
        #expect(isClose(min(line.a.z, line.b.z), 1.15, within: 1e-9))
        #expect(isClose(max(line.a.z, line.b.z), 1.95, within: 1e-9))
        // A desk narrower than the chair gives a point at the middle of its front, moved out.
        let narrow = makeItem(
            id: "desk-2", kind: .desk, size: ItemSize(width: 0.5, depth: 0.5, height: 0.75), position: Vec2(x: 1, z: 1),
            yawDegrees: 0)
        let point = DeskChairAtDeskRule.seatLine(of: narrow, for: chair)
        #expect(isClose(point.a, Vec2(x: 1, z: 1.55), within: 1e-9) && isClose(point.b, point.a, within: 1e-9))
    }

    @Test func aChairBehindTheDeskScoresZero() throws {
        // The desk stands 0.6 m off wall-1; the chair behind it, between the desk and the wall, faces the desk's back.
        let report = try Self.office { layout in
            layout.items[0].position = Vec2(x: 0.95, z: 1.55)
            layout.items[1].position = Vec2(x: 0.3, z: 1.55)
            layout.items[1].yawDegrees = 90
            layout.items.removeAll { $0.id == "table-lamp-1" }
        }
        let finding = try Self.finding(report, chair: "desk-chair-1")
        #expect(try Self.value(finding, "chairDistance") > 0.9)
        #expect(isClose(try Self.value(finding, "chairAngle"), 180, within: 1e-6))
        #expect(finding.score == 0)
    }

    @Test func twoChairsAtOneDeskGetTwoFindings() throws {
        let report = try Self.office { layout in
            layout.items[1].position = Vec2(x: 1.0, z: 1.25)
            layout.items.append(Self.deskChair("desk-chair-2", x: 1.2, z: 1.9, yaw: 270))
        }
        let findings = report.findings("deskChairAtDesk")
        #expect(findings.map { $0.itemIDs } == [["desk-chair-1", "desk-1"], ["desk-chair-2", "desk-1"]])
        #expect(isClose(try Self.value(findings[1], "chairDistance"), 0.2, within: 1e-6))
    }

    @Test func aChairPairsWithTheDeskInItsZone() throws {
        // A second desk in another zone stands nearer the chair, but the chair's zone holds only desk-1.
        // desk-2's seat line runs along z 2.3 from x 1.3 to 1.7; the chair's center is 0.21 m from it and 0.29 m from
        // desk-1's.
        let desk2 = makeItem(
            id: "desk-2", kind: .desk, size: ItemSize(width: 1.0, depth: 0.5, height: 0.75),
            position: Vec2(x: 1.5, z: 2.85),
            yawDegrees: 180, zoneID: "craft")
        let report = try Self.office { layout in
            layout.zones.append(Zone(id: "craft", purpose: .work))
            layout.items[1].position = Vec2(x: 1.25, z: 2.1)
            layout.items.append(desk2)
        }
        let finding = try Self.finding(report, chair: "desk-chair-1")
        #expect(finding.itemIDs == ["desk-chair-1", "desk-1"])
        let distance = try Self.value(finding, "chairDistance")
        // Measurements are rounded to 0.1 mm.
        #expect(isClose(distance, (0.25 * 0.25 + 0.15 * 0.15).squareRoot(), within: 1e-4), "\(distance)")
        // Out of any zone, it pairs with the desk whose seat line is nearest.
        let unzoned = try Self.office { layout in
            layout.items[1].position = Vec2(x: 1.25, z: 2.1)
            layout.items[1].zoneID = nil
            var free = desk2
            free.zoneID = nil
            layout.items.append(free)
        }
        #expect(try Self.finding(unzoned, chair: "desk-chair-1").itemIDs == ["desk-chair-1", "desk-2"])
    }

    @Test func noDeskChairIsNotApplicable() throws {
        let report = try Self.office { layout in layout.items.removeAll { $0.kind == .deskChair } }
        let findings = report.findings("deskChairAtDesk")
        #expect(findings.count == 1 && findings[0].status == .notApplicable)
        #expect(findings[0].message == "No desk chair.")
    }

    @Test func noDeskIsNotApplicable() throws {
        let report = try Self.office { layout in layout.items.removeAll { $0.kind == .desk || $0.kind == .tableLamp } }
        let findings = report.findings("deskChairAtDesk")
        #expect(findings.count == 1 && findings[0].status == .notApplicable)
        #expect(findings[0].message == "No desk for Task chair.")
        #expect(report.summary("deskChairAtDesk")?.status == .notApplicable)
    }

    @Test func thresholdsAndConstantsAreDeclared() {
        let c = RuleConstants.standard
        #expect(c.deskChairDistanceIdeal == 0...0.15 && c.deskChairDistanceAcceptable == 0...0.30)
        #expect(c.deskChairAngleIdeal == 0...15 && c.deskChairAngleAcceptable == 0...45)
        let thresholds = Self.rule.thresholds(c)
        #expect(thresholds.map(\.key) == ["chairDistance", "chairAngle"])
        #expect(
            thresholds[0].ideal == c.deskChairDistanceIdeal && thresholds[0].acceptable == c.deskChairDistanceAcceptable
        )
        #expect(thresholds[1].ideal == c.deskChairAngleIdeal && thresholds[1].acceptable == c.deskChairAngleAcceptable)
        #expect(
            Set(Self.rule.constantsRead)
                == [
                    "deskChairDistanceIdeal", "deskChairDistanceAcceptable", "deskChairAngleIdeal",
                    "deskChairAngleAcceptable",
                ])
        #expect(Self.rule.severity == .soft(weight: 2))
        let ids = RuleCatalog.standard.rules.map(\.id)
        #expect(ids.firstIndex(of: "deskChairAtDesk") == ids.firstIndex(of: "deskGlare").map { $0 + 1 })
    }
}
