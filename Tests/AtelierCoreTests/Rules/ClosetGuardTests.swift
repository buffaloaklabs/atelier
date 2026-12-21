import Foundation
import Testing

@testable import AtelierCore

/// No rule reads a closet: the engine evaluates a closet's items against the closet as a small room and joins the
/// findings, so every rule stays what it was (decision 1315).
struct ClosetGuardTests {
    /// The folders that hold the rules, and the names their code must not use.
    static let guardedFolders = ["Sources/AtelierCore/Rules/Hard", "Sources/AtelierCore/Rules/Soft"]
    static let forbidden = ["closets", "Closet", "ClosetRegions"]

    @Test func noRuleFileReadsACloset() throws {
        let repo = fixturesRoot.deletingLastPathComponent()
        var found: [String] = []
        var files = 0
        for folder in Self.guardedFolders {
            let folderURL = repo.appending(path: folder)
            let enumerator = FileManager.default.enumerator(at: folderURL, includingPropertiesForKeys: nil)
            while let url = enumerator?.nextObject() as? URL {
                guard url.pathExtension == "swift" else { continue }
                files += 1
                // `fixedFeatureClear`'s rationale names built-in closets, the fixed features, in words.
                let text = try String(contentsOf: url, encoding: .utf8)
                    .replacingOccurrences(of: "built-ins and closets are part of the room", with: "")
                for name in Self.forbidden where text.contains(name) {
                    found.append("\(folder)/\(url.lastPathComponent): \(name)")
                }
            }
        }
        #expect(files > 30)
        #expect(found.isEmpty, "\(found)")
    }
}
