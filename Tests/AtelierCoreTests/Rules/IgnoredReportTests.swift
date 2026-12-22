import Foundation
import Testing

@testable import AtelierCore

/// The engine with ignored findings: an ignored finding reads `ignored`, leaves the verdict and the score, and comes
/// back when it gets worse; the report keeps what it would be without ignores (decisions 1405 and 1407).
struct IgnoredReportTests {
    static let date = Date(timeIntervalSince1970: 1_800_000_000)

    static func encoded(_ value: some Encodable) throws -> Data {
        try ContractCoding.encoder.encode(value)
    }

    /// An ignore of the first finding of `rule` in `layout`'s report (under `profile`) that passes `test`.
    static func ignore(
        _ rule: RuleID, in room: PreparedRoom, _ layout: Layout, profile: DesignProfile? = nil,
        where test: (RuleFinding) -> Bool = { _ in true }
    ) throws -> IgnoredFinding {
        let report = RuleCatalog.standard.evaluate(prepared: room, layout: layout, profile: profile)
        let index = try #require(report.findings.firstIndex { $0.ruleID == rule && test($0) }, "no \(rule)")
        let identity = try #require(report.findingIdentities[index])
        let problems = FindingProblems.problems(
            of: report.findings[index], identity: identity, in: room, layout: layout)
        return try #require(
            IgnoredFinding(report.findings[index], identity: identity, problems: problems, note: nil, at: date))
    }

    static func livingRect(_ variant: String) throws -> (PreparedRoom, Layout) {
        let room = try PreparedRoom(fixtureCatalog.room("living-rect"))
        return (room, try fixtureCatalog.layout(room: "living-rect", variant: variant))
    }

    /// `living-rect/chair-in-door-swing` with its door-swing failure ignored.
    static func ignoredSwing() throws -> (PreparedRoom, Layout, IgnoredFinding) {
        let (room, plain) = try livingRect("chair-in-door-swing")
        let ignore = try Self.ignore("doorSwingClear", in: room, plain)
        var layout = plain
        layout.ignoredFindings = [ignore]
        return (room, layout, ignore)
    }

    @Test(arguments: fixtureCatalog.rooms())
    func noIgnoresGivesTheSameBytes(room name: String) throws {
        let room = try PreparedRoom(fixtureCatalog.room(name))
        for variant in fixtureCatalog.layouts(forRoom: name) {
            let layout = try fixtureCatalog.layout(room: name, variant: variant)
            for mode in [EvaluationMode.full, .scores, .hardOnly, .firstHardFailure] {
                let plain = RuleCatalog.standard.evaluate(prepared: room, layout: layout, mode: mode)
                let none = RuleCatalog.standard.evaluate(prepared: room, layout: layout, mode: mode, ignores: .none)
                let expected = try Self.encoded(plain)
                #expect(try Self.encoded(none) == expected, "\(name)/\(variant) in \(mode)")
                let text = String(decoding: expected, as: UTF8.self)
                for key in ["\"ignores\"", "softScoreWithoutIgnores", "isValidWithoutIgnores"] {
                    #expect(!text.contains(key), "\(name)/\(variant) in \(mode) holds \(key)")
                }
            }
        }
    }

    @Test func anIgnoredHardFailureLeavesTheLayoutValid() throws {
        let (room, layout, ignore) = try Self.ignoredSwing()
        let plain = RuleCatalog.standard.evaluate(prepared: room, layout: layout.withoutIgnoredFindings())
        let report = RuleCatalog.standard.evaluate(prepared: room, layout: layout)
        #expect(!plain.isValid)
        #expect(report.isValid)
        #expect(report.hardFailureCount == 0)
        #expect(report.isValidWithoutIgnores == false)
        #expect(report.softScoreWithoutIgnores == plain.softScore)
        #expect(report.ignores?.count == 1)
        #expect(report.ignores?.first == RuleIgnore(identity: ignore.identity, outcome: .ignored, score: nil))
        let finding = try #require(report.finding(ignore.identity))
        let before = try #require(plain.finding(ignore.identity))
        #expect(finding.status == .ignored)
        #expect(finding.measurements == before.measurements)
        #expect(finding.message == before.message)
        #expect(report.summaries.first { $0.ruleID == "doorSwingClear" }?.status == .ignored)
        // Only that finding changed.
        #expect(report.findings.count == plain.findings.count)
        for (now, then) in zip(report.findings, plain.findings) where now != then {
            #expect(now.ruleID == "doorSwingClear")
        }
    }

    @Test func anIgnoredSoftFindingLeavesTheScore() throws {
        let (room, plain) = try Self.livingRect("no-lamps")
        let ignore = try Self.ignore("lightingLayers", in: room, plain)
        var layout = plain
        layout.ignoredFindings = [ignore]
        let before = RuleCatalog.standard.evaluate(prepared: room, layout: plain)
        let report = RuleCatalog.standard.evaluate(prepared: room, layout: layout)
        // The weighted mean of the plain report's rule scores with `lightingLayers` left out.
        var weighted = 0.0
        var total = 0.0
        for summary in before.summaries where summary.ruleID != "lightingLayers" {
            guard let weight = summary.severity.weight, let score = summary.score else { continue }
            weighted += weight * score
            total += weight
        }
        #expect(abs(report.softScore - weighted / total) < 2e-4)
        #expect(report.softScore > before.softScore)
        #expect(report.softScoreWithoutIgnores == before.softScore)
        #expect(report.isValidWithoutIgnores == before.isValid)
        let summary = try #require(report.summaries.first { $0.ruleID == "lightingLayers" })
        #expect(summary.status == .ignored)
        #expect(summary.score == nil)
        let finding = try #require(report.finding(ignore.identity))
        #expect(finding.status == .ignored)
        #expect(report.ignores == [RuleIgnore(identity: ignore.identity, outcome: .ignored, score: finding.score)])
    }

    @Test func policyNoneIsTheReportWithoutIgnores() throws {
        let (room, layout, _) = try Self.ignoredSwing()
        for mode in [EvaluationMode.full, .scores, .hardOnly, .firstHardFailure] {
            let none = RuleCatalog.standard.evaluate(prepared: room, layout: layout, mode: mode, ignores: .none)
            let without = RuleCatalog.standard.evaluate(
                prepared: room, layout: layout.withoutIgnoredFindings(), mode: mode)
            #expect(try Self.encoded(none) == Self.encoded(without), "\(mode)")
        }
    }

    @Test func aWorseFindingFailsAndSaysSo() throws {
        let (room, ignored, ignore) = try Self.ignoredSwing()
        var layout = ignored
        let index = try #require(layout.items.firstIndex { $0.id == "armchair-1" })
        layout.items[index].position.z -= 0.08
        let report = RuleCatalog.standard.evaluate(prepared: room, layout: layout)
        let plain = RuleCatalog.standard.evaluate(prepared: room, layout: layout.withoutIgnoredFindings())
        let finding = try #require(report.finding(ignore.identity))
        let before = try #require(plain.finding(ignore.identity))
        #expect(finding.status == .fail)
        guard
            case .worse(let reason) = IgnoredFindings.verdict(
                ignore, on: before, identity: ignore.identity, problems: [], constants: .standard)
        else {
            Issue.record("the deeper chair is not worse")
            return
        }
        #expect(finding.message == before.message + " Worse than when you ignored it: \(reason).")
        #expect(report.ignores == [RuleIgnore(identity: ignore.identity, outcome: .worse, score: nil, reason: reason)])
        #expect(report.isValid == false)
        #expect(report.isValidWithoutIgnores == false)
        #expect(report.summaries.first { $0.ruleID == "doorSwingClear" }?.status == .fail)
        // In `.scores` messages are empty, and the sentence is not added.
        let scores = RuleCatalog.standard.evaluate(prepared: room, layout: layout, mode: .scores)
        #expect(scores.findings.allSatisfy { $0.message.isEmpty })
        #expect(scores.ignores?.first?.outcome == .worse)
    }

    @Test func anIgnoreWinsOverADeferral() throws {
        let (room, plain) = try DeferralTests.floatedSofa(0.70)
        let ignore = try Self.ignore("wallAnchoring", in: room, plain) { $0.itemIDs == ["sofa-1"] }
        var layout = plain
        layout.ignoredFindings = [ignore]
        let profile = DeferralTests.floatedTarget
        let deferred = RuleCatalog.standard.evaluate(prepared: room, layout: plain, profile: profile)
        #expect(deferred.finding(ignore.identity)?.status == .deferred)
        let report = RuleCatalog.standard.evaluate(prepared: room, layout: layout, profile: profile)
        let finding = try #require(report.finding(ignore.identity))
        #expect(finding.status == .ignored)
        #expect(report.findings.filter { $0.ruleID == "wallAnchoring" && $0.itemIDs == ["sofa-1"] }.count == 1)
        #expect(report.deferrals?.contains { $0.ruleID == "wallAnchoring" && $0.itemIDs == ["sofa-1"] } == false)
        #expect(report.deferrals?.count == (deferred.deferrals?.count ?? 0) - 1)
        #expect(report.softScoreWithoutIgnores == deferred.softScore)
        #expect(report.ignores == [RuleIgnore(identity: ignore.identity, outcome: .ignored, score: finding.score)])
    }

    /// A deferred finding that got worse is still the profile's to judge: it stays deferred, says so, and has a record.
    @Test func aWorseDeferredFindingStaysDeferred() throws {
        let (room, plain) = try DeferralTests.floatedSofa(0.70)
        var ignore = try Self.ignore("wallAnchoring", in: room, plain) { $0.itemIDs == ["sofa-1"] }
        ignore.score = 1
        var layout = plain
        layout.ignoredFindings = [ignore]
        let profile = DeferralTests.floatedTarget
        let before = RuleCatalog.standard.evaluate(prepared: room, layout: plain, profile: profile)
        let report = RuleCatalog.standard.evaluate(prepared: room, layout: layout, profile: profile)
        let finding = try #require(report.finding(ignore.identity))
        #expect(finding.status == .deferred)
        #expect(finding.message.contains(" Worse than when you ignored it: it scored 1.00 and now scores "))
        #expect(report.ignores?.map(\.outcome) == [.worse])
        #expect(report.deferrals == before.deferrals)
        #expect(report.softScore == before.softScore)
    }

    @Test func firstHardFailureSkipsAnIgnoredFailure() throws {
        let (room, layout, ignore) = try Self.ignoredSwing()
        let plain = RuleCatalog.standard.evaluate(
            prepared: room, layout: layout.withoutIgnoredFindings(), mode: .firstHardFailure)
        #expect(!plain.isValid)
        #expect(plain.summaries.count < RuleCatalog.standard.rules.filter { $0.severity == .hard }.count)
        let report = RuleCatalog.standard.evaluate(prepared: room, layout: layout, mode: .firstHardFailure)
        #expect(report.isValid)
        #expect(report.isValidWithoutIgnores == false)
        #expect(report.summaries.count == RuleCatalog.standard.rules.filter { $0.severity == .hard }.count)
        #expect(report.finding(ignore.identity)?.status == .ignored)
        let hardOnly = RuleCatalog.standard.evaluate(prepared: room, layout: layout, mode: .hardOnly)
        #expect(try Self.encoded(report) == Self.encoded(hardOnly))
    }

    /// An ignored failure does not stop the run, and an uncovered one after it still does, as the report's last finding.
    @Test func firstHardFailureStopsAtAnUncoveredFailureAfterAnIgnoredOne() throws {
        let (room, swing) = try Self.livingRect("chair-in-door-swing")
        let plain = try RepairIgnoreTests.overlappingTheSofa(swing)
        let ignore = try Self.ignore("noOverlap", in: room, plain) { $0.status == .fail }
        var layout = plain
        layout.ignoredFindings = [ignore]
        let report = RuleCatalog.standard.evaluate(prepared: room, layout: layout, mode: .firstHardFailure)
        #expect(!report.isValid)
        #expect(report.isValidWithoutIgnores == false)
        #expect(report.finding(ignore.identity)?.status == .ignored)
        #expect(report.failingHardRules == ["doorSwingClear"])
        #expect(report.findings.last?.ruleID == "doorSwingClear")
        #expect(report.findings.last?.status == .fail)
        #expect(report.summaries.last?.ruleID == "doorSwingClear")
        #expect(report.summaries.count < RuleCatalog.standard.rules.filter { $0.severity == .hard }.count)
    }

    /// The same within one rule: the plant's overlap is found after the ignored one and still stops the run.
    @Test func firstHardFailureStopsAtAnUncoveredFailureOfTheIgnoredRule() throws {
        let (room, plain) = try Self.livingRect("table-overlaps-sofa")
        let ignore = try Self.ignore("noOverlap", in: room, plain) { $0.status == .fail }
        var layout = plain
        layout.ignoredFindings = [ignore]
        let covered = RuleCatalog.standard.evaluate(prepared: room, layout: layout, mode: .firstHardFailure)
        #expect(covered.finding(ignore.identity)?.status == .ignored)
        #expect(!covered.failingHardRules.contains("noOverlap"))
        let shelf = try #require(layout.item("bookshelf-1"))
        let plant = try #require(layout.items.firstIndex { $0.id == "plant-1" })
        layout.items[plant].position = shelf.position
        let report = RuleCatalog.standard.evaluate(prepared: room, layout: layout, mode: .firstHardFailure)
        #expect(!report.isValid)
        #expect(report.finding(ignore.identity)?.status == .ignored)
        #expect(report.failingHardRules == ["noOverlap"])
        #expect(report.summaries.last?.ruleID == "noOverlap")
    }

    @Test func theSameInputGivesTheSameBytes() throws {
        let (room, layout, _) = try Self.ignoredSwing()
        let first = RuleCatalog.standard.evaluate(prepared: room, layout: layout)
        let second = RuleCatalog.standard.evaluate(room: try fixtureCatalog.room("living-rect"), layout: layout)
        #expect(try Self.encoded(first) == Self.encoded(second))
        #expect(first.ignores?.isEmpty == false)
    }

    /// An ignore that matches no finding now is dormant: it has no record, and the report is otherwise the plain one.
    @Test func aDormantIgnoreHasNoRecord() throws {
        let (room, ignored, _) = try Self.ignoredSwing()
        var moved = ignored
        let index = try #require(moved.items.firstIndex { $0.id == "armchair-1" })
        moved.items[index].position.z += 0.5
        var empty = ignored
        empty.items = []
        for layout in [moved, empty] {
            let plain = RuleCatalog.standard.evaluate(prepared: room, layout: layout.withoutIgnoredFindings())
            var report = RuleCatalog.standard.evaluate(prepared: room, layout: layout)
            #expect(report.ignores == [])
            #expect(report.softScoreWithoutIgnores == plain.softScore)
            #expect(report.isValidWithoutIgnores == plain.isValid)
            report.ignores = nil
            report.softScoreWithoutIgnores = nil
            report.isValidWithoutIgnores = nil
            #expect(report == plain)
        }
    }

    /// `balance` deferred in part still counts by the share not deferred; ignored, it leaves both scores.
    @Test func anIgnoredFindingDeferredInPartLeavesBothScores() throws {
        let (room, plain) = try Self.livingRect("everything-on-one-side")
        let ignore = try Self.ignore("balance", in: room, plain)
        var layout = plain
        layout.ignoredFindings = [ignore]
        let reading = try #require(GroupTendencies.symmetry(TendencyInput(layout: plain, room: room)))
        let profile = ProfileTestSupport.profile(
            tendencies: [Tendency(measure: .symmetry, minimum: reading + 0.05, maximum: nil)])
        let before = RuleCatalog.standard.evaluate(prepared: room, layout: plain, profile: profile)
        let share = try #require(before.deferrals?.first { $0.ruleID == "balance" }?.share)
        #expect(share > 0 && share < 1)
        let report = RuleCatalog.standard.evaluate(prepared: room, layout: layout, profile: profile)
        let summary = try #require(report.summaries.first { $0.ruleID == "balance" })
        #expect(summary.status == .ignored)
        #expect(summary.score == nil)
        #expect(report.deferrals?.contains { $0.ruleID == "balance" } == false)
        // Nothing else defers under this profile, so the two scores agree.
        #expect(report.softScore == report.softScoreWithoutDeferrals)
        #expect(report.softScoreWithoutIgnores == before.softScore)
    }
}
