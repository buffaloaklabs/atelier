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

    /// A fixture house in a new temporary directory.
    func fixtureHouse() throws -> House {
        try FixtureHouse.build(at: try temporaryDirectory().appending(path: "house"), catalog: fixtureCatalog)
    }

    /// The layouts of `living-rect` that the editing and repair tests open or refer to.
    let smallLivingRectVariants: Set<String> = ["good", "no-lamps", "chair-in-door-swing", "walkway-20-inches"]

    /// A fixture house whose `living-rect` keeps only `smallLivingRectVariants`, so opening the room evaluates and
    /// draws four layouts for the strip rather than all of the room's (the final review's I4). Tests that read the
    /// whole room, such as Compare All's, use `fixtureHouse()`.
    func smallFixtureHouse() throws -> House {
        let house = try fixtureHouse()
        let store = try house.store(forRoom: "living-rect")
        for variant in try store.manifest().variants where !smallLivingRectVariants.contains(variant.name) {
            try store.removeVariant(named: variant.name)
        }
        return house
    }
#endif
