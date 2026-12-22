import Foundation
import Testing

/// No test reaches a live Apple model or the owner's data (decision 786): no file under `Tests/` but the registry's own
/// test names a live `pcc` or on-device model, every test that runs `atelier suggestions` binds its models and its
/// data directory, and none names the owner's data directory.
struct SuggestionGuardTests {
    private static let testsRoot = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .deletingLastPathComponent()

    /// Every Swift file under `Tests/` but this one, with its text.
    static func testFiles() throws -> [(name: String, text: String)] {
        var files: [(String, String)] = []
        let enumerator = FileManager.default.enumerator(at: testsRoot, includingPropertiesForKeys: nil)
        while let url = enumerator?.nextObject() as? URL {
            guard url.pathExtension == "swift", url.lastPathComponent != "SuggestionGuardTests.swift" else { continue }
            files.append((url.lastPathComponent, try String(contentsOf: url, encoding: .utf8)))
        }
        return files
    }

    @Test func noTestMakesALiveAppleModel() throws {
        var found: [String] = []
        let forbidden = [
            "PrivateCloudComputeLanguageModel" + "()", "SystemLanguageModel" + ".default", "SystemLanguageModel" + "(",
        ]
        for (name, text) in try Self.testFiles() where name != "ModelRegistryTests.swift" {
            for word in forbidden where text.contains(word) { found.append("\(name): \(word)") }
        }
        #expect(found.isEmpty, "\(found)")
    }

    @Test func everySuggestionsCommandTestBindsItsModels() throws {
        var found: [String] = []
        for (name, text) in try Self.testFiles() where text.contains("Suggestions" + "Command") {
            if !text.contains("resolveModel") { found.append("\(name): does not bind resolveModel") }
            if !text.contains("ATELIER_" + "DATA_DIR") { found.append("\(name): does not set ATELIER_DATA_DIR") }
        }
        #expect(found.isEmpty, "\(found)")
    }

    /// No test that runs `atelier suggestions` resolves a real model (decision 1120): none binds the live environment,
    /// and one that resolves a name through the real registry does so for `stand-in` alone, so the default kind
    /// fallback chain's `claude-code:` model, whose descriptor would run the installed `claude`, is never made for real.
    @Test func noSuggestionsCommandTestResolvesARealModel() throws {
        var found: [String] = []
        for (name, text) in try Self.testFiles() where text.contains("SuggestionsCommand" + ".execute(") {
            if text.contains("CommandEnvironment" + ".live") { found.append("\(name): binds the live environment") }
            if text.contains("ModelRegistry" + ".descriptor(named:"), !text.contains(#"guard name == "stand-in""#) {
                found.append("\(name): resolves a name other than stand-in through the registry")
            }
        }
        #expect(found.isEmpty, "\(found)")
    }

    /// No test that runs `atelier edit` or `atelier eval edits` resolves a real model (decisions 1215 and 1216): each
    /// binds `resolveModel` and the data directory, and none reads the live environment or the registry, whose
    /// `claude-code:` model in the default chain would run the installed `claude`.
    @Test func noEditCommandTestResolvesARealModel() throws {
        var found: [String] = []
        var checked = 0
        for (name, text) in try Self.testFiles()
        where text.contains("EditCommand" + ".parse(") || text.contains("EvalCommand" + ".Edits") {
            checked += 1
            if !text.contains("resolveModel:") { found.append("\(name): does not bind resolveModel") }
            if !text.contains("ATELIER_" + "DATA_DIR") { found.append("\(name): does not set ATELIER_DATA_DIR") }
            if text.contains("CommandEnvironment" + ".live") { found.append("\(name): binds the live environment") }
            if text.contains("ModelRegistry" + ".") { found.append("\(name): resolves through the registry") }
        }
        #expect(found.isEmpty, "\(found)")
        #expect(checked >= 2)
    }

    /// Every test that runs `atelier suggestions index` binds the photo download's transport, so none reaches the
    /// network (decision 869).
    @Test func everySuggestionsIndexTestBindsTheTransport() throws {
        var found: [String] = []
        for (name, text) in try Self.testFiles()
        where text.contains("Suggestions" + "Command") && text.contains("[\"" + "index\"") {
            if !text.contains("SuggestionsCommand.$" + "transport.withValue") { found.append(name) }
        }
        #expect(found.isEmpty, "\(found)")
    }

    /// The two tests that check the default data directory's path name it as the expected value, and read nothing.
    static let defaultPathTests: Set = ["DataDirectoryTests.swift", "PlaybookLoaderTests.swift"]

    @Test func noTestReadsTheOwnersData() throws {
        var found: [String] = []
        for (name, text) in try Self.testFiles()
        where !Self.defaultPathTests.contains(name) && text.contains("Application Support" + "/Atelier") {
            found.append(name)
        }
        #expect(found.isEmpty, "\(found)")
    }

    /// No test points the studio's Suggest… at the data directory's index (decision 872): a test that sets
    /// `suggestionStore` gives it a temporary folder.
    @Test func noStudioTestUsesTheOwnersSuggestionIndex() throws {
        var found: [String] = []
        for (name, text) in try Self.testFiles() where text.contains("suggestion" + "Store") {
            if text.contains("DataDirectory" + ".url(") { found.append(name) }
        }
        #expect(found.isEmpty, "\(found)")
    }
}
