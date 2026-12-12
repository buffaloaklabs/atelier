import AtelierCore
import AtelierDesigner
import Foundation
import Testing

@testable import AtelierEvals

/// The bake-off's metrics (decision 787), over made-up judgments and labels.
struct BakeoffMetricsTests {
    static let order = ["made-up-a", "made-up-b", "made-up-c"]

    static func judgment(_ verdicts: [String: StyleVerdict], kind: FurnitureKind? = .sofa) -> StyleJudgment {
        StyleJudgment(
            verdicts: verdicts, kind: kind, notFurniture: kind == nil, materials: [], visualWeight: .light,
            legs: .exposed, ornament: .none, droppedMaterials: 0)
    }

    static func label(_ item: String, _ bestFit: String?, taste: Taste = .neutral) -> OwnerLabel {
        OwnerLabel(itemID: item, bestFit: bestFit, taste: taste, labeledAt: Date(timeIntervalSince1970: 0))
    }

    @Test func metricsGradeTheFirstPickWhenPresent() {
        let sets: [String: Set<String>] = ["one": ["made-up-a"], "two": []]
        var picked = Self.label("one", "made-up-b")
        picked.pickedBeforeReveal = true
        picked.firstPick = "made-up-a"
        // Changed to "None of these" after the reveal; the first pick was the judge's.
        var none = Self.label("two", "made-up-a")
        none.pickedBeforeReveal = true
        none.firstPick = nil
        let labels = ["one": picked, "two": none]
        #expect(BakeoffMetrics.bestFitAgreement(sets: sets, labels: labels) == Rate(successes: 2, trials: 2))
        #expect(
            BakeoffMetrics.precisionOfTypical(profile: "made-up-a", typical: sets, labels: labels)
                == Rate(successes: 1, trials: 1))
        // Without the reveal, the best fit is graded, as before.
        let plain = ["one": Self.label("one", "made-up-b"), "two": Self.label("two", "made-up-a")]
        #expect(BakeoffMetrics.bestFitAgreement(sets: sets, labels: plain) == Rate(successes: 0, trials: 2))
    }

    @Test func wilsonSevenOfTen() throws {
        let interval = try #require(BakeoffMetrics.wilson(successes: 7, trials: 10))
        #expect(abs(interval.lowerBound - 0.397) < 0.0005)
        #expect(abs(interval.upperBound - 0.892) < 0.0005)
    }

    @Test func wilsonZeroTrialsIsNil() {
        #expect(BakeoffMetrics.wilson(successes: 0, trials: 0) == nil)
        #expect(Rate(successes: 0, trials: 0).value == nil)
    }

    @Test func kappaOfEightInTen() throws {
        // Each rater says A five times and B five times; they agree eight times.
        let pairs: [(String?, String?)] =
            Array(repeating: ("A", "A"), count: 4) + Array(repeating: ("B", "B"), count: 4) + [("A", "B"), ("B", "A")]
        #expect(abs(try #require(BakeoffMetrics.kappa(pairs)) - 0.6) < 1e-9)
        // None is a category of its own.
        let withNone: [(String?, String?)] = [(nil, nil), ("A", "A"), (nil, "A"), ("A", nil)]
        #expect(BakeoffMetrics.kappa(withNone) == 0)
        #expect(BakeoffMetrics.kappa([]) == nil)
    }

    @Test func typicalOverridesCompatible() {
        let judgment = Self.judgment(["made-up-a": .compatible, "made-up-b": .typical, "made-up-c": .typical])
        #expect(BakeoffMetrics.bestFit(judgment, profileOrder: Self.order) == ["made-up-b", "made-up-c"])
        #expect(BakeoffMetrics.choice(judgment, profileOrder: Self.order) == "made-up-b")
        let compatible = Self.judgment(["made-up-a": .compatible, "made-up-b": .off, "made-up-c": .compatible])
        #expect(BakeoffMetrics.bestFit(compatible, profileOrder: Self.order) == ["made-up-a", "made-up-c"])
    }

    @Test func noneMatchesAnEmptySet() {
        let off = Self.judgment(["made-up-a": .off, "made-up-b": .off, "made-up-c": .off])
        let sets = ["1": BakeoffMetrics.bestFit(off, profileOrder: Self.order), "2": ["made-up-a"]]
        let labels = ["1": Self.label("1", nil), "2": Self.label("2", nil), "3": Self.label("3", "made-up-a")]
        #expect(BakeoffMetrics.bestFitAgreement(sets: sets, labels: labels) == Rate(successes: 1, trials: 2))
        #expect(BakeoffMetrics.choice(off, profileOrder: Self.order) == nil)
    }

    @Test func precisionWithNothingCalledTypicalIsNoRate() {
        let labels = ["1": Self.label("1", "made-up-a"), "2": Self.label("2", "made-up-b")]
        let typical: [String: Set<String>] = ["1": ["made-up-a"], "2": ["made-up-a"]]
        #expect(
            BakeoffMetrics.precisionOfTypical(profile: "made-up-a", typical: typical, labels: labels)
                == Rate(successes: 1, trials: 2))
        let none = BakeoffMetrics.precisionOfTypical(profile: "made-up-c", typical: typical, labels: labels)
        #expect(none.trials == 0)
        let results = BakeoffResults(
            shippedProfiles: ["made-up-c"], profiles: ["made-up-c"], labeled: 2,
            arms: [1: ArmResult(title: "Arm 1", precision: ["made-up-c": none])],
            aboOwner: Rate(successes: 0, trials: 0))
        let markdown = BakeoffReport.markdown(results)
        #expect(markdown.contains("| made-up-c | none called typical |"))
    }

    @Test func consistencyCountsChangedVerdicts() {
        let first = ["1": Self.judgment(["made-up-a": .typical, "made-up-b": .off])]
        let second = [
            "1": Self.judgment(["made-up-a": .compatible, "made-up-b": .off]),
            "2": Self.judgment(["made-up-a": .off]),
        ]
        #expect(BakeoffMetrics.consistency(first: first, second: second) == Rate(successes: 1, trials: 2))
    }

    @Test func tasteUsesThePersonalProfileWhenPresent() {
        let judgment = Self.judgment(["made-up-a": .typical, "made-up-personal": .off])
        #expect(BakeoffMetrics.tasteScore(judgment, personalProfile: "made-up-personal") == 0)
        #expect(BakeoffMetrics.tasteScore(judgment, personalProfile: nil) == 1)
        let scores = ["1": 1.0, "2": 0.5, "3": 0.0, "4": 0.0, "5": 0.0, "6": 0.0]
        let labels = [
            "1": Self.label("1", nil, taste: .wouldConsider), "2": Self.label("2", nil, taste: .neutral),
            "3": Self.label("3", nil, taste: .wouldConsider), "4": Self.label("4", nil, taste: .wouldNot),
            "5": Self.label("5", nil, taste: .wouldNot), "6": Self.label("6", nil, taste: .neutral),
        ]
        // The top third is "1" and "2"; one of the two "would consider" is in it.
        #expect(BakeoffMetrics.tasteTopThird(scores: scores, labels: labels) == Rate(successes: 1, trials: 2))
    }

    @Test func tiesAtTheEdgeShareTheTopThird() {
        // Six products, two places; four tie at the top, two of them "would consider": one expected in the top third.
        let scores = ["a": 1.0, "b": 1.0, "c": 1.0, "d": 1.0, "e": 0.0, "f": 0.0]
        let labels = [
            "a": Self.label("a", nil, taste: .wouldConsider), "b": Self.label("b", nil, taste: .neutral),
            "c": Self.label("c", nil, taste: .neutral), "d": Self.label("d", nil, taste: .wouldConsider),
            "e": Self.label("e", nil, taste: .wouldNot), "f": Self.label("f", nil, taste: .wouldNot),
        ]
        #expect(BakeoffMetrics.tasteTopThird(scores: scores, labels: labels) == Rate(successes: 1, trials: 2))
    }

    @Test func printScoresLeaveOneOut() {
        let prints: [String: [Float]] = ["1": [0, 0], "2": [0, 1], "3": [5, 5]]
        let labels = [
            "1": Self.label("1", nil, taste: .wouldConsider), "2": Self.label("2", nil, taste: .wouldConsider),
            "3": Self.label("3", nil, taste: .wouldNot),
        ]
        let scores = BakeoffMetrics.printScores(prints: prints, labels: labels)
        #expect(scores["1"] == -1)
        #expect(scores["2"] == -1)
        #expect(abs((scores["3"] ?? 0) + Double(Float(41).squareRoot())) < 1e-6)
    }

    static func call(
        _ index: Int, start: TimeInterval, latency: Double, error: JudgeErrorKind? = nil, invocation: Int = 1
    ) -> [BakeoffCall] {
        let id = UUID()
        let base = Date(timeIntervalSince1970: 1_796_000_000)
        let started = BakeoffCall(
            id: id, invocation: UUID(uuidString: String(format: "00000000-0000-0000-0000-%012d", invocation))!,
            phase: .started,
            itemID: "item-\(index)", arm: .photoAndText, model: "pcc", concurrency: 1,
            startedAt: base.addingTimeInterval(start))
        var ended = started
        ended.phase = .ended
        ended.endedAt = base.addingTimeInterval(start + latency)
        ended.latencySeconds = latency
        ended.errorKind = error
        return [started, ended]
    }

    @Test func throughputPercentiles() throws {
        var calls: [BakeoffCall] = []
        for index in 0..<20 { calls += Self.call(index, start: Double(index) * 10, latency: Double(index + 1)) }
        let throughput = BakeoffMetrics.throughput(calls)
        #expect(throughput.calls == 20)
        #expect(throughput.judged == 20)
        #expect(throughput.medianLatency == 10)
        #expect(throughput.p95Latency == 19)
        // One window, cut short at 210 s, scaled by its own length.
        #expect(throughput.callsPerHourByWindow == [20 / (210.0 / 3600)])
        #expect(throughput.recovered == nil)
    }

    @Test func throttlesAreTimed() {
        var calls = Self.call(0, start: 0, latency: 1)
        calls += Self.call(1, start: 60, latency: 1, error: .rateLimited)
        calls += Self.call(2, start: 180, latency: 1)
        let throughput = BakeoffMetrics.throughput(calls)
        #expect(throughput.firstThrottleAfter == 61)
        #expect(throughput.throttleLasted == 120)
        #expect(throughput.recovered == true)
        #expect(abs((throughput.errorsPerHundred[.rateLimited] ?? 0) - 100.0 / 3) < 1e-9)
    }

    @Test func projectionForTenThousand() {
        // 120 judgments over an hour: 10,000 take 83.3 hours.
        var calls: [BakeoffCall] = []
        for index in 0..<120 { calls += Self.call(index, start: Double(index) * 30, latency: 0) }
        calls += Self.call(120, start: 3600, latency: 0, error: .network)
        let throughput = BakeoffMetrics.throughput(calls)
        #expect(abs((throughput.sustainedPerHour ?? 0) - 120) < 1e-9)
        #expect(abs((throughput.projectedHours(for: 10_000) ?? 0) - 10_000.0 / 120) < 1e-9)
        #expect(throughput.callsPerHourByWindow.count == 4)
    }

    @Test func theGapBetweenInvocationsIsNotRunningTime() {
        // Two invocations of 60 judgments in half an hour each, ten hours apart: 120 an hour, not about 11.
        var calls: [BakeoffCall] = []
        for index in 0..<60 { calls += Self.call(index, start: Double(index) * 30, latency: 30) }
        for index in 0..<60 {
            calls += Self.call(60 + index, start: 36_000 + Double(index) * 30, latency: 30, invocation: 2)
        }
        let throughput = BakeoffMetrics.throughput(calls)
        #expect(abs((throughput.sustainedPerHour ?? 0) - 120) < 1e-9)
        #expect(throughput.callsPerHourByWindow == [120, 120, 120, 120])
    }
}
