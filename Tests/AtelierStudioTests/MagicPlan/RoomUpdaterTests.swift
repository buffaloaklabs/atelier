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
                "Walls", "Ceiling", "Openings", "Closets", "Fixed objects", "Pieces", "Answers", "Finishes", "Layouts",
            ])
        let text = Dictionary(uniqueKeysWithValues: sections.map { ($0.label, $0.parts.joined(separator: " · ")) })
        #expect(text["Walls"]?.contains("split into") == true && text["Walls"]?.contains("moved") == true)
        #expect(text["Ceiling"]?.contains("→") == true)
        #expect(text["Openings"]?.contains(/door-2, on the [a-z ]+ wall: added \(needs its swing\)/) == true)
        #expect(text["Openings"]?.contains("removed") == true)
        #expect(text["Closets"] == "none")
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
            RoomUpdateText.layout(second.layouts.first { $0.variant == "blocked-corner" }!, in: second.plan)
                == "blocked-corner: already invalid before the update; left as it is")
    }

    /// The active layout failed a rule before and faces the window that goes: the room is left with a copy that opens,
    /// and active (decision 1955).
    @Test func anActiveLayoutThatWouldNotOpenLeavesOneThatDoes() throws {
        let fixture = try UpdateTestHouse.make()
        defer { fixture.remove() }
        let store = try fixture.store
        let removed = try #require(try review(fixture).plan.correspondence.removedOpenings.first)
        var layout = try store.layout(variant: "blocked-corner")
        layout.zones = [Zone(id: "zone-1", purpose: .reading, focalPoint: .opening(id: removed))]
        let index = try #require(layout.items.firstIndex { $0.id == "armchair-1" })
        layout.items[index].position.x += 0.5
        try store.save(layout: layout, variant: "blocked-corner")
        try store.setActiveVariant("blocked-corner")
        let review = try review(fixture)
        #expect(review.newActiveVariant == "blocked-corner-updated")
        _ = try RoomUpdater.apply(review, house: fixture.house)
        #expect(throws: ProjectStoreError.self) { try store.layout(variant: "blocked-corner") }
        #expect(try store.manifest().activeVariant == "blocked-corner-updated")
        #expect(try store.layout(variant: "blocked-corner-updated").items == layout.items)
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
        // The import that attached it still says so, and so does the newer one.
        let attachments = fixture.library.records().records.flatMap(\.rooms).compactMap(\.attachments)
        #expect(attachments.flatMap { $0 }.map(\.closetID) == ["closet-1", "closet-1"])
    }

    @Test func applyingAnUpdateThatDropsAClosetDetachesIt() throws {
        let fixture = try ClosetUpdateHouse.make(
            after: ClosetSamples.hallPlan(eastDoors: [], hasCloset: false))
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
            after: ClosetSamples.hallPlan(eastDoors: [], hasCloset: false))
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
        // The error says what the section says.
        let line =
            "closet-1, whose shape may be yours, has no place in the updated room: door-6 is no longer in the room. "
            + "Remove it to update the room."
        #expect(RoomUpdateText.closets(review) == [line])
        #expect(RoomUpdateError.closetHasNoPlace(line).description == line)
        #expect(throws: RoomUpdateError.closetHasNoPlace(line)) {
            try RoomUpdater.apply(review, house: fixture.house)
        }
        #expect(try Data(contentsOf: file) == before)
    }

    /// A rereading changes no closet and does not speak of them.
    @Test func aRereadingHasNoClosetsSection() throws {
        let fixture = try ClosetUpdateHouse.make(after: ClosetSamples.hallPlan())
        defer { fixture.remove() }
        let review = try RoomUpdater.review(
            record: fixture.afterRecord, match: RoomUpdateMatch(foundIndex: 0, slug: fixture.slug, how: .sourceUID),
            house: fixture.house, rereading: true)
        #expect(RoomUpdateText.sections(review).map(\.label) == ["Fixed objects"])
        #expect(RoomUpdateText.sections(try fixture.review()).map(\.label).contains("Closets"))
    }

    // MARK: Closets read from the records (decision 1463)

    private static let closetUID = "made-up-closet"

    private func same(_ one: [Vec2]?, _ other: [Vec2]?) -> Bool {
        guard let one, let other, one.count == other.count else { return false }
        return other.allSatisfy { corner in one.contains { $0.distance(to: corner) < 1e-3 } }
    }

    /// Whether the closet was in the room all along or came with the update.
    @Test(arguments: [false, true])
    func aSecondUpdateFromTheSamePlanChangesNothing(isNew: Bool) throws {
        let plan = ClosetSamples.hallPlan(west: 0.1, depth: 2.3)
        let fixture = try ClosetUpdateHouse.make(
            before: ClosetSamples.hallPlan(hasCloset: !isNew), after: plan, dressed: !isNew)
        defer { fixture.remove() }
        let first = try fixture.review()
        #expect(first.plan.closetConflicts.isEmpty && first.plan.closets.count == 1)
        #expect(first.plan.closets != [.unchanged(closetID: "closet-1")])
        _ = try RoomUpdater.apply(first, house: fixture.house)
        let room = try fixture.store.room()
        #expect(room.closets?.map(\.id) == ["closet-1"])
        let again = try fixture.review(of: try fixture.importing(plan))
        #expect(again.plan.closets == [.unchanged(closetID: "closet-1")])
        #expect(again.plan.conflicts.isEmpty && again.plan.closetConflicts.isEmpty)
        #expect(again.plan.room.closets == room.closets && again.newVariants.isEmpty)
    }

    /// The house keeps the frame of its first import, and each later plan has its own: 0.5 m apart here. Read in the wrong
    /// frame, a closet nobody touched would look reshaped by the owner.
    @Test func thePreviousShapeIsReadInTheHousesFrame() throws {
        let fixture = try ClosetUpdateHouse.make(after: ClosetSamples.hallPlan(west: 0.5))
        defer { fixture.remove() }
        try fixture.update()
        let old = try fixture.store.room()
        let newer = try fixture.importing(ClosetSamples.hallPlan(west: 0.5, depth: 2.3))
        let records = fixture.library.records().records
        // The import before this one is in a frame of its own.
        let earlier = try #require(records.first { $0.id == fixture.afterRecord.id }?.rooms[0].adjoining?.first)
        #expect(!same(earlier.closet.outline, old.closets?.first?.outline))
        let reading = ClosetReading.make(
            record: newer, foundIndex: 0, old: old, slug: fixture.slug, house: fixture.house, records: records)
        #expect(same(reading.previous[Self.closetUID]?.outline, old.closets?.first?.outline))
        // So MagicPlan's change is taken without a question.
        let review = try fixture.review(of: newer)
        #expect(review.plan.closetConflicts.isEmpty)
        #expect(review.plan.closets == [.changed(closetID: "closet-1", from: try #require(old.closets?.first))])
    }

    /// The owner's own shape against the same two frames: MagicPlan did not change, so theirs stands.
    @Test func theOwnersShapeStandsAcrossFrames() throws {
        let plan = ClosetSamples.hallPlan(west: 0.5)
        let fixture = try ClosetUpdateHouse.make(after: plan, dressed: false)
        defer { fixture.remove() }
        try fixture.update()
        var closet = try #require(try fixture.store.room().closets?.first)
        closet.outline = closet.outline.map { Vec2(x: min($0.x, 7.6), z: $0.z) }
        try fixture.answer(.setCloset(closet))
        let mine = try fixture.store.room().closets
        let review = try fixture.review(of: try fixture.importing(plan))
        #expect(review.plan.closets == [.unchanged(closetID: "closet-1")] && review.plan.closetConflicts.isEmpty)
        #expect(review.plan.room.closets == mine)
        let changed = try fixture.review(of: try fixture.importing(ClosetSamples.hallPlan(depth: 2.3), days: 2))
        #expect(changed.plan.closetConflicts.map(\.keepsOld) == [false])
    }

    /// Nothing says how the earlier plan lies on the house's room, so nothing is said of its closets' shapes.
    @Test func aPreviousPlanThatCannotBeAlignedGivesNoShape() throws {
        let fixture = try ClosetUpdateHouse.make(after: ClosetSamples.hallPlan())
        defer { fixture.remove() }
        var old = try fixture.store.room()
        let away = Vec2(x: 50, z: 50)
        old.outline = old.outline.map { $0 + away }
        for index in old.walls.indices {
            old.walls[index].start = old.walls[index].start + away
            old.walls[index].end = old.walls[index].end + away
        }
        for index in old.openings.indices { old.openings[index].sourceUID = nil }
        let reading = ClosetReading.make(
            record: fixture.afterRecord, foundIndex: 0, old: old, slug: fixture.slug, house: fixture.house,
            records: fixture.library.records().records)
        #expect(reading.previous.isEmpty && reading.offered == [Self.closetUID])
        #expect(reading.tellsGone && reading.uids == ["made-up-hall", Self.closetUID] && reading.sharedUIDs.isEmpty)
    }

    @Test func aClosetTheOwnerRemovedIsNotOfferedChecked() throws {
        let fixture = try ClosetUpdateHouse.make(after: ClosetSamples.hallPlan(depth: 2.3), dressed: false)
        defer { fixture.remove() }
        try fixture.answer(.removeCloset(closetID: "closet-1"))
        let review = try fixture.review()
        #expect(review.plan.closets == [.offered(foundIndex: 1, reason: .hadEarlier)])
        #expect(review.plan.room.closets == nil)
    }

    @Test func aClosetThatIsAHouseRoomIsNotOfferedChecked() throws {
        let fixture = try ClosetUpdateHouse.make(after: ClosetSamples.hallPlan(), closets: [], dressed: false)
        defer { fixture.remove() }
        let before = try #require(fixture.library.recordAdding(fixture.slug))
        _ = try fixture.library.add(1, of: before, name: "Made-up Pantry", ceilingHeight: 2.4, roomType: .other)
        let review = try fixture.review()
        #expect(
            review.plan.closets == [
                .offered(foundIndex: 1, reason: .ownRoom(name: "Made-up Pantry"))
            ])
    }

    /// A neighbor MagicPlan did not call a closet had no box, so nobody left it out.
    @Test func aNeighborNowCalledAClosetStartsChecked() throws {
        let fixture = try ClosetUpdateHouse.make(
            before: ClosetSamples.hallPlan(neighbor: ("Other", "Made-up Nook")), after: ClosetSamples.hallPlan(),
            dressed: false)
        defer { fixture.remove() }
        #expect(try fixture.store.room().closets == nil)
        #expect(try fixture.review().plan.closets == [.added(closetID: "closet-1", foundIndex: 1)])
    }

    /// Any furniture may stand in the closet, in a layout that cannot be read.
    @Test(arguments: [nil, true])
    func anUnreadableLayoutKeepsAGoneCloset(removing: Bool?) throws {
        let fixture = try ClosetUpdateHouse.make(after: ClosetSamples.hallPlan(hasCloset: false), dressed: false)
        defer { fixture.remove() }
        let store = try fixture.store
        try Data("not a layout".utf8).write(to: store.url.appending(path: "designs/dressed.json"))
        let choices = RoomUpdateChoices(closetRemovals: removing.map { ["closet-1": $0] } ?? [:])
        let review = try fixture.review(choices: choices)
        #expect(review.unread == ["dressed"])
        #expect(review.plan.closets == [.leftThoughGone(closetID: "closet-1", canRemove: false)])
        let closets = try store.room().closets
        _ = try RoomUpdater.apply(review, house: fixture.house)
        #expect(try store.room().closets == closets)
    }

    // MARK: Closets in the import records (decision 1463)

    @Test func applyingAddsANewClosetAndItsAttachment() throws {
        var after = ClosetSamples.cabinetPlan()
        after.floors[0].rooms[1].ceilingHeight = nil
        let fixture = try ClosetUpdateHouse.make(
            before: ClosetSamples.hallPlan(hasCloset: false), after: after, dressed: false)
        defer { fixture.remove() }
        let outcome = try fixture.update()
        #expect(outcome.warnings.isEmpty)
        let room = try fixture.store.room()
        #expect(room.closets?.map(\.sourceUID) == [Self.closetUID] && room.closets?.map(\.id) == ["closet-1"])
        let record = try fixture.library.record(fixture.afterRecord.id)
        #expect(record.schemaVersion == 3 && record.rooms[0].status == .updated(slug: fixture.slug))
        #expect(
            record.rooms[1].attachments == [
                ClosetAttachment(slug: fixture.slug, closetID: "closet-1", ceilingUnconfirmed: true)
            ])
        // Its found room is still its own. What its plan has is offered by Find Built-Ins, so nothing is left behind.
        #expect(record.rooms[1].status == .pending)
        let notes = record.rooms[1].log.warnings.map(\.message).filter { $0.contains("built-in") }
        #expect(notes.isEmpty)
        let ceiling = UnconfirmedValue.closetCeiling(closetID: "closet-1")
        #expect(fixture.library.pending(forRoom: fixture.slug).unconfirmed.contains(ceiling))
    }

    /// The floor's ceiling in both plans. One the owner measured in between is not asked about again.
    @Test(arguments: [false, true])
    func aMatchedClosetsCeilingIsAskedOnce(isMeasured: Bool) throws {
        let plan = ClosetSamples.hallPlan(neighborCeiling: nil)
        let fixture = try ClosetUpdateHouse.make(before: plan, after: plan)
        defer { fixture.remove() }
        let ceiling = UnconfirmedValue.closetCeiling(closetID: "closet-1")
        #expect(fixture.library.closetCeilings(forRoom: fixture.slug) == [ceiling])
        if isMeasured { try fixture.library.confirm(ceiling, forRoom: fixture.slug) }
        #expect(try fixture.update().warnings.isEmpty)
        #expect(fixture.library.closetCeilings(forRoom: fixture.slug) == (isMeasured ? [] : [ceiling]))
        // The newer record is the one that asks.
        #expect(fixture.attachments.map(\.closetID) == ["closet-1", "closet-1"])
        #expect(fixture.attachments.map(\.ceilingUnconfirmed) == [!isMeasured, false])
    }

    /// While the newer record is not written, the older one still asks for the ceiling.
    @Test func aFailedRecordLeavesTheOlderOneAsking() throws {
        let plan = ClosetSamples.hallPlan(neighborCeiling: nil)
        let fixture = try ClosetUpdateHouse.make(before: plan, after: plan)
        defer { fixture.remove() }
        let review = try fixture.review()
        let folder = fixture.library.url.appending(path: fixture.afterRecord.id).path
        chmod(folder, 0o555)
        defer { chmod(folder, 0o755) }
        #expect(try RoomUpdater.apply(review, house: fixture.house).warnings.count == 1)
        #expect(
            fixture.attachments == [
                ClosetAttachment(slug: fixture.slug, closetID: "closet-1", ceilingUnconfirmed: true)
            ])
    }

    /// The room took the closet but no record says so. Its guessed ceiling is still asked for once the update is run
    /// again, unless the owner has given it another since.
    @Test(arguments: [nil, 2.2])
    func aClosetAddedWithoutItsRecordStillAsksForItsCeiling(measured: Double?) throws {
        let fixture = try ClosetUpdateHouse.make(
            before: ClosetSamples.hallPlan(hasCloset: false), after: ClosetSamples.hallPlan(neighborCeiling: nil),
            dressed: false)
        defer { fixture.remove() }
        let review = try fixture.review()
        let folder = fixture.library.url.appending(path: fixture.afterRecord.id).path
        chmod(folder, 0o555)
        defer { chmod(folder, 0o755) }
        #expect(try RoomUpdater.apply(review, house: fixture.house).warnings.count == 1)
        #expect(try fixture.store.room().closets?.map(\.id) == ["closet-1"] && fixture.attachments.isEmpty)
        chmod(folder, 0o755)
        if let measured {
            var closet = try #require(try fixture.store.room().closets?.first)
            closet.ceilingHeight = measured
            try fixture.answer(.setCloset(closet))
        }
        #expect(try fixture.update().warnings.isEmpty)
        #expect(
            fixture.library.closetCeilings(forRoom: fixture.slug)
                == (measured == nil ? [.closetCeiling(closetID: "closet-1")] : []))
        #expect(
            fixture.attachments == [
                ClosetAttachment(slug: fixture.slug, closetID: "closet-1", ceilingUnconfirmed: measured == nil)
            ])
    }

    /// The room took the closet but no record says so, and the next plan guesses another height. The house's is still
    /// MagicPlan's earlier guess, so it follows the plan and is asked for, unless the owner has given it another since
    /// or a plan measured it at that height (decision 1521).
    @Test(arguments: ["guessed", "set by the owner", "measured by a plan"])
    func aGuessNoRecordAttachesFollowsALaterGuess(ceiling: String) throws {
        func plan(floor: Double, closet: Double?) -> SyntheticMagicPlanExport {
            var plan = ClosetSamples.hallPlan(neighborCeiling: closet)
            plan.floors[0].ceilingHeight = floor
            return plan
        }
        let fixture = try ClosetUpdateHouse.make(
            before: ClosetSamples.hallPlan(hasCloset: false), after: plan(floor: 2.44, closet: nil), dressed: false)
        defer { fixture.remove() }
        let review = try fixture.review()
        let folder = fixture.library.url.appending(path: fixture.afterRecord.id).path
        chmod(folder, 0o555)
        defer { chmod(folder, 0o755) }
        #expect(try RoomUpdater.apply(review, house: fixture.house).warnings.count == 1)
        chmod(folder, 0o755)
        var closet = try #require(try fixture.store.room().closets?.first)
        #expect(closet.ceilingHeight == 2.44 && fixture.attachments.isEmpty)
        if ceiling == "set by the owner" {
            closet.ceilingHeight = 2.2
            try fixture.answer(.setCloset(closet))
        } else if ceiling == "measured by a plan" {
            _ = try fixture.importing(plan(floor: 2.6, closet: 2.44))
        }
        let stood = ceiling == "set by the owner" ? 2.2 : 2.44
        let later = try fixture.importing(plan(floor: 2.6, closet: nil), days: 2)
        #expect(try fixture.update(from: later).warnings.isEmpty)
        let isGuessed = ceiling == "guessed"
        #expect(try fixture.store.room().closets?.map(\.ceilingHeight) == [isGuessed ? 2.6 : stood])
        #expect(
            fixture.library.closetCeilings(forRoom: fixture.slug)
                == (isGuessed ? [.closetCeiling(closetID: "closet-1")] : []))
    }

    /// The older record cannot be written, so it still names the closet the update took out. The next update mends it.
    @Test func aFailedDetachIsMendedByTheNextUpdate() throws {
        let gone = ClosetSamples.hallPlan(hasCloset: false)
        let fixture = try ClosetUpdateHouse.make(after: gone, dressed: false)
        defer { fixture.remove() }
        let older = try #require(fixture.library.recordAdding(fixture.slug))
        let folder = fixture.library.url.appending(path: older).path
        let review = try fixture.review()
        chmod(folder, 0o555)
        defer { chmod(folder, 0o755) }
        let warnings = try RoomUpdater.apply(review, house: fixture.house).warnings
        #expect(warnings.count == 1)
        #expect(warnings.first?.hasPrefix("closet-1 could not be taken off the import records: ") == true)
        #expect(try fixture.store.room().closets == nil && fixture.attachments.map(\.closetID) == ["closet-1"])
        chmod(folder, 0o755)
        #expect(try fixture.update().warnings.isEmpty)
        #expect(fixture.attachments.isEmpty)
    }

    /// The plan still has the closet's room, but no door leads to it.
    @Test func aClosetInThePlanWithNoDoorLeftIsDroppedAndDetached() throws {
        let fixture = try ClosetUpdateHouse.make(after: ClosetSamples.hallPlan(eastDoors: []))
        defer { fixture.remove() }
        let review = try fixture.review()
        guard case .dropped(closetID: "closet-1", _)? = review.plan.closets.first, review.plan.closets.count == 1 else {
            Issue.record("not dropped: \(review.plan.closets)")
            return
        }
        let doors = try #require(review.plan.before.closets?.first?.openingIDs)
        let why = "\(doors.joined(separator: " and ")) are no longer in the room"
        #expect(RoomUpdateText.closets(review) == ["closet-1 will be removed: \(why); 1 item stands in it"])
        #expect(try RoomUpdater.apply(review, house: fixture.house).warnings.isEmpty)
        #expect(try fixture.store.room().closets == nil && fixture.attachments.isEmpty)
    }

    @Test func applyingARemovalDetachesEverywhere() throws {
        let fixture = try ClosetUpdateHouse.make(after: ClosetSamples.hallPlan(), dressed: false)
        defer { fixture.remove() }
        try fixture.update()
        #expect(fixture.attachments.count == 2)
        let review = try fixture.review(of: try fixture.importing(ClosetSamples.hallPlan(hasCloset: false)))
        #expect(review.plan.closets == [.removed(closetID: "closet-1")])
        #expect(try RoomUpdater.apply(review, house: fixture.house).warnings.isEmpty)
        #expect(try fixture.store.room().closets == nil && fixture.attachments.isEmpty)
    }

    /// It is still in the room, so its ceiling is still to measure; the plan is not asked about it again.
    @Test func aGoneClosetTheOwnerKeepsStaysAttached() throws {
        let gone = ClosetSamples.hallPlan(hasCloset: false)
        let fixture = try ClosetUpdateHouse.make(
            before: ClosetSamples.hallPlan(neighborCeiling: nil), after: gone, dressed: false)
        defer { fixture.remove() }
        let attachments = fixture.attachments
        try fixture.update(choices: RoomUpdateChoices(closetRemovals: ["closet-1": false]))
        let kept = try fixture.store.room().closets
        #expect(kept?.count == 1 && kept?.first?.sourceUID == nil)
        #expect(fixture.attachments == attachments && attachments.map(\.ceilingUnconfirmed) == [true])
        let review = try fixture.review(of: try fixture.importing(gone))
        #expect(review.plan.closets == [.unchanged(closetID: "closet-1")])
        _ = try RoomUpdater.apply(review, house: fixture.house)
        #expect(try fixture.store.room().closets == kept && fixture.attachments == attachments)
        #expect(
            fixture.library.pending(forRoom: fixture.slug).unconfirmed.contains(.closetCeiling(closetID: "closet-1")))
    }

    // MARK: Furniture moved since the review (decision 1462)

    /// Every file of the house but its locks, by path.
    private func files(_ fixture: ClosetUpdateHouse) throws -> [String: Data] {
        let enumerator = try #require(FileManager.default.enumerator(atPath: fixture.house.url.path))
        var files: [String: Data] = [:]
        while let path = enumerator.nextObject() as? String {
            let url = fixture.house.url.appending(path: path)
            guard (try? url.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true,
                url.lastPathComponent != ".lock"
            else { continue }
            files[path] = try Data(contentsOf: url)
        }
        return files
    }

    /// The closet removed, made deeper, or moved off its wall.
    @Test(arguments: [
        ClosetSamples.hallPlan(hasCloset: false), ClosetSamples.hallPlan(depth: 2.3), ClosetSamples.hallPlan(gap: 0.18),
    ])
    func anItemMovedIntoARemovedClosetRefusesTheUpdate(after: SyntheticMagicPlanExport) throws {
        let fixture = try ClosetUpdateHouse.make(after: after, dressed: false)
        defer { fixture.remove() }
        let store = try fixture.store
        let review = try fixture.review()
        #expect(review.closetContents.isEmpty && review.plan.room.closets != review.plan.before.closets)
        try store.save(layout: ClosetUpdateHouse.dressed(try store.room()), variant: "dressed")
        let before = try files(fixture)
        #expect(throws: RoomUpdateError.store(.variantsChanged)) { try RoomUpdater.apply(review, house: fixture.house) }
        #expect(try files(fixture) == before)
        // The review run again sees it.
        #expect(try fixture.review().closetContents == ["closet-1": ["dressed": ["dresser-9"]]])
    }

    @Test func anItemMovedIntoAnUnchangedClosetIsAllowed() throws {
        let fixture = try ClosetUpdateHouse.make(after: ClosetSamples.hallPlan(), dressed: false)
        defer { fixture.remove() }
        let store = try fixture.store
        let review = try fixture.review()
        try store.save(layout: ClosetUpdateHouse.dressed(try store.room()), variant: "dressed")
        _ = try RoomUpdater.apply(review, house: fixture.house)
    }

    @Test func anItemMovedOutOfAReshapedClosetIsAllowed() throws {
        let fixture = try ClosetUpdateHouse.make(after: ClosetSamples.hallPlan(depth: 2.3))
        defer { fixture.remove() }
        let store = try fixture.store
        let review = try fixture.review()
        #expect(review.closetContents == ["closet-1": ["dressed": ["dresser-9"]]])
        #expect(review.layouts.first { $0.variant == "dressed" }?.fate == .kept)
        var layout = try store.layout(variant: "dressed")
        layout.items[0].position = Vec2(x: 3, z: 1.5)
        try store.save(layout: layout, variant: "dressed")
        _ = try RoomUpdater.apply(review, house: fixture.house)
        #expect(same(try store.room().closets?.first?.outline, review.plan.room.closets?.first?.outline))
    }

    /// The layout the review could not read, back by the time the update is applied: the review never saw the dresser in it.
    @Test func aLayoutReadableAgainWithFurnitureRefusesTheUpdate() throws {
        let fixture = try ClosetUpdateHouse.make(after: ClosetSamples.hallPlan(depth: 2.3))
        defer { fixture.remove() }
        let file = try fixture.store.url.appending(path: "designs/dressed.json")
        let stored = try Data(contentsOf: file)
        try Data("not a layout".utf8).write(to: file)
        let review = try fixture.review()
        #expect(review.unread == ["dressed"] && review.canApply)
        try stored.write(to: file)
        #expect(throws: RoomUpdateError.store(.variantsChanged)) { try RoomUpdater.apply(review, house: fixture.house) }
        // Still unreadable, it is passed over.
        try Data("not a layout".utf8).write(to: file)
        _ = try RoomUpdater.apply(review, house: fixture.house)
        #expect(same(try fixture.store.room().closets?.first?.outline, review.plan.room.closets?.first?.outline))
    }
}
