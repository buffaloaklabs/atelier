import AtelierCore
import Foundation
import Testing

@testable import AtelierStudio

/// A cabinet moved to another room in MagicPlan keeps its finish (decision 1475), over a made-up kitchen and pantry.
struct MovedFinishTests {
    private let navy = SurfaceFinish(kind: .paint, name: "Hale Navy", source: .lab)
    private let oak = SurfaceFinish(kind: .wood, name: "White Oak", source: .lab)
    private let green = SurfaceFinish(kind: .paint, name: "Made-up Green", source: .lab)

    private static let kitchen = "made-up-kitchen"
    private static let pantry = "made-up-pantry"
    private static let cabinet = "mu-moved"

    /// The two rooms side by side, each with its furniture.
    private static func plan(
        kitchen: [SyntheticMagicPlanExport.FurnitureSpec], pantry: [SyntheticMagicPlanExport.FurnitureSpec]
    ) -> SyntheticMagicPlanExport {
        func room(_ label: String, x: Double, _ furniture: [SyntheticMagicPlanExport.FurnitureSpec])
            -> SyntheticMagicPlanExport.RoomSpec
        {
            var spec = SyntheticMagicPlanExport.RoomSpec(
                type: "Kitchen", label: label, origin: Vec2(x: x, z: 0),
                points: [Vec2(x: 0, z: 0), Vec2(x: 5, z: 0), Vec2(x: 5, z: 4), Vec2(x: 0, z: 4)],
                ceilingHeight: 2.5, furniture: furniture)
            spec.uid = "uid-\(label)"
            return spec
        }
        return SyntheticMagicPlanExport(floors: [
            .init(
                floorType: 0, floorName: "Made-up Floor",
                rooms: [room("Made-up Kitchen", x: 0, kitchen), room("Made-up Pantry", x: 9, pantry)])
        ])
    }

    /// A base cabinet backed onto the south wall.
    private static func base(_ uid: String, x: Double = 2) -> SyntheticMagicPlanExport.FurnitureSpec {
        .plain("basecabinet", width: 0.6, depth: 0.6, height: 0.9, at: Vec2(x: x, z: 3.7), angle: .pi, uid: uid)
    }

    private static let sofa = SyntheticMagicPlanExport.FurnitureSpec.plain(
        "sofa", width: 2, depth: 0.9, height: 0.85, at: Vec2(x: 2, z: 1), uid: "mu-sofa")

    /// Both rooms added from a plan with the cabinet in the kitchen, and a newer plan imported.
    private struct Fixture {
        let directory: URL
        let house: House
        let after: ImportRecord

        init(before: SyntheticMagicPlanExport, after: SyntheticMagicPlanExport) throws {
            directory = try temporaryDirectory()
            try before.write(to: directory.appending(path: "before"))
            try after.write(to: directory.appending(path: "after"))
            house = try House.openOrCreate(at: directory.appending(path: "house"), name: "Made-up House")
            let library = ImportLibrary(house: house)
            let record = try library.create(from: directory.appending(path: "before"), at: UpdateTestHouse.beforeDate)
            for (index, name) in ["Made-up Kitchen", "Made-up Pantry"].enumerated() {
                _ = try library.add(
                    index, of: record.id, name: name, ceilingHeight: 2.5, roomType: .other,
                    features: index == 0 ? [MovedFinishTests.cabinet] : [])
            }
            self.after = try library.create(
                from: directory.appending(path: "after"), at: UpdateTestHouse.afterDate)
        }

        func finish(_ body: SurfaceFinish, counter: SurfaceFinish? = nil, in slug: String) throws {
            let store = try house.store(forRoom: slug)
            let room = try store.room()
            let answer = RoomAnswer.featureFinishes(
                featureIDs: ["baseCabinet-1"], body: .set(body), counter: counter.map(FinishChange.set) ?? .keep)
            try store.replaceRoom(
                with: try room.answering(answer), expecting: room,
                recording: HistoryEntry(
                    timestamp: UpdateTestHouse.beforeDate, variant: "main", roomAnswer: answer, actor: .user))
        }

        /// The review of one room from the newer plan, with every object there brought in.
        func review(_ slug: String) throws -> RoomUpdateReview {
            func review(_ choices: RoomUpdateChoices) throws -> RoomUpdateReview {
                try RoomUpdater.review(
                    record: after,
                    match: RoomUpdateMatch(
                        foundIndex: slug == MovedFinishTests.kitchen ? 0 : 1, slug: slug, how: .sourceUID),
                    house: house, choices: choices)
            }
            let proposals = try review(.defaults).plan.proposals
            return try review(
                RoomUpdateChoices(features: Dictionary(uniqueKeysWithValues: proposals.map { ($0.id, true) })))
        }

        func remove() { try? FileManager.default.removeItem(at: directory) }
    }

    /// Whichever of the two rooms is updated first: the kitchen has the cabinet still, or only its earlier room does.
    @Test(arguments: [false, true])
    func aCabinetMovedToAnotherRoomKeepsItsFinish(kitchenFirst: Bool) throws {
        let fixture = try Fixture(
            before: Self.plan(kitchen: [Self.base(Self.cabinet)], pantry: []),
            after: Self.plan(kitchen: [Self.sofa], pantry: [Self.base(Self.cabinet, x: 3)]))
        defer { fixture.remove() }
        try fixture.finish(navy, counter: oak, in: Self.kitchen)
        if kitchenFirst {
            try RoomUpdater.apply(try fixture.review(Self.kitchen), house: fixture.house)
            #expect(try fixture.house.store(forRoom: Self.kitchen).room().fixedFeatures.isEmpty)
        }
        let review = try fixture.review(Self.pantry)
        #expect(review.canApply)
        let moved = try #require(review.plan.room.fixedFeatures.first)
        #expect(moved.sourceUID == Self.cabinet && moved.bodyFinish == navy && moved.counterFinish == oak)
        #expect(
            RoomUpdateText.features(review.plan).contains {
                $0.hasSuffix("; keeps its finish from Made-up Kitchen, Hale Navy with a top in White Oak")
            }, "\(RoomUpdateText.features(review.plan))")
        try RoomUpdater.apply(review, house: fixture.house)
        #expect(try fixture.house.store(forRoom: Self.pantry).room().fixedFeatures.first?.bodyFinish == navy)
    }

    /// A line of the kitchen's history from a newer version, and one that is no line, hide no other (decision 1729).
    @Test func aFinishIsFoundPastALineThatCannotBeRead() throws {
        let fixture = try Fixture(
            before: Self.plan(kitchen: [Self.base(Self.cabinet)], pantry: []),
            after: Self.plan(kitchen: [Self.sofa], pantry: [Self.base(Self.cabinet, x: 3)]))
        defer { fixture.remove() }
        try fixture.finish(navy, in: Self.kitchen)
        try RoomUpdater.apply(try fixture.review(Self.kitchen), house: fixture.house)
        let file = try fixture.house.store(forRoom: Self.kitchen).url.appending(path: "history.jsonl")
        let lines = "{\"schemaVersion\":\(HistoryEntry.currentSchemaVersion + 1)}\nnot json\n"
        try (try Data(contentsOf: file) + Data(lines.utf8)).write(to: file)
        #expect(try fixture.review(Self.pantry).plan.room.fixedFeatures.first?.bodyFinish == navy)
    }

    /// Its own finish goes before the one its new run would give it.
    @Test func aMovedCabinetsFinishGoesBeforeItsRuns() throws {
        let fixture = try Fixture(
            before: Self.plan(kitchen: [Self.base(Self.cabinet)], pantry: []),
            after: Self.plan(kitchen: [Self.sofa], pantry: [Self.base(Self.cabinet, x: 2.6)]))
        defer { fixture.remove() }
        try fixture.finish(navy, in: Self.kitchen)
        let store = try fixture.house.store(forRoom: Self.pantry)
        let bare = try store.room()
        var room = bare
        room.fixedFeatures = [
            FixedFeature(
                id: "baseCabinet-1", kind: .baseCabinet,
                footprint: OrientedBox(center: Vec2(x: 2, z: 3.7), width: 0.6, depth: 0.6, yawDegrees: 180),
                height: 0.9, blocksFloor: true, bodyFinish: green)
        ]
        room.schemaVersion = room.lowestSchemaVersion
        try store.replaceRoom(
            with: room, expecting: bare,
            recording: HistoryEntry(
                timestamp: UpdateTestHouse.beforeDate, variant: "main", roomAnswer: .ceilingHeight(2.5), actor: .user))
        let plan = try fixture.review(Self.pantry).plan
        #expect(plan.room.fixedFeatures.map(\.bodyFinish) == [green, navy])
        #expect(plan.finishesTaken.isEmpty)
    }

    /// With the uid on an object of each room, the plan does not say which is the one that was finished.
    @Test func anObjectWhoseUIDThePlanHasTwiceTakesNoFinish() throws {
        let fixture = try Fixture(
            before: Self.plan(kitchen: [Self.base(Self.cabinet)], pantry: []),
            after: Self.plan(kitchen: [Self.base(Self.cabinet)], pantry: [Self.base(Self.cabinet, x: 3)]))
        defer { fixture.remove() }
        try fixture.finish(navy, in: Self.kitchen)
        let plan = try fixture.review(Self.pantry).plan
        #expect(plan.room.fixedFeatures.count == 1 && plan.room.fixedFeatures[0].bodyFinish == nil)
    }

    /// A cabinet drawn anew has another uid: it may be the one deleted next door, which only a guess would say.
    @Test func anObjectWithAnotherUIDTakesNoFinish() throws {
        let fixture = try Fixture(
            before: Self.plan(kitchen: [Self.base(Self.cabinet)], pantry: []),
            after: Self.plan(kitchen: [Self.sofa], pantry: [Self.base("mu-other", x: 2)]))
        defer { fixture.remove() }
        try fixture.finish(navy, in: Self.kitchen)
        let plan = try fixture.review(Self.pantry).plan
        #expect(plan.room.fixedFeatures.count == 1 && plan.room.fixedFeatures[0].bodyFinish == nil)
    }
}
