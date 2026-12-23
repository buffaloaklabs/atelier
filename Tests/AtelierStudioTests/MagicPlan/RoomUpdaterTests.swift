import AtelierCore
import Foundation
import Testing

@testable import AtelierStudio

/// Reviewing and applying a room's update end to end, over a made-up house (decisions 1041 to 1050).
struct RoomUpdaterTests {
    private func review(_ fixture: UpdateTestHouse, choices: RoomUpdateChoices = .defaults) throws -> RoomUpdateReview {
        try RoomUpdater.review(
            record: fixture.afterRecord, match: RoomUpdateMatch(foundIndex: 0, slug: fixture.slug, how: .sourceUID),
            house: fixture.house, choices: choices)
    }

    /// The recommended features brought in, as `--accept-features` does.
    private func accepting(_ fixture: UpdateTestHouse) throws -> RoomUpdateChoices {
        let first = try review(fixture)
        return RoomUpdateChoices(
            features: Dictionary(uniqueKeysWithValues: first.plan.proposals.map { ($0.id, $0.isRecommended) }))
    }

    /// Validation writes meters; the review shows feet and inches (decision 1456).
    @Test func theReviewsProblemsAreInFeet() throws {
        let fixture = try UpdateTestHouse.make()
        defer { fixture.remove() }
        var review = try review(fixture)
        review.plan.issues = [ValidationIssue(path: "/ceilingHeight", problem: "is 1.93 m, below 2.03 m")]
        let problems = try #require(RoomUpdateText.sections(review).first)
        #expect(problems.label == "Problems")
        #expect(problems.parts == ["/ceilingHeight: is 6′ 4″, below 6′ 8″"])
    }

    @Test func anUpdateReplacesTheRoomInPlaceAndAddsTheRepairedVariant() throws {
        let fixture = try UpdateTestHouse.make()
        defer { fixture.remove() }
        let store = try fixture.store
        try store.setActiveVariant("reading-corner")
        let review = try review(fixture, choices: try accepting(fixture))
        #expect(review.canApply)
        #expect(review.newVariants.map(\.name) == ["reading-corner-updated"])
        #expect(review.newActiveVariant == "reading-corner-updated")
        let outcome = try RoomUpdater.apply(review, house: fixture.house)
        #expect(outcome.warnings.isEmpty)
        #expect(outcome.slug == fixture.slug && outcome.addedVariants == ["reading-corner-updated"])
        #expect(outcome.piecesAdded == 2)
        // The same slug, the room updated, the old variants kept beside the new one.
        let room = try store.room()
        #expect(room.id == fixture.slug && room.sourceUID == SyntheticMagicPlanUpdate.roomUID)
        #expect(room.fixedFeatures.map(\.kind) == [.fireplace, .radiator])
        let manifest = try store.manifest()
        #expect(
            manifest.variants.map(\.name) == [
                "main", "good", "reading-corner", "blocked-corner", "reading-corner-updated",
            ])
        #expect(manifest.activeVariant == "reading-corner-updated")
        #expect(try fixture.house.rooms().map(\.slug) == [fixture.slug])
        #expect(FileManager.default.fileExists(atPath: store.url.appending(path: outcome.beforeFile).path))
        // The record's found room is marked, its room the updated one, its values those still to measure.
        let record = try fixture.library.record(fixture.afterRecord.id)
        #expect(record.rooms[0].status == .updated(slug: fixture.slug) && record.schemaVersion == 2)
        // The found room stays as MagicPlan gave it (decision 1052).
        #expect(record.rooms[0].room == fixture.afterRecord.rooms[0].room)
        #expect(fixture.library.recordAdding(fixture.slug) == record.id)
        // The checklist after: the added door has no swing yet, MagicPlan's proposal with it.
        #expect(room.annotationGaps.contains(.doorWithoutSwing(openingID: "door-2")))
        #expect(fixture.library.pending(forRoom: fixture.slug).proposals.swings["door-2"] != nil)
        // The pieces: the sofa and the armchair, owned.
        let pieces = try PieceCatalog(house: fixture.house).pieces()
        #expect(pieces.map(\.kind) == [.sofa, .armchair] && pieces.allSatisfy { $0.status == .owned })
        // Nothing to update any more: the found room is used.
        let records = fixture.library.records().records
        #expect(
            RoomUpdateMatcher.matches(
                record: record, rooms: RoomUpdateMatcher.updatableRooms(house: fixture.house, records: records),
                records: records
            ).isEmpty)
    }

    @Test func aRoomChangedBetweenReviewAndApplyIsRefused() throws {
        let fixture = try UpdateTestHouse.make(layouts: false)
        defer { fixture.remove() }
        let review = try review(fixture)
        let store = try fixture.store
        let room = try store.room()
        try store.replaceRoom(
            with: try room.answering(.ceilingHeight(2.6)), expecting: room,
            recording: HistoryEntry(timestamp: Date(), variant: "main", roomAnswer: .ceilingHeight(2.6), actor: .user))
        #expect(throws: RoomUpdateError.store(.roomChanged)) { try RoomUpdater.apply(review, house: fixture.house) }
        #expect(try fixture.library.record(fixture.afterRecord.id).rooms[0].status == .pending)
    }

    @Test func choicesReachThePlan() throws {
        let fixture = try UpdateTestHouse.make(layouts: false)
        defer { fixture.remove() }
        let byDefault = try review(fixture)
        #expect(byDefault.plan.room.fixedFeatures.isEmpty)
        let fireplace = try #require(byDefault.plan.proposals.first { $0.feature.kind == .fireplace })
        var choices = try accepting(fixture)
        choices.features[fireplace.id] = false
        let without = try review(fixture, choices: choices)
        #expect(without.plan.room.fixedFeatures.map(\.kind) == [.radiator])
    }

    @Test func theTextNamesEverySection() throws {
        let fixture = try UpdateTestHouse.make()
        defer { fixture.remove() }
        let review = try review(fixture, choices: try accepting(fixture))
        #expect(RoomUpdateText.title(review).hasPrefix("Update Made-up Living from the plan of "))
        #expect(RoomUpdateText.match(review) == "Matched by MagicPlan's room ID · 2 openings agree · 1 removed")
        #expect(!RoomUpdateText.matchNeedsAttention(review))
        var byRecord = review
        byRecord.plan.match.how = .importRecord
        #expect(RoomUpdateText.matchNeedsAttention(byRecord))
        #expect(RoomUpdateText.match(byRecord).hasPrefix("Matched by name · "))
        var disagreeing = review
        disagreeing.plan.openingAgreement.disagree = 1
        #expect(RoomUpdateText.matchNeedsAttention(disagreeing))
        #expect(RoomUpdateText.match(disagreeing).contains("1 disagrees"))
        var others = review
        others.plan.otherObjects = 2
        #expect(RoomUpdateText.features(others.plan).contains("2 other objects not brought over"))
        let sections = RoomUpdateText.sections(review)
        #expect(
            sections.map(\.label) == [
                "Walls", "Ceiling", "Openings", "Fixed objects", "Pieces", "Answers", "Finishes", "Layouts",
            ])
        let text = Dictionary(uniqueKeysWithValues: sections.map { ($0.label, $0.parts.joined(separator: " · ")) })
        #expect(text["Walls"]?.contains("split into") == true && text["Walls"]?.contains("moved") == true)
        #expect(text["Ceiling"]?.contains("→") == true)
        #expect(text["Openings"]?.contains("door-2 added (needs its swing)") == true)
        #expect(text["Openings"]?.contains("removed") == true)
        #expect(text["Fixed objects"]?.contains("+ Fireplace as fireplace-1 against wall-") == true)
        #expect(text["Fixed objects"]?.contains("1 wall- or ceiling-mounted object not brought over") == true)
        #expect(text["Pieces"] == "2 new owned pieces for the catalog (Sofa and Armchair)")
        #expect(text["Layouts"]?.contains("good: still valid") == true)
        #expect(text["Layouts"]?.contains("→ repaired as reading-corner-updated") == true)
        #expect(text["Layouts"]?.contains("blocked-corner: stays as it is, invalid") == true)
    }

    // MARK: The review's fixes (decisions 1051 to 1058)

    @Test func theAsImportedRoomIsKeptForTheNextUpdate() throws {
        let fixture = try UpdateTestHouse.make(layouts: false)
        defer { fixture.remove() }
        let asImported = fixture.afterRecord.rooms[0].room
        _ = try RoomUpdater.apply(try review(fixture), house: fixture.house)
        let record = try fixture.library.record(fixture.afterRecord.id)
        #expect(record.rooms[0].room == asImported)
        let previous = RoomUpdater.previousImport(of: fixture.slug, excluding: "none", library: fixture.library)
        #expect(previous == PreviousImport(room: asImported, sharesIDs: false))
    }

    @Test func aCeilingTheOwnerTypedAtAddSurvivesAnUpdateThatKeepsMagicPlansNumber() throws {
        let fixture = try UpdateTestHouse.make(layouts: false)
        defer { fixture.remove() }
        // The owner corrects the ceiling after adding; MagicPlan's after plan gives a new ceiling, so this is a
        // conflict, MagicPlan's checked. A second plan that keeps that number then leaves the owner's value alone.
        let first = try review(fixture)
        #expect(first.plan.conflicts.contains { $0.value == .ceiling && !$0.keepsOldByDefault })
        _ = try RoomUpdater.apply(first, house: fixture.house)
        let store = try fixture.store
        let room = try store.room()
        try store.replaceRoom(
            with: try room.answering(.ceilingHeight(2.7)), expecting: room,
            recording: HistoryEntry(timestamp: Date(), variant: "main", roomAnswer: .ceilingHeight(2.7), actor: .user))
        let again = try fixture.library.create(
            from: fixture.directory.appending(path: "after"), at: UpdateTestHouse.afterDate.addingTimeInterval(3600))
        let second = try RoomUpdater.review(
            record: again, match: RoomUpdateMatch(foundIndex: 0, slug: fixture.slug, how: .sourceUID),
            house: fixture.house)
        #expect(second.plan.conflicts.isEmpty)
        #expect(abs(second.plan.room.ceilingHeight - 2.7) < 1e-9)
    }

    @Test func aLayoutAlreadyFailingIsNotCopiedOnASecondUpdate() throws {
        let fixture = try UpdateTestHouse.make()
        defer { fixture.remove() }
        let store = try fixture.store
        try store.setActiveVariant("blocked-corner")
        _ = try RoomUpdater.apply(try review(fixture), house: fixture.house)
        let names = try store.manifest().variants.map(\.name)
        let again = try fixture.library.create(
            from: fixture.directory.appending(path: "after"), at: UpdateTestHouse.afterDate.addingTimeInterval(3600))
        let second = try RoomUpdater.review(
            record: again, match: RoomUpdateMatch(foundIndex: 0, slug: fixture.slug, how: .sourceUID),
            house: fixture.house)
        #expect(second.newVariants.isEmpty)
        let fates = Dictionary(uniqueKeysWithValues: second.layouts.map { ($0.variant, $0.fate) })
        #expect(fates["blocked-corner"] == .alreadyInvalid && fates["reading-corner"] == .alreadyInvalid)
        #expect(second.newActiveVariant == nil)
        _ = try RoomUpdater.apply(second, house: fixture.house)
        #expect(try store.manifest().variants.map(\.name) == names)
        #expect(try store.manifest().activeVariant == "blocked-corner")
        #expect(
            RoomUpdateText.layout(second.layouts.first { $0.variant == "blocked-corner" }!)
                == "blocked-corner: already invalid before the update; left as it is")
    }

    @Test func idsAnEarlierRoomOrAVariantUsedAreNotReused() throws {
        let fixture = try UpdateTestHouse.make(layouts: false)
        defer { fixture.remove() }
        let store = try fixture.store
        // A variant still names window-9, and ignores findings at other things gone, and an earlier room held wall-20.
        var layout = SyntheticMagicPlanUpdate.sampleLayouts(for: try store.room())[0].layout
        layout.zones = [Zone(id: "view", purpose: .reading, focalPoint: .opening(id: "window-9"))]
        func ignore(
            _ rule: RuleID, openings: [String] = [], features: [String] = [], accepting: [String] = [],
            problems: [String] = []
        ) -> IgnoredFinding {
            IgnoredFinding(
                identity: FindingIdentity(
                    ruleID: rule, key: "", itemIDs: [], openingIDs: openings, featureIDs: features),
                acceptedOpeningIDs: accepting, problems: problems, ignoredAt: Date(timeIntervalSince1970: 0))
        }
        layout.ignoredFindings = [
            ignore("doorSwingClear", openings: ["door-7"]), ignore("fireplaceClear", features: ["fireplace-5"]),
            ignore("passageConnectivity", accepting: ["door-8"]),
            ignore("deskGlare", problems: ["faces window-12"]),
        ]
        layout.schemaVersion = Layout.ignoredFindingsSchemaVersion
        let file = store.url.appending(path: "designs/view.json")
        try ContractCoding.encoder.encode(layout).write(to: file)
        var manifest = try store.manifest()
        manifest.variants.append(VariantInfo(name: "view", file: "designs/view.json", createdAt: Date()))
        try ContractCoding.encoder.encode(manifest).write(to: store.url.appending(path: "project.json"))
        var before = try store.room()
        before.walls[0].id = "wall-20"
        try ContractCoding.encoder.encode(before).write(to: store.url.appending(path: "room-before-old.json"))
        let used = RoomUpdater.usedIDs(store)
        #expect(used.isSuperset(of: ["window-9", "wall-20", "door-7", "door-8", "fireplace-5", "window-12"]))
        let review = try review(fixture)
        #expect(review.plan.correspondence.addedOpenings == ["door-9"])
        #expect(review.plan.walls.contains { if case .added(let id) = $0 { id == "wall-21" } else { false } })
    }

    @Test func aVariantChangedSinceTheReviewIsRefused() throws {
        let fixture = try UpdateTestHouse.make()
        defer { fixture.remove() }
        let review = try review(fixture)
        let store = try fixture.store
        try store.setActiveVariant("good")
        #expect(throws: RoomUpdateError.store(.variantsChanged)) { try RoomUpdater.apply(review, house: fixture.house) }
        try store.setActiveVariant("main")
        var moved = try store.layout(variant: "reading-corner")
        moved.items[0].position = moved.items[0].position + Vec2(x: 0.05, z: 0)
        try store.save(layout: moved, variant: "reading-corner")
        #expect(throws: RoomUpdateError.store(.variantsChanged)) { try RoomUpdater.apply(review, house: fixture.house) }
    }

    // MARK: Decision 1080

    @Test func deletingAnUpdatedRoomAndAddingItAgainKeepsOneIDSpace() throws {
        let fixture = try UpdateTestHouse.make(layouts: false)
        defer { fixture.remove() }
        let asImported = fixture.afterRecord.rooms[0]
        _ = try RoomUpdater.apply(try review(fixture), house: fixture.house)
        var record = try fixture.library.record(fixture.afterRecord.id)
        // The importer's own values stay beside its room; the house's are kept apart.
        #expect(
            record.rooms[0].unconfirmed == asImported.unconfirmed && record.rooms[0].proposals == asImported.proposals)
        #expect(record.rooms[0].houseProposals != nil)
        let trash = StandInTrash(folder: fixture.directory.appending(path: "Trash"))
        try fixture.house.removeRoom(fixture.slug, trash: trash)
        try fixture.library.release(fixture.slug)
        record = try fixture.library.record(fixture.afterRecord.id)
        #expect(record.rooms[0].status == .pending)
        #expect(record.rooms[0].houseUnconfirmed == nil && record.rooms[0].houseProposals == nil)
        let added = try fixture.library.add(
            0, of: record.id, name: "Made-up Living", ceilingHeight: record.rooms[0].room.ceilingHeight,
            roomType: .livingRoom)
        let room = try fixture.house.store(forRoom: added.slug).room()
        let pending = fixture.library.pending(forRoom: added.slug)
        // Every proposal and value to measure names a door or opening of the room as added, the same one as imported.
        for (id, _) in pending.proposals.swings {
            #expect(room.opening(id)?.isDoor == true)
            #expect(room.opening(id)?.sourceUID == asImported.room.opening(id)?.sourceUID)
        }
        #expect(pending.proposals == asImported.proposals)
    }

    @Test func previousImportReadsMagicPlanRecordsAndMagicPlansOwnNumbers() throws {
        let fixture = try UpdateTestHouse.make(layouts: false, importAfter: false)
        defer { fixture.remove() }
        // A later capture naming the room is not what MagicPlan said.
        var capture = fixture.beforeRecord
        capture.id = "20991231-000000"
        capture.kind = .visionPro
        capture.importedAt = Date(timeIntervalSince1970: 1_900_000_000)
        try fixture.library.save(capture)
        let previous = RoomUpdater.previousImport(of: fixture.slug, excluding: "none", library: fixture.library)
        #expect(previous?.room == fixture.beforeRecord.rooms[0].room)
        // A found room fixed before it was added keeps MagicPlan's own room beside it.
        let again = try fixture.library.create(
            from: fixture.directory.appending(path: "before"), at: UpdateTestHouse.afterDate)
        let fixed = try fixture.library.fix(0, of: again.id, with: .ceilingHeight(2.7))
        #expect(fixed.asImported == again.rooms[0].room)
        #expect(fixed.magicPlanRoom.ceilingHeight == again.rooms[0].room.ceilingHeight)
        #expect(abs(fixed.room.ceilingHeight - 2.7) < 1e-9)
    }

    // MARK: Closets (decision 1324)

    @Test func applyingAnUpdateWritesTheCarriedCloset() throws {
        // The hall 0.1 m longer to the west: another outline, and another frame on the floor.
        let fixture = try ClosetUpdateHouse.make(after: ClosetSamples.hallPlan(west: 0.1))
        defer { fixture.remove() }
        let closets = try fixture.store.room().closets
        let review = try fixture.review()
        #expect(review.canApply)
        let outcome = try RoomUpdater.apply(review, house: fixture.house)
        #expect(outcome.warnings.isEmpty)
        let data = try Data(contentsOf: try fixture.store.url.appending(path: "room.json"))
        let room = try ContractCoding.decoder.decode(Room.self, from: data)
        #expect(room.schemaVersion == 10)
        #expect(room.closets == closets && closets?.count == 1)
        #expect(room.outline.map(\.x).min().map { abs($0 + 0.1) < 1e-6 } == true)
        // The import that attached it still says so.
        let attachments = fixture.library.records().records.flatMap(\.rooms).compactMap(\.attachments)
        #expect(attachments.flatMap { $0 }.map(\.closetID) == ["closet-1"])
    }

    @Test func applyingAnUpdateThatDropsAClosetDetachesIt() throws {
        let fixture = try ClosetUpdateHouse.make(
            after: ClosetSamples.hallPlan(eastDoors: []))
        defer { fixture.remove() }
        #expect(fixture.library.records().records.contains { $0.schemaVersion == 3 })
        let outcome = try RoomUpdater.apply(try fixture.review(), house: fixture.house)
        #expect(outcome.warnings.isEmpty)
        #expect(try fixture.store.room().closets == nil)
        #expect(fixture.library.records().records.flatMap(\.rooms).allSatisfy { $0.attachments == nil })
        // Its ID is not given to a feature a later update brings in.
        #expect(RoomUpdater.usedIDs(try fixture.store).contains("closet-1"))
    }

    /// The newer import's record cannot be written; the older one's attachment to the dropped closet still goes.
    @Test func aFailedRecordStillDetachesADroppedCloset() throws {
        let fixture = try ClosetUpdateHouse.make(
            after: ClosetSamples.hallPlan(eastDoors: []))
        defer { fixture.remove() }
        let review = try fixture.review()
        let folder = fixture.library.url.appending(path: fixture.afterRecord.id).path
        chmod(folder, 0o555)
        defer { chmod(folder, 0o755) }
        let outcome = try RoomUpdater.apply(review, house: fixture.house)
        #expect(outcome.warnings.count == 1)
        #expect(outcome.warnings.first?.hasPrefix("The import record could not be marked: ") == true)
        #expect(try fixture.store.room().closets == nil)
        #expect(fixture.library.records().records.flatMap(\.rooms).allSatisfy { $0.attachments == nil })
    }

    /// Nothing is written while a closet of the owner's has no place (decision 1459).
    @Test func applyingRefusesAClosetWithNoPlace() throws {
        let fixture = try ClosetUpdateHouse.make(after: ClosetSamples.hallPlan())
        defer { fixture.remove() }
        var review = try fixture.review()
        #expect(review.canApply)
        review.plan.closets = [.blocked(closetID: "closet-1", why: "door-6 is no longer in the room")]
        #expect(!review.canApply)
        let file = try fixture.store.url.appending(path: "room.json")
        let before = try Data(contentsOf: file)
        #expect(throws: RoomUpdateError.closetHasNoPlace("closet-1")) {
            try RoomUpdater.apply(review, house: fixture.house)
        }
        #expect(try Data(contentsOf: file) == before)
    }
}
