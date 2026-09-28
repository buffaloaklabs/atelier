import AtelierCore
import AtelierDesigner
import Foundation
import Testing

@testable import AtelierEvals

struct EvalMetricsTests {
    private func outcome(
        _ caseID: String,
        model: String = "a",
        generated: Bool = true,
        hardValid: Bool = true,
        failures: [String: Int] = [:],
        softScore: Double? = 0.8,
        passed: Bool = true,
        latency: Double = 10,
        input: Int = 1000,
        output: Int = 200
    ) -> CaseOutcome {
        CaseOutcome(
            caseID: caseID, model: model, path: "direct", generated: generated, hardValid: hardValid,
            hardFailuresByRule: failures, softScore: generated ? softScore : nil,
            requiredZonesCovered: generated, requiredKindsPresent: generated, missingZones: [], missingKinds: [],
            droppedItems: 0, meetsThreshold: passed, passed: passed,
            record: GenerationRecord(
                model: model, path: "direct", startedAt: Date(timeIntervalSince1970: 1_790_000_000),
                latencySeconds: latency, inputTokens: input, outputTokens: output,
                failure: generated ? nil : transport("failed")),
            report: nil, rationale: nil)
    }

    @Test func metricsComputePassRateAndMeans() throws {
        let outcomes = [
            outcome("c1", softScore: 0.9, latency: 10, input: 1000, output: 100),
            outcome("c2", hardValid: false, failures: ["noOverlap": 2], softScore: 0.2, passed: false, latency: 30),
            outcome("c3", softScore: 0.7, passed: false, latency: 20, input: 3000, output: 300),
            outcome("c4", generated: false, hardValid: false, passed: false, latency: 5, input: 0, output: 0),
            outcome("c1", model: "b", softScore: 0.5, latency: 7),
        ]
        let summaries = EvalMetrics.summarize(outcomes)
        #expect(summaries.map(\.model) == ["a", "b"])
        let a = try #require(summaries.first)
        #expect(a.path == "direct")
        #expect(a.cases == 4)
        #expect(a.generated == 3)
        #expect(a.passed == 1)
        #expect(a.passRate == 0.25)
        #expect(a.hardValidRate == 0.5)
        #expect(a.coverageRate == 0.75)
        #expect(abs((a.meanSoftScore ?? 0) - 0.8) < 1e-9)
        #expect(a.hardFailuresByRule == ["noOverlap": 2])
        #expect(a.medianLatencySeconds == 20)
        let expectedInput: Double = 5000.0 / 3
        #expect(abs(a.meanInputTokens - expectedInput) < 1e-9)
        #expect(abs(a.meanOutputTokens - 200) < 1e-9)
        #expect(a.errors == 1)

        let b = try #require(summaries.last)
        #expect(b.cases == 1)
        #expect(b.passRate == 1)
        #expect(b.meanSoftScore == 0.5)
    }

    @Test func modelWithNoLayoutHasNoMeans() {
        let summary = EvalMetrics.summarize([outcome("c1", generated: false, passed: false)])
        #expect(summary.first?.meanSoftScore == nil)
        #expect(summary.first?.medianLatencySeconds == nil)
        #expect(summary.first?.meanInputTokens == 0)
    }
}
