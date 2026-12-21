import Foundation
import Testing

@testable import AtelierCore

/// A finding's identity: its rule, its telling key, its subject's IDs and its occurrence (decisions 1400 and 1401).
struct FindingIdentityTests {
    @Test func everyStandardRuleHasAPolicy() {
        let missing = RuleCatalog.standard.rules.map(\.id).filter {
            FindingIdentityPolicy.policy(for: $0, key: "") == nil
        }
        #expect(missing.isEmpty, "no policy for \(missing)")
    }

    @Test func anUnknownRuleHasNoPolicy() {
        #expect(FindingIdentityPolicy.policy(for: "notARule", key: "") == nil)
    }

    @Test func identitiesAreUniqueInEveryFixtureReport() throws {
        for room in fixtureCatalog.rooms() {
            for variant in fixtureCatalog.layouts(forRoom: room) {
                let identities = try fixtureReport(room, variant).findingIdentities.compactMap { $0 }
                #expect(Set(identities).count == identities.count, "\(room)/\(variant) repeats an identity")
            }
        }
    }

    @Test func everyApplicableFindingHasAnIdentityThatFindsIt() throws {
        let report = try fixtureReport("living-rect", "chair-in-door-swing")
        let identities = report.findingIdentities
        #expect(identities.count == report.findings.count)
        for (finding, identity) in zip(report.findings, identities) {
            if finding.status == .notApplicable {
                #expect(identity == nil)
            } else {
                let identity = try #require(identity, "\(finding.ruleID) has no identity")
                #expect(report.finding(identity) == finding)
            }
        }
    }

    @Test func aDoorSwingsIdentityIsItsOpening() throws {
        let report = try fixtureReport("living-rect", "chair-in-door-swing")
        let index = try #require(
            report.findings.firstIndex { $0.ruleID == "doorSwingClear" && $0.status == .fail })
        let finding = report.findings[index]
        #expect(!finding.itemIDs.isEmpty)
        let identity = try #require(report.findingIdentities[index])
        #expect(identity.ruleID == "doorSwingClear")
        #expect(identity.itemIDs == [])
        #expect(identity.openingIDs == finding.openingIDs)
        #expect(identity.openingIDs.count == 1)
        #expect(identity.key == "swingReach")
        #expect(identity.occurrence == 0)
    }

    @Test func aWideBedsTwoSidesDifferByOccurrence() throws {
        let layout = try fixtureCatalog.layout(room: "bedroom-rect", variant: "good")
        let bed = try #require(layout.items.first { $0.kind == .bed })
        #expect(bed.size.width >= RuleConstants.standard.wideBedWidth)
        let report = try fixtureReport("bedroom-rect", "good")
        let sides = zip(report.findings, report.findingIdentities)
            .filter { $0.0.ruleID == "passageConnectivity" && $0.0.itemIDs == [bed.id] }
            .compactMap(\.1)
        #expect(sides.count == 2)
        #expect(sides.map(\.occurrence) == [0, 1])
        var second = try #require(sides.last)
        second.occurrence = 0
        #expect(second == sides.first)
    }

    @Test func anIdentityHoldsWhenANeighborMoves() throws {
        let room = try fixtureCatalog.room("living-rect")
        var layout = try fixtureCatalog.layout(room: "living-rect", variant: "good")
        let before = RuleCatalog.standard.evaluate(room: room, layout: layout).findingIdentities.compactMap { $0 }
        let index = try #require(layout.items.firstIndex { $0.id == "coffee-table-1" })
        layout.items[index].position.x += 0.1
        let after = Set(RuleCatalog.standard.evaluate(room: room, layout: layout).findingIdentities.compactMap { $0 })
        let lost = before.filter { !after.contains($0) }
        #expect(lost.isEmpty, "lost \(lost)")
    }

    @Test func aHitSetIsNotPartOfTheIdentity() throws {
        let policy = try #require(FindingIdentityPolicy.policy(for: "doorSwingClear", key: "swingReach"))
        #expect(policy.items == .all(.accepted))
        #expect(policy.openings == .subject)
        let finding = RuleFinding(
            ruleID: "doorSwingClear", status: .fail, severity: .hard, itemIDs: ["b", "a"], openingIDs: ["door-1"],
            message: "")
        let identity = try #require(FindingIdentity(subjectOf: finding))
        #expect(identity.itemIDs == [])
        #expect(identity.openingIDs == ["door-1"])
    }

    @Test func theFirstItemIsTheSubjectWhereThePolicySays() throws {
        let finding = RuleFinding(
            ruleID: "diningClearance", status: .fail, severity: .soft(weight: 1), itemIDs: ["table-1", "chair-2"],
            message: "")
        #expect(FindingIdentity(subjectOf: finding)?.itemIDs == ["table-1"])
    }

    @Test func subjectIDsAreSorted() throws {
        let finding = RuleFinding(
            ruleID: "noOverlap", status: .fail, severity: .hard, itemIDs: ["sofa-1", "armchair-1"], message: "")
        #expect(FindingIdentity(subjectOf: finding)?.itemIDs == ["armchair-1", "sofa-1"])
    }

    @Test func floorCoverageReadsNoItems() throws {
        #expect(FindingIdentityPolicy.policy(for: "furnitureScale", key: "floorCoverage")?.items == .all(.unread))
        #expect(FindingIdentityPolicy.policy(for: "furnitureScale", key: "sofaToWall")?.items == .all(.subject))
    }

    @Test func theTellingMeasurementIsTheFirstOutsideItsRange() {
        let inside = RuleMeasurement(key: "a", name: "a", value: 1, unit: .meters, ideal: 1...2, acceptable: 0...3)
        let low = RuleMeasurement(key: "b", name: "b", value: 0.5, unit: .meters, ideal: 1...2, acceptable: 0...3)
        let outside = RuleMeasurement(key: "c", name: "c", value: 4, unit: .meters, ideal: 1...2, acceptable: 0...3)
        let bare = RuleMeasurement(key: "d", name: "d", value: 4, unit: .meters)
        func telling(_ measurements: [RuleMeasurement]) -> String? {
            RuleFinding(ruleID: "x", status: .pass, severity: .hard, measurements: measurements, message: "")
                .tellingMeasurement?.key
        }
        #expect(telling([inside, low, outside]) == "c")
        #expect(telling([inside, low]) == "b")
        #expect(telling([bare, inside]) == "a")
        #expect(telling([bare]) == "d")
        #expect(telling([]) == nil)
    }

    @Test func occurrenceIsLeftOutOfJSONAtZero() throws {
        var identity = FindingIdentity(
            ruleID: "doorSwingClear", key: "swingReach", itemIDs: [], openingIDs: ["door-1"], featureIDs: [],
            occurrence: 0)
        let json = try JSONSerialization.jsonObject(with: ContractCoding.encoder.encode(identity)) as? [String: Any]
        #expect(json?["occurrence"] == nil)
        #expect(
            try ContractCoding.decoder.decode(FindingIdentity.self, from: ContractCoding.encoder.encode(identity))
                == identity)
        identity.occurrence = 1
        let data = try ContractCoding.encoder.encode(identity)
        let encoded = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        #expect(encoded?["occurrence"] as? Int == 1)
        #expect(try ContractCoding.decoder.decode(FindingIdentity.self, from: data) == identity)
    }
}
