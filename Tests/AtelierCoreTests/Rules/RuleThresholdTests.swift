import Foundation
import Testing

@testable import AtelierCore

/// Measurement keys, the thresholds each rule declares, and the constants each rule reads.
struct RuleThresholdTests {
    @Test func measurementKeysAreStableAndFreeOfIDs() throws {
        let constants = RuleConstants.standard
        let declared = Dictionary(
            uniqueKeysWithValues: RuleCatalog.standard.rules.map { rule in
                (rule.id, Dictionary(uniqueKeysWithValues: rule.thresholds(constants).map { ($0.key, $0) }))
            })
        var seen: Set<String> = []
        for (name, room, layout) in try PreparedRoomTests.fixtureLayouts() {
            let ids = Set(
                layout.items.map(\.id) + room.openings.map(\.id) + room.fixedFeatures.map(\.id) + room.walls.map(\.id)
                    + layout.zones.map(\.id))
            let report = RuleCatalog.standard.evaluate(room: room, layout: layout)
            for finding in report.findings {
                for measurement in finding.measurements {
                    let label = "\(name) \(finding.ruleID) '\(measurement.name)'"
                    #expect(!measurement.key.isEmpty, "\(label)")
                    let threshold = declared[finding.ruleID]?[measurement.key]
                    #expect(threshold != nil, "\(label): key '\(measurement.key)' is not declared")
                    #expect(threshold?.unit == measurement.unit, "\(label)")
                    if let ideal = threshold?.ideal { #expect(measurement.ideal == ideal, "\(label): ideal") }
                    if let acceptable = threshold?.acceptable {
                        #expect(measurement.acceptable == acceptable, "\(label): acceptable")
                    }
                    #expect(measurement.knee == threshold?.knee, "\(label): knee")
                    #expect(!ids.contains { measurement.key.contains($0) }, "\(label): key '\(measurement.key)'")
                    #expect(measurement.key.allSatisfy { $0.isLetter }, "\(label): key '\(measurement.key)'")
                    seen.insert("\(finding.ruleID)/\(measurement.key)")
                }
            }
        }
        // Each rule declares each key once, and the fixtures use most of them.
        for rule in RuleCatalog.standard.rules {
            let keys = rule.thresholds(constants).map(\.key)
            #expect(Set(keys).count == keys.count, "\(rule.id): \(keys)")
        }
        #expect(seen.count >= 30, "\(seen.sorted())")
    }

    @Test func reportsWithoutKeysStillDecode() throws {
        let json = #"{"name": "overlap", "value": 0.2, "unit": "meters", "acceptable": {"min": 0, "max": 0.01}}"#
        let measurement = try ContractCoding.decoder.decode(RuleMeasurement.self, from: Data(json.utf8))
        #expect(measurement.key == "")
        #expect(measurement.name == "overlap" && measurement.value == 0.2)
        let keyed = RuleMeasurement(key: "overlap", name: "overlap", value: 0.2, unit: .meters)
        let text = String(decoding: try ContractCoding.encoder.encode(keyed), as: UTF8.self)
        #expect(text.contains(#""key" : "overlap""#))
        #expect(try ContractCoding.decoder.decode(RuleMeasurement.self, from: Data(text.utf8)) == keyed)
    }

    @Test func thresholdsEncodeRangesAsMeasurementsDo() throws {
        let threshold = RuleThreshold(
            key: "walkwayWidth", unit: .meters, ideal: nil, acceptable: 0.61...Double.infinity,
            constants: ["minimumPassageWidth"])
        let text = String(decoding: try ContractCoding.encoder.encode(threshold), as: UTF8.self)
        #expect(text.contains(#""acceptable" : {"#) && text.contains(#""min" : 0.61"#) && !text.contains("max"))
        #expect(try ContractCoding.decoder.decode(RuleThreshold.self, from: Data(text.utf8)) == threshold)
    }

    @Test func thePerturbationTableCoversEveryConstant() {
        #expect(
            RuleConstantsPerturbations.all.map(\.name).sorted() == RuleConstantsPerturbations.propertyNames.sorted())
        let known = Set(RuleConstantsPerturbations.propertyNames)
        for rule in RuleCatalog.standard.rules {
            for name in rule.constantsRead { #expect(known.contains(name), "\(rule.id) reads unknown '\(name)'") }
            for threshold in rule.thresholds(.standard) {
                for name in threshold.constants {
                    #expect(rule.constantsRead.contains(name), "\(rule.id)/\(threshold.key): '\(name)' not read")
                }
            }
        }
    }

    /// For each rule and each `RuleConstants` property: when the rule does not list the property in `constantsRead`,
    /// changing it changes none of the rule's findings on any fixture layout. Findings are compared in `.scores`
    /// mode (status, score, items, openings, features and measurements), which leaves out messages and overlays. A
    /// listed property that changes nothing on any fixture is printed, not failed.
    ///
    /// Every perturbation re-evaluates every layout, so by default it uses each room's `good` layout and the broken
    /// layouts that fail each hard rule and `windowBlocking`, since a good layout passes every hard rule without a
    /// measurement and cannot show a hard rule reading a constant (the M2 review's finding 11);
    /// `ATELIER_PERTURB_ALL_FIXTURES=1` uses every fixture layout.
    ///
    /// One test case per perturbation, so the cases run side by side within the test run's width like any other tests
    /// (`just test` leaves some cores free), where a task group inside one test would take every core.
    @Test(arguments: RuleConstantsPerturbations.all.map(\.name))
    func everyRuleDeclaresTheThresholdsItReads(perturbation name: String) throws {
        let perturbation = try #require(RuleConstantsPerturbations.all.first { $0.name == name })
        let perturbed = try PerturbedFixtures.shared.get()
        #expect(perturbed.all || perturbed.layouts.count == 10 + PerturbedFixtures.broken.count)
        var constants = RuleConstants.standard
        perturbation.apply(&constants)
        let changed = try PerturbedFixtures.findings(perturbed.layouts, constants)
        var changedRules: Set<RuleID> = []
        for (before, after) in zip(perturbed.baseline, changed) {
            for rule in RuleCatalog.standard.rules where before[rule.id] != after[rule.id] {
                changedRules.insert(rule.id)
            }
        }
        var unused: [String] = []
        for rule in RuleCatalog.standard.rules {
            let read = Set(rule.constantsRead)
            let changes = changedRules.contains(rule.id)
            #expect(!changes || read.contains(name), "\(rule.id) changes with \(name) but does not list it")
            if read.contains(name) && !changes { unused.append("\(rule.id)/\(name)") }
        }
        if !unused.isEmpty {
            print(
                "everyRuleDeclaresTheThresholdsItReads: listed but unchanged on every fixture: \(unused.joined(separator: ", "))"
            )
        }
    }

    /// The plan's tag names what a value measures from the measurement's key, not its name.
    @Test func valueNounReadsTheKey() {
        func noun(_ key: String, _ name: String = "anything", openings: [String] = []) -> String? {
            let measurement = RuleMeasurement(key: key, name: name, value: 0.1, unit: .meters)
            let finding = RuleFinding(
                ruleID: "containment", status: .fail, severity: .hard, openingIDs: openings,
                measurements: [measurement],
                message: "")
            return PlanSceneBuilder.valueNoun(of: measurement, in: finding)
        }
        #expect(noun("overlap") == "overlap")
        #expect(noun("outside") == "outside")
        #expect(noun("wallGap") == "off the wall")
        #expect(noun("openingOverlap", openings: ["window-1"]) == "over window-1")
        #expect(noun("walkwayWidth", "overlap") == nil)
        #expect(noun("", "overlap") == nil)
    }
}

/// The fixture layouts `everyRuleDeclaresTheThresholdsItReads` perturbs, and their findings under the standard
/// constants, made once per test run and shared by its cases.
private struct PerturbedFixtures: Sendable {
    typealias Findings = [[RuleID: [RuleFinding]]]

    static let broken: Set<String> = [
        "living-rect/table-overlaps-sofa", "living-l-shaped/ottoman-at-fireplace", "living-rect/walkway-20-inches",
        "living-rect/legroom-30-cm", "living-rect/sofa-through-wall", "living-rect/chair-in-door-swing",
        "living-rect/plant-in-door-approach", "living-dining-open/sideboard-on-column",
        "living-rect/bookshelf-blocks-window",
    ]

    static let shared = Result { () throws -> PerturbedFixtures in
        let all = ProcessInfo.processInfo.environment["ATELIER_PERTURB_ALL_FIXTURES"] == "1"
        let layouts = try PreparedRoomTests.fixtureLayouts().filter {
            all || $0.name.hasSuffix("/good") || broken.contains($0.name)
        }
        return PerturbedFixtures(all: all, layouts: layouts, baseline: try findings(layouts, .standard))
    }

    var all: Bool
    var layouts: [(name: String, room: Room, layout: Layout)]
    var baseline: Findings

    static func findings(_ layouts: [(name: String, room: Room, layout: Layout)], _ constants: RuleConstants) throws
        -> Findings
    {
        var prepared: [String: PreparedRoom] = [:]
        return try layouts.map { _, room, layout in
            let preparedRoom = try prepared[room.id] ?? PreparedRoom(room, constants: constants)
            prepared[room.id] = preparedRoom
            return Dictionary(
                grouping: RuleCatalog.standard.evaluate(prepared: preparedRoom, layout: layout, mode: .scores).findings,
                by: \.ruleID)
        }
    }
}
