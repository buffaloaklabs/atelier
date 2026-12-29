import Foundation
import Testing

/// No test loads a real page, downloads from the web, reaches the Keychain or calls Tripo (decisions 433, 440, 443 and
/// 447): no file under `Tests/` names the live loader, transport, secret store or generator, and every test that runs an
/// `atelier listing` command binds its stand-in, call by call (`CommandBindingGuardTests`).
struct ListingGuardTests {
    private static let testsRoot = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .deletingLastPathComponent()

    /// Every Swift file under `Tests/` but this one and `CommandBindingGuardTests.swift`, whose samples name what is
    /// forbidden, with its text.
    static func testFiles() throws -> [(name: String, text: String)] {
        var files: [(String, String)] = []
        let enumerator = FileManager.default.enumerator(at: testsRoot, includingPropertiesForKeys: nil)
        while let url = enumerator?.nextObject() as? URL {
            guard url.pathExtension == "swift",
                !["ListingGuardTests.swift", "CommandBindingGuardTests.swift"].contains(url.lastPathComponent)
            else { continue }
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
        }
        found += try CommandBindingGuardTests.unboundRuns(of: .read)
        #expect(found.isEmpty, "\(found)")
    }

    @Test func noTestUsesTheLiveTransport() throws {
        var found: [String] = []
        for (name, text) in try Self.testFiles() {
            for forbidden in ["URLSession" + "Transport", "URLSession" + ".shared"] where text.contains(forbidden) {
                found.append("\(name): \(forbidden)")
            }
        }
        found += try CommandBindingGuardTests.unboundRuns(of: .model)
        #expect(found.isEmpty, "\(found)")
    }

    @Test func noTestReachesTheKeychain() throws {
        var found: [String] = []
        for (name, text) in try Self.testFiles() {
            if text.contains("KeychainSecret" + "Store") { found.append("\(name): the live store") }
            if text.contains("KeychainPlugin" + "Secrets") { found.append("\(name): the live plugin store") }
            for call in ["SecItem" + "Add", "SecItem" + "CopyMatching", "SecItem" + "Update", "SecItem" + "Delete"]
            where text.contains(call) {
                found.append("\(name): \(call)")
            }
        }
        #expect(found.isEmpty, "\(found)")
    }

    @Test func noTestUsesTheLivePluginParts() throws {
        // Catalog plugins' live parts are `AtelierListing`'s alone (decisions 915 and 916): the live transport (also
        // covered above), the Keychain store (also covered by `noTestReachesTheKeychain`), and git, which a test may
        // build only over a local repository, never an `https` remote.
        var found: [String] = []
        for (name, text) in try Self.testFiles() {
            if text.contains("URLSession" + "Transport(") { found.append("\(name): the live transport") }
            if text.contains("KeychainPlugin" + "Secrets(") { found.append("\(name): the live plugin secrets") }
            if text.contains("GitCheckout" + "(") {
                if text.contains(".https" + "(") { found.append("\(name): a live git checkout of an https remote") }
                if !text.contains(".localRepository" + "(") {
                    found.append("\(name): a git checkout of no local repository")
                }
            }
        }
        #expect(found.isEmpty, "\(found)")
    }

    @Test func everyPluginsCommandTestBindsTheStandIns() throws {
        // A test that runs `atelier plugins` or a `PluginRunner` binds a stand-in network and in-memory secrets.
        let runs = try NSRegularExpression(pattern: "\\b(PluginsCommand|PluginRunner)\\b")
        var found: [String] = []
        for (name, text) in try Self.testFiles() {
            let range = NSRange(text.startIndex..., in: text)
            guard runs.firstMatch(in: text, range: range) != nil else { continue }
            if !text.contains("StandIn" + "Transport") { found.append("\(name): no stand-in transport") }
            if !text.contains("InMemory" + "PluginSecrets") { found.append("\(name): no in-memory secrets") }
            // The command's defaults are unbound, but a file that runs it still binds all three parts by name.
            if text.contains("PluginsCommand" + ".execute") {
                for part in ["transport", "secrets", "sourceFetcher", "programHost"]
                where !text.contains("PluginsCommand.$" + part + ".withValue") {
                    found.append("\(name): does not bind PluginsCommand.\(part)")
                }
                if !text.contains("StandIn" + "SourceFetcher") { found.append("\(name): no stand-in source fetcher") }
                if !text.contains("StandIn" + "ProgramHost") { found.append("\(name): no stand-in program host") }
            }
        }
        #expect(found.isEmpty, "\(found)")
    }

    @Test func noTestStartsAProgramButTheOwnersGatedOne() throws {
        // A tier-2 plugin's program starts only in `AtelierPluginHost` (decisions 960 and 965): no test names the live host,
        // its internals, `sandbox-exec` or a way to the live parts, except the owner's own check, which holds one suite
        // and nothing else, and runs only when `ATELIER_RUN_SANDBOX_TESTS=1` (decision 970).
        let forbidden = [
            "SandboxedProgram" + "Host(", "SandboxedProgram" + "Host.run(", "Running" + "Program(",
            "with" + "LiveParts", "CommandEnvironment" + ".live", "$current.withValue(" + ".live)",
            "liveProgram" + "Host", "sandbox" + "-exec", "sandbox" + "_exec", "ProgramGroups" + ".killAll",
        ]
        var found: [String] = []
        for (name, text) in try Self.testFiles() {
            if name == "OwnersSandboxTests.swift" {
                let suites = text.components(separatedBy: "@Suite(").count - 1
                let gated = text.contains("ATELIER_RUN_SANDBOX" + "_TESTS") && text.contains(".enabled(" + "if:")
                // A test outside the suite would sit at the file's first indent level, under `#if`.
                let outside = text.split(separator: "\n").contains { $0.hasPrefix("    @Test") }
                if suites != 1 || !gated || outside {
                    found.append("\(name): not exactly one suite, gated on the owner's variable")
                }
                continue
            }
            for word in forbidden where text.contains(word) { found.append("\(name): \(word)") }
            // The CLI-model tests spawn `/bin/sleep` to test process groups; no other test spawns directly.
            if name != "SubprocessTests.swift", text.contains("posix" + "_spawn(") {
                found.append("\(name): posix_spawn")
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
        let found = try CommandBindingGuardTests.unboundRuns(of: .generate)
        #expect(found.isEmpty, "\(found)")
    }

    /// `atelier listing edit-photo` pays Tripo for an edit over the live editor (decision 1338), so every run in a test
    /// is inside a stand-in's binding.
    @Test func noTestEditsAPhotoForReal() throws {
        let found = try CommandBindingGuardTests.unboundRuns(of: .editPhoto)
        #expect(found.isEmpty, "\(found)")
        // The guard sees both ways of running the command, and lets a bound one through.
        let parsed = "ListingCommand.EditPhoto" + ".parse(arguments).execute(console: console)"
        let bound = BoundCommand.editPhoto.parts.reduce(parsed) { "\($1).withValue(standIn) { \($0) }" }
        #expect(!BoundCommand.editPhoto.unboundRuns(in: parsed).isEmpty)
        #expect(!BoundCommand.editPhoto.unboundRuns(in: "run([\"listing\", " + "\"edit-photo\", photo])").isEmpty)
        #expect(BoundCommand.editPhoto.unboundRuns(in: bound).isEmpty)
        #expect(!BoundCommand.editPhoto.unboundRuns(in: bound + "\n" + parsed).isEmpty)
    }

    /// `atelier listing read` looks a product up in the data directory's dataset index unless a lookup is bound, so
    /// every test that runs it binds one, and no test logs to the owner's data directory (decision 452).
    @Test func noTestLooksUpTheOwnersDatasets() throws {
        var found: [String] = []
        for (name, text) in try Self.testFiles() {
            if text.contains("LocalDatasetLookup(dataDirectory: DataDirectory" + ".url") {
                found.append("\(name): looks up the data directory's datasets")
            }
        }
        found += try CommandBindingGuardTests.unboundRuns(of: .read)
        #expect(found.isEmpty, "\(found)")
    }
}
