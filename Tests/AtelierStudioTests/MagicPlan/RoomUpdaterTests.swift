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

    @Test func anUpdateReplacesTheRoomInPlaceAndAddsTheRepairedVariant() throws {
        let fixture = try UpdateTestHouse.make()
        defer { fixture.remove() }
        let store = try fixture.store
        try store.setActiveVariant("reading-corner")
        let review = try review(fixture)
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
        #expect(record.rooms[0].room == room)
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
        let fireplace = try #require(byDefault.plan.proposals.first { $0.feature.kind == .fireplace })
        let without = try review(fixture, choices: RoomUpdateChoices(features: [fireplace.id: false]))
        #expect(without.plan.room.fixedFeatures.map(\.kind) == [.radiator])
    }

    @Test func theTextNamesEverySection() throws {
        let fixture = try UpdateTestHouse.make()
        defer { fixture.remove() }
        let review = try review(fixture)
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
                "Walls", "Ceiling", "Openings", "Features", "Pieces", "Answers", "Finishes", "Layouts",
            ])
        let text = Dictionary(uniqueKeysWithValues: sections.map { ($0.label, $0.parts.joined(separator: " · ")) })
        #expect(text["Walls"]?.contains("split into") == true && text["Walls"]?.contains("moved") == true)
        #expect(text["Ceiling"]?.contains("→") == true)
        #expect(text["Openings"]?.contains("door-2 added (needs its swing)") == true)
        #expect(text["Openings"]?.contains("removed") == true)
        #expect(text["Features"]?.contains("+ Fireplace as fireplace-1") == true)
        #expect(text["Features"]?.contains("1 wall- or ceiling-mounted object not brought over") == true)
        #expect(text["Pieces"] == "2 new owned pieces for the catalog (Sofa and Armchair)")
        #expect(text["Layouts"]?.contains("good: still valid") == true)
        #expect(text["Layouts"]?.contains("→ repaired as reading-corner-updated") == true)
        #expect(text["Layouts"]?.contains("blocked-corner: stays as it is, invalid") == true)
    }
}
