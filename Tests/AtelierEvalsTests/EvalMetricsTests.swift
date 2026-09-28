import AtelierCore
import AtelierDesigner
import Foundation
import Testing

@testable import AtelierEvals

struct EvalMetricsTests {
    private func outcome(
        _ caseID: String,
        model: String = "a",
        failure: GenerationRecord.Failure.Kind? = nil,
        hardValid: Bool = true,
        failures: [String: Int] = [:],
        softScore: Double? = 0.8,
        passed: Bool = true,
        latency: Double = 10,
        input: Int = 1000,
        output: Int = 200
    ) -> CaseOutcome {
        let generated = failure == nil
        return CaseOutcome(
            caseID: caseID, model: model, path: "direct", generated: generated, hardValid: generated && hardValid,
            hardFailuresByRule: failures, softScore: generated ? softScore : nil,
            requiredZonesCovered: generated, requiredKindsPresent: generated, missingZones: [], missingKinds: [],
            droppedItems: 0, meetsThreshold: generated && passed, passed: generated && passed,
            record: GenerationRecord(
                model: model, path: "direct", startedAt: Date(timeIntervalSince1970: 1_790_000_000),
                latencySeconds: latency, inputTokens: input, outputTokens: output,
                failure: failure.map { GenerationRecord.Failure(kind: $0, message: "failed") }),
            report: nil, rationale: nil)
    }

    @Test func metricsComputePassRateAndMeans() throws {
        let outcomes = [
            outcome("c1", softScore: 0.9, latency: 10, input: 1000, output: 100),
            outcome("c2", hardValid: false, failures: ["noOverlap": 2], softScore: 0.2, passed: false, latency: 30),
            outcome("c3", softScore: 0.7, passed: false, latency: 20, input: 3000, output: 300),
            // The model's own failure counts against it.
            outcome("c4", failure: .answer, latency: 5, input: 0, output: 0),
            // Failures that are not the model's doing are reported apart and left out of the rates.
            outcome("c5", failure: .transport, latency: 5, input: 0, output: 0),
            outcome("c6", failure: .setup, latency: 0, input: 0, output: 0),
            outcome("c1", model: "b", softScore: 0.5, latency: 7),
        ]
        let summaries = EvalMetrics.summarize(outcomes)
        #expect(summaries.map(\.model) == ["a", "b"])
        let a = try #require(summaries.first)
        #expect(a.path == "direct")
        #expect(a.cases == 6)
        #expect(a.scored == 4)
        #expect(a.generated == 3)
        #expect(a.passed == 1)
        #expect(a.hardValid == 2)
        #expect(a.covered == 3)
        #expect(a.transportErrors == 1)
        #expect(a.setupErrors == 1)
        #expect(a.passRate == 0.25)
        #expect(a.generatedRate == 0.75)
        #expect(a.hardValidRate == 0.5)
        #expect(a.coverageRate == 0.75)
        #expect(abs((a.meanSoftScore ?? 0) - 0.8) < 1e-9)
        #expect(a.hardFailuresByRule == ["noOverlap": 2])
        #expect(a.medianLatencySeconds == 20)
        let expectedInput: Double = 5000.0 / 3
        #expect(abs(a.meanInputTokens - expectedInput) < 1e-9)
        #expect(abs(a.meanOutputTokens - 200) < 1e-9)

        let b = try #require(summaries.last)
        #expect(b.cases == 1)
        #expect(b.passRate == 1)
        #expect(b.meanSoftScore == 0.5)
    }

    @Test func modelWithNoLayoutHasNoMeans() {
        let summary = EvalMetrics.summarize([outcome("c1", failure: .answer)])
        #expect(summary.first?.meanSoftScore == nil)
        #expect(summary.first?.medianLatencySeconds == nil)
        #expect(summary.first?.meanInputTokens == 0)
        #expect(summary.first?.passRate == 0)
    }

    @Test func modelWithOnlyTransportFailuresHasNoRates() {
        let summary = EvalMetrics.summarize([outcome("c1", failure: .transport), outcome("c2", failure: .setup)])
        #expect(summary.first?.scored == 0)
        #expect(summary.first?.passRate == nil)
        #expect(summary.first?.hardValidRate == nil)
    }

    @Test func rateTextNamesItsDenominator() {
        #expect(EvalMetrics.rateText(9, of: 14) == "9 of 14 (64%)")
        #expect(EvalMetrics.rateText(0, of: 0) == "0 of 0")
    }
}
