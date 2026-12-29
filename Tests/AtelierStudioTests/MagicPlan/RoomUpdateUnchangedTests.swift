import AtelierCore
import Foundation
import Testing

@testable import AtelierStudio

/// When a turn may pass a room over as the same as the plan (decision 2091): only when nothing at all would change and
/// nothing is asked.
struct RoomUpdateUnchangedTests {
    private let house: House
    private let pair: (before: SyntheticMagicPlanExport, after: SyntheticMagicPlanExport)
    private let slug: String

    init() throws {
        house = try House.openOrCreate(at: temporaryDirectory().appending(path: "house"), name: "Made-up House")
        pair = try SyntheticMagicPlanUpdate.pair(of: try fixtureCatalog.room("living-rect").validated())
        let library = ImportLibrary(house: house)
        let folder = try temporaryDirectory().appending(path: "before")
        try pair.before.write(to: folder)
        let record = try library.create(from: folder)
        slug = try library.add(
            0, of: record.id, name: "Made-up Living", ceilingHeight: record.rooms[0].room.ceilingHeight,
            roomType: .livingRoom
        ).slug
        let store = try house.store(forRoom: slug)
        for (name, layout) in SyntheticMagicPlanUpdate.sampleLayouts(for: try store.room()) {
            try store.addVariant(named: name, layout: layout)
        }
    }

    /// The review of the before plan imported again, changed by `change`.
    private func review(
        how: RoomUpdateMatch.How = .sourceUID, choices: RoomUpdateChoices = .defaults,
        _ change: (inout SyntheticMagicPlanExport.RoomSpec) -> Void = { _ in }
    ) throws -> RoomUpdateReview {
        var plan = pair.before
        change(&plan.floors[0].rooms[0])
        let folder = try temporaryDirectory().appending(path: "again")
        try plan.write(to: folder)
        let record = try ImportLibrary(house: house).create(from: folder)
        return try RoomUpdater.review(
            record: record, match: RoomUpdateMatch(foundIndex: 0, slug: slug, how: how), house: house,
            choices: choices)
    }

    @Test func thePlanImportedAgainChangesNothing() throws {
        let review = try review()
        #expect(review.changesNothing)
        #expect(review.layouts.count == 4)
    }

    /// The update of a room matched by its floor and name gives it MagicPlan's ID, so it is never passed over.
    @Test func aRoomMatchedByNameIsNeverUnchanged() throws {
        let store = try house.store(forRoom: slug)
        var room = try store.room()
        room.sourceUID = nil
        try ContractCoding.encoder.encode(room).write(to: store.url.appending(path: "room.json"))
        let review = try review(how: .importRecord)
        #expect(!review.changesNothing && !RoomUpdateReview.isSame(review.plan.before, review.plan.room))
        #expect(RoomUpdateText.nameMatch(review)?.contains("here and in the plan") == true)
    }

    @Test func anyDifferenceIsAChange() throws {
        #expect(try !review { $0.ceilingHeight = ($0.ceilingHeight ?? 2.44) + 0.02 }.changesNothing)
        #expect(try !review { $0.items[0].u += 0.01 }.changesNothing)
        #expect(try !review { $0.items[0].width += 0.02 }.changesNothing)
        #expect(try !review { $0.items.removeLast() }.changesNothing)
        #expect(try !review { $0.items[0].uid = "a17eaaaa.0000aaaa" }.changesNothing)
        #expect(try !review { $0.points[1].x += 0.01 }.changesNothing)
        #expect(try !review { $0.floorType = "Carpet" }.changesNothing)
        // An object or a piece the plan offers is a question for the owner.
        for type in ["fireplace", "sofa"] {
            #expect(
                try !review {
                    $0.furniture = [
                        .plain(
                            type, width: 1.5, depth: 0.45, height: 1.1, at: Vec2(x: 1.5, z: 0.225),
                            uid: "a17e0101.00000101")
                    ]
                }.changesNothing)
        }
        #expect(
            try !RoomUpdater.review(
                record: { () throws -> ImportRecord in
                    let folder = try temporaryDirectory().appending(path: "after")
                    try pair.after.write(to: folder)
                    return try ImportLibrary(house: house).create(from: folder)
                }(), match: RoomUpdateMatch(foundIndex: 0, slug: slug, how: .sourceUID), house: house
            ).changesNothing)
    }

    /// What the owner did in Drawing Room since is theirs, not a change to make: an unchanged plan leaves it alone.
    @Test func theOwnersOwnChangesAreNoUpdate() throws {
        let store = try house.store(forRoom: slug)
        let room = try store.room()
        let answer = RoomAnswer.surfaces(
            RoomSurfaces(floor: SurfaceFinish(kind: .tile, name: "Made-up Slate", source: .lab)))
        try store.replaceRoom(
            with: try room.answering(answer), expecting: room,
            recording: HistoryEntry(timestamp: Date(), variant: "main", roomAnswer: answer, actor: .user))
        let review = try review()
        #expect(review.changesNothing)
        #expect(review.plan.room.surfaces?.floor?.name == "Made-up Slate")
    }

    /// Two rooms that differ in anything but their capture are not the same.
    @Test func roomsAreComparedWhole() throws {
        let room = try house.store(forRoom: slug).room()
        var other = room
        other.provenance.capturedAt = Date(timeIntervalSince1970: 0)
        other.openings[0].width += 0.0005
        #expect(RoomUpdateReview.isSame(room, other))
        other.openings[0].width += 0.002
        #expect(!RoomUpdateReview.isSame(room, other))
        other = room
        other.openings[0].glazed = true
        #expect(!RoomUpdateReview.isSame(room, other))
    }
}
