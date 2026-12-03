import Foundation
import Testing

struct StudioImportTests {
    /// AtelierStudio stays Foundation-only (and AtelierCore, and Synchronization for its locks).
    @Test func studioImportsOnlyFoundationAndCore() throws {
        let sources = repoRoot.appending(path: "Sources/AtelierStudio")
        let allowed: Set<String> = ["Foundation", "AtelierCore", "Synchronization"]
        for file in try FileManager.default.subpathsOfDirectory(atPath: sources.path) where file.hasSuffix(".swift") {
            let text = try String(contentsOf: sources.appending(path: file), encoding: .utf8)
            for line in text.split(separator: "\n") where line.hasPrefix("import ") {
                #expect(allowed.contains(String(line.dropFirst("import ".count))), "\(file): \(line)")
            }
        }
    }
}
