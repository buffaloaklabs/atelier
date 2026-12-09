import Foundation
import Testing

/// No test loads a real page, downloads from the web, reaches the Keychain or calls Tripo (decisions 433, 440, 443 and
/// 447): no file under `Tests/` names the live loader, transport, secret store or generator, and every test that runs an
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

    @Test func noTestReachesTheKeychain() throws {
        var found: [String] = []
        for (name, text) in try Self.testFiles() {
            if text.contains("KeychainSecret" + "Store") { found.append("\(name): the live store") }
            for call in ["SecItem" + "Add", "SecItem" + "CopyMatching", "SecItem" + "Update", "SecItem" + "Delete"]
            where text.contains(call) {
                found.append("\(name): \(call)")
            }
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
            let bindsAStandIn =
                text.contains("$generator" + ".withValue")
                || text.contains("$secrets" + ".withValue(InMemorySecretStore())")
            if runsGenerate, !bindsAStandIn {
                found.append("\(name): runs listing generate without binding the generator")
            }
        }
        #expect(found.isEmpty, "\(found)")
    }

    /// `atelier listing read` looks a product up in the data directory's dataset index unless a lookup is bound, so
    /// every test that runs it binds one, and no test logs to the owner's data directory (decision 452).
    @Test func noTestLooksUpTheOwnersDatasets() throws {
        var found: [String] = []
        for (name, text) in try Self.testFiles() {
            let runsRead =
                text.contains("\"listing\", " + "\"read\"") || text.contains("ListingCommand.Read" + ".parse(")
            if runsRead, !text.contains("$datasets" + ".withValue") {
                found.append("\(name): runs listing read without binding the dataset lookup")
            }
            if text.contains("LocalDatasetLookup(dataDirectory: DataDirectory" + ".url") {
                found.append("\(name): looks up the data directory's datasets")
            }
        }
        #expect(found.isEmpty, "\(found)")
    }
}
