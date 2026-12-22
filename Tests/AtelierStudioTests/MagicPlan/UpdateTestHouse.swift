import AtelierCore
import Foundation

@testable import AtelierStudio

/// A made-up house for the room update's tests (decision 1048): `living-rect`'s made-up before plan imported and its
/// room added as "Made-up Living", with the sample layouts saved, and the after plan imported as a second record.
struct UpdateTestHouse {
    let directory: URL
    let house: House
    let library: ImportLibrary
    let beforeRecord: ImportRecord
    let afterRecord: ImportRecord
    let slug: String

    static let beforeDate = Date(timeIntervalSince1970: 1_790_000_000)
    static let afterDate = Date(timeIntervalSince1970: 1_790_086_400)

    var store: ProjectStore { get throws { try house.store(forRoom: slug) } }

    /// The house, with the sample layouts when `layouts`, and the after plan imported when `importAfter`.
    static func make(layouts: Bool = true, importAfter: Bool = true) throws -> UpdateTestHouse {
        let directory = FileManager.default.temporaryDirectory.appending(path: "update-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let pair = try SyntheticMagicPlanUpdate.pair(of: try fixtureCatalog.room("living-rect").validated())
        try pair.before.write(to: directory.appending(path: "before"))
        try pair.after.write(to: directory.appending(path: "after"))
        let house = try House.openOrCreate(at: directory.appending(path: "house"), name: "Made-up House")
        let library = ImportLibrary(house: house)
        let before = try library.create(from: directory.appending(path: "before"), at: beforeDate)
        let added = try library.add(
            0, of: before.id, name: "Made-up Living", ceilingHeight: before.rooms[0].room.ceilingHeight,
            roomType: .livingRoom)
        let store = try house.store(forRoom: added.slug)
        if layouts {
            let room = try store.room()
            for (name, layout) in SyntheticMagicPlanUpdate.sampleLayouts(for: room) {
                try store.addVariant(named: name, layout: layout)
            }
        }
        let after =
            importAfter
            ? try library.create(from: directory.appending(path: "after"), at: afterDate)
            : try library.record(before.id)
        return UpdateTestHouse(
            directory: directory, house: house, library: library, beforeRecord: try library.record(before.id),
            afterRecord: after, slug: added.slug)
    }

    func remove() {
        try? FileManager.default.removeItem(at: directory)
    }
}

/// A made-up house for the closets of a room update (decision 1324): `ClosetSamples.hallPlan`'s hall imported and added
/// with its closet, a dresser standing in the closet in the layout "dressed", and a newer plan of the hall imported as a
/// second record.
struct ClosetUpdateHouse {
    let directory: URL
    let house: House
    let library: ImportLibrary
    let afterRecord: ImportRecord
    let slug: String

    var store: ProjectStore { get throws { try house.store(forRoom: slug) } }

    static func make(after: SyntheticMagicPlanExport) throws -> ClosetUpdateHouse {
        let directory = try temporaryDirectory()
        try ClosetSamples.hallPlan().write(to: directory.appending(path: "before"))
        try after.write(to: directory.appending(path: "after"))
        let house = try House.openOrCreate(at: directory.appending(path: "house"), name: "Made-up House")
        let library = ImportLibrary(house: house)
        let before = try library.create(from: directory.appending(path: "before"), at: UpdateTestHouse.beforeDate)
        let added = try library.add(0, of: before.id, name: "Made-up Hall", ceilingHeight: 2.5, roomType: .other)
        let store = try house.store(forRoom: added.slug)
        try store.addVariant(named: "dressed", layout: dressed(try store.room()))
        return ClosetUpdateHouse(
            directory: directory, house: house, library: library,
            afterRecord: try library.create(from: directory.appending(path: "after"), at: UpdateTestHouse.afterDate),
            slug: added.slug)
    }

    /// `room` with one dresser, its back to the closet's far wall.
    static func dressed(_ room: Room) -> Layout {
        let dresser = PlacedItem(
            id: "dresser-9", kind: .dresser, name: "Dresser", size: ItemSize(width: 0.9, depth: 0.45, height: 0.8),
            position: Vec2(x: 7.89, z: 1.5), yawDegrees: 270, placedBy: .user)
        return Layout(
            id: "\(room.id)-dressed", roomID: room.id, name: "dressed", items: [dresser], zones: [],
            provenance: LayoutProvenance(path: .handAuthored, createdAt: UpdateTestHouse.beforeDate))
    }

    func review() throws -> RoomUpdateReview {
        try RoomUpdater.review(
            record: afterRecord, match: RoomUpdateMatch(foundIndex: 0, slug: slug, how: .sourceUID), house: house)
    }

    func remove() {
        try? FileManager.default.removeItem(at: directory)
    }
}

/// A made-up house for the cabinets of a room update (decisions 1375 and 1376): the before plan of `living-rect` with its
/// three cabinets imported and added as "Made-up Living", with the cabinets `features` names, and the after plan imported
/// as a second record.
struct CabinetUpdateHouse {
    typealias UID = SyntheticMagicPlanUpdate.CabinetUID

    let directory: URL
    let house: House
    let library: ImportLibrary
    let beforeID: String
    let afterRecord: ImportRecord
    let slug: String

    var store: ProjectStore { get throws { try house.store(forRoom: slug) } }

    static func make(features: Set<String> = [UID.kept, UID.moved, UID.gone]) throws -> CabinetUpdateHouse {
        let directory = try temporaryDirectory()
        let pair = try SyntheticMagicPlanUpdate.pair(
            of: try fixtureCatalog.room("living-rect").validated(), cabinets: true)
        try pair.before.write(to: directory.appending(path: "before"))
        try pair.after.write(to: directory.appending(path: "after"))
        let house = try House.openOrCreate(at: directory.appending(path: "house"), name: "Made-up House")
        let library = ImportLibrary(house: house)
        let before = try library.create(from: directory.appending(path: "before"), at: UpdateTestHouse.beforeDate)
        let slug = try library.add(
            0, of: before.id, name: "Made-up Living", ceilingHeight: before.rooms[0].room.ceilingHeight,
            roomType: .livingRoom, features: features
        ).slug
        return CabinetUpdateHouse(
            directory: directory, house: house, library: library, beforeID: before.id,
            afterRecord: try library.create(from: directory.appending(path: "after"), at: UpdateTestHouse.afterDate),
            slug: slug)
    }

    func review(choices: RoomUpdateChoices = .defaults) throws -> RoomUpdateReview {
        try RoomUpdater.review(
            record: afterRecord, match: RoomUpdateMatch(foundIndex: 0, slug: slug, how: .sourceUID), house: house,
            choices: choices)
    }

    func remove() {
        try? FileManager.default.removeItem(at: directory)
    }
}
