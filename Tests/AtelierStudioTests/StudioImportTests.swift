import Foundation
import Testing

struct StudioImportTests {
    /// AtelierStudio stays Foundation-only (and AtelierCore, and Synchronization for its locks).
    @Test func studioImportsOnlyFoundationAndCore() throws {
        let sources = repoRoot.appending(path: "Sources/AtelierStudio")
        let allowed: Set<String> = ["Foundation", "AtelierCore", "Synchronization"]
        for file in try FileManager.default.subpathsOfDirectory(atPath: sources.path) where file.hasSuffix(".swift") {
            let text = try String(contentsOf: sources.appending(path: file), encoding: .utf8)
            for line in text.split(separator: "\n") {
                guard let module = importedModule(String(line)) else { continue }
                #expect(allowed.contains(module), "\(file): \(line)")
            }
        }
    }

    @Test func theMatcherFindsEveryFormOfImport() {
        #expect(importedModule("import Foundation") == "Foundation")
        #expect(importedModule("@preconcurrency import SwiftUI") == "SwiftUI")
        #expect(importedModule("@_spi(Private) @preconcurrency import SwiftUI") == "SwiftUI")
        #expect(importedModule("internal import AppKit") == "AppKit")
        #expect(importedModule("public import AppKit") == "AppKit")
        #expect(importedModule("import struct SwiftUI.Color") == "SwiftUI")
        #expect(importedModule("    import SwiftUI") == "SwiftUI")  // indented inside `#if`
        #expect(importedModule("\timport AppKit") == "AppKit")
        #expect(importedModule("// import SwiftUI") == nil)
        #expect(importedModule("let important = 1") == nil)
        #expect(importedModule("importer.run()") == nil)
    }

    /// The module a line imports, whatever its attributes, access level, kind or indentation; `nil` for any other line.
    private func importedModule(_ line: String) -> String? {
        // Matching every line of the target's sources took most of this suite's time; few lines hold the word.
        guard line.contains("import") else { return nil }
        let pattern =
            /^(@\w+(\([^)]*\))?\s+)*((public|package|internal|fileprivate|private)\s+)?import\s+((struct|class|enum|protocol|func|var|let|typealias)\s+)?([A-Za-z_]\w*)/
        let trimmed = line.drop { $0.isWhitespace }
        guard let match = trimmed.prefixMatch(of: pattern) else { return nil }
        return String(match.output.7)
    }
}
