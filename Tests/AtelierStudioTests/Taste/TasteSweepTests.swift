import AtelierCore
import Foundation
import Testing

@testable import AtelierStudio

/// Which designer results count as kept, and which run saved a variant (decision 1245).
struct TasteSweepTests {
    private static let now = Date(timeIntervalSince1970: 1_797_000_000)
    private static let snapshot = TasteSnapshot(
        digest: "a", profileID: nil, readings: TendencyReadings(), plainScore: 0.8, ruleScores: [:])

    /// A run that saved `variants` and ended `hours` ago; still going with `nil`.
    private static func record(
        _ id: String = "run-1", room: String = "living", endedHoursAgo hours: Double? = 25,
        variants: [String?] = ["japandi-1"], savedVariant: String? = nil, startedHoursAgo: Double = 100
    ) -> DesignRunRecord {
        DesignRunRecord(
            id: id, kind: savedVariant == nil ? .design : .critique, room: room,
            brief: DesignBrief(
                text: "Made up.", roomType: .livingRoom, requiredZones: [], requiredKinds: [], keptItems: []),
            model: "made-up:model", path: .intent, profileIDs: [nil],
            startedAt: now.addingTimeInterval(-startedHoursAgo * 3600),
            endedAt: hours.map { now.addingTimeInterval(-$0 * 3600) },
            attempts: variants.enumerated().map { index, variant in
                .init(attempt: index, profileID: nil, ending: variant == nil ? .failed : .saved, variant: variant)
            },
            savedVariant: savedVariant)
    }

    private static func event(
        _ kind: TasteEvent.Kind, house: String = "house", room: String = "living", variant: String? = "japandi-1"
    ) -> TasteEvent {
        TasteEvent(date: now, house: house, room: room, roomType: .livingRoom, variant: variant, kind: kind)
    }

    /// What is due in the room `living` of `house`, each as "run/variant".
    private static func due(
        _ records: [DesignRunRecord], variants: Set<String> = ["japandi-1", "good"], events: [TasteEvent] = [],
        since: Date? = nil
    ) -> [String] {
        TasteSweep.due(
            records: records, variants: variants, events: events, house: "house", room: "living", since: since,
            now: now
        ).map { "\($0.run)/\($0.variant)" }
    }

    @Test func aResultADayOldAndStillThereIsDue() {
        #expect(Self.due([Self.record(endedHoursAgo: 25)]) == ["run-1/japandi-1"])
        #expect(Self.due([Self.record(endedHoursAgo: 24)]) == ["run-1/japandi-1"])
        #expect(Self.due([Self.record(endedHoursAgo: 23)]).isEmpty)
        #expect(Self.due([Self.record(endedHoursAgo: 25)], variants: ["good"]).isEmpty)
        #expect(Self.due([Self.record(room: "bedroom")]).isEmpty)
    }

    @Test func aResultAlreadyRecordedIsNotDueAgain() {
        let records = [Self.record()]
        #expect(Self.due(records, events: [Self.event(.kept(Self.snapshot, run: "run-1"))]).isEmpty)
        #expect(Self.due(records, events: [Self.event(.discarded(Self.snapshot, run: "run-1"))]).isEmpty)
        // Neither another run's event, another variant's nor a rating is about this result.
        let others = [
            Self.event(.kept(Self.snapshot, run: "run-2")),
            Self.event(.kept(Self.snapshot, run: "run-1"), variant: "japandi-2"),
            Self.event(.rated(TasteEvent.Rating(stars: 4, note: "", snapshot: Self.snapshot)), variant: nil),
        ]
        #expect(Self.due(records, events: others) == ["run-1/japandi-1"])
    }

    @Test func anotherHousesEventDoesNotCount() {
        let events = [
            Self.event(.kept(Self.snapshot, run: "run-1"), house: "other"),
            Self.event(.discarded(Self.snapshot, run: "run-1"), room: "bedroom"),
        ]
        #expect(Self.due([Self.record()], events: events) == ["run-1/japandi-1"])
    }

    /// Deleting the taste history lasts: a run that ended at or before it is never due again.
    @Test func aRunThatEndedBeforeTheHistoryWasDeletedIsNotDue() {
        let ended = Self.now.addingTimeInterval(-25 * 3600)
        let records = [Self.record(endedHoursAgo: 25)]
        #expect(Self.due(records, since: ended).isEmpty)
        #expect(Self.due(records, since: Self.now).isEmpty)
        #expect(Self.due(records, since: ended.addingTimeInterval(-1)) == ["run-1/japandi-1"])
    }

    @Test func aRunStillGoingIsNotDue() {
        #expect(Self.due([Self.record(endedHoursAgo: nil)]).isEmpty)
    }

    /// The order of the records, then of the attempts, then a critique's choice, each variant once.
    @Test func theOrderIsTheRecordsAndTheAttempts() {
        let records = [
            Self.record("run-2", variants: ["d", nil, "b"], savedVariant: "a"),
            Self.record("run-1", variants: ["c"], savedVariant: "c"),
        ]
        let variants: Set<String> = ["a", "b", "c", "d"]
        #expect(Self.due(records, variants: variants) == ["run-2/d", "run-2/b", "run-2/a", "run-1/c"])
    }

    /// A name used again after a deletion is the later run's, so the earlier run is not credited with its layout.
    @Test func aNameUsedAgainIsTheLaterRuns() {
        let earlier = Self.record("run-1", startedHoursAgo: 200)
        let later = Self.record("run-2", startedHoursAgo: 100)
        for records in [[earlier, later], [later, earlier]] {
            #expect(TasteRunIndex(records: records).run(savedAs: "japandi-1") == "run-2")
            #expect(Self.due(records) == ["run-2/japandi-1"])
        }
    }

    @Test func theIndexFindsAnAttemptsAndACritiquesVariant() {
        let index = TasteRunIndex(records: [
            Self.record("run-1", variants: ["a", nil]), Self.record("run-2", variants: [], savedVariant: "a-critic"),
        ])
        #expect(index.run(savedAs: "a") == "run-1")
        #expect(index.run(savedAs: "a-critic") == "run-2")
        #expect(index.run(savedAs: "good") == nil)
    }
}
