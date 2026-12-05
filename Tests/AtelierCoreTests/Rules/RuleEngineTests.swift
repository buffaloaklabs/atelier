import Foundation
import Testing

@testable import AtelierCore

struct RuleEngineTests {
    /// The broken variants of Task 5 and the one hard rule each breaks.
    static let hardVariants: [(room: String, variant: String, rule: String)] = [
        ("living-rect", "chair-in-door-swing", "doorSwingClear"),
        ("living-rect", "sofa-through-wall", "containment"),
        ("living-rect", "table-overlaps-sofa", "noOverlap"),
        ("living-rect", "walkway-20-inches", "passageConnectivity"),
        ("living-rect", "plant-in-door-approach", "doorApproachClear"),
        ("living-rect", "legroom-30-cm", "passageConnectivity"),
        ("bedroom-rect", "bed-25-cm-from-wall", "passageConnectivity"),
        ("living-l-shaped", "armchair-in-notch", "containment"),
        ("living-l-shaped", "ottoman-at-fireplace", "fireplaceClear"),
        ("living-dining-open", "sideboard-on-column", "fixedFeatureClear"),
        ("bedroom-bay", "dresser-before-closet", "doorApproachClear"),
        ("living-narrow", "walkway-50-cm", "passageConnectivity"),
    ]

    @Test func catalogHasTheEightHardRulesInOrder() {
        let hard = RuleCatalog.standard.rules.filter { $0.severity == .hard }.map(\.id.rawValue)
        #expect(
            hard == [
                "containment", "noOverlap", "fixedFeatureClear", "doorSwingClear", "doorApproachClear",
                "fireplaceClear", "surfaceSupported", "passageConnectivity",
            ])
        #expect(Set(RuleCatalog.standard.rules.map(\.id)).count == RuleCatalog.standard.rules.count)
    }

    @Test func goodLayoutsPassEveryHardRule() throws {
        let rooms = fixtureCatalog.rooms().filter { fixtureCatalog.layouts(forRoom: $0).contains("good") }
        #expect(rooms == fixtureCatalog.rooms(), "every fixture room has a good layout")
        for room in rooms {
            let report = try fixtureReport(room, "good")
            #expect(report.isValid, "\(room): \(report.failingHardRules)")
            #expect(report.hardFailureCount == 0)
        }
    }

    @Test(arguments: hardVariants.indices)
    func brokenVariantsFailOnlyTheirOwnHardRule(index: Int) throws {
        let (room, variant, rule) = Self.hardVariants[index]
        let report = try fixtureReport(room, variant)
        #expect(report.failingHardRules == [rule], "\(room)/\(variant)")
        #expect(!report.isValid)
        #expect(report.hardFailureCount == report.failures(RuleID(rawValue: rule)).count)
    }

    @Test func emptyLayoutIsValidWithGroupRulesNotApplicable() throws {
        for name in fixtureCatalog.rooms() {
            let room = try fixtureCatalog.room(name)
            let report = RuleCatalog.standard.evaluate(room: room, layout: makeLayout(roomID: room.id))
            #expect(report.isValid, "\(name)")
            #expect(report.hardFailureCount == 0)
            #expect(report.softScore == 1)
            let applicable = report.findings.filter { $0.status != .notApplicable }
            #expect(applicable.isEmpty, "\(name): \(applicable.map(\.ruleID))")
            #expect(report.findings.count == RuleCatalog.standard.rules.count)
            #expect(Set(report.summaries.map(\.ruleID)) == Set(RuleCatalog.standard.rules.map(\.id)))
        }
    }

    @Test func everyRuleOnAnEmptyLayoutFindsNothingToCheck() throws {
        // Review Focus 5, through the rules themselves rather than the catalog's shortcut for an empty layout.
        for name in fixtureCatalog.rooms() {
            let room = try fixtureCatalog.room(name)
            let context = RuleContext(room: room, layout: makeLayout(roomID: room.id))
            for rule in RuleCatalog.standard.rules {
                let findings = rule.evaluate(context)
                #expect(!findings.isEmpty, "\(name) \(rule.id)")
                // Walkways between two entries exist in an empty room; every other rule needs furniture.
                let expectApplicable = rule.id == "primaryWalkway" && context.entries.count >= 2
                #expect(
                    findings.allSatisfy { ($0.status == .notApplicable) != expectApplicable },
                    "\(name) \(rule.id): \(findings.map(\.message))")
            }
        }
    }

    @Test func everyRuleReportsAtLeastOneFinding() throws {
        let report = try fixtureReport("living-rect", "good")
        for rule in RuleCatalog.standard.rules {
            #expect(!report.findings(rule.id).isEmpty, "\(rule.id)")
        }
    }

    @Test func findingsCarryTheirRuleSeverity() throws {
        let report = try fixtureReport("living-rect", "good")
        for rule in RuleCatalog.standard.rules {
            #expect(report.findings(rule.id).allSatisfy { $0.severity == rule.severity })
        }
    }

    /// A soft rule reporting three findings scored 0, 1 and 1.
    private struct ThreeFindings: DesignRule {
        func thresholds(_ constants: RuleConstants) -> [RuleThreshold] { [] }
        let constantsRead: [String] = []
        let id: RuleID = "threeFindings"
        let name = "Three findings"
        let severity = Severity.soft(weight: 2)
        let rationale = "Test rule."

        func evaluate(_ context: RuleContext) -> [RuleFinding] {
            [0.0, 1, 1].map { judged($0 == 1, "score \($0)") }
        }
    }

    @Test func softRuleScoresThreeQuartersWorstPlusOneQuarterMean() throws {
        let room = try fixtureCatalog.room("living-rect")
        let layout = try fixtureCatalog.layout(room: "living-rect", variant: "good")
        let report = RuleCatalog(rules: [ThreeFindings()]).evaluate(room: room, layout: layout)
        // 0.75 × 0 + 0.25 × (2 / 3)
        #expect(isClose(try #require(report.score("threeFindings")), 1.0 / 6, within: 1e-4))
        #expect(isClose(report.softScore, 1.0 / 6, within: 1e-4))
    }

    /// A rule whose one measurement comes out as `value`.
    private struct Measuring: DesignRule {
        func thresholds(_ constants: RuleConstants) -> [RuleThreshold] { [] }
        let constantsRead: [String] = []
        let id: RuleID = "measuring"
        let name = "Measuring"
        let severity: Severity
        let rationale = "Test rule."
        let value: Double

        func evaluate(_ context: RuleContext) -> [RuleFinding] {
            let measurement = RuleMeasurement(
                key: "gap", name: "gap from the sofa", value: value, unit: .meters, ideal: 0.4...0.5,
                acceptable: 0.3...0.6)
            return severity == .hard
                ? [finding(.pass, "Measured.", measurements: [measurement])]
                : [scored("Measured.", measurements: [measurement])]
        }
    }

    @Test(arguments: [Double.nan, .infinity, -.infinity])
    func nonFiniteMeasurementFailsItsFindingAndIsNamed(value: Double) throws {
        let room = try fixtureCatalog.room("living-rect")
        let layout = try fixtureCatalog.layout(room: "living-rect", variant: "good")
        for severity in [Severity.hard, .soft(weight: 1)] {
            let report = RuleCatalog(rules: [Measuring(severity: severity, value: value)])
                .evaluate(room: room, layout: layout)
            let finding = try #require(report.findings.first)
            #expect(finding.status == .fail)
            #expect(finding.message.contains("gap from the sofa"))
            #expect(finding.score == (severity == .hard ? nil : 0))
            let measurement = try #require(finding.measurements.first)
            #expect(!measurement.isMeasured)
            let data = try ContractCoding.encoder.encode(report)
            #expect(try ContractCoding.decoder.decode(RuleReport.self, from: data) == report)
        }
    }

    @Test func finiteMeasurementIsMeasured() {
        #expect(RuleMeasurement(key: "gap", name: "gap", value: 0.4, unit: .meters).isMeasured)
    }

    @Test func reportIsDeterministic() throws {
        let room = try fixtureCatalog.room("living-rect")
        let layout = try fixtureCatalog.layout(room: "living-rect", variant: "walkway-20-inches")
        let first = try ContractCoding.encoder.encode(RuleCatalog.standard.evaluate(room: room, layout: layout))
        let second = try ContractCoding.encoder.encode(RuleCatalog.standard.evaluate(room: room, layout: layout))
        #expect(first == second)
    }

    @Test func reportRoundTripsThroughJSON() throws {
        let report = try fixtureReport("living-rect", "sofa-through-wall")
        let data = try ContractCoding.encoder.encode(report)
        #expect(try ContractCoding.decoder.decode(RuleReport.self, from: data) == report)
    }

    @Test func severityEncodesWithATypeTag() throws {
        let soft = String(decoding: try ContractCoding.encoder.encode(Severity.soft(weight: 2)), as: UTF8.self)
        #expect(soft.contains(#""type" : "soft""#) && soft.contains(#""weight" : 2"#))
        let hard = String(decoding: try ContractCoding.encoder.encode(Severity.hard), as: UTF8.self)
        #expect(hard.contains(#""type" : "hard""#))
    }

    @Test func oneSidedRangesEncodeWithoutInfinity() throws {
        let measurement = RuleMeasurement(
            key: "clearWidth", name: "clear width", value: 0.5, unit: .meters, ideal: 0.91...Double.infinity,
            acceptable: 0.61...Double.infinity)
        let data = try ContractCoding.encoder.encode(measurement)
        #expect(!String(decoding: data, as: UTF8.self).contains("inf"))
        #expect(try ContractCoding.decoder.decode(RuleMeasurement.self, from: data) == measurement)
    }

    @Test func constantsQuoteTheSpecThresholds() {
        let constants = RuleConstants.standard
        #expect(constants.containmentTolerance == 0.01)
        #expect(constants.doorApproachDepth == 0.76)
        #expect(constants.fireplaceClearance == 0.91)
        #expect(constants.minimumPassageWidth == 0.61)
        #expect(constants.gridCellSize == 0.05)
        #expect(constants.accessPointOffset == 0.3)
        #expect(constants.wideBedWidth == 1.3)
    }

    @Test(arguments: [0.0, -1, .nan, 0.5])
    func cellSizeOutsideItsRangeFallsBackToFiveCentimeters(cellSize: Double) throws {
        var constants = RuleConstants.standard
        constants.gridCellSize = cellSize
        let room = try fixtureCatalog.room("living-rect")
        let layout = try fixtureCatalog.layout(room: "living-rect", variant: "good")
        let context = RuleContext(room: room, layout: layout, constants: constants)
        #expect(context.cellSize == 0.05)
        #expect(context.field.cellSize == 0.05)
        #expect(RuleCatalog.standard.evaluate(room: room, layout: layout, constants: constants).isValid)
    }

    @Test func accessPointsFollowTheSpec() throws {
        let context = try fixtureContext("living-rect", "good")
        let sofa = try #require(context.layout.item("sofa-1"))
        let sofaPoints = context.accessPoints.filter { $0.itemID == "sofa-1" }
        #expect(sofaPoints.count == 1)
        let front = sofa.footprint.frontEdge.midpoint + sofa.footprint.forward * 0.3
        #expect(isClose(try #require(sofaPoints.first).position, front))

        let bedroom = try fixtureContext("bedroom-rect", "good")
        #expect(bedroom.accessPoints.filter { $0.itemID == "bed-1" }.map(\.side).sorted() == [.left, .right])

        let dining = try fixtureContext("dining-rect", "good")
        let chair = try #require(dining.layout.items.first { $0.kind == .diningChair })
        let behind = chair.footprint.backEdge.midpoint - chair.footprint.forward * 0.3
        #expect(dining.accessPoints.filter { $0.itemID == chair.id }.map(\.position) == [behind])
    }

    @Test func narrowBedIsAccessedFromItsOpenSide() throws {
        let room = try fixtureCatalog.room("bedroom-rect")
        // A twin bed, head against wall-1, with its left side 0.1 m from wall-4.
        let bed = makeItem(
            id: "bed-1", kind: .bed, size: ItemSize(width: 0.99, depth: 2.03, height: 0.6),
            position: Vec2(x: 1.015, z: 0.595), yawDegrees: 90)
        let context = RuleContext(room: room, layout: makeLayout(items: [bed], roomID: room.id))
        let points = context.accessPoints.filter { $0.itemID == "bed-1" }
        #expect(points.count == 1)
        #expect(try #require(points.first).position.z > bed.position.z)
    }

    @Test func goldenReportsMatch() throws {
        let update = ProcessInfo.processInfo.environment["ATELIER_UPDATE_GOLDENS"] == "1"
        let expected = fixturesRoot.appendingPathComponent("expected")
        var checked = 0
        for room in fixtureCatalog.rooms() {
            for variant in fixtureCatalog.layouts(forRoom: room) {
                let data = Data(try goldenText(try fixtureReport(room, variant)).utf8)
                let url = expected.appendingPathComponent(room).appendingPathComponent("\(variant).report.json")
                if update {
                    try FileManager.default.createDirectory(
                        at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                    try data.write(to: url, options: .atomic)
                } else {
                    let golden = try Data(contentsOf: url)
                    #expect(
                        golden == data,
                        "\(room)/\(variant) differs from its golden; rerun with ATELIER_UPDATE_GOLDENS=1 if intended")
                }
                checked += 1
            }
        }
        #expect(checked >= 13)
    }

    @Test func goldenReportsAreSmall() throws {
        // Only the rule reports; the renderer's plan goldens have their own budget. 400 KB since the style samples
        // (decision 284), which added about 93 KB to the 280 KB before them; a rule's summary is one short line since
        // decision 295, which took the 75 goldens from about 373 KB to under 300 KB.
        let expected = fixturesRoot.appendingPathComponent("expected")
        let files = try FileManager.default.subpathsOfDirectory(atPath: expected.path)
            .filter { $0.hasSuffix(".report.json") }
        #expect(!files.isEmpty)
        let bytes = try files.reduce(0) { total, file in
            let attributes = try FileManager.default.attributesOfItem(
                atPath: expected.appendingPathComponent(file).path)
            return total + (attributes[.size] as? Int ?? 0)
        }
        #expect(bytes < 400_000, "the golden reports hold \(bytes) bytes")
    }
}
