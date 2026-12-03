import AtelierCore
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
