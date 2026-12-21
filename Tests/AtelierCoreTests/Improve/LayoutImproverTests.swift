import Foundation
import Testing

@testable import AtelierCore

/// `LayoutImprover` on the made-up `living-rect` layouts with failing soft findings (decision 271).
///
/// A debug build evaluates about twenty times slower than a release build, so `just test` runs one small search; the
/// rest run in the release stage of `just solver-targets` (`LayoutImproverReleaseTests`).
struct LayoutImproverTests {
    static let small = ImproveOptions(seed: 7, evaluationBudget: 150, workers: 1)

    static func input(_ variant: String) throws -> (PreparedRoom, Layout) {
        let room = try fixtureCatalog.room("living-rect")
        let layout = try fixtureCatalog.layout(room: "living-rect", variant: variant).validated(in: room)
        return (try PreparedRoom(room), layout)
    }

    static func locking(_ ids: Set<String>, in layout: Layout) -> Layout {
        var locked = layout
        for index in locked.items.indices where ids.contains(locked.items[index].id) {
            locked.items[index].locked = true
        }
        return locked
    }

    /// A locked rider holds its support in place: a moved support takes its riders with it.
    @Test func theSupportOfALockedRiderIsFixed() throws {
        let (room, layout) = try Self.input("no-lamps")
        let fixed = LayoutImprover.fixedItems(
            in: Self.locking(["tv-1"], in: layout), tolerance: room.constants.restingTolerance)
        #expect(fixed == ["tv-1", "tv-stand-1"])
        #expect(LayoutImprover.fixedItems(in: layout, tolerance: room.constants.restingTolerance).isEmpty)
    }

    /// One small search, with only the television locked: the result is valid and scores higher, neither the
    /// television nor its stand moves, and the same seed gives the same result.
    @Test func aSmallSearchKeepsItsPromises() throws {
        let (room, unlocked) = try Self.input("no-lamps")
        let layout = Self.locking(["tv-1"], in: unlocked)
        let before = RuleCatalog.standard.evaluate(prepared: room, layout: layout)
        let improvement = try #require(
            LayoutImprover.improve(prepared: room, layout: layout, profile: nil, options: Self.small))
        let report = RuleCatalog.standard.evaluate(prepared: room, layout: improvement.layout)
        #expect(report.isValid)
        #expect(report == improvement.report)
        #expect(improvement.reportBefore == before)
        #expect(report.softScore > before.softScore)
        #expect(improvement.evaluations <= Self.small.evaluationBudget)
        _ = try improvement.layout.validated(in: room.room)
        for id in ["tv-1", "tv-stand-1"] {
            #expect(improvement.layout.item(id) == layout.item(id), "\(id)")
        }
        #expect(!improvement.moves.isEmpty)
        #expect(improvement.moves.allSatisfy { !["tv-1", "tv-stand-1"].contains($0.itemID) })
        let again = LayoutImprover.improve(prepared: room, layout: layout, profile: nil, options: Self.small)
        #expect(again == improvement)
    }

    /// A layout with an item a person turned 15° off the room's directions is improved like any other (decision 1398).
    @Test func aFreeYawIsImprovedNotRefused() throws {
        let (room, input) = try Self.input("no-lamps")
        var layout = input
        let index = try #require(layout.items.firstIndex { $0.id == "armchair-1" })
        layout.items[index].yawDegrees = Angle.normalized(layout.items[index].yawDegrees + 15)
        let improvement = try #require(
            LayoutImprover.improve(prepared: room, layout: layout, profile: nil, options: Self.small))
        #expect(improvement.report.isValid)
        _ = try improvement.layout.validated(in: room.room)
    }

    @Test func aLayoutWithEveryItemLockedIsNotImproved() throws {
        let (room, layout) = try Self.input("no-lamps")
        let locked = Self.locking(Set(layout.items.map(\.id)), in: layout)
        #expect(LayoutImprover.improve(prepared: room, layout: locked, profile: nil, options: Self.small) == nil)
    }
}

/// The improver's slower properties, in the release stage of `just solver-targets`.
struct LayoutImproverReleaseTests {
    static let options = ImproveOptions.standard

    @Test(.enabled(if: SolverFixtures.isOptimized), arguments: ["no-focal-point", "no-lamps"])
    func theResultIsHardValidAndScoresHigher(variant: String) throws {
        let (room, layout) = try LayoutImproverTests.input(variant)
        let before = RuleCatalog.standard.evaluate(prepared: room, layout: layout)
        let improvement = try #require(
            LayoutImprover.improve(prepared: room, layout: layout, profile: nil, options: Self.options))
        #expect(improvement.report.isValid)
        #expect(improvement.report == RuleCatalog.standard.evaluate(prepared: room, layout: improvement.layout))
        #expect(improvement.report.softScore > before.softScore)
        #expect(!improvement.repaired)
        #expect(improvement.evaluations <= Self.options.evaluationBudget)
    }

    /// The result depends on the seed alone, never on the number of workers.
    @Test(.enabled(if: SolverFixtures.isOptimized))
    func theWorkersDoNotChangeTheResult() throws {
        let (room, layout) = try LayoutImproverTests.input("no-focal-point")
        var one = Self.options
        one.workers = 1
        var three = Self.options
        three.workers = 3
        let first = LayoutImprover.improve(prepared: room, layout: layout, profile: nil, options: one)
        #expect(first != nil)
        #expect(first == LayoutImprover.improve(prepared: room, layout: layout, profile: nil, options: three))
    }

    @Test(.enabled(if: SolverFixtures.isOptimized))
    func anInvalidLayoutIsRepairedFirst() throws {
        let (room, layout) = try LayoutImproverTests.input("chair-in-door-swing")
        #expect(!RuleCatalog.standard.evaluate(prepared: room, layout: layout).isValid)
        let improvement = try #require(
            LayoutImprover.improve(prepared: room, layout: layout, profile: nil, options: Self.options))
        #expect(improvement.repaired)
        #expect(improvement.report.isValid)
    }

    /// Under a profile, neither the score under it nor the score without deferrals, which the studio shows, falls.
    @Test(.enabled(if: SolverFixtures.isOptimized), arguments: ["classical-symmetry", "eclectic-bohemian"])
    func underAProfileNeitherScoreFalls(profile id: String) throws {
        let playbook = try Playbook.load(from: PlaybookTestSupport.repositoryPlaybook)
        let profile = try #require(playbook.profile(id: id))
        let (room, layout) = try LayoutImproverTests.input("no-lamps")
        let before = RuleCatalog.standard.evaluate(prepared: room, layout: layout, mode: .full, profile: profile)
        let improvement = try #require(
            LayoutImprover.improve(prepared: room, layout: layout, profile: profile, options: Self.options))
        #expect(improvement.report.isValid)
        #expect(improvement.report.softScore > before.softScore)
        let shownBefore = before.softScoreWithoutDeferrals ?? before.softScore
        let shownAfter = improvement.report.softScoreWithoutDeferrals ?? improvement.report.softScore
        #expect(shownAfter >= shownBefore)
    }
}
