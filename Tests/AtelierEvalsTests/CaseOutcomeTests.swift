import AtelierCore
import AtelierDesigner
import Foundation
import Testing

@testable import AtelierEvals

struct CaseOutcomeTests {
    private let evalCase = EvalCase(
        id: "living-rect--test", room: "living-rect",
        brief: DesignBrief(
            text: "A media room.", roomType: .livingRoom, requiredZones: [.media], requiredKinds: [.sofa, .tv],
            keptItems: []),
        minimumSoftScore: 0.7)

    private func item(_ id: String, _ kind: FurnitureKind) -> PlacedItem {
        PlacedItem(
            id: id, kind: kind, name: id, size: ItemSize(width: 1, depth: 1, height: 1), position: Vec2(x: 1, z: 1),
            yawDegrees: 0, placedBy: .designer, zoneID: "media")
    }

    private func generated(
        kinds: [FurnitureKind] = [.sofa, .tv],
        zones: [ZonePurpose] = [.media],
        hardFailures: [RuleID] = [],
        softScore: Double = 0.8,
        failed: Bool = false
    ) -> GeneratedLayout {
        let record = GenerationRecord(
            model: "scripted", path: "direct", startedAt: Date(timeIntervalSince1970: 1_790_000_000),
            latencySeconds: 1.5, rawJSON: "{}", failure: failed ? transport("rate limited") : nil)
        guard !failed else { return GeneratedLayout(layout: nil, report: nil, record: record) }
        let layout = Layout(
            id: "proposal", roomID: "living-rect", name: "Test",
            items: kinds.enumerated().map { item("item-\($0.offset)", $0.element) },
            zones: [Zone(id: "media", purpose: .media)]
                + zones.filter { $0 != .media }.map { Zone(id: $0.rawValue, purpose: $0) },
            rationale: "Because it works.",
            provenance: LayoutProvenance(path: .direct, model: "scripted", createdAt: record.startedAt))
        let findings = hardFailures.map { rule in
            RuleFinding(
                ruleID: rule, status: .fail, severity: .hard, message: "broken",
                overlays: [Overlay(.segment(Segment(a: .zero, b: Vec2(x: 1, z: 0))), kind: .violation)])
        }
        let report = RuleReport(
            findings: findings, isValid: hardFailures.isEmpty, hardFailureCount: hardFailures.count,
            softScore: softScore, summaries: [])
        return GeneratedLayout(layout: layout, report: report, record: record, droppedItemIDs: ["ghost"])
    }

    @Test func outcomePassesOnlyWhenEveryCheckPasses() {
        let passing = CaseOutcome(evalCase: evalCase, generated: generated())
        #expect(passing.passed)
        #expect(passing.generated && passing.hardValid && passing.requiredZonesCovered && passing.requiredKindsPresent)
        #expect(passing.meetsThreshold)
        #expect(passing.softScore == 0.8)
        #expect(passing.droppedItems == 1)
        #expect(passing.rationale == "Because it works.")

        let failedCall = CaseOutcome(evalCase: evalCase, generated: generated(failed: true))
        #expect(!failedCall.generated && !failedCall.passed)
        #expect(failedCall.softScore == nil)
        #expect(failedCall.record.failure == transport("rate limited"))
        #expect(failedCall.transportFailed && failedCall.needsRetry)

        let invalid = CaseOutcome(
            evalCase: evalCase, generated: generated(hardFailures: ["noOverlap", "noOverlap", "containment"]))
        #expect(!invalid.hardValid && !invalid.passed)
        #expect(invalid.hardFailuresByRule == ["noOverlap": 2, "containment": 1])

        let zoneless = CaseOutcome(evalCase: evalCase, generated: generated(zones: []))
        #expect(zoneless.requiredZonesCovered)
        var needsReading = evalCase
        needsReading.brief.requiredZones = [.media, .reading]
        let uncovered = CaseOutcome(evalCase: needsReading, generated: generated())
        #expect(!uncovered.requiredZonesCovered && !uncovered.passed)
        #expect(uncovered.missingZones == ["reading"])
        // A zone of the right purpose that serves no item does not count.
        let emptyZone = CaseOutcome(evalCase: needsReading, generated: generated(zones: [.media, .reading]))
        #expect(!emptyZone.requiredZonesCovered && !emptyZone.passed)
        #expect(emptyZone.missingZones == ["reading"])

        let missingKind = CaseOutcome(evalCase: evalCase, generated: generated(kinds: [.sofa]))
        #expect(!missingKind.requiredKindsPresent && !missingKind.passed)

        let belowThreshold = CaseOutcome(evalCase: evalCase, generated: generated(softScore: 0.69))
        #expect(belowThreshold.hardValid && !belowThreshold.meetsThreshold && !belowThreshold.passed)
    }

    @Test func missingRequiredKindIsReported() {
        var needsMore = evalCase
        needsMore.brief.requiredKinds = [.sofa, .tv, .rug, .floorLamp]
        let outcome = CaseOutcome(evalCase: needsMore, generated: generated(kinds: [.sofa, .tv, .floorLamp]))
        #expect(!outcome.requiredKindsPresent)
        #expect(outcome.missingKinds == ["rug"])
    }

    @Test func anExpectedRuleWithNoApplicableFindingFailsTheCase() {
        var expecting = evalCase
        expecting.expectedRules = ["tvViewingDistance", "seatingFacesFocal"]
        var result = generated()
        result.report?.findings += [
            RuleFinding(ruleID: "tvViewingDistance", status: .pass, severity: .soft(weight: 2), message: "fine"),
            RuleFinding(
                ruleID: "seatingFacesFocal", status: .notApplicable, severity: .soft(weight: 3), message: "no seat"),
        ]
        let outcome = CaseOutcome(evalCase: expecting, generated: result)
        #expect(outcome.missingRules == ["seatingFacesFocal"])
        #expect(outcome.hardValid && outcome.meetsThreshold && !outcome.passed)

        let last = (result.report?.findings.count ?? 0) - 1
        result.report?.findings[last].status = .fail
        #expect(CaseOutcome(evalCase: expecting, generated: result).missingRules.isEmpty)
        #expect(CaseOutcome(evalCase: expecting, generated: result).passed)
    }

    @Test func aDeferredFindingDoesNotSatisfyAnExpectedRule() {
        var expecting = evalCase
        expecting.expectedRules = ["wallAnchoring"]
        var result = generated()
        result.report?.findings.append(
            RuleFinding(
                ruleID: "wallAnchoring", status: .deferred, severity: .soft(weight: 2), score: 0.2,
                message: "the floated sofa"))
        let outcome = CaseOutcome(evalCase: expecting, generated: result)
        #expect(outcome.missingRules == ["wallAnchoring"])
        #expect(!outcome.passed)
        // One applied finding beside the deferred one satisfies it.
        result.report?.findings.append(
            RuleFinding(ruleID: "wallAnchoring", status: .pass, severity: .soft(weight: 2), score: 1, message: "ok"))
        #expect(CaseOutcome(evalCase: expecting, generated: result).missingRules.isEmpty)
    }

    @Test func aRequiredKindInNoZoneIsReportedButDoesNotFailTheCase() {
        var result = generated()
        result.layout?.items[1].zoneID = nil
        let outcome = CaseOutcome(evalCase: evalCase, generated: result)
        #expect(outcome.unzonedKinds == ["tv"])
        // The prompt allows an item in no zone, so this is information, not a failure.
        #expect(outcome.requiredKindsPresent && outcome.passed)
        // One item of the kind in a zone is enough.
        let tv = PlacedItem(
            id: "tv-2", kind: .tv, name: "tv", size: ItemSize(width: 1, depth: 0.1, height: 0.6),
            position: Vec2(x: 2, z: 1), yawDegrees: 0, placedBy: .designer, zoneID: "media")
        result.layout?.items.append(tv)
        #expect(CaseOutcome(evalCase: evalCase, generated: result).unzonedKinds.isEmpty)
    }

    @Test func aZoneWithoutTheRequiredFocalPointFailsTheCase() {
        var facing = evalCase
        facing.requiredFocalPoints = [RequiredFocalPoint(purpose: .media, focalPoint: .item(id: "item-1"))]
        let without = CaseOutcome(evalCase: facing, generated: generated())
        #expect(without.missingFocalPoints == ["a media zone facing item item-1"])
        #expect(!without.passed)

        var result = generated()
        result.layout?.zones[0].focalPoint = .item(id: "item-1")
        let with = CaseOutcome(evalCase: facing, generated: result)
        #expect(with.missingFocalPoints.isEmpty)
        #expect(with.passed)
    }

    @Test func outcomeWrittenBeforeTheNewChecksDecodesWithNoneMissing() throws {
        let outcome = CaseOutcome(evalCase: evalCase, generated: generated())
        var object = try #require(
            try JSONSerialization.jsonObject(with: ContractCoding.encoder.encode(outcome)) as? [String: Any])
        object["missingRules"] = nil
        object["unzonedKinds"] = nil
        object["missingFocalPoints"] = nil
        let older = try JSONSerialization.data(withJSONObject: object)
        #expect(try ContractCoding.decoder.decode(CaseOutcome.self, from: older) == outcome)
    }

    @Test func outcomeWithoutAnAttemptReadsAsTheFirst() throws {
        var outcome = CaseOutcome(evalCase: evalCase, generated: generated(), attempt: 2)
        var object = try #require(
            try JSONSerialization.jsonObject(with: ContractCoding.encoder.encode(outcome)) as? [String: Any])
        object["attempt"] = nil
        let older = try JSONSerialization.data(withJSONObject: object)
        let decoded = try ContractCoding.decoder.decode(CaseOutcome.self, from: older)
        #expect(decoded.attempt == 1)
        outcome.attempt = 1
        #expect(decoded == outcome)
    }

    @Test func storedReportLeavesOutOverlays() throws {
        let outcome = CaseOutcome(evalCase: evalCase, generated: generated(hardFailures: ["noOverlap"]))
        let report = try #require(outcome.report)
        #expect(report.findings.count == 1)
        #expect(report.findings.allSatisfy { $0.overlays.isEmpty })
        let decoded = try ContractCoding.decoder.decode(CaseOutcome.self, from: ContractCoding.encoder.encode(outcome))
        #expect(decoded.report == report)
    }
}
