import AtelierCore
import Foundation
import Synchronization
import Testing

@testable import AtelierStudio

/// `CritiqueJob` over a stand-in critic: two to six valid layouts, the choice saved as a new layout, every round kept in
/// the record (decision 375). No model is called.
final class CritiqueJobTests: @unchecked Sendable {
    private let directory: URL
    private let store: ProjectStore
    private let room: PreparedRoom
    private let library: DesignRunLibrary
    private let date = ISO8601DateFormatter().date(from: "2026-12-05T22:32:00Z")!
    private let pacific = TimeZone(identifier: "America/Los_Angeles")!

    init() throws {
        directory = try temporaryDirectory()
        let house = try FixtureHouse.build(at: directory.appending(path: "house"), catalog: fixtureCatalog)
        store = try house.store(forRoom: "living-rect")
        room = try PreparedRoom(try store.room())
        library = DesignRunLibrary(house: house)
    }

    deinit {
        try? FileManager.default.removeItem(at: directory)
    }

    private func call(_ variants: [String]) throws -> CritiqueCall {
        CritiqueCall(
            room: room,
            brief: DesignBrief(
                text: "Movies.", roomType: .livingRoom, requiredZones: [], requiredKinds: [], keptItems: []),
            candidates: try variants.map {
                CritiqueCandidateInput(variant: $0, layout: try store.layout(variant: $0), profile: nil)
            },
            modelName: "made-up:critic", rounds: 3, attachPlanImages: false, playbook: nil)
    }

    private func run(_ variants: [String], critic: StandInCritic, events: CritiqueEvents = CritiqueEvents())
        async throws -> DesignRunRecord
    {
        let date = date
        return await CritiqueJob.run(
            try call(variants), roomSlug: "living-rect", store: store, library: library, critic: critic,
            now: { date }, timeZone: pacific, progress: events.append)
    }

    private static func summary(choosing chosen: String?, layout: Layout?) -> CritiqueSummary {
        CritiqueSummary(
            rounds: [
                .init(
                    number: 1,
                    reviews: [
                        .init(
                            candidate: "good", keep: true, rationale: "Made up.", proposed: 0, applied: 0, refused: [],
                            plainScoreBefore: 0.8, plainScoreAfter: nil, revisionKept: false),
                        .init(
                            candidate: "no-lamps", keep: false, rationale: "Made up.", proposed: 2, applied: 1,
                            refused: ["Made-up refusal."], plainScoreBefore: 0.7, plainScoreAfter: 0.72,
                            revisionKept: true),
                    ])
            ], chosen: chosen, chosenLayout: layout, rationale: chosen.map { _ in "Made-up rationale." }, calls: 3,
            stopped: chosen == nil ? "The critic named no candidate." : nil)
    }

    @Test func theChoiceIsSavedAsANewLayout() async throws {
        var chosen = try store.layout(variant: "no-lamps")
        chosen.provenance.critique = CritiqueNote(
            model: "made-up:critic", rounds: 1, rationale: "Made up.", revised: true)
        let before = try ["good", "no-lamps"].map { try store.layout(variant: $0) }
        let events = CritiqueEvents()
        let record = try await run(
            ["good", "no-lamps"], critic: StandInCritic(Self.summary(choosing: "no-lamps", layout: chosen)),
            events: events)
        let saved = try store.layout(variant: "no-lamps-critic-20261205-1432")
        #expect(saved.provenance.critique?.rationale == "Made up.")
        #expect(record.savedVariant == "no-lamps-critic-20261205-1432")
        #expect(try ["good", "no-lamps"].map { try store.layout(variant: $0) } == before)
        #expect(
            events.all.contains {
                if case .saved("no-lamps-critic-20261205-1432", true, _) = $0 { true } else { false }
            })
    }

    /// The critic is handed each candidate's notes and the room's (decision 1271).
    @Test func critiqueCandidatesCarryTheirNotes() async throws {
        func notes(_ words: String) -> AppearanceNotes {
            AppearanceNotes(lines: [.init(group: .walls, text: words)])
        }
        var call = try call(["good", "no-lamps"])
        #expect(call.appearance == nil && call.candidates.allSatisfy { $0.appearance == nil })
        call.appearance = notes("The room's walls.")
        call.candidates[0].appearance = notes("The first layout's walls.")
        let critic = StandInCritic(Self.summary(choosing: nil, layout: nil))
        _ = await CritiqueJob.run(
            call, roomSlug: "living-rect", store: store, library: library, critic: critic, progress: { _ in })
        let received = try #require(critic.receivedCalls.first)
        #expect(received.appearance == notes("The room's walls."))
        #expect(received.candidates.map(\.appearance) == [notes("The first layout's walls."), nil])
    }

    /// A revised choice is saved with what its candidate proposed, still the designer's (decision 1271).
    @Test func aRevisedChoiceKeepsItsSuggestedFinishes() async throws {
        let surfaces = RoomSurfaces(
            walls: SurfaceFinish(kind: .paint, color: LabColor(l: 60, a: -9, b: 12), source: .designer))
        var chosen = try store.layout(variant: "no-lamps")
        chosen.proposedSurfaces = surfaces
        chosen.provenance.critique = CritiqueNote(
            model: "made-up:critic", rounds: 1, rationale: "Made up.", revised: true)
        _ = try await run(
            ["good", "no-lamps"], critic: StandInCritic(Self.summary(choosing: "no-lamps", layout: chosen)))
        let saved = try store.layout(variant: "no-lamps-critic-20261205-1432")
        #expect(saved.proposedSurfaces == surfaces)
        #expect(saved.schemaVersion == Layout.designerFinishSchemaVersion)
    }

    @Test func noChoiceSavesNothing() async throws {
        let names = try store.manifest().variants.map(\.name)
        let events = CritiqueEvents()
        _ = try await run(
            ["good", "no-lamps"], critic: StandInCritic(Self.summary(choosing: nil, layout: nil)), events: events)
        #expect(try store.manifest().variants.map(\.name) == names)
        #expect(events.all.contains(.choseNothing("The critic named no candidate.")))
    }

    @Test func oneCandidateIsRefusedBeforeAnyCall() async throws {
        let critic = StandInCritic(Self.summary(choosing: nil, layout: nil))
        let events = CritiqueEvents()
        _ = try await run(["good"], critic: critic, events: events)
        #expect(critic.calls == 0)
        #expect(
            events.all.contains { if case .choseNothing(let why) = $0 { why.contains("two to six") } else { false } })
    }

    @Test func sevenCandidatesAreRefused() async throws {
        let critic = StandInCritic(Self.summary(choosing: nil, layout: nil))
        let seven = [
            "good", "no-lamps", "armchair-askew", "legroom-38-cm", "plant-beside-door", "style-japandi", "style-none",
        ]
        _ = try await run(seven, critic: critic)
        #expect(critic.calls == 0)
    }

    @Test func anInvalidCandidateIsRefused() async throws {
        let critic = StandInCritic(Self.summary(choosing: nil, layout: nil))
        let events = CritiqueEvents()
        _ = try await run(["good", "chair-in-door-swing"], critic: critic, events: events)
        #expect(critic.calls == 0)
        #expect(events.all.contains(.choseNothing("chair-in-door-swing fails a hard rule. Repair it first.")))
    }

    @Test func cancelingSavesNothing() async throws {
        let names = try store.manifest().variants.map(\.name)
        let critic = StandInCritic(Self.summary(choosing: nil, layout: nil), holds: true)
        let events = CritiqueEvents()
        let task = Task { try await run(["good", "no-lamps"], critic: critic, events: events) }
        for _ in 0..<500 where critic.calls == 0 { try await Task.sleep(for: .milliseconds(10)) }
        task.cancel()
        let record = try await task.value
        #expect(try store.manifest().variants.map(\.name) == names)
        #expect(events.all.contains(.canceled))
        #expect(record.endedAt != nil)
    }

    @Test func theRecordKeepsEveryRound() async throws {
        let summary = Self.summary(choosing: "good", layout: try store.layout(variant: "good"))
        let record = try await run(["good", "no-lamps"], critic: StandInCritic(summary))
        let read = try library.record(record.id)
        #expect(read.kind == .critique)
        #expect(read.critique == summary)
        #expect(read.candidates == ["good", "no-lamps"])
        #expect(read.path == nil)
    }
}

/// A critic that returns a made-up summary, or holds until its task is canceled.
final class StandInCritic: CritiqueCalling {
    private let summary: CritiqueSummary
    private let holds: Bool
    private let received = Mutex<[CritiqueCall]>([])

    init(_ summary: CritiqueSummary, holds: Bool = false) {
        self.summary = summary
        self.holds = holds
    }

    var calls: Int { receivedCalls.count }
    var receivedCalls: [CritiqueCall] { received.withLock { $0 } }

    func critique(_ call: CritiqueCall, progress: @escaping @Sendable (CritiqueProgress) -> Void) async
        -> CritiqueSummary
    {
        received.withLock { $0.append(call) }
        progress(
            .call(number: 1, ofAtMost: CritiqueCall.mostCalls(candidates: call.candidates.count, rounds: call.rounds)))
        if holds {
            while !Task.isCancelled { try? await Task.sleep(for: .milliseconds(5)) }
            return CritiqueSummary(calls: 1, stopped: "Stopped.")
        }
        return summary
    }
}

/// The events a critique reported, in order.
final class CritiqueEvents: Sendable {
    private let events = Mutex<[CritiqueJobEvent]>([])
    var all: [CritiqueJobEvent] { events.withLock { $0 } }
    var append: @Sendable (CritiqueJobEvent) -> Void { { [self] event in self.events.withLock { $0.append(event) } } }
}
