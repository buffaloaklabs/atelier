import Foundation
import Testing

@testable import AtelierCore

/// `LayoutImprover` on the made-up `living-rect` layouts with failing soft findings (decision 271).
struct LayoutImproverTests {
    static let options = ImproveOptions(seed: 7, evaluationBudget: 200, workers: 1)

    static func input(_ variant: String) throws -> (PreparedRoom, Layout) {
        let room = try fixtureCatalog.room("living-rect")
        let layout = try fixtureCatalog.layout(room: "living-rect", variant: variant).validated(in: room)
        return (try PreparedRoom(room), layout)
    }

    @Test(arguments: ["no-focal-point", "no-lamps"])
    func theResultIsHardValidAndScoresHigher(variant: String) throws {
        let (room, layout) = try Self.input(variant)
        let before = RuleCatalog.standard.evaluate(prepared: room, layout: layout)
        let improvement = try #require(
            LayoutImprover.improve(prepared: room, layout: layout, profile: nil, options: Self.options))
        let report = RuleCatalog.standard.evaluate(prepared: room, layout: improvement.layout)
        #expect(report.isValid)
        #expect(report == improvement.report)
        #expect(improvement.reportBefore == before)
        #expect(report.softScore > before.softScore)
        #expect(!improvement.moves.isEmpty)
        #expect(!improvement.repaired)
        #expect(improvement.evaluations <= Self.options.evaluationBudget)
        _ = try improvement.layout.validated(in: room.room)
    }

    @Test func lockedItemsNeverMove() throws {
        let (room, unlocked) = try Self.input("no-focal-point")
        // The items the unlocked climb moves, locked.
        let free = try #require(
            LayoutImprover.improve(prepared: room, layout: unlocked, profile: nil, options: Self.options))
        var layout = unlocked
        let moved = Set(free.moves.map(\.itemID))
        for index in layout.items.indices where moved.contains(layout.items[index].id) {
            layout.items[index].locked = true
        }
        let improvement = LayoutImprover.improve(prepared: room, layout: layout, profile: nil, options: Self.options)
        for item in layout.items where item.locked {
            #expect(improvement?.layout.item(item.id) ?? item == item, "\(item.id)")
        }
        #expect(improvement.map { $0.moves.allSatisfy { !moved.contains($0.itemID) } } ?? true)
    }

    @Test func aLayoutWithEveryItemLockedIsNotImproved() throws {
        var (room, layout) = try Self.input("no-lamps")
        for index in layout.items.indices { layout.items[index].locked = true }
        #expect(LayoutImprover.improve(prepared: room, layout: layout, profile: nil, options: Self.options) == nil)
        _ = room
    }

    @Test func theSameSeedGivesTheSameResult() throws {
        let (room, layout) = try Self.input("no-focal-point")
        let first = LayoutImprover.improve(prepared: room, layout: layout, profile: nil, options: Self.options)
        var wider = Self.options
        wider.workers = 3
        let second = LayoutImprover.improve(prepared: room, layout: layout, profile: nil, options: wider)
        #expect(first != nil)
        #expect(first?.layout == second?.layout)
        #expect(first?.moves == second?.moves)
    }

    @Test func anInvalidLayoutIsRepairedFirst() throws {
        let (room, layout) = try Self.input("chair-in-door-swing")
        #expect(!RuleCatalog.standard.evaluate(prepared: room, layout: layout).isValid)
        let improvement = try #require(
            LayoutImprover.improve(prepared: room, layout: layout, profile: nil, options: Self.options))
        #expect(improvement.repaired)
        #expect(improvement.report.isValid)
    }
}
