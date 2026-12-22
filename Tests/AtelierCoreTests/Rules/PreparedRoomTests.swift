import Foundation
import Testing

@testable import AtelierCore

/// A room prepared once and layouts evaluated against it, in each `EvaluationMode`.
struct PreparedRoomTests {
    /// Every fixture layout with its room, by name.
    static func fixtureLayouts() throws -> [(name: String, room: Room, layout: Layout)] {
        try fixtureCatalog.rooms().flatMap { name in
            let room = try fixtureCatalog.room(name)
            return try fixtureCatalog.layouts(forRoom: name).map { variant in
                ("\(name)/\(variant)", room, try fixtureCatalog.layout(room: name, variant: variant))
            }
        }
    }

    static func encoded(_ report: RuleReport) throws -> Data {
        try ContractCoding.encoder.encode(report)
    }

    @Test func preparedEvaluationEqualsPlainEvaluation() throws {
        var prepared: [String: PreparedRoom] = [:]
        for (name, room, layout) in try Self.fixtureLayouts() {
            let preparedRoom = try prepared[room.id] ?? PreparedRoom(room)
            prepared[room.id] = preparedRoom
            let plain = RuleCatalog.standard.evaluate(room: room, layout: layout)
            let fromPrepared = RuleCatalog.standard.evaluate(prepared: preparedRoom, layout: layout)
            #expect(try Self.encoded(fromPrepared) == Self.encoded(plain), "\(name)")
            // A context checks every item against the room, so one in a closet would fail (decision 1315).
            guard ClosetRegions.closetItems(of: layout, in: room).isEmpty else { continue }
            let fromContext = RuleCatalog.standard.evaluate(
                context: RuleContext(prepared: preparedRoom, layout: layout))
            #expect(try Self.encoded(fromContext) == Self.encoded(plain), "\(name)")
        }
    }

    @Test func scoresModeMatchesFullModeScores() throws {
        for (name, room, layout) in try Self.fixtureLayouts() {
            let prepared = try PreparedRoom(room)
            let full = RuleCatalog.standard.evaluate(prepared: prepared, layout: layout)
            let scores = RuleCatalog.standard.evaluate(prepared: prepared, layout: layout, mode: .scores)
            #expect(scores.isValid == full.isValid, "\(name)")
            #expect(scores.softScore == full.softScore, "\(name)")
            #expect(scores.hardFailureCount == full.hardFailureCount, "\(name)")
            #expect(scores.summaries == full.summaries, "\(name)")
            #expect(scores.findings.count == full.findings.count, "\(name)")
            for (a, b) in zip(scores.findings, full.findings) {
                #expect(a.ruleID == b.ruleID && a.status == b.status && a.score == b.score, "\(name) \(b.ruleID)")
                #expect(a.measurements == b.measurements, "\(name) \(b.ruleID)")
                #expect(a.message.isEmpty && a.overlays.isEmpty, "\(name) \(b.ruleID): \(a.message)")
            }
        }
    }

    @Test func hardOnlyReportsEveryHardFinding() throws {
        let hardRules = RuleCatalog.standard.rules.filter { $0.severity == .hard }.map(\.id)
        for (name, room, layout) in try Self.fixtureLayouts() {
            let prepared = try PreparedRoom(room)
            let full = RuleCatalog.standard.evaluate(prepared: prepared, layout: layout)
            let hard = RuleCatalog.standard.evaluate(prepared: prepared, layout: layout, mode: .hardOnly)
            #expect(hard.findings == full.findings.filter { $0.severity == .hard }, "\(name)")
            #expect(hard.summaries.map(\.ruleID) == hardRules, "\(name)")
            #expect(hard.summaries == full.summaries.filter { $0.severity == .hard }, "\(name)")
            #expect(hard.isValid == full.isValid && hard.hardFailureCount == full.hardFailureCount, "\(name)")
            #expect(hard.softScore == 0, "\(name)")
        }
    }

    @Test func firstHardFailureStopsAtTheFirst() throws {
        var invalid = 0
        for (name, room, layout) in try Self.fixtureLayouts() {
            let prepared = try PreparedRoom(room)
            let full = RuleCatalog.standard.evaluate(prepared: prepared, layout: layout)
            let first = RuleCatalog.standard.evaluate(prepared: prepared, layout: layout, mode: .firstHardFailure)
            #expect(first.isValid == full.isValid, "\(name)")
            #expect(first.softScore == 0, "\(name)")
            let failures = first.findings.filter { $0.status == .fail }
            guard let expected = full.findings.first(where: { $0.severity == .hard && $0.status == .fail }) else {
                #expect(failures.isEmpty, "\(name)")
                continue
            }
            invalid += 1
            #expect(failures == [expected], "\(name): \(failures.map(\.ruleID))")
            #expect(first.hardFailureCount == 1, "\(name)")
            #expect(first.findings.last == expected, "\(name)")
            let rulesRun = first.summaries.map(\.ruleID)
            #expect(rulesRun.last == expected.ruleID, "\(name): \(rulesRun)")
            #expect(first.summaries.allSatisfy { $0.severity == .hard }, "\(name)")
        }
        #expect(invalid > 5)
    }

    @Test(arguments: [EvaluationMode.full, .hardOnly, .firstHardFailure, .scores])
    func emptyLayoutIsNotApplicableInEveryMode(mode: EvaluationMode) throws {
        let room = try fixtureCatalog.room("living-rect")
        let report = RuleCatalog.standard.evaluate(
            prepared: try PreparedRoom(room), layout: makeLayout(roomID: room.id), mode: mode)
        #expect(!report.findings.isEmpty)
        #expect(report.findings.allSatisfy { $0.status == .notApplicable })
        #expect(report.isValid)
        let expectedRules = RuleCatalog.standard.rules.filter { mode.runsSoftRules || $0.severity == .hard }
        #expect(report.summaries.map(\.ruleID) == expectedRules.map(\.id))
    }

    /// 100 layouts made by moving `living-rect` and `living-dining-open` fixtures' items a little, each evaluated one by
    /// one with a fresh context, and against one `PreparedRoom` per room from 3 concurrent tasks: enough to share the
    /// preparations between threads, and few enough that the test stays near the test run's width (`just test`).
    @Test func preparedRoomIsReusedAcrossLayouts() async throws {
        var generator = ContactContinuityTests.SeededGenerator(state: 42)
        var cases: [(room: Room, layout: Layout)] = []
        let rooms = ["living-rect", "living-dining-open"]
        for index in 0..<100 {
            let name = rooms[index % rooms.count]
            let room = try fixtureCatalog.room(name)
            let variants = fixtureCatalog.layouts(forRoom: name)
            var layout = try fixtureCatalog.layout(room: name, variant: variants[index % variants.count])
            layout.items = layout.items.map { item in
                var item = item
                item.position.x += Double.random(in: -0.1...0.1, using: &generator)
                item.position.z += Double.random(in: -0.1...0.1, using: &generator)
                return item
            }
            cases.append((room, layout))
        }
        let expected = try cases.map {
            try Self.encoded(RuleCatalog.standard.evaluate(room: $0.room, layout: $0.layout))
        }
        var prepared: [String: PreparedRoom] = [:]
        for name in rooms {
            let room = try fixtureCatalog.room(name)
            prepared[room.id] = try PreparedRoom(room)
        }
        let shared = prepared
        let layouts = cases
        let reports = try await withThrowingTaskGroup(of: [(Int, Data)].self) { group in
            let workers = 3
            for worker in 0..<workers {
                group.addTask {
                    try stride(from: worker, to: layouts.count, by: workers).map { index in
                        let room = shared[layouts[index].room.id]!
                        let report = RuleCatalog.standard.evaluate(prepared: room, layout: layouts[index].layout)
                        return (index, try Self.encoded(report))
                    }
                }
            }
            var all = [Data?](repeating: nil, count: cases.count)
            for try await part in group { for (index, data) in part { all[index] = data } }
            return all
        }
        for index in cases.indices {
            #expect(reports[index] == expected[index], "layout \(index)")
        }
    }

    /// A room that fails validation is refused when prepared.
    @Test func anInvalidRoomCannotBePrepared() throws {
        var room = try fixtureCatalog.room("living-rect")
        room.ceilingHeight = -1
        #expect(throws: ValidationError.self) { try PreparedRoom(room) }
    }

    /// The M2 review's finding 8: a caller can check that a preparation still holds the room it has, since a room that
    /// changes after it was prepared is not seen by the preparation.
    @Test func aPreparedRoomSaysWhetherItHoldsARoom() throws {
        let room = try fixtureCatalog.room("living-rect")
        let prepared = try PreparedRoom(room)
        #expect(prepared.holds(room))
        var changed = room
        changed.fixedFeatures.append(
            FixedFeature(
                id: "column-9", kind: .column,
                footprint: OrientedBox(center: Vec2(x: 1, z: 1), width: 0.3, depth: 0.3, yawDegrees: 0), height: 2.4,
                blocksFloor: true))
        #expect(!prepared.holds(changed))
        #expect(!prepared.holds(try fixtureCatalog.room("bedroom-rect")))
    }
}
