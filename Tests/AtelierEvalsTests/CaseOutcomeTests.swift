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
