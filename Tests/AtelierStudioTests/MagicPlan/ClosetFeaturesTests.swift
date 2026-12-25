import AtelierCore
import Foundation
import Testing

@testable import AtelierStudio

/// The built-ins a plan has in a closet, brought in with it and updated (decisions 1815 to 1818). Made-up plans only.
struct ClosetFeaturesTests {
    typealias Export = SyntheticMagicPlanExport

    private let date = Date(timeIntervalSince1970: 1_790_000_000)

    private struct Setup {
        var directory: URL
        var house: House
        var library: ImportLibrary

        func room(_ slug: String) throws -> Room { try house.store(forRoom: slug).room() }

        func remove() { try? FileManager.default.removeItem(at: directory) }
    }

    private func setUp() throws -> Setup {
        let directory = try temporaryDirectory()
        let house = try House.openOrCreate(at: directory.appending(path: "house"), name: "Made-up House")
        return Setup(directory: directory, house: house, library: ImportLibrary(house: house))
    }

    private func create(_ export: Export, in setup: Setup, days: Double = 0) throws -> ImportRecord {
        let plan = setup.directory.appending(path: UUID().uuidString)
        try export.write(to: plan)
        return try setup.library.create(from: plan, at: date.addingTimeInterval(days * 86_400))
    }

    private func add(
        _ record: ImportRecord, in setup: Setup, closets: [Int]? = nil, features: Set<String>
    ) throws -> String {
        try setup.library.add(
            0, of: record.id, name: "Made-up Hall", ceilingHeight: 2.5, roomType: .other, closets: closets,
            features: features
        ).slug
    }

    private func review(
        _ export: Export, of hall: String, in setup: Setup, choices: RoomUpdateChoices = .defaults
    ) throws -> RoomUpdateReview {
        try RoomUpdater.review(
            record: try create(export, in: setup, days: 1),
            match: RoomUpdateMatch(foundIndex: 0, slug: hall, how: .sourceUID), house: setup.house, choices: choices)
    }

    private func answer(_ answer: RoomAnswer, of hall: String, in setup: Setup) throws {
        let store = try setup.house.store(forRoom: hall)
        let room = try store.room()
        try store.replaceRoom(
            with: try room.answering(answer), expecting: room,
            recording: HistoryEntry(timestamp: date, variant: "layout", roomAnswer: answer, actor: .user))
    }

    private func held(_ room: Room) -> [FixedFeature] { room.closets?.first?.fixedFeatures ?? [] }

    private func lines(_ review: RoomUpdateReview) -> [String] {
        RoomUpdateText.sections(review).first { $0.label == RoomUpdateText.featuresLabel }?.parts ?? []
    }

    /// The hall's plan with its closet's furniture changed.
    private func plan(_ change: (inout [Export.FurnitureSpec]) -> Void, west: Double = 0, depth: Double = 2) -> Export {
        var export = ClosetSamples.hallPlan(west: west, neighbor: ("Closet", "Made-up Closet"), depth: depth)
        export.floors[0].rooms[1].furniture = ClosetSamples.cabinetPlan().floors[0].rooms[1].furniture
        change(&export.floors[0].rooms[1].furniture)
        return export
    }

    // MARK: Bringing them in

    @Test func aClosetsChosenBuiltInsComeInWithItsRoom() throws {
        let setup = try setUp()
        defer { setup.remove() }
        let record = try create(ClosetSamples.cabinetPlan(), in: setup)
        // One of a closet that is not attached, and one outside it, are refused and add nothing.
        #expect(throws: ImportLibraryError.unknownFeature("1/mu-inside-1")) {
            try add(record, in: setup, closets: [], features: ["1/mu-inside-1"])
        }
        #expect(throws: ImportLibraryError.unknownFeature("1/mu-inside-3")) {
            try add(record, in: setup, features: ["1/mu-inside-3"])
        }
        #expect(try setup.house.rooms().isEmpty)
        let room = try setup.room(try add(record, in: setup, features: ["1/mu-inside-1", "1/mu-shelf"]))
        #expect(room.fixedFeatures.isEmpty && room.schemaVersion == 12)
        #expect(held(room).map(\.id) == ["baseCabinet-1", "shelving-1"])
        #expect(held(room).map(\.sourceUID) == ["mu-inside-1", "mu-shelf"])
        #expect(try #require(held(room).first).footprint.center.distance(to: Vec2(x: 6.42, z: 2.7)) < 0.02)
    }

    /// The found hall is a meter longer to the west than the house's, so its frame is not the house room's.
    @Test func attachingBuildsThemInTheHouseRoomsFrame() throws {
        let setup = try setUp()
        defer { setup.remove() }
        let hall = try add(try create(ClosetSamples.cabinetPlan(), in: setup), in: setup, closets: [], features: [])
        let newer = try create(plan({ _ in }, west: 1), in: setup, days: 1)
        let offered = try #require(setup.library.closetFeatures(of: 1, in: newer.id, attachingTo: hall))
        #expect(offered.reading.proposals.map(\.placement) == [.placed, .placed, .outsideCloset, .placed])
        #expect(throws: ImportLibraryError.unknownFeature("1/mu-inside-3")) {
            try setup.library.attach(1, of: newer.id, toRoom: hall, features: ["1/mu-inside-3"], at: date)
        }
        let done = try setup.library.attachReporting(
            1, of: newer.id, toRoom: hall, features: ["1/mu-inside-1"], at: date)
        #expect(done.note == nil && done.attachment.closetID == "closet-1")
        let room = try setup.room(hall)
        #expect(try #require(held(room).first).footprint.center.distance(to: Vec2(x: 6.42, z: 2.7)) < 0.02)
        let history = try setup.house.store(forRoom: hall).history()
        #expect(history.count == 1 && history.first?.schemaVersion == 21)
        // Nothing to ask about a closet the room has.
        #expect(setup.library.closetFeatures(of: 1, in: newer.id, attachingTo: hall) == nil)
    }

    /// What does not fit is listed with why (decision 1816).
    @Test func whatDoesNotFitSaysWhy() throws {
        let room = try ClosetSamples.hallWithCloset()
        var closet = try #require(room.closets?.first)
        closet.ceilingHeight = 2.1
        func proposal(_ id: String, _ kind: FixedFeature.Kind, x: Double, height: Double?) -> FeatureProposal {
            FeatureProposal(
                id: id, symbol: id, words: id,
                feature: FixedFeature(
                    id: "", kind: kind,
                    footprint: OrientedBox(center: Vec2(x: x, z: 1.5), width: 0.6, depth: 0.6, yawDegrees: 0),
                    height: height ?? 2.134, blocksFloor: true, origin: .detected),
                heightFromFile: height != nil, isExact: true, placement: .placed)
        }
        let reading = FeatureReading(
            proposals: [
                proposal("a", .fireplace, x: 7, height: 1), proposal("b", .tallCabinet, x: 7, height: 2.3),
                proposal("c", .baseCabinet, x: 9, height: 0.9), proposal("d", .tallCabinet, x: 7, height: nil),
                proposal("e", .baseCabinet, x: 6.39, height: 0.9),
            ], wallMounted: 0
        ).fitted(to: closet, in: room)
        #expect(reading.proposals.map(\.placement) == [.notInClosets, .aboveCeiling, .outsideCloset, .placed, .placed])
        // A height nobody gave is this ceiling's, and a footprint just past the wall is slid in.
        #expect(reading.proposals[3].feature.height == 2.1)
        #expect(abs(reading.proposals[4].feature.footprint.center.x - 6.42) < 1e-6)
        #expect(
            reading.proposals.prefix(3).map { RoomUpdateText.whyNotBroughtIn($0.placement) } == [
                "a closet can't hold a fireplace, so not brought in",
                "taller than the closet's ceiling, so not brought in", "outside the closet, so not brought in",
            ])
    }

    // MARK: Updating them

    @Test func findBuiltInsBringsThemIntoTheCloset() throws {
        let setup = try setUp()
        defer { setup.remove() }
        let hall = try add(try create(ClosetSamples.cabinetPlan(), in: setup), in: setup, features: [])
        let choices = RoomUpdateChoices(features: ["1/mu-inside-2": true, "1/mu-inside-3": true])
        let review = try BuiltInsFinder.review(forRoom: hall, house: setup.house, choices: choices)
        #expect(review.plan.accepted.isEmpty && review.plan.closetFeatures.first?.plan.accepted == ["1/mu-inside-2"])
        #expect(try setup.room(hall).allFixedFeatures.isEmpty)
        try RoomUpdater.apply(review, house: setup.house, at: date)
        let room = try setup.room(hall)
        #expect(room.fixedFeatures.isEmpty && held(room).map(\.sourceUID) == ["mu-inside-2"])
        let again = try BuiltInsFinder.review(forRoom: hall, house: setup.house)
        #expect(again.plan.room.closets == room.closets)
        #expect(
            RoomUpdateText.sections(again).first?.parts.contains(
                "In Made-up Closet: Already in the closet: baseCabinet-1") == true,
            "\(RoomUpdateText.sections(again))")
    }

    /// The plan's own follows the plan, and one the owner moved, finished or added stays (decision 1815).
    @Test func thePlanChangesOnlyItsOwn() throws {
        let setup = try setUp()
        defer { setup.remove() }
        let hall = try add(
            try create(ClosetSamples.cabinetPlan(), in: setup), in: setup,
            features: ["1/mu-inside-1", "1/mu-inside-2", "1/mu-shelf"])
        var moved = try #require(held(try setup.room(hall)).first)
        moved.footprint.center = Vec2(x: 6.42, z: 1.5)
        let added = FixedFeature(
            id: "tallCabinet-1", kind: .tallCabinet,
            footprint: OrientedBox(center: Vec2(x: 7.8, z: 1.2), width: 0.6, depth: 0.6, yawDegrees: 270), height: 2.1,
            blocksFloor: true, origin: .annotated)
        try answer(.setFixedFeatures([moved, added], closetID: "closet-1"), of: hall, in: setup)
        let mine = held(try setup.room(hall))
        // The newer plan has moved the first two and has no shelf.
        let newer = plan { furniture in
            furniture.removeAll { $0.uid == "mu-shelf" }
            furniture[0].move(to: Vec2(x: 0.3, z: 0.6))
            furniture[1].move(to: Vec2(x: 1.2, z: 2.7))
        }
        let review = try review(newer, of: hall, in: setup)
        let after = Dictionary(uniqueKeysWithValues: held(review.plan.room).map { ($0.id, $0) })
        #expect(after["baseCabinet-1"] == mine.first { $0.id == "baseCabinet-1" })
        #expect(after["tallCabinet-1"] == mine.first { $0.id == "tallCabinet-1" })
        let part = try #require(review.plan.closetFeatures.first?.plan)
        #expect(!part.accepted.contains("1/mu-inside-1"))
        #expect(part.features.contains(.onlyInDrawingRoom(featureID: "tallCabinet-1")))
        #expect(RoomUpdateText.removals(part).map(\.featureID) == ["shelving-1"])
        // Taking the plan's is the owner's choice.
        let taken = try self.review(
            newer, of: hall, in: setup, choices: RoomUpdateChoices(features: ["1/mu-inside-1": true]))
        let its = try #require(held(taken.plan.room).first { $0.id == "baseCabinet-1" })
        #expect(abs(its.footprint.center.z - 0.6) < 0.02)
    }

    /// One uid in the room and in its closet names neither (decision 1817).
    @Test func aUIDInTheRoomAndTheClosetMatchesNeither() throws {
        let setup = try setUp()
        defer { setup.remove() }
        let hall = try add(
            try create(ClosetSamples.cabinetPlan(), in: setup), in: setup, features: ["1/mu-inside-1"])
        let before = held(try setup.room(hall))
        var newer = plan { $0[0].move(to: Vec2(x: 0.3, z: 0.6)) }
        newer.floors[0].rooms[0].furniture = [
            .plain("basecabinet", width: 0.6, depth: 0.6, height: 0.9, at: Vec2(x: 2, z: 2.7), uid: "mu-inside-1")
        ]
        let review = try review(newer, of: hall, in: setup)
        #expect(held(review.plan.room) == before && review.plan.room.fixedFeatures.isEmpty)
        let part = try #require(review.plan.closetFeatures.first?.plan)
        #expect(part.features.contains(.keptAmbiguous(featureID: "baseCabinet-1")), "\(part.features)")
        #expect(review.plan.accepted.isEmpty && part.accepted.isEmpty)
        #expect(
            lines(review).contains {
                $0.contains("baseCabinet-1 kept as it is: two objects of the plan have its ID in MagicPlan")
            }, "\(lines(review))")
        // Added new from such a plan, neither keeps it, so a later plan does not take one for the other.
        let other = try create(newer, in: setup, days: 2)
        let second = try setup.room(
            try setup.library.add(
                0, of: other.id, name: "Second Hall", ceilingHeight: 2.5, roomType: .other,
                features: ["mu-inside-1", "1/mu-inside-1"]
            ).slug)
        #expect(second.allFixedFeatures.map(\.id) == ["baseCabinet-1", "baseCabinet-2"])
        #expect(second.allFixedFeatures.allSatisfy { $0.sourceUID == nil })
    }

    /// The plan has the closet's cabinet in the hall now: it leaves the closet only for the one brought into the hall.
    @Test func aBuiltInThePlanMovedOutOfTheClosetSaysWhere() throws {
        let setup = try setUp()
        defer { setup.remove() }
        let hall = try add(
            try create(ClosetSamples.cabinetPlan(), in: setup), in: setup, features: ["1/mu-inside-1"])
        let before = held(try setup.room(hall))
        var newer = plan { $0.removeFirst() }
        newer.floors[0].rooms[0].furniture = [
            .plain("basecabinet", width: 0.6, depth: 0.6, height: 0.9, at: Vec2(x: 2, z: 2.7), uid: "mu-inside-1")
        ]
        let review = try review(newer, of: hall, in: setup)
        #expect(held(review.plan.room) == before && review.plan.room.fixedFeatures.isEmpty)
        #expect(lines(review).contains { $0.contains("the plan now has it in the room") }, "\(lines(review))")
        let brought = try self.review(
            newer, of: hall, in: setup, choices: RoomUpdateChoices(features: ["mu-inside-1": true]))
        #expect(held(brought.plan.room).isEmpty)
        #expect(brought.plan.room.fixedFeatures.map(\.sourceUID) == ["mu-inside-1"])
    }

    /// The plan's own cabinet, moved with the wall it stands at, does not keep the plan's shape out (decision 1816).
    @Test func aShallowerClosetIsTakenWithItsOwnCabinetsMoved() throws {
        let setup = try setUp()
        defer { setup.remove() }
        let first = plan { furniture in
            furniture.removeAll { $0.uid != "mu-inside-1" }
            furniture[0].move(to: Vec2(x: 1.7, z: 1.5))
        }
        let hall = try add(try create(first, in: setup), in: setup, features: ["1/mu-inside-1"])
        let newer = plan(
            { furniture in
                furniture.removeAll { $0.uid != "mu-inside-1" }
                furniture[0].move(to: Vec2(x: 1.2, z: 1.5))
            }, depth: 1.5)
        let review = try review(
            newer, of: hall, in: setup, choices: RoomUpdateChoices(features: ["1/mu-inside-1": true]))
        let closet = try #require(review.plan.room.closets?.first)
        #expect(abs((closet.outline.map(\.x).max() ?? 0) - 7.62) < 1e-6, "\(RoomUpdateText.sections(review))")
        let cabinet = try #require(closet.fixedFeatures?.first)
        #expect(closet.fixedFeatures?.count == 1 && abs(cabinet.footprint.center.x - 7.32) < 0.02)
    }
}

extension SyntheticMagicPlanExport.FurnitureSpec {
    fileprivate mutating func move(to center: Vec2) {
        x = String(format: "%.4f", center.x)
        y = String(format: "%.4f", center.z)
    }
}

/// The made-up suite whose closets have built-ins (`closetPair(cabinets:)`, decision 1819).
struct SuiteBuiltInsTests {
    private let date = Date(timeIntervalSince1970: 1_790_000_000)

    @Test func theSuitesBuiltInsAreAddedOnlyWhenAskedFor() {
        let plain = SyntheticMagicPlanUpdate.closetPair()
        #expect(!(plain.before.planXML() + plain.after.planXML()).contains("cabinet"))
    }

    @Test func aNewerPlanMovesAddsAndRemovesThem() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let house = try House.openOrCreate(at: directory.appending(path: "house"), name: "Made-up House")
        let library = ImportLibrary(house: house)
        let pair = SyntheticMagicPlanUpdate.closetPair(cabinets: true)
        try pair.before.write(to: directory.appending(path: "before"))
        try pair.after.write(to: directory.appending(path: "after"))
        let before = try library.create(from: directory.appending(path: "before"), at: date)
        let closets = library.closetFeatures(of: 0, in: before.id)
        #expect(closets.map(\.title) == ["Made-up Linen Closet", "Made-up Walk-in"])
        #expect(closets.last?.reading.proposals.map(\.placement) == [.placed, .placed, .placed, .outsideCloset])
        let slug = try library.add(
            0, of: before.id, name: "Made-up Suite", ceilingHeight: 2.5, roomType: .bedroom,
            features: Set(closets.flatMap(\.recommendedIDs))
        ).slug
        let room = try house.store(forRoom: slug).room()
        #expect(room.closets?.map { $0.fixedFeatures?.count ?? 0 } == [1, 3, 0])
        let after = try library.create(
            from: directory.appending(path: "after"), at: date.addingTimeInterval(86_400))
        let match = RoomUpdateMatch(foundIndex: 0, slug: slug, how: .sourceUID)
        let first = try RoomUpdater.review(record: after, match: match, house: house)
        let ids = Set(first.plan.parts.flatMap(\.proposals).filter(\.isRecommended).map(\.id))
        let choices = RoomUpdateChoices(features: Dictionary(uniqueKeysWithValues: ids.map { ($0, true) }))
        let review = try RoomUpdater.review(record: after, match: match, house: house, choices: choices)
        let walkIn = try #require(review.plan.room.closets?.first { $0.name == "Made-up Walk-in" })
        #expect(
            walkIn.fixedFeatures?.compactMap(\.sourceUID).sorted() == [
                "a17e1022.00001022", "a17e1023.00001023", "a17e1026.00001026",
            ])
        let lines = RoomUpdateText.sections(first).first { $0.label == RoomUpdateText.featuresLabel }?.parts ?? []
        #expect(lines.contains { $0.contains("in the closet as baseCabinet-1") }, "\(lines)")
        #expect(!lines.contains { $0.contains("in the room as") }, "\(lines)")
        #expect(try review.plan.room.validated().closets?.count == review.plan.room.closets?.count)
    }
}
