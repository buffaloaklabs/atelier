import AtelierCore
import Foundation
import Synchronization
import Testing

@testable import AtelierStudio

/// `DesignJob`: one call per style through a stand-in `DesignCalling`, each result rescored, repaired, named and saved
/// as a new layout, with refusal, the usage limit and cancellation (decision 373). No model is called.
@Suite(.serialized)
final class DesignJobTests: @unchecked Sendable {
    private let directory: URL
    private let house: House
    private let store: ProjectStore
    private let room: PreparedRoom
    private let library: DesignRunLibrary
    private let date = ISO8601DateFormatter().date(from: "2026-12-05T22:32:00Z")!
    private let pacific = TimeZone(identifier: "America/Los_Angeles")!

    init() throws {
        directory = try temporaryDirectory()
        house = try FixtureHouse.build(at: directory.appending(path: "house"), catalog: fixtureCatalog)
        store = try house.store(forRoom: "living-rect")
        room = try PreparedRoom(try store.room())
        library = DesignRunLibrary(house: house)
    }

    deinit {
        try? FileManager.default.removeItem(at: directory)
    }

    private func run(
        _ profileIDs: [String?], designer: StandInDesigner, keptItems: [PlacedItem] = [],
        includeCoverings: Bool = false, appearance: AppearanceNotes? = nil, suggestFinishes: Bool = false,
        profiles: [String: DesignProfile] = [:], hooks: DesignJob.Hooks = .init(), events: Events = Events()
    ) async -> DesignRunRecord {
        let date = date
        return await DesignJob.run(
            DesignRequest(
                roomSlug: "living-rect", briefText: "A reading corner, and movies at night.", profileIDs: profileIDs,
                modelName: "made-up:model", keptItems: keptItems, includeCoverings: includeCoverings,
                appearance: appearance, suggestFinishes: suggestFinishes),
            room: room, store: store, library: library, designer: designer, playbook: nil, profiles: profiles,
            now: { date }, timeZone: pacific, hooks: hooks, progress: events.append)
    }

    private func names() throws -> [String] {
        try store.manifest().variants.map(\.name)
    }

    @Test func aRunSavesOneLayoutPerStyle() async throws {
        let designer = StandInDesigner([
            "japandi": .layout("style-japandi"), "none": .layout("good"),
        ])
        let events = Events()
        let record = await run(["japandi", nil], designer: designer, events: events)
        #expect(Set(try names().suffix(2)) == ["japandi-20261205-1432", "none-20261205-1432"])
        let saved = try store.layout(variant: "japandi-20261205-1432")
        #expect(saved.provenance.profileID == "japandi")
        #expect(saved.provenance.model == "made-up:model")
        #expect(record.attempts.map(\.ending) == [.saved, .saved])
        #expect(record.endedAt != nil)
        for attempt in 0..<2 {
            let mine = events.all.filter { $0.attempt == attempt }.map(\.name)
            #expect(mine == ["queued", "calling", "saved"])
        }
        #expect(events.all.last == .finished(recordID: record.id))
        #expect(try library.record(record.id) == record)
    }

    @Test func aCallIsTimedByTheWallClockNotTheNamingClock() async throws {
        let designer = StandInDesigner(["none": .layout("good")])
        let events = Events()
        let before = Date()
        _ = await run([nil], designer: designer, events: events)
        let since = events.all.compactMap { event -> Date? in
            if case .calling(_, let since) = event { return since }
            return nil
        }
        #expect(since.count == 1)
        #expect(since.allSatisfy { $0 >= before && $0 <= Date() })
        #expect(try names().contains("none-20261205-1432"))
    }

    @Test func anInvalidResultIsRepaired() async throws {
        let designer = StandInDesigner(["none": .layout("chair-in-door-swing")])
        let record = await run([nil], designer: designer)
        let attempt = try #require(record.attempts.first)
        #expect(attempt.ending == .saved)
        #expect(
            attempt.made?.items
                == (try fixtureCatalog.layout(room: "living-rect", variant: "chair-in-door-swing")).items)
        #expect((attempt.repair?.itemsMoved ?? 0) >= 1)
        let saved = try store.layout(variant: "none-20261205-1432")
        #expect(RuleCatalog.standard.evaluate(prepared: room, layout: saved).isValid)
    }

    @Test func aResultRepairCannotClearIsSavedInvalid() async throws {
        var locked = try fixtureCatalog.layout(room: "living-rect", variant: "chair-in-door-swing")
        for index in locked.items.indices { locked.items[index].locked = true }
        let designer = StandInDesigner(["none": .made(locked)])
        let events = Events()
        let record = await run([nil], designer: designer, events: events)
        let attempt = try #require(record.attempts.first)
        #expect(attempt.ending == .savedInvalid)
        #expect(attempt.repair?.rejection != nil)
        #expect(attempt.variant == "none-20261205-1432")
        #expect(events.all.contains { if case .saved(0, _, false, _) = $0 { true } else { false } })
    }

    /// A result that lost a closet's item, or came back with it moved and locked, is saved with the item as the layout
    /// had it (decision 1325).
    @Test func aClosetsItemsAreSavedAsTheyStood() async throws {
        let store = try house.store(forRoom: "bedroom-closets")
        let room = try PreparedRoom(try store.room())
        let standing = try fixtureCatalog.layout(room: "bedroom-closets", variant: "dresser-in-walk-in")
        let dresser = try #require(standing.item("dresser-2"))
        #expect(!dresser.locked)
        var moved = standing
        let index = try #require(moved.items.firstIndex { $0.id == "dresser-2" })
        moved.items[index].position = Vec2(x: 0.7, z: -1.1)
        moved.items[index].locked = true
        let lost = try fixtureCatalog.layout(room: "bedroom-closets", variant: "good")
        for made in [moved, lost] {
            let designer = StandInDesigner(["none": .made(made)])
            let date = date
            let record = await DesignJob.run(
                DesignRequest(
                    roomSlug: "bedroom-closets", briefText: "A quiet bedroom.", profileIDs: [nil],
                    modelName: "made-up:model", closetItems: [dresser]),
                room: room, store: store, library: library, designer: designer, playbook: nil, profiles: [:],
                now: { date }, timeZone: pacific, hooks: .init(), progress: { _ in })
            #expect(designer.briefs.first?.keptItems == [dresser])
            let variant = try #require(record.attempts.first?.variant)
            #expect(try store.layout(variant: variant).item("dresser-2") == dresser)
        }
    }

    /// The run holds a closet's item where it stands, and its rejection does not call it locked (decision 1476).
    @Test(arguments: [false, true])
    func aRejectionCallsAClosetsItemLockedOnlyWhenItIs(isLocked: Bool) async throws {
        let store = try house.store(forRoom: "bedroom-closets")
        var made = try fixtureCatalog.layout(room: "bedroom-closets", variant: "dresser-in-walk-in")
        let index = try #require(made.items.firstIndex { $0.id == "dresser-2" })
        // Partly through the closet's wall.
        made.items[index].position = Vec2(x: 1.55, z: -1.35)
        made.items[index].locked = isLocked
        let date = date
        let record = await DesignJob.run(
            DesignRequest(
                roomSlug: "bedroom-closets", briefText: "A quiet bedroom.", profileIDs: [nil],
                modelName: "made-up:model", closetItems: [made.items[index]]),
            room: try PreparedRoom(try store.room()), store: store, library: library,
            designer: StandInDesigner(["none": .made(made)]), playbook: nil, profiles: [:],
            now: { date }, timeZone: pacific, hooks: .init(), progress: { _ in })
        let rejection = try #require(record.attempts.first?.repair?.rejection)
        #expect(rejection.contains("is locked") == isLocked, "\(rejection)")
        #expect(rejection.contains("leaves a closet's items where they stand") == !isLocked, "\(rejection)")
    }

    @Test func repairFollowsTheStyle() async throws {
        // A rug turned 5° (within the snap tolerance) in a layout that fails a hard rule: under Eclectic Bohemian, which
        // allows rugs off the room's directions, repair leaves it turned; with no style, repair squares it.
        var layout = try fixtureCatalog.layout(room: "living-rect", variant: "chair-in-door-swing")
        let rug = try #require(layout.items.firstIndex { $0.kind == .rug })
        layout.items[rug].yawDegrees = 5
        let playbook = try Playbook.load(from: repoRoot.appending(path: "Playbook"))
        let profile = try #require(playbook.profile(id: "eclectic-bohemian"))
        #expect(profile.allowsRugsOffDirections)
        let designer = StandInDesigner(["eclectic-bohemian": .made(layout), "none": .made(layout)])
        let record = await run(["eclectic-bohemian", nil], designer: designer, profiles: [profile.id: profile])
        #expect(record.attempts.allSatisfy { $0.repair != nil })
        let styled = try store.layout(variant: "eclectic-bohemian-20261205-1432")
        let plain = try store.layout(variant: "none-20261205-1432")
        #expect(styled.items[rug].yawDegrees == 5)
        #expect(plain.items[rug].yawDegrees != 5)
    }

    @Test func aTakenNameGetsASuffix() async throws {
        try store.addVariant(
            named: "none-20261205-1432", layout: try fixtureCatalog.layout(room: "living-rect", variant: "good"))
        let record = await run([nil], designer: StandInDesigner(["none": .layout("no-lamps")]))
        #expect(record.attempts.first?.variant == "none-20261205-1432-2")
        #expect(
            try store.layout(variant: "none-20261205-1432").items.count
                != store.layout(variant: "none-20261205-1432-2").items.count)
    }

    @Test func attemptsRunningTogetherNeverShareAName() async throws {
        let designer = StandInDesigner(["none": .layout("good")], concurrency: 2)
        let record = await run([nil, nil], designer: designer)
        #expect(Set(record.attempts.compactMap(\.variant)) == ["none-20261205-1432", "none-20261205-1432-2"])
    }

    @Test func aFailedCallSavesNothingAndSaysWhy() async throws {
        let failure = DesignFailure(kind: .answer, message: "Made-up: not JSON.")
        let events = Events()
        let before = try names()
        let record = await run([nil], designer: StandInDesigner(["none": .failure(failure)]), events: events)
        #expect(try names() == before)
        #expect(record.attempts.first?.ending == .failed)
        #expect(record.attempts.first?.failure == failure)
        #expect(events.all.contains(.failed(attempt: 0, failure)))
    }

    @Test func aRefusalStopsTheCallsNotYetMade() async throws {
        let designer = StandInDesigner(
            ["japandi": .layout("style-japandi"), "none": .refusal("Made-up: the launch's count is spent.")],
            concurrency: 1)
        let record = await run(["japandi", nil, "japandi", "japandi"], designer: designer)
        #expect(record.attempts.map(\.ending) == [.saved, .refused, .refused, .refused])
        #expect(Set(record.attempts.dropFirst().map(\.refusal)) == ["Made-up: the launch's count is spent."])
        #expect(designer.calls == 2)
    }

    @Test func theUsageLimitStopsTheRest() async throws {
        let designer = StandInDesigner(
            ["none": .failure(DesignFailure(kind: .limit, message: "Made-up limit."))], concurrency: 1)
        let record = await run([nil, nil, nil], designer: designer)
        #expect(record.attempts.map(\.ending) == [.failed, .refused, .refused])
        #expect(record.attempts[1].refusal?.contains("usage limit") == true)
        #expect(designer.calls == 1)
    }

    @Test func callsRunUpToTheModelsConcurrency() async throws {
        let designer = StandInDesigner(["none": .layout("good")], concurrency: 2, delay: .milliseconds(50))
        _ = await run([nil, nil, nil, nil], designer: designer)
        #expect(designer.calls == 4)
        #expect(designer.mostInFlight == 2)
    }

    @Test func cancelingStopsTheCallsInFlight() async throws {
        let designer = StandInDesigner(["japandi": .hold, "none": .hold], concurrency: 3)
        let events = Events()
        let before = try names()
        let task = Task { await run(["japandi", nil], designer: designer, events: events) }
        try await designer.waitForCalls(2)
        task.cancel()
        let record = await task.value
        #expect(record.attempts.map(\.ending) == [.canceled, .canceled])
        #expect(record.endedAt != nil)
        #expect(designer.sawCancel == 2)
        #expect(try names() == before)
        #expect(try library.record(record.id).attempts.map(\.ending) == [.canceled, .canceled])
    }

    @Test func aResultThatArrivedBeforeStopIsKept() async throws {
        let designer = StandInDesigner(
            ["none": .layout("chair-in-door-swing"), "japandi": .hold], concurrency: 3)
        let gate = OneShotGate()
        let reached = OneShotGate()
        let hooks = DesignJob.Hooks(beforeRepair: { _ in
            reached.open()
            await gate.wait()
        })
        let task = Task { await run([nil, "japandi"], designer: designer, hooks: hooks) }
        await reached.wait()
        task.cancel()
        try await designer.waitForCancel(1)
        gate.open()
        let record = await task.value
        #expect(record.attempts[0].ending == .savedInvalid)
        #expect(record.attempts[0].unrepairedAfterStop)
        #expect(record.attempts[0].repair == nil)
        #expect(record.attempts[1].ending == .canceled)
        let saved = try store.layout(variant: "none-20261205-1432")
        #expect(!RuleCatalog.standard.evaluate(prepared: room, layout: saved).isValid)
    }

    @Test func keptItemsGoIntoEveryBrief() async throws {
        var sofa = try #require(try fixtureCatalog.layout(room: "living-rect", variant: "good").item("sofa-1"))
        sofa.locked = true
        sofa.placedBy = .user
        let designer = StandInDesigner(["japandi": .layout("style-japandi"), "none": .layout("good")])
        _ = await run(["japandi", nil], designer: designer, keptItems: [sofa])
        #expect(designer.briefs.count == 2)
        #expect(designer.briefs.allSatisfy { $0.keptItems == [sofa] && $0.text.hasPrefix("A reading corner") })
        #expect(Set(designer.briefs.map(\.profileID)) == ["japandi", nil])
    }

    @Test func aResultForARoomReplacedMidRunFailsItsSave() async throws {
        // `Layout.validated(in:)` does not check that items lie inside the outline, so the room is replaced by one with
        // another `id`, which the store refuses as another room's layout.
        let replace: @Sendable () -> Void = { [store] in
            var other = try! store.room()
            other.id = "made-up-other-room"
            let data = try! ContractCoding.encoder.encode(other)
            try! data.write(to: store.url.appending(path: "room.json"), options: .atomic)
        }
        let designer = StandInDesigner(["none": .layout("good")], beforeAnswer: replace)
        let record = await run([nil], designer: designer)
        let attempt = try #require(record.attempts.first)
        #expect(attempt.ending == .failed)
        #expect(attempt.failure?.message.contains("made-up-other-room") == true)
        #expect(attempt.made != nil)
    }

    @Test func includeCoveringsReachesDesignCalling() async throws {
        let designer = StandInDesigner(["japandi": .layout("style-japandi"), "none": .layout("good")])
        _ = await run(["japandi", nil], designer: designer, includeCoverings: true)
        #expect(designer.receivedCalls.map(\.includeCoverings) == [true, true])

        _ = await run([nil], designer: designer, includeCoverings: false)
        #expect(designer.receivedCalls.last?.includeCoverings == false)
    }

    @Test func proposedCoveringsAreSavedOnTheLayout() async throws {
        let coverings = [
            OpeningCovering(
                openingID: "window-1",
                covering: WindowCovering(
                    type: .drapery, mount: .outside, opacity: .lightFiltering, material: "linen",
                    color: LabColor(srgbHex: "#F2EDE4"), length: .floor, source: .designer))
        ]
        var layout = try fixtureCatalog.layout(room: "living-rect", variant: "good")
        layout.proposedCoverings = coverings
        var broken = try fixtureCatalog.layout(room: "living-rect", variant: "chair-in-door-swing")
        broken.proposedCoverings = coverings

        let designer = StandInDesigner(["none": .made(layout), "japandi": .made(broken)])
        let record = await run([nil, "japandi"], designer: designer, includeCoverings: true)
        #expect(record.attempts.map(\.ending) == [.saved, .saved])

        let saved = try store.layout(variant: "none-20261205-1432")
        #expect(saved.proposedCoverings == coverings)
        #expect(saved.schemaVersion == 5)

        let repaired = try store.layout(variant: "japandi-20261205-1432")
        #expect(repaired.proposedCoverings == coverings)
        #expect(repaired.schemaVersion == 5)
    }

    @Test func aRequestsNotesReachTheCall() async throws {
        let notes = AppearanceNotes(lines: [.init(group: .floor, text: "Floor: wood, made up.")])
        let designer = StandInDesigner(["japandi": .layout("style-japandi"), "none": .layout("good")])
        _ = await run(["japandi", nil], designer: designer, appearance: notes, suggestFinishes: true)
        #expect(designer.receivedCalls.map(\.appearance) == [notes, notes])
        #expect(designer.receivedCalls.map(\.suggestFinishes) == [true, true])

        _ = await run([nil], designer: designer)
        let plain = try #require(designer.receivedCalls.last)
        #expect(plain.appearance == nil && !plain.suggestFinishes)
    }

    /// Rescoring and repair keep what the designer suggested, still its suggestion (decision 1271).
    @Test func suggestedFinishesAreSavedOnTheLayout() async throws {
        let surfaces = RoomSurfaces(
            floor: SurfaceFinish(kind: .wood, color: LabColor(l: 45, a: 9, b: 20), source: .designer),
            wallFinishes: [
                WallFinish(
                    wallID: "wall-3",
                    finish: SurfaceFinish(
                        kind: .paint, color: LabColor(l: 60, a: -9, b: 12), name: "Soft sage", source: .designer))
            ])
        var layout = try fixtureCatalog.layout(room: "living-rect", variant: "good")
        layout.proposedSurfaces = surfaces
        var broken = try fixtureCatalog.layout(room: "living-rect", variant: "chair-in-door-swing")
        broken.proposedSurfaces = surfaces

        let designer = StandInDesigner(["none": .made(layout), "japandi": .made(broken)])
        let record = await run([nil, "japandi"], designer: designer, suggestFinishes: true)
        #expect(record.attempts.map(\.ending) == [.saved, .saved])
        #expect((record.attempts[1].repair?.itemsMoved ?? 0) >= 1)
        for variant in ["none-20261205-1432", "japandi-20261205-1432"] {
            let saved = try store.layout(variant: variant)
            #expect(saved.proposedSurfaces == surfaces)
            #expect(saved.schemaVersion == Layout.designerFinishSchemaVersion)
        }
    }
}

/// A designer that answers each style from a script: a fixture layout, a layout, a failure, a refusal, or a hold that
/// waits until its task is canceled.
final class StandInDesigner: DesignCalling {
    enum Answer: Sendable {
        case layout(String)
        case made(Layout)
        case failure(DesignFailure)
        case refusal(String)
        case hold
    }

    private struct State {
        var calls = 0
        var inFlight = 0
        var mostInFlight = 0
        var sawCancel = 0
        var briefs: [DesignBrief] = []
        var receivedCalls: [DesignCall] = []
    }

    private let answers: [String: Answer]
    private let modelConcurrency: Int
    private let delay: Duration?
    private let beforeAnswer: (@Sendable () -> Void)?
    private let state = Mutex(State())

    /// A date the files hold exactly.
    static let date = Date(timeIntervalSince1970: 1_790_000_000)

    init(
        _ answers: [String: Answer], concurrency: Int = 3, delay: Duration? = nil,
        beforeAnswer: (@Sendable () -> Void)? = nil
    ) {
        self.answers = answers
        modelConcurrency = concurrency
        self.delay = delay
        self.beforeAnswer = beforeAnswer
    }

    var calls: Int { state.withLock { $0.calls } }
    var mostInFlight: Int { state.withLock { $0.mostInFlight } }
    var sawCancel: Int { state.withLock { $0.sawCancel } }
    var briefs: [DesignBrief] { state.withLock { $0.briefs } }
    var receivedCalls: [DesignCall] { state.withLock { $0.receivedCalls } }

    func waitForCalls(_ count: Int) async throws {
        for _ in 0..<500 where calls < count { try await Task.sleep(for: .milliseconds(10)) }
    }

    func waitForCancel(_ count: Int) async throws {
        for _ in 0..<500 where sawCancel < count { try await Task.sleep(for: .milliseconds(10)) }
    }

    func concurrency(forModel modelName: String) -> Int { modelConcurrency }

    func design(_ call: DesignCall, progress: @escaping @Sendable (DesignStage) -> Void) async -> DesignCallResult {
        state.withLock { state in
            state.calls += 1
            state.inFlight += 1
            state.mostInFlight = max(state.mostInFlight, state.inFlight)
            state.briefs.append(call.brief)
            state.receivedCalls.append(call)
        }
        defer { state.withLock { $0.inFlight -= 1 } }
        progress(.waitingForModel)
        if let delay { try? await Task.sleep(for: delay) }
        let answer = answers[call.brief.profileID ?? "none"] ?? .failure(.init(kind: .setup, message: "unscripted"))
        let record = DesignCallRecord(model: call.modelName, startedAt: Self.date, latencySeconds: 1)
        switch answer {
        case .hold:
            while !Task.isCancelled { try? await Task.sleep(for: .milliseconds(5)) }
            state.withLock { $0.sawCancel += 1 }
            return DesignCallResult(failure: .stopped, counted: true, record: record)
        case .refusal(let words):
            return DesignCallResult(refusal: words, counted: false)
        case .failure(let failure):
            return DesignCallResult(failure: failure, counted: true, record: record)
        case .layout(let variant):
            var layout = try! fixtureCatalog.layout(room: "living-rect", variant: variant)
            layout.provenance = LayoutProvenance(
                path: .intent, model: call.modelName, createdAt: Self.date, profileID: call.brief.profileID)
            beforeAnswer?()
            return DesignCallResult(layout: layout, counted: true, record: record)
        case .made(var layout):
            layout.provenance = LayoutProvenance(
                path: .intent, model: call.modelName, createdAt: Self.date, profileID: call.brief.profileID)
            beforeAnswer?()
            return DesignCallResult(layout: layout, counted: true, record: record)
        }
    }
}

/// The events a job reported, in order.
final class Events: Sendable {
    private let events = Mutex<[DesignJobEvent]>([])
    var all: [DesignJobEvent] { events.withLock { $0 } }
    var append: @Sendable (DesignJobEvent) -> Void { { [self] event in self.events.withLock { $0.append(event) } } }
}

/// A one-shot gate a test opens.
final class OneShotGate: Sendable {
    private let state = Mutex<(open: Bool, waiting: [CheckedContinuation<Void, Never>])>((false, []))

    func open() {
        let waiting = state.withLock { state in
            state.open = true
            defer { state.waiting = [] }
            return state.waiting
        }
        for continuation in waiting { continuation.resume() }
    }

    func wait() async {
        await withCheckedContinuation { continuation in
            let resumeNow = state.withLock { state in
                if state.open { return true }
                state.waiting.append(continuation)
                return false
            }
            if resumeNow { continuation.resume() }
        }
    }
}

extension DesignJobEvent {
    var attempt: Int? {
        switch self {
        case .queued(let attempt, _), .calling(let attempt, _), .solving(let attempt), .repairing(let attempt),
            .saved(let attempt, _, _, _), .failed(let attempt, _), .refused(let attempt, _), .canceled(let attempt):
            attempt
        case .recordNotSaved, .finished: nil
        }
    }

    var name: String {
        switch self {
        case .queued: "queued"
        case .calling: "calling"
        case .solving: "solving"
        case .repairing: "repairing"
        case .saved: "saved"
        case .failed: "failed"
        case .refused: "refused"
        case .canceled: "canceled"
        case .recordNotSaved: "recordNotSaved"
        case .finished: "finished"
        }
    }
}
