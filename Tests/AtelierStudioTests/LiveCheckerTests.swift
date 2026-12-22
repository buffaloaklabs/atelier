import AtelierCore
import Foundation
import Synchronization
import Testing

@testable import AtelierStudio

/// Holds the first evaluation until `open()`, so later submissions arrive while it runs.
private final class Gate: Sendable {
    private let first = Mutex(true)
    private let semaphore = DispatchSemaphore(value: 0)

    func waitIfFirst() {
        let isFirst = first.withLock { isFirst in
            defer { isFirst = false }
            return isFirst
        }
        if isFirst { semaphore.wait() }
    }

    func open() {
        semaphore.signal()
    }
}

struct LiveCheckerTests {
    private let room: PreparedRoom
    /// `living-rect/good` at index 0, then with `armchair-1` moved 1 cm further along +x at each index.
    private let layouts: [Layout]

    init() throws {
        room = try PreparedRoom(fixtureCatalog.room("living-rect"))
        let good = try fixtureCatalog.layout(room: "living-rect", variant: "good")
        let start = try #require(good.item("armchair-1")).position
        var layouts = [good]
        for step in 1...5 {
            let position = Vec2(x: start.x - 0.01 * Double(step), z: start.z)
            let result = EditApplier.apply([.move(itemID: "armchair-1", position: position)], to: good, in: room)
            layouts.append(try #require(result.layout))
        }
        self.layouts = layouts
    }

    /// A drag into a closet is checked by the closet's own rules, and one into the wall before it fails (decision 1325).
    @Test func aDragIntoAClosetIsCheckedLive() async throws {
        let room = try PreparedRoom(fixtureCatalog.room("bedroom-closets"))
        let layout = try fixtureCatalog.layout(room: "bedroom-closets", variant: "dresser-in-walk-in")
        func check(_ position: Vec2) async throws -> RuleReport {
            let moved = EditApplier.apply(
                [.move(itemID: "dresser-2", position: position)], to: layout, in: room, placesInClosets: true)
            let dragged = try #require(moved.layout)
            let checker = LiveChecker(room: room, profile: nil)
            checker.submit(dragged, generation: 1)
            checker.finish()
            var last: LiveChecker.Check?
            for await check in checker.checks { last = check }
            return try #require(last).hard
        }
        #expect(try await check(Vec2(x: 1.375, z: -1.3)).isValid)
        let inWall = try await check(Vec2(x: 1.375, z: -0.05))
        #expect(!inWall.isValid)
        #expect(inWall.findings.contains { $0.ruleID == "containment" && $0.status == .fail })
    }

    @Test func theLastCheckIsForTheLastLayout() async throws {
        let gate = Gate()
        let room = room
        let layouts = layouts
        let evaluated = Mutex<[Int]>([])
        let checker = LiveChecker(policy: LivePolicy(softWhileDragging: true, softMode: .scores)) { layout, mode in
            gate.waitIfFirst()
            if let index = layouts.firstIndex(of: layout) { evaluated.withLock { $0.append(index) } }
            return RuleCatalog.standard.evaluate(prepared: room, layout: layout, mode: mode)
        }
        for generation in 1...5 { checker.submit(layouts[generation], generation: generation) }
        gate.open()
        checker.finish()
        var seen: [Int] = []
        var last: LiveChecker.Check?
        for await check in checker.checks {
            seen.append(check.generation)
            last = check
        }
        // The stream keeps only the newest check, so a reader that starts late may see 5 alone; the evaluations show
        // that 1 was checked and 2, 3 and 4 were dropped.
        #expect(seen == seen.sorted())
        #expect(Set(seen).isSubset(of: [1, 5]))
        #expect(evaluated.withLock { $0 } == [1, 5, 5])
        #expect(last?.generation == 5 && last?.soft != nil)
        #expect(last?.layout == layouts[5])
        #expect(last?.soft == RuleCatalog.standard.evaluate(prepared: room, layout: layouts[5], mode: .scores))
    }

    @Test func withoutSoftWhileDraggingOnlyHardRuns() async throws {
        let modes = Mutex<[EvaluationMode]>([])
        let room = room
        let checker = LiveChecker(policy: LivePolicy(softWhileDragging: false, softMode: .full)) { layout, mode in
            modes.withLock { $0.append(mode) }
            return RuleCatalog.standard.evaluate(prepared: room, layout: layout, mode: mode)
        }
        for generation in 1...3 { checker.submit(layouts[generation], generation: generation) }
        checker.finish()
        var checks: [LiveChecker.Check] = []
        for await check in checker.checks { checks.append(check) }
        #expect(!checks.isEmpty && checks.allSatisfy { $0.soft == nil })
        #expect(checks.last?.generation == 3)
        #expect(Set(modes.withLock { $0 }) == [.hardOnly])
    }

    @Test func theHardPassMatchesTheCatalog() async throws {
        let broken = try fixtureCatalog.layout(room: "living-rect", variant: "walkway-20-inches")
        let checker = LiveChecker(room: room, profile: nil)
        checker.submit(broken, generation: 1)
        checker.finish()
        var checks: [LiveChecker.Check] = []
        for await check in checker.checks { checks.append(check) }
        #expect(checks.map(\.generation) == [1])
        let expected = RuleCatalog.standard.evaluate(prepared: room, layout: broken, mode: .hardOnly)
        #expect(checks.first?.hard == expected)
        #expect(checks.first?.hard.isValid == false)
    }

    @Test func aSubmissionAfterFinishIsIgnored() async throws {
        let checker = LiveChecker(room: room, profile: nil)
        checker.finish()
        checker.submit(layouts[1], generation: 1)
        var count = 0
        for await _ in checker.checks { count += 1 }
        #expect(count == 0)
    }

    @Test func theStandardPolicyIsDecision250s() {
        #expect(LivePolicy.standard == LivePolicy(softWhileDragging: false, softMode: .full))
    }
}
