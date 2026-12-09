import Foundation
import Testing

/// No test loads a real page, downloads from the web, reaches 1Password or calls Tripo (decisions 433, 440, 442 and 443):
/// no file under `Tests/` names the live loader, transport, secret reader or generator, and every test that runs an
/// `atelier listing` command binds its stand-in.
struct ListingGuardTests {
    private static let testsRoot = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .deletingLastPathComponent()

    /// Every Swift file under `Tests/` but this one, with its text.
    static func testFiles() throws -> [(name: String, text: String)] {
        var files: [(String, String)] = []
        let enumerator = FileManager.default.enumerator(at: testsRoot, includingPropertiesForKeys: nil)
        while let url = enumerator?.nextObject() as? URL {
            guard url.pathExtension == "swift", url.lastPathComponent != "ListingGuardTests.swift" else { continue }
            files.append((url.lastPathComponent, try String(contentsOf: url, encoding: .utf8)))
        }
        return files
    }

    @Test func noTestLoadsARealPage() throws {
        var found: [String] = []
        for (name, text) in try Self.testFiles() {
            for forbidden in ["OffscreenPageLoader" + ".live", "policy: " + ".live"] where text.contains(forbidden) {
                found.append("\(name): \(forbidden)")
            }
            if text.contains("\"listing\", " + "\"read\""), !text.contains("$pageLoader" + ".withValue") {
                found.append("\(name): runs listing read without binding the page loader")
            }
        }
        #expect(found.isEmpty, "\(found)")
    }

    @Test func noTestUsesTheLiveTransport() throws {
        var found: [String] = []
        for (name, text) in try Self.testFiles() {
            for forbidden in ["URLSession" + "Transport", "URLSession" + ".shared"] where text.contains(forbidden) {
                found.append("\(name): \(forbidden)")
            }
            let runsModel =
                text.contains("\"listing\", " + "\"model\"") || text.contains("ListingCommand.Model" + ".parse(")
            if runsModel, !text.contains("$transport" + ".withValue") {
                found.append("\(name): runs listing model without binding the transport")
            }
        }
        #expect(found.isEmpty, "\(found)")
    }

    @Test func noTestReachesOnePassword() throws {
        var found: [String] = []
        let reference = try Regex("op://(?!Made-Up)")
        for (name, text) in try Self.testFiles() {
            if text.contains("OnePasswordSecretReader" + ".live") { found.append("\(name): the live reader") }
            if text.contains("\"op\", " + "\"read\"") { found.append("\(name): runs op read") }
            if text.contains(reference) { found.append("\(name): a reference to a real vault") }
        }
        #expect(found.isEmpty, "\(found)")
    }

    @Test func noTestCallsTripo() throws {
        var found: [String] = []
        for (name, text) in try Self.testFiles() {
            if text.contains("TripoClient" + ".live") { found.append("\(name): the live client") }
            if text.contains("openapi.tripo3d" + ".ai") { found.append("\(name): Tripo's address") }
        }
        #expect(found.isEmpty, "\(found)")
    }

    @Test func noTestGeneratesForReal() throws {
        var found: [String] = []
        for (name, text) in try Self.testFiles() {
            let runsGenerate =
                text.contains("\"listing\", " + "\"generate\"") || text.contains("ListingCommand.Generate" + ".parse(")
            if runsGenerate, !text.contains("$generator" + ".withValue") {
                found.append("\(name): runs listing generate without binding the generator")
            }
        }
        #expect(found.isEmpty, "\(found)")
    }
}
