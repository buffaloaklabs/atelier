import AtelierCore
import AtelierDesigner
import Foundation
import Testing

@testable import AtelierEvals

/// The bake-off's report and its go tests (decision 787).
struct BakeoffReportTests {
    static let shipped = ["classical-symmetry", "eclectic-bohemian", "japandi", "mid-century-modern"]

    /// Made-up results: arm 1's precision per shipped profile, arm 3's, the sustained rate per hour, ABO's agreement
    /// with the owner and the models', and feature prints' taste share.
    static func results(
        arm1: [Double], arm3: Double = 0.4, perHour: Double = 400, abo: Double = 0.3, models: Double = 0.5,
        taste: Double = 0.3, profiles: [String] = shipped, labeledEach: Int = 20, labeled: [String: Int] = [:]
    ) -> BakeoffResults {
        let shipped = profiles
        func rate(_ share: Double) -> Rate { Rate(successes: Int((share * 100).rounded()), trials: 100) }
        let arm1Precision = Dictionary(uniqueKeysWithValues: zip(shipped, arm1.map(rate)))
        let arm3Precision = Dictionary(uniqueKeysWithValues: shipped.map { ($0, rate(arm3)) })
        var calls: [BakeoffCall] = []
        let base = Date(timeIntervalSince1970: 1_796_000_000)
        let invocation = UUID()
        for index in 0..<Int(perHour) {
            let start = base.addingTimeInterval(Double(index) * 3600 / perHour)
            let id = UUID()
            calls.append(
                BakeoffCall(
                    id: id, invocation: invocation, phase: .started, itemID: "x\(index)", arm: .photoAndText,
                    model: "pcc",
                    concurrency: 2, startedAt: start))
            calls.append(
                BakeoffCall(
                    id: id, invocation: invocation, phase: .ended, itemID: "x\(index)", arm: .photoAndText,
                    model: "pcc",
                    concurrency: 2, startedAt: start, endedAt: start, latencySeconds: 3))
        }
        // The last call ends an hour after the first started.
        calls[calls.count - 1].endedAt = base.addingTimeInterval(3600)
        return BakeoffResults(
            styleProfiles: shipped, profiles: shipped, labeled: 120,
            arms: [
                1: ArmResult(title: "Arm 1", precision: arm1Precision, taste: rate(0.4)).with(bestFit: rate(models)),
                2: ArmResult(title: "Arm 2").with(bestFit: rate(models)),
                3: ArmResult(title: "Arm 3", precision: arm3Precision).with(bestFit: rate(models)),
                5: ArmResult(title: "Arm 5", taste: rate(taste)),
            ],
            aboOwner: rate(abo), throughput: ["sustained": BakeoffMetrics.throughput(calls)],
            sustainedRun: "sustained",
            labeledPerProfile: Dictionary(uniqueKeysWithValues: shipped.map { ($0, labeled[$0] ?? labeledEach) }))
    }

    static func test(_ name: String, in results: BakeoffResults) -> Bool? {
        BakeoffReport.goTests(results).first { $0.name == name }?.met
    }

    @Test func goTestsMatchTheSpec() {
        // Proceed with A: 0.7 on three of four, and 10,000 in 56 hours (179 an hour or more).
        #expect(Self.test("Proceed with A", in: Self.results(arm1: [0.7, 0.8, 0.75, 0.2])) == true)
        #expect(Self.test("Proceed with A", in: Self.results(arm1: [0.7, 0.69, 0.75, 0.2])) == false)
        #expect(Self.test("Proceed with A", in: Self.results(arm1: [0.9, 0.9, 0.9, 0.9], perHour: 150)) == false)
        // Switch to B: quality passes, throughput fails.
        #expect(Self.test("Switch to B", in: Self.results(arm1: [0.9, 0.9, 0.9, 0.9], perHour: 150)) == true)
        #expect(Self.test("Switch to B", in: Self.results(arm1: [0.9, 0.9, 0.9, 0.9])) == false)
        // Drop photos: arm 3 within 0.05 of arm 1, pooled.
        #expect(Self.test("Drop photos", in: Self.results(arm1: [0.8, 0.8, 0.8, 0.8], arm3: 0.76)) == true)
        #expect(Self.test("Drop photos", in: Self.results(arm1: [0.8, 0.8, 0.8, 0.8], arm3: 0.74)) == false)
        // Lean on the feed's labels: ABO beats every model arm.
        #expect(Self.test("Lean on the feed's labels", in: Self.results(arm1: [0.5], abo: 0.6, models: 0.5)) == true)
        #expect(Self.test("Lean on the feed's labels", in: Self.results(arm1: [0.5], abo: 0.5, models: 0.5)) == false)
        // Stop and ask: no arm reaches 0.5.
        #expect(Self.test("Stop and ask the owner", in: Self.results(arm1: [0.4, 0.4, 0.4, 0.4], arm3: 0.3)) == true)
        #expect(Self.test("Stop and ask the owner", in: Self.results(arm1: [0.5, 0.5, 0.5, 0.5], arm3: 0.3)) == false)
        // Add C: half of "would consider" in the top third.
        #expect(Self.test("Add C as a taste term", in: Self.results(arm1: [0.5], taste: 0.5)) == true)
        #expect(Self.test("Add C as a taste term", in: Self.results(arm1: [0.5], taste: 0.49)) == false)
    }

    @Test func theBarIsThreeQuartersOfTheProfilesLabeledTenTimes() {
        let sixteen = (1...16).map { String(format: "made-up-%02d", $0) }
        // Sixteen profiles, each labeled often enough: twelve must reach 0.7.
        let twelve = Array(repeating: 0.8, count: 12) + Array(repeating: 0.2, count: 4)
        let eleven = Array(repeating: 0.8, count: 11) + Array(repeating: 0.2, count: 5)
        #expect(BakeoffReport.profilesNeeded(of: 16) == 12)
        #expect(Self.test("Proceed with A", in: Self.results(arm1: twelve, profiles: sixteen)) == true)
        #expect(Self.test("Proceed with A", in: Self.results(arm1: eleven, profiles: sixteen)) == false)
        // Five profiles labeled fewer than ten times leave eleven, of which nine (three quarters, rounded up) must.
        let sparse = Dictionary(uniqueKeysWithValues: sixteen.suffix(5).map { ($0, 9) })
        let nine = Array(repeating: 0.8, count: 9) + Array(repeating: 0.2, count: 7)
        let eight = Array(repeating: 0.8, count: 8) + Array(repeating: 0.2, count: 8)
        #expect(BakeoffReport.profilesNeeded(of: 11) == 9)
        #expect(Self.test("Proceed with A", in: Self.results(arm1: nine, profiles: sixteen, labeled: sparse)) == true)
        #expect(Self.test("Proceed with A", in: Self.results(arm1: eight, profiles: sixteen, labeled: sparse)) == false)
        let results = Self.results(arm1: nine, profiles: sixteen, labeled: sparse)
        #expect(BakeoffReport.gradedProfiles(results) == Array(sixteen.prefix(11)))
        // Four profiles, as before: three.
        #expect(BakeoffReport.profilesNeeded(of: 4) == 3)
        // No profile labeled ten times: not measured.
        #expect(Self.test("Proceed with A", in: Self.results(arm1: [0.9, 0.9, 0.9, 0.9], labeledEach: 9)) == nil)
    }

    @Test func reportNamesNoProduct() throws {
        let folder = try BakeoffTestSupport.folder()
        defer { try? FileManager.default.removeItem(at: folder.dataDirectory) }
        let sample = BakeoffTestSupport.sample
        try folder.write(sample, to: folder.sample)
        let labels = Dictionary(
            uniqueKeysWithValues: sample.products.prefix(30).map {
                (
                    $0.listing.itemID,
                    OwnerLabel(itemID: $0.listing.itemID, bestFit: "japandi", taste: .wouldConsider, labeledAt: Date())
                )
            })
        try folder.write(labels, to: folder.labels)
        let results = try BakeoffResults.compute(folder: folder, profiles: BakeoffTestSupport.profiles)
        #expect(results.labeled == 30)
        #expect(results.arms[4] != nil)
        let markdown = BakeoffReport.markdown(results)
        #expect(markdown.contains("## What would change the plan"))
        #expect(markdown.contains("japandi"))
        for product in sample.products {
            #expect(!markdown.contains(product.listing.itemID))
            if let name = product.listing.name { #expect(!markdown.contains(name)) }
        }
        #expect(!markdown.contains("Made-Up"))
        // No label carries an also fits, so the report has no such section.
        #expect(!markdown.contains("## Also fits"))
    }

    /// Claude's arm is graded beside `pcc`'s, and answers none of the plan's questions (decision 1885).
    @Test func reportGradesClaudesArm() throws {
        #expect(BakeoffArm.claude.withPhoto)
        #expect(BakeoffArm.claude.runs(on: "claude-code:made-up") && !BakeoffArm.claude.runs(on: "pcc"))
        #expect(BakeoffArm.photoAndText.runs(on: "pcc") && !BakeoffArm.photoAndText.runs(on: "claude-code:made-up"))
        var results = Self.results(arm1: [0.4, 0.4, 0.4, 0.4], arm3: 0.3)
        results.arms[6] = ArmResult(title: "Arm 6: Claude, photo and text", precision: results.arms[1]!.precision)
        #expect(BakeoffReport.markdown(results).contains("| Profile | Arm 1 | Arm 3 | Arm 6 |"))
        let better = Dictionary(uniqueKeysWithValues: Self.shipped.map { ($0, Rate(successes: 9, trials: 10)) })
        results.arms[6] = ArmResult(title: "Arm 6: Claude, photo and text", precision: better)
        #expect(Self.test("Stop and ask the owner", in: results) == true)
    }

    @Test func reportCountsAlsoFits() throws {
        let folder = try BakeoffTestSupport.folder()
        defer { try? FileManager.default.removeItem(at: folder.dataDirectory) }
        let sample = BakeoffTestSupport.sample
        try folder.write(sample, to: folder.sample)
        let tags: [[String]] = [["japandi", "eclectic-bohemian"], ["eclectic-bohemian"], [], ["made-up-personal"]]
        let labels = Dictionary(
            uniqueKeysWithValues: zip(sample.products.prefix(4), tags).map { product, tags in
                (
                    product.listing.itemID,
                    OwnerLabel(
                        itemID: product.listing.itemID, bestFit: nil, taste: .neutral, labeledAt: Date(),
                        alsoFits: tags)
                )
            })
        try folder.write(labels, to: folder.labels)
        let results = try BakeoffResults.compute(folder: folder, profiles: BakeoffTestSupport.profiles)
        #expect(results.alsoFitsCounts == ["japandi": 1, "eclectic-bohemian": 2, "made-up-personal": 1])
        let markdown = BakeoffReport.markdown(results)
        #expect(markdown.contains("## Also fits"))
        #expect(markdown.contains("| eclectic-bohemian | 2 |"))
        #expect(markdown.contains("| classical-symmetry | 0 |"))
        for product in sample.products { #expect(!markdown.contains(product.listing.itemID)) }
    }
}

extension ArmResult {
    func with(bestFit: Rate) -> ArmResult {
        var copy = self
        copy.bestFit = bestFit
        return copy
    }
}
