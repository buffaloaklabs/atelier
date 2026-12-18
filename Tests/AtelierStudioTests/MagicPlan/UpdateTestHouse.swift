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
