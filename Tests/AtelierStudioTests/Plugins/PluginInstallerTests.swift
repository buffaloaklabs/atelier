import AtelierCore
import Foundation
import Testing

@testable import AtelierStudio

@Suite("PluginInstaller")
struct PluginInstallerTests {
    static let now = Date(timeIntervalSince1970: 1_797_315_300)

    static func fixture(
        fetcher: any PluginSourceFetching = StandInSourceFetcher()
    ) throws -> (installer: PluginInstaller, store: PluginStore, scratch: URL, data: URL) {
        let data = try pluginTestFolder("plugin-data")
        let scratch = try pluginTestFolder("plugin-source")
        let store = PluginStore(dataDirectory: data)
        return (PluginInstaller(store: store, fetcher: fetcher, now: { now }), store, scratch, data)
    }

    static func clean(_ urls: URL...) {
        for url in urls { try? FileManager.default.removeItem(at: url) }
    }

    @Test func prepareReportsFindingsAndNothingIsInstalledUntilAccept() async throws {
        let (installer, store, scratch, data) = try Self.fixture()
        defer { Self.clean(scratch, data) }
        let plan = try await installer.prepare(.folder(try writeMadeUpPlugin(in: scratch)))
        #expect(plan.findings.isEmpty && !plan.hasErrors)
        #expect(plan.manifest.id == "example-furniture")
        #expect(try store.installed().isEmpty && store.installedIDs().isEmpty)
        #expect(FileManager.default.fileExists(atPath: plan.staged.folder.path))
        installer.discard(plan)
        #expect(!FileManager.default.fileExists(atPath: plan.staged.folder.path))
    }

    @Test func aStagedCopyChangedBeforeAcceptIsNotInstalled() async throws {
        let (installer, store, scratch, data) = try Self.fixture()
        defer { Self.clean(scratch, data) }
        let plan = try await installer.prepare(.folder(try writeMadeUpPlugin(in: scratch)))
        try Data("added\n".utf8).write(to: plan.staged.folder.appending(path: "extra.txt"))
        #expect(throws: PluginInstallError.changedSinceTrusted("example-furniture")) { try installer.accept(plan) }
        #expect(store.installedIDs().isEmpty)
        #expect(try store.readTrust().plugins.isEmpty)
    }

    @Test func anIdThatIsAnExistingSourceFolderIsRefused() async throws {
        let (installer, store, scratch, data) = try Self.fixture()
        defer { Self.clean(scratch, data) }
        let folder = data.appending(path: "suggestions/sources/example-furniture")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let plan = try await installer.prepare(.folder(try writeMadeUpPlugin(in: scratch)))
        #expect(plan.hasErrors && plan.findings.contains { $0.path == "/id" })
        #expect(throws: PluginInstallError.self) { try installer.accept(plan) }
        installer.discard(plan)
        #expect(store.installedIDs().isEmpty)
    }

    @Test func acceptRecordsTheSecretKeys() async throws {
        let (installer, store, scratch, data) = try Self.fixture()
        defer {
            try? store.remove("example-feed")
            Self.clean(scratch, data)
        }
        let manifest = PluginManifestValidatorTests.manifest {
            $0.id = "example-feed"
            $0.settings = [
                PluginSetting(key: "feedToken", label: "Feed token", secret: true, required: true),
                PluginSetting(key: "storeID", label: "Store", secret: false, required: false),
            ]
        }
        let plan = try await installer.prepare(.folder(try writeMadeUpPlugin(in: scratch, manifest: manifest)))
        let installed = try installer.accept(plan)
        #expect(installed.record.secretKeys == ["feedToken"])
        #expect(try store.readTrust().plugins["example-feed"]?.secretKeys == ["feedToken"])
    }

    @Test func acceptRecordsTheOrigin() async throws {
        let source = try pluginTestFolder("plugin-git")
        let (_, _, scratch, data) = try Self.fixture()
        defer { Self.clean(scratch, data, source) }
        let remote = URL(string: "https://git.example.com/owner/plugin.git")!
        let made = try writeMadeUpPlugin(in: source, extra: [".git/config": "[core]\n"])
        let fetcher = StandInSourceFetcher([remote.absoluteString: (made, "0123456789abcdef0123456789abcdef01234567")])
        let (installer, store, _, data2) = try Self.fixture(fetcher: fetcher)
        defer {
            try? store.remove("example-furniture")
            Self.clean(data2)
        }
        let plan = try await installer.prepare(.git(remote))
        #expect(plan.origin == .git(url: remote.absoluteString, commit: "0123456789abcdef0123456789abcdef01234567"))
        let installed = try installer.accept(plan)
        #expect(installed.record.origin == plan.origin)
        #expect(installed.record.acceptedAt == Self.now)
        #expect(installed.record.acceptedHosts == ["feeds.example.com", "img.example.com"])
        #expect(installed.record.acceptedTermsVersion == "2026-12-01")
        #expect(try store.verify("example-furniture").intact)
        #expect(fetcher.requests == [.https(remote)])
        // No checkout folder is left in the store, and no `.git` was copied.
        let leftovers = (try FileManager.default.contentsOfDirectory(atPath: store.root.path)).filter {
            $0.hasPrefix(".checkout")
        }
        #expect(leftovers.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: store.folder("example-furniture").appending(path: ".git").path))
    }

    @Test func aFolderOriginCarriesThePath() async throws {
        let (installer, store, scratch, data) = try Self.fixture()
        defer {
            try? store.remove("example-furniture")
            Self.clean(scratch, data)
        }
        let source = try writeMadeUpPlugin(in: scratch)
        let installed = try installer.accept(try await installer.prepare(.folder(source)))
        #expect(installed.record.origin == .folder(source.path))
    }

    @Test func aBadManifestBlocksAcceptance() async throws {
        let (installer, store, scratch, data) = try Self.fixture()
        defer { Self.clean(scratch, data) }
        let bad = PluginManifestValidatorTests.manifest { $0.network.hosts = ["127.0.0.1"] }
        let plan = try await installer.prepare(.folder(try writeMadeUpPlugin(in: scratch, manifest: bad)))
        #expect(plan.hasErrors)
        #expect(throws: PluginInstallError.self) { try installer.accept(plan) }
        #expect(store.installedIDs().isEmpty)
        installer.discard(plan)
    }

    @Test func installingAnExistingIdIsRefused() async throws {
        let (installer, store, scratch, data) = try Self.fixture()
        defer {
            try? store.remove("example-furniture")
            Self.clean(scratch, data)
        }
        let source = try writeMadeUpPlugin(in: scratch)
        _ = try installer.accept(try await installer.prepare(.folder(source)))
        let again = try await installer.prepare(.folder(source))
        #expect(again.findings.contains { $0.path == "/id" && $0.severity == .error })
        #expect(throws: PluginInstallError.self) { try installer.accept(again) }
        installer.discard(again)
    }

    @Test func madeUpIsRefusedAsAnId() async throws {
        let (installer, _, scratch, data) = try Self.fixture()
        defer { Self.clean(scratch, data) }
        let manifest = PluginManifestValidatorTests.manifest { $0.id = "made-up" }
        let plan = try await installer.prepare(.folder(try writeMadeUpPlugin(in: scratch, manifest: manifest)))
        #expect(plan.findings.contains { $0.path == "/id" && $0.severity == .error })
        #expect(throws: PluginInstallError.self) { try installer.accept(plan) }
        installer.discard(plan)
    }

    @Test func aGitFolderInsideTheSourceIsNotCopied() async throws {
        let (installer, _, scratch, data) = try Self.fixture()
        defer { Self.clean(scratch, data) }
        let source = try writeMadeUpPlugin(in: scratch, extra: [".git/HEAD": "ref: refs/heads/main\n"])
        let plan = try await installer.prepare(.folder(source))
        #expect(!FileManager.default.fileExists(atPath: plan.staged.folder.appending(path: ".git").path))
        installer.discard(plan)
    }

    @Test func aMissingRepositoryFailsAndLeavesNothing() async throws {
        let (installer, store, scratch, data) = try Self.fixture()
        defer { Self.clean(scratch, data) }
        await #expect(throws: PluginInstallError.self) {
            try await installer.prepare(.git(URL(string: "https://git.example.com/none.git")!))
        }
        let leftovers = ((try? FileManager.default.contentsOfDirectory(atPath: store.root.path)) ?? []).filter {
            $0.hasPrefix(".")
        }
        #expect(leftovers.isEmpty)
    }
}
