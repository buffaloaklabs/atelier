import AtelierCore
import Foundation
import Testing

@testable import AtelierStudio

/// Find Built-Ins in Its Plan… (decision 1376), over made-up houses whose rooms were added with no fixed objects.
struct BuiltInsFinderTests {
    private typealias UID = SyntheticMagicPlanUpdate.CabinetUID

    /// The proposals with these uids brought in, or left out.
    private func choosing(_ uids: Set<String>) -> RoomUpdateChoices {
        RoomUpdateChoices(features: Dictionary(uniqueKeysWithValues: uids.map { ($0, true) }))
    }

    private let all: Set<String> = [UID.kept, UID.moved, UID.gone]

    /// A floor lamp standing where the base cabinet at 1.95 m along the south wall is, and a plant.
    private func lampOnACabinet(_ room: Room) -> Layout {
        var layout = SyntheticMagicPlanUpdate.sampleLayouts(for: room)[0].layout
        let maxZ = room.outline.map(\.z).max() ?? 0
        layout.items[0].position = Vec2(x: 1.95, z: maxZ - 0.3)
        return layout
    }

    private func bytes(_ url: URL) throws -> Data { try Data(contentsOf: url) }

    @Test func rereadingARoomsOwnPlanChangesOnlyItsFeatures() throws {
        let fixture = try CabinetUpdateHouse.make(features: [])
        defer { fixture.remove() }
        let store = try fixture.store
        // Two answers since: a ceiling of the owner's, and a door made a closet door.
        for answer in [
            RoomAnswer.ceilingHeight(2.6),
            .door(openingID: "door-1", kind: .closetDoor, swing: DoorSwing(style: .sliding)),
        ] {
            let room = try store.room()
            try store.replaceRoom(
                with: try room.answering(answer), expecting: room,
                recording: HistoryEntry(timestamp: Date(), variant: "main", roomAnswer: answer, actor: .user))
        }
        let room = try store.room()
        let source = try #require(BuiltInsFinder.source(of: fixture.slug, house: fixture.house))
        #expect(source.record.id == fixture.beforeID && source.foundIndex == 0)
        let review = try BuiltInsFinder.review(forRoom: fixture.slug, house: fixture.house)
        let plan = review.plan
        #expect(review.isRereading && plan.issues.isEmpty, "\(plan.issues)")
        #expect(plan.walls.isEmpty && plan.openings.isEmpty && plan.ceiling == nil)
        #expect(plan.conflicts.isEmpty && plan.carried.isEmpty && plan.dropped.isEmpty)
        #expect(plan.finishesCarried.isEmpty && plan.finishesDropped.isEmpty)
        #expect(Set(plan.proposals.map(\.id)) == all && plan.matchedFeatures.isEmpty)
        // Every one starts unchecked, so there is nothing to add yet.
        #expect(plan.accepted.isEmpty && plan.room == room && !review.canApply)
        let chosen = try BuiltInsFinder.review(forRoom: fixture.slug, house: fixture.house, choices: choosing(all))
        #expect(chosen.canApply)
        var expected = chosen.plan.room
        #expect(expected.fixedFeatures.map(\.id) == ["baseCabinet-1", "baseCabinet-2", "baseCabinet-3"])
        expected.fixedFeatures = []
        expected.schemaVersion = room.schemaVersion
        #expect(expected == room)
    }

    @Test func theReviewReadsInPlainWordsByGroup() throws {
        let fixture = try CabinetUpdateHouse.make(features: [UID.kept])
        defer { fixture.remove() }
        let review = try BuiltInsFinder.review(
            forRoom: fixture.slug, house: fixture.house, choices: choosing([UID.gone]))
        #expect(RoomUpdateText.title(review) == "Built-ins in Made-up Living's plan")
        #expect(RoomUpdateText.match(review).hasPrefix("From the plan imported "))
        #expect(!RoomUpdateText.matchNeedsAttention(review))
        #expect(RoomUpdateText.sections(review).map(\.label) == ["Fixed objects", "Layouts"])
        #expect(review.plan.offered.map(\.id) == [UID.moved, UID.gone])
        #expect(RoomUpdateText.featureGroups(review.plan).flatMap(\.proposalIDs) == [UID.moved, UID.gone])
        #expect(RoomUpdateText.builtInNotes(review.plan) == ["Already in the room: baseCabinet-1"])
        let parts = try #require(RoomUpdateText.sections(review).first).parts
        #expect(parts.count == 3 && parts[2] == "Already in the room: baseCabinet-1", "\(parts)")
        #expect(parts[0].hasPrefix("Base cabinet, 1′ 7½″ × 1′ 11½″ · against wall-2, "), "\(parts)")
        #expect(parts[0].hasSuffix(": not chosen") && parts[1].hasSuffix(": will be added as baseCabinet-2"))
    }

    @Test func aPlanWithNoBuiltInsSaysSo() throws {
        let fixture = try UpdateTestHouse.make(layouts: false, importAfter: false)
        defer { fixture.remove() }
        let review = try BuiltInsFinder.review(forRoom: fixture.slug, house: fixture.house)
        #expect(RoomUpdateText.builtInNotes(review.plan) == ["The plan has no built-ins in this room."])
    }

    @Test func applyingBringsInTheCheckedCabinetsAndKeepsTheAnswers() throws {
        let fixture = try CabinetUpdateHouse.make(features: [])
        defer { fixture.remove() }
        let store = try fixture.store
        let room = try store.room()
        let answer = RoomAnswer.ceilingHeight(2.6)
        try store.replaceRoom(
            with: try room.answering(answer), expecting: room,
            recording: HistoryEntry(timestamp: Date(), variant: "main", roomAnswer: answer, actor: .user))
        let outcome = try RoomUpdater.apply(
            try BuiltInsFinder.review(
                forRoom: fixture.slug, house: fixture.house, choices: choosing([UID.kept, UID.gone])),
            house: fixture.house)
        #expect(outcome.warnings.isEmpty && outcome.piecesAdded == 0)
        let after = try store.room()
        #expect(after.fixedFeatures.map(\.sourceUID) == [UID.kept, UID.gone])
        #expect(abs(after.ceilingHeight - 2.6) < 1e-9 && after.roomType == .livingRoom)
        #expect(after.openings == room.openings && after.walls.map(\.id) == room.walls.map(\.id))
        #expect(try store.history().last?.roomUpdate?.importID == fixture.beforeID)
    }

    @Test func theRecordsStatusIsLeftAsItWas() throws {
        let fixture = try CabinetUpdateHouse.make(features: [])
        defer { fixture.remove() }
        let file = fixture.library.url.appending(path: fixture.beforeID).appending(path: "import.json")
        let earlier = try bytes(file)
        _ = try RoomUpdater.apply(
            try BuiltInsFinder.review(forRoom: fixture.slug, house: fixture.house, choices: choosing(all)),
            house: fixture.house)
        #expect(try bytes(file) == earlier)
        // The newer plan still updates the room, its cabinets matched by uid.
        let update = try fixture.review()
        #expect(update.plan.matchedFeatures == [UID.kept: "baseCabinet-1", UID.moved: "baseCabinet-2"])
    }

    @Test func aRoomUpdatedSinceIsReadFromTheNewerPlan() throws {
        let fixture = try CabinetUpdateHouse.make(features: [])
        defer { fixture.remove() }
        _ = try RoomUpdater.apply(try fixture.review(), house: fixture.house)
        let room = try fixture.store.room()
        #expect(BuiltInsFinder.source(of: fixture.slug, house: fixture.house)?.record.id == fixture.afterRecord.id)
        // The updated room keeps the frame of the first import, 4 cm from the newer plan's.
        let review = try BuiltInsFinder.review(
            forRoom: fixture.slug, house: fixture.house, choices: choosing([UID.kept]))
        #expect(review.plan.issues.isEmpty, "\(review.plan.issues)")
        #expect(review.plan.room.walls == room.walls)
        let cabinet = try #require(review.plan.room.fixedFeatures.first { $0.sourceUID == UID.kept })
        #expect(cabinet.footprint.center.distance(to: Vec2(x: 0.45, z: 4.58)) < 0.001)
    }

    @Test func theEarlierRoomIsKeptBesideIt() throws {
        let fixture = try CabinetUpdateHouse.make(features: [])
        defer { fixture.remove() }
        let store = try fixture.store
        var files: [String] = []
        for uid in [UID.kept, UID.moved] {
            let earlier = try bytes(store.url.appending(path: "room.json"))
            let review = try BuiltInsFinder.review(
                forRoom: fixture.slug, house: fixture.house, choices: choosing([uid]))
            files.append(try RoomUpdater.apply(review, house: fixture.house).beforeFile)
            #expect(try bytes(store.url.appending(path: files.last!)) == earlier)
        }
        #expect(
            files == ["room-before-\(fixture.beforeID).json", "room-before-\(fixture.beforeID)-2.json"])
        #expect(try store.room().fixedFeatures.map(\.id) == ["baseCabinet-1", "baseCabinet-2"])
    }

    @Test func aLayoutStandingOnANewCabinetIsRepairedIntoACopyWithItsIgnores() throws {
        let fixture = try CabinetUpdateHouse.make(features: [])
        defer { fixture.remove() }
        let store = try fixture.store
        let room = try store.room()
        var layout = lampOnACabinet(room)
        let report = RuleCatalog.standard.evaluate(prepared: try PreparedRoom(room), layout: layout)
        #expect(report.isValid)
        // The owner accepted a soft finding of the layout.
        let ignore = try #require(
            zip(report.findings, report.findingIdentities).lazy.compactMap { finding, identity in
                identity.flatMap {
                    IgnoredFinding(finding, identity: $0, note: "Fine by me.", at: UpdateTestHouse.beforeDate)
                }
            }.first)
        layout.ignoredFindings = [ignore]
        layout.schemaVersion = layout.lowestSchemaVersion
        try store.addVariant(named: "lamp", layout: layout)
        let clear = SyntheticMagicPlanUpdate.sampleLayouts(for: room)[0].layout
        try store.addVariant(named: "clear", layout: clear)
        let earlier = try bytes(store.url.appending(path: "designs/lamp.json"))
        let review = try BuiltInsFinder.review(forRoom: fixture.slug, house: fixture.house, choices: choosing(all))
        #expect(review.newVariants.map(\.name) == ["lamp-updated"])
        #expect(review.layouts.first { $0.variant == "clear" }?.fate == .kept)
        _ = try RoomUpdater.apply(review, house: fixture.house)
        #expect(try bytes(store.url.appending(path: "designs/lamp.json")) == earlier)
        let copy = try store.layout(variant: "lamp-updated")
        #expect(copy.ignoredFindings == [ignore])
        #expect(copy.items[0].position != layout.items[0].position)
        #expect(
            RuleCatalog.standard.evaluate(prepared: try PreparedRoom(store.room()), layout: copy, ignores: .none)
                .isValid)
    }

    @Test func findingTwiceProposesNothingNew() throws {
        let fixture = try CabinetUpdateHouse.make(features: [])
        defer { fixture.remove() }
        _ = try RoomUpdater.apply(
            try BuiltInsFinder.review(forRoom: fixture.slug, house: fixture.house, choices: choosing(all)),
            house: fixture.house)
        let room = try fixture.store.room()
        // Even asked for again.
        for choices in [RoomUpdateChoices.defaults, choosing(all)] {
            let again = try BuiltInsFinder.review(forRoom: fixture.slug, house: fixture.house, choices: choices)
            #expect(again.plan.offered.isEmpty && again.plan.accepted.isEmpty)
            #expect(Set(again.plan.matchedFeatures.keys) == all)
            #expect(again.plan.room == room && !again.canApply)
            #expect(RoomUpdateText.featureGroups(again.plan).isEmpty)
            #expect(
                RoomUpdateText.builtInNotes(again.plan) == [
                    "Already in the room: baseCabinet-1, baseCabinet-2 and baseCabinet-3",
                    "The plan has no others.",
                ])
        }
    }

    @Test func anEarlierBuiltInMayBecomeTheCabinetItIs() throws {
        let fixture = try CabinetUpdateHouse.make(features: [UID.kept])
        defer { fixture.remove() }
        let store = try fixture.store
        // As an update before cabinets had kinds left it.
        var room = try store.room()
        room.fixedFeatures[0].id = "builtIn-1"
        room.fixedFeatures[0].kind = .builtIn
        room.fixedFeatures[0].sourceUID = nil
        room.schemaVersion = room.lowestSchemaVersion
        try ContractCoding.encoder.encode(room).write(to: store.url.appending(path: "room.json"))
        let review = try BuiltInsFinder.review(
            forRoom: fixture.slug, house: fixture.house, choices: choosing([UID.kept]))
        #expect(review.plan.offered.map(\.id).contains(UID.kept))
        let feature = try #require(review.plan.room.fixedFeature("builtIn-1"))
        #expect(feature.kind == .baseCabinet && feature.sourceUID == UID.kept)
        let proposal = try #require(review.plan.offered.first { $0.id == UID.kept })
        #expect(
            RoomUpdateText.label(proposal, in: review.plan).contains(
                " · in the room as builtIn-1, which becomes a base cabinet"))
        _ = try RoomUpdater.apply(review, house: fixture.house)
        let again = try BuiltInsFinder.review(forRoom: fixture.slug, house: fixture.house)
        #expect(!again.plan.offered.map(\.id).contains(UID.kept))
    }

    @Test func aRereadingOffersNoRemoval() throws {
        let fixture = try CabinetUpdateHouse.make(features: [UID.kept])
        defer { fixture.remove() }
        let store = try fixture.store
        var room = try store.room()
        room.fixedFeatures[0].sourceUID = "a17e0999.00000999"
        room.fixedFeatures[0].footprint.center = Vec2(x: 2.6, z: 2.4)
        try ContractCoding.encoder.encode(room).write(to: store.url.appending(path: "room.json"))
        var choices = choosing(all)
        choices.removals = ["baseCabinet-1": true]
        let review = try BuiltInsFinder.review(forRoom: fixture.slug, house: fixture.house, choices: choices)
        #expect(RoomUpdateText.removals(review.plan).isEmpty && RoomUpdateText.leftThoughGone(review.plan) == nil)
        #expect(review.plan.room.fixedFeature("baseCabinet-1") == room.fixedFeatures[0])
    }

    @Test func aRoomKeepsItsClosetAndNoIDIsReused() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        var export = ClosetSamples.hallPlan()
        for (index, x) in [1.0, 1.6].enumerated() {
            export.floors[0].rooms[0].furniture.append(
                .plain(
                    "basecabinet", width: 0.6, depth: 0.6, height: 0.9, at: Vec2(x: x, z: 2.7), angle: .pi,
                    uid: "mu-hall-\(index + 1)"))
        }
        try export.write(to: directory.appending(path: "plan"))
        let house = try House.openOrCreate(at: directory.appending(path: "house"), name: "Made-up House")
        let library = ImportLibrary(house: house)
        let record = try library.create(from: directory.appending(path: "plan"), at: UpdateTestHouse.beforeDate)
        let slug = try library.add(0, of: record.id, name: "Made-up Hall", ceilingHeight: 2.5, roomType: .other).slug
        let store = try house.store(forRoom: slug)
        try store.addVariant(named: "dressed", layout: ClosetUpdateHouse.dressed(try store.room()))
        let room = try store.room()
        #expect(room.closets?.map(\.id) == ["closet-1"])
        // An earlier room held two cabinets, and a layout still faces a third.
        var before = room
        before.fixedFeatures = [2, 3].map { number in
            FixedFeature(
                id: "baseCabinet-\(number)", kind: .baseCabinet,
                footprint: OrientedBox(center: Vec2(x: 3, z: 1), width: 0.6, depth: 0.6, yawDegrees: 0), height: 0.9,
                blocksFloor: true)
        }
        before.schemaVersion = before.lowestSchemaVersion
        try ContractCoding.encoder.encode(before).write(to: store.url.appending(path: "room-before-old.json"))
        var facing = ClosetUpdateHouse.dressed(room)
        facing.items = []
        facing.zones = [Zone(id: "view", purpose: .reading, focalPoint: .feature(id: "baseCabinet-5"))]
        try store.addVariant(named: "facing", copying: nil)
        try ContractCoding.encoder.encode(facing).write(to: store.url.appending(path: "designs/facing.json"))
        let review = try BuiltInsFinder.review(
            forRoom: slug, house: house, choices: choosing(["mu-hall-1", "mu-hall-2"]))
        #expect(review.layouts.first { $0.variant == "dressed" }?.fate == .kept)
        _ = try RoomUpdater.apply(review, house: house)
        let after = try store.room()
        #expect(after.closets == room.closets && after.openings == room.openings)
        #expect(after.fixedFeatures.map(\.id) == ["baseCabinet-6", "baseCabinet-7"])
        // The import still says which closet is attached.
        #expect(
            library.records().records.flatMap(\.rooms).flatMap { $0.attachments ?? [] }.map(\.closetID)
                == ["closet-1"])
    }

    /// A room from a capture, and one whose stored plan is gone or cannot be read: why, and nothing written.
    @Test func aRoomWithoutAStoredPlanSaysWhy() throws {
        let fixture = try CabinetUpdateHouse.make(features: [])
        defer { fixture.remove() }
        func snapshot() throws -> [String: Data] {
            var files: [String: Data] = [:]
            for case let path as String in try #require(
                FileManager.default.enumerator(atPath: fixture.house.url.path))
            {
                files[path] = try? Data(contentsOf: fixture.house.url.appending(path: path))
            }
            return files
        }
        let captured = try fixture.house.addRoom(
            try fixtureCatalog.room("bedroom-rect").validated(), name: "Made-up Bedroom")
        var earlier = try snapshot()
        let notFrom = BuiltInsFinderError.notFromMagicPlan(slug: captured.slug)
        #expect(BuiltInsFinder.source(of: captured.slug, house: fixture.house) == nil)
        #expect(throws: notFrom) { try BuiltInsFinder.review(forRoom: captured.slug, house: fixture.house) }
        #expect(notFrom.description == "This room did not come from a MagicPlan plan.")
        #expect(BuiltInsFinder.problem(forRoom: captured.slug, house: fixture.house) == notFrom)
        #expect(BuiltInsFinder.problem(forRoom: fixture.slug, house: fixture.house) == nil)
        #expect(try snapshot() == earlier)

        let file = fixture.library.url.appending(path: fixture.beforeID).appending(path: "plan.xml")
        try Data("not a plan".utf8).write(to: file)
        earlier = try snapshot()
        #expect(throws: BuiltInsFinderError.planUnreadable(importID: fixture.beforeID)) {
            try BuiltInsFinder.review(forRoom: fixture.slug, house: fixture.house)
        }
        try FileManager.default.removeItem(at: file)
        earlier["imports/\(fixture.beforeID)/plan.xml"] = nil
        let missing = BuiltInsFinderError.planMissing(importID: fixture.beforeID)
        #expect(throws: missing) { try BuiltInsFinder.review(forRoom: fixture.slug, house: fixture.house) }
        #expect(BuiltInsFinder.problem(forRoom: fixture.slug, house: fixture.house) == missing)
        #expect(missing.description == "The plan this room came from is not in the house's imports folder.")
        #expect(try snapshot() == earlier)
    }
}
