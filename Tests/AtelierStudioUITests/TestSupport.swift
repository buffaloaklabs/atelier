#if os(macOS)
    import AtelierCore
    import AtelierStudio
    import Foundation

    /// The repo's root, found from this source file's location.
    let repoRoot = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .deletingLastPathComponent()

    /// The repo's made-up fixtures.
    let fixtureCatalog = FixtureCatalog(root: repoRoot.appending(path: "Fixtures"))

    func temporaryDirectory() throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    /// Fixture houses built once a run, which `fixtureHouse()` and `smallFixtureHouse()` copy and nothing else opens:
    /// building one saves some eighty layouts, and doing it for each test took half of this target's time (decision
    /// 1451).
    private enum HouseTemplates {
        static let whole = Result { try build() }
        static let small = Result {
            let house = try build()
            let store = try house.store(forRoom: "living-rect")
            for variant in try store.manifest().variants where !smallLivingRectVariants.contains(variant.name) {
                try store.removeVariant(named: variant.name)
            }
            return house
        }

        private static func build() throws -> House {
            try FixtureHouse.build(at: try temporaryDirectory().appending(path: "house"), catalog: fixtureCatalog)
        }

        /// `template`, copied into a new temporary directory of the caller's own.
        static func copy(_ template: Result<House, any Error>) throws -> House {
            let url = try temporaryDirectory().appending(path: "house")
            try FileManager.default.copyItem(at: try template.get().url, to: url)
            return try House.open(at: url)
        }
    }

    /// A fixture house in a new temporary directory.
    func fixtureHouse() throws -> House { try HouseTemplates.copy(HouseTemplates.whole) }

    /// The layouts of `living-rect` that the editing and repair tests open or refer to.
    let smallLivingRectVariants: Set<String> = ["good", "no-lamps", "chair-in-door-swing", "walkway-20-inches"]

    /// A fixture house whose `living-rect` keeps only `smallLivingRectVariants`, so opening the room evaluates and
    /// draws four layouts for the strip rather than all of the room's (the final review's I4). Tests that read the
    /// whole room, such as Compare All's, use `fixtureHouse()`.
    func smallFixtureHouse() throws -> House { try HouseTemplates.copy(HouseTemplates.small) }

    /// A stand-in Trash in a folder of its own.
    func temporaryTrash() throws -> StandInTrash {
        StandInTrash(folder: try temporaryDirectory().appending(path: "Trash"))
    }
#endif
