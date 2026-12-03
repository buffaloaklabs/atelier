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
#endif
