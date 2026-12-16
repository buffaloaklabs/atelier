import AtelierCore
import AtelierPluginTestSupport
import Foundation
import Testing

@testable import AtelierStudio

/// The failure paths of `plugins update` (decisions 993 and 994), over made-up plugins, a stand-in git, in-memory
/// secrets (`InMemoryPluginSecrets`), a stand-in network (`StandInTransport`) and a stand-in program host: no network,
/// Keychain or process.
@Suite("PluginUpdateSafety")
struct PluginUpdateSafetyTests {
    typealias Rig = PluginUpdaterTests.Rig
    static let now = PluginUpdaterTests.now

    static func manifest(_ edit: (inout PluginManifest) -> Void = { _ in }) -> PluginManifest {
        PluginUpdaterTests.manifest(edit)
    }

    static func hidden(_ rig: Rig) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: rig.plugins.root.path)) ?? []).filter {
            $0.hasPrefix(".staging-") || $0.hasPrefix(".incoming-")
        }
    }

    /// Makes a read-only copy's folder and `name` writable, then writes `text` there.
    static func tamper(_ folder: URL, _ name: String, _ text: String) throws {
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.path)
        let file = folder.appending(path: name)
        if FileManager.default.fileExists(atPath: file.path) {
            try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: file.path)
        }
        try Data(text.utf8).write(to: file)
    }

    // MARK: The trust record (M1)

    @Test func aTighteningMadeWhileAskedIsKept() async throws {
        let rig = try Rig()
        defer { rig.clean() }
        try await rig.install(Self.manifest())
        try rig.write(Self.manifest { $0.version = "1.1.0" })
        let plan = try await rig.updater.prepare(id: "example-feed")
        try rig.plugins.updateTrust { $0.plugins["example-feed"]?.tightenings = TermsTightenings(showInApp: false) }
        _ = try rig.updater.accept(plan)
        let record = try #require(try rig.plugins.readTrust().plugins["example-feed"])
        #expect(record.tightenings == TermsTightenings(showInApp: false))
        #expect(try rig.plugins.verify("example-feed").manifest.version == "1.1.0")
    }

    @Test func aRecordChangedOtherwiseRefusesTheUpdate() async throws {
        let rig = try Rig()
        defer { rig.clean() }
        try await rig.install(Self.manifest())
        try rig.write(Self.manifest { $0.version = "1.1.0" })
        let plan = try await rig.updater.prepare(id: "example-feed")
        try rig.plugins.updateTrust { $0.plugins["example-feed"]?.acceptedHosts.append("cdn.example.com") }
        #expect(throws: PluginInstallError.changedDuringUpdate("example-feed")) { try rig.updater.accept(plan) }
        #expect(Self.hidden(rig).isEmpty)
        #expect(try rig.plugins.verify("example-feed").manifest.version == "1.0.0")
    }

    // MARK: What the owner is told (M2, M4, L9)

    @Test func aSecretTheRecordListsIsAnnouncedWhenTheManifestDoesNotRead() async throws {
        let rig = try Rig()
        defer { rig.clean() }
        try await rig.install(Self.manifest())
        try rig.secrets.save("tok_9f8e7d6c", plugin: "example-feed", key: "feedToken")
        try rig.secrets.save("old_5a4b3c2d", plugin: "example-feed", key: "oldKey")
        try Self.tamper(rig.plugins.folder("example-feed"), "plugin.json", "not json")
        try rig.write(
            Self.manifest {
                $0.settings = [PluginSetting(key: "feedToken", label: "Feed token", secret: true, required: true)]
            })
        let plan = try await rig.updater.prepare(id: "example-feed")
        #expect(plan.oldManifest == nil && plan.changes.settingsRemoved == ["oldKey"])
        let lines = PluginUpdateSummary.lines(plan).joined(separator: "\n")
        #expect(lines.contains("setting removed: oldKey"))
        let outcome = try rig.updater.accept(plan)
        #expect(outcome.secretsDeleted == ["oldKey"])
        #expect(rig.secrets.hasSecret(plugin: "example-feed", key: "feedToken"))
    }

    @Test func termsWereAreTheAcceptedOnesNotAChangedCopys() async throws {
        let rig = try Rig()
        defer { rig.clean() }
        try await rig.install(Self.manifest())
        var edited = Self.manifest { $0.terms.refreshDays = 3 }
        let installed = rig.plugins.folder("example-feed")
        try Self.tamper(
            installed, "plugin.json", String(decoding: try ContractCoding.encoder.encode(edited), as: UTF8.self))
        edited.version = "1.1.0"
        try rig.write(edited)
        let plan = try await rig.updater.prepare(id: "example-feed")
        #expect(plan.changes.oldTerms?.refreshDays == 7)
        #expect(plan.reasons.contains(.terms) && plan.reasons.contains(.changedCopy))
        rig.updater.discard(plan)
    }

    @Test func dataTheNewTermsDeleteIsCountedAndAsked() async throws {
        let rig = try Rig()
        defer { rig.clean() }
        let mock = try await PluginUpdaterTests.installRunAndIndex(rig) { _ in }
        let count = try rig.suggestions.products().count
        var manifest = mock.manifest
        manifest.terms.mayStoreProducts = false
        try ContractCoding.encoder.encode(manifest).write(
            to: rig.scratch.appending(path: mock.id).appending(path: "plugin.json"))
        let plan = try await rig.updater.prepare(id: mock.id)
        #expect(plan.dataLoss.removesAll && plan.dataLoss.products == count && plan.dataLoss.photos == count)
        #expect(plan.dataLoss.catalogFiles == 1 && plan.reasons.contains(.deletesData))
        let lines = PluginUpdateSummary.lines(plan).joined(separator: "\n")
        #expect(lines.contains("accepting deletes its \(count) stored listings: \(count) products, \(count) photos"))
        #expect(lines.contains("accepting deletes data it fetched"))
        rig.updater.discard(plan)
        #expect(try rig.suggestions.products().count == count)
    }

    // MARK: The unchanged path finishes the job (M3)

    @Test func anUnchangedUpdateFinishesWhatAnInterruptedOneLeft() async throws {
        let rig = try Rig()
        defer { rig.clean() }
        // The mock keeps no photos, so the photos the helper made are ones an interrupted update left.
        let mock = try await PluginUpdaterTests.installRunAndIndex(rig) { _ in }
        try rig.secrets.save("gone_5a4b3c2d", plugin: mock.id, key: "gone")
        try rig.plugins.updateTrust { $0.plugins[mock.id]?.secretKeys = ["gone"] }
        try rig.plugins.updateSettings { $0.values[mock.id] = ["stray": "1"] }
        let plan = try await rig.updater.prepare(id: mock.id)
        #expect(plan.isUnchanged)
        let outcome = try rig.updater.accept(plan)
        #expect(outcome.settingsDropped == ["stray"] && outcome.secretsDeleted == ["gone"])
        #expect(outcome.stored.photosDeleted > 0 && PluginUpdaterTests.photoCount(rig) == 0)
        #expect(try rig.plugins.readTrust().plugins[mock.id]?.secretKeys == [])
        #expect(try rig.plugins.readSettings().values[mock.id] == nil)
        let again = try rig.updater.accept(try await rig.updater.prepare(id: mock.id))
        #expect(again.settingsDropped.isEmpty && again.secretsDeleted.isEmpty && again.stored.isEmpty)
    }

    // MARK: The swap (L5, L6, the crash state)

    @Test func aStagedCopyChangedBeforeAcceptIsRefused() async throws {
        let rig = try Rig()
        defer { rig.clean() }
        try await rig.install(Self.manifest())
        try rig.write(Self.manifest { $0.version = "1.1.0" })
        let plan = try await rig.updater.prepare(id: "example-feed")
        try Data("added\n".utf8).write(to: plan.staged.folder.appending(path: "extra.txt"))
        #expect(throws: PluginInstallError.changedSinceTrusted("example-feed")) { try rig.updater.accept(plan) }
        #expect(try rig.plugins.verify("example-feed").manifest.version == "1.0.0")
        #expect(Self.hidden(rig).isEmpty)
    }

    @Test func aFailedTrustWriteSwapsTheCopiesBack() async throws {
        let rig = try Rig()
        defer { rig.clean() }
        try await rig.install(Self.manifest())
        try rig.write(Self.manifest { $0.version = "1.1.0" })
        let plan = try await rig.updater.prepare(id: "example-feed")
        PluginStore.$faults.withValue(PluginStore.Faults(failTrustWrite: true)) {
            #expect(throws: PluginInstallError.self) { try rig.updater.accept(plan) }
        }
        #expect(try rig.plugins.verify("example-feed").manifest.version == "1.0.0")
        #expect(Self.hidden(rig).isEmpty)
    }

    @Test func aFailedSwapBackKeepsTheOldCopyAndSaysWhere() async throws {
        let rig = try Rig()
        defer { rig.clean() }
        try await rig.install(Self.manifest())
        try rig.write(Self.manifest { $0.version = "1.1.0" })
        let plan = try await rig.updater.prepare(id: "example-feed")
        var kept: String?
        PluginStore.$faults.withValue(PluginStore.Faults(failTrustWrite: true, failSwapBack: true)) {
            do throws(PluginInstallError) {
                _ = try rig.updater.accept(plan)
            } catch {
                if case .updateInterrupted(_, let oldCopy, _) = error { kept = oldCopy }
            }
        }
        let oldCopy = try #require(kept)
        #expect(try TreeHash.of(URL(fileURLWithPath: oldCopy)) == plan.record.treeSHA256)
        #expect(throws: PluginInstallError.changedSinceTrusted("example-feed")) {
            try rig.plugins.verify("example-feed")
        }
        // Updating again repairs it; the kept copy is the owner's to delete, or the sweep's.
        _ = try rig.updater.accept(try await rig.updater.prepare(id: "example-feed"))
        #expect(try rig.plugins.verify("example-feed").manifest.version == "1.1.0")
        rig.plugins.discardFolder(URL(fileURLWithPath: oldCopy))
    }

    @Test func theCrashStateBetweenTheSwapAndTheRecordIsRepaired() async throws {
        let rig = try Rig()
        defer { rig.clean() }
        try await rig.install(Self.manifest())
        try rig.write(Self.manifest { $0.version = "1.1.0" })
        let plan = try await rig.updater.prepare(id: "example-feed")
        let incoming = try rig.plugins.commitIncoming(plan.staged)
        let aside = rig.plugins.root.appending(path: ".aside", directoryHint: .isDirectory)
        try FileManager.default.moveItem(at: rig.plugins.folder("example-feed"), to: aside)
        try FileManager.default.moveItem(at: incoming, to: rig.plugins.folder("example-feed"))
        #expect(throws: PluginInstallError.changedSinceTrusted("example-feed")) {
            try rig.plugins.verify("example-feed")
        }
        let repair = try await rig.updater.prepare(id: "example-feed")
        #expect(!repair.intact && repair.reasons.contains(.changedCopy))
        _ = try rig.updater.accept(repair)
        #expect(try rig.plugins.verify("example-feed").manifest.version == "1.1.0")
        rig.plugins.discardFolder(aside)
    }

    @Test func aStagedFolderThatIsGoneLeavesTheInstallIntact() async throws {
        let rig = try Rig()
        defer { rig.clean() }
        try await rig.install(Self.manifest())
        try rig.write(Self.manifest { $0.version = "1.1.0" })
        let plan = try await rig.updater.prepare(id: "example-feed")
        try FileManager.default.removeItem(at: plan.staged.folder)
        #expect(throws: PluginInstallError.self) { try rig.updater.accept(plan) }
        #expect(try rig.plugins.verify("example-feed").manifest.version == "1.0.0")
    }

    // MARK: Programs

    @Test func aProgramWhoseCopyChangesWhenQuarantineIsClearedIsRefused() async throws {
        let rig = try Rig()
        defer { rig.clean() }
        let script = ["bin/plugin": "#!/bin/sh\nexit 0\n"]
        try await rig.install(ProgramFixture.manifest(), extra: script)
        try rig.write(ProgramFixture.manifest { $0.version = "0.4.0" }, extra: script)
        let plan = try await rig.updater.prepare(id: "example-program")
        rig.host.whenClearingQuarantine { folder in try? Self.tamper(folder, "README.md", "changed\n") }
        #expect(throws: PluginInstallError.changedSinceTrusted("example-program")) { try rig.updater.accept(plan) }
        #expect(try rig.plugins.verify("example-program").manifest.version == "0.3.0")
        #expect(Self.hidden(rig).isEmpty)
    }

    @Test func aProgramUpdateWithNoHostAtAcceptIsRefused() async throws {
        let rig = try Rig()
        defer { rig.clean() }
        let script = ["bin/plugin": "#!/bin/sh\nexit 0\n"]
        try await rig.install(ProgramFixture.manifest(), extra: script)
        try rig.write(ProgramFixture.manifest { $0.version = "0.4.0" }, extra: script)
        let plan = try await rig.updater.prepare(id: "example-program")
        let hostless = PluginUpdater(
            store: rig.plugins, fetcher: rig.fetcher, now: { Self.now }, secrets: rig.secrets,
            suggestionStore: rig.suggestions)
        #expect(throws: PluginInstallError.sandboxUnavailable("no program host is bound")) {
            try hostless.accept(plan)
        }
        #expect(try rig.plugins.verify("example-program").manifest.version == "0.3.0")
    }

    @Test func aFeedBecomesAProgramAndBackAgain() async throws {
        let rig = try Rig()
        defer { rig.clean() }
        let script = ["bin/plugin": "#!/bin/sh\nexit 0\n"]
        let feed = Self.manifest { $0.id = "example-program" }
        try await rig.install(feed)
        try rig.write(ProgramFixture.manifest(), extra: script)
        let up = try await rig.updater.prepare(id: "example-program")
        #expect(up.reasons.contains(.tier) && up.reasons.contains(.program))
        let lines = PluginUpdateSummary.lines(up).joined(separator: "\n")
        #expect(lines.contains("tier: 1 -> 2") && lines.contains("program: a script, run by /bin/sh"))
        _ = try rig.updater.accept(up)
        #expect(try rig.plugins.readTrust().plugins["example-program"]?.program?.interpreter == "/bin/sh")
        try rig.write(feed)
        let down = try await rig.updater.prepare(id: "example-program")
        #expect(PluginUpdateSummary.lines(down).contains { $0.contains("program: none") })
        _ = try rig.updater.accept(down)
        #expect(try rig.plugins.readTrust().plugins["example-program"]?.program == nil)
    }

    // MARK: Secrets that cannot be deleted

    @Test func aSecretTheStoreWillNotDeleteStaysRecorded() async throws {
        let rig = try Rig()
        defer { rig.clean() }
        try await rig.install(Self.manifest())
        try rig.secrets.save("tok_9f8e7d6c", plugin: "example-feed", key: "feedToken")
        try rig.secrets.save("old_5a4b3c2d", plugin: "example-feed", key: "oldKey")
        try rig.write(Self.manifest { $0.settings.removeLast() })
        let plan = try await rig.updater.prepare(id: "example-feed")
        rig.secrets.failRemovals(times: 1)
        let outcome = try rig.updater.accept(plan)
        #expect(outcome.secretsDeleted.isEmpty && outcome.problems.contains { $0.contains("oldKey") })
        #expect(try rig.plugins.readTrust().plugins["example-feed"]?.secretKeys == ["feedToken", "oldKey"])
        #expect(rig.secrets.hasSecret(plugin: "example-feed", key: "feedToken"))
        // The next update, unchanged, finishes it.
        let again = try rig.updater.accept(try await rig.updater.prepare(id: "example-feed"))
        #expect(again.secretsDeleted == ["oldKey"])
        #expect(try rig.plugins.readTrust().plugins["example-feed"]?.secretKeys == ["feedToken"])
    }

    @Test func withNoSecretStoreTheDroppedSecretsStayRecorded() async throws {
        let rig = try Rig()
        defer { rig.clean() }
        try await rig.install(Self.manifest())
        try rig.write(Self.manifest { $0.settings.removeLast() })
        let storeless = PluginUpdater(
            store: rig.plugins, fetcher: rig.fetcher, now: { Self.now }, secrets: nil, suggestionStore: rig.suggestions)
        let outcome = try storeless.accept(try await storeless.prepare(id: "example-feed"))
        #expect(outcome.problems.contains { $0.contains("oldKey") })
        #expect(try rig.plugins.readTrust().plugins["example-feed"]?.secretKeys == ["feedToken", "oldKey"])
    }

    // MARK: The lock and the sweep (L7, L11)

    @Test func anUpdateAndARunExcludeEachOther() async throws {
        let rig = try Rig()
        defer { rig.clean() }
        try await rig.install(Self.manifest())
        try rig.write(Self.manifest { $0.version = "1.1.0" })
        let plan = try await rig.updater.prepare(id: "example-feed")
        let held = try rig.plugins.lockPlugin("example-feed")
        #expect(throws: PluginInstallError.busy("example-feed")) { try rig.updater.accept(plan) }
        let runner = PluginRunner(
            store: rig.suggestions, plugins: rig.plugins, transport: StandInTransport(), secrets: rig.secrets,
            now: { Self.now }, sleep: { _ in })
        await #expect(throws: PluginRunError.busy("example-feed")) { try await runner.run("example-feed") }
        held.release()
        _ = try rig.updater.accept(plan)
    }

    @Test func theSweepRemovesAnOldIncomingCopyUnlessItsUpdateHoldsTheLock() async throws {
        let rig = try Rig()
        defer { rig.clean() }
        try await rig.install(Self.manifest())
        try rig.write(Self.manifest { $0.version = "1.1.0" })
        let first = try rig.plugins.commitIncoming(try await rig.updater.prepare(id: "example-feed").staged)
        let later = Date().addingTimeInterval(7_200)
        let held = try rig.plugins.lockPlugin("example-feed")
        #expect(rig.plugins.sweepStaging(olderThan: 3_600, now: later) == 0)
        #expect(FileManager.default.fileExists(atPath: first.path))
        held.release()
        // A copy in the form before decision 993 names no plugin, and is swept too.
        let oldForm = rig.plugins.root.appending(path: ".incoming-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: oldForm, withIntermediateDirectories: true)
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: oldForm.path)
        #expect(rig.plugins.sweepStaging(olderThan: 3_600, now: later) == 2)
        #expect(Self.hidden(rig).isEmpty)
    }

    // MARK: Stored data (L10, a header that cannot be rewritten)

    @Test func aPhotoAnotherSourceMayKeepIsKept() async throws {
        let rig = try Rig()
        defer { rig.clean() }
        let mock = try await PluginUpdaterTests.installRunAndIndex(rig) { $0.terms.mayKeepPhotos = true }
        var products = try rig.suggestions.products()
        products[0].sources.append(ProductSourceRef(source: "example-other", itemID: "O-1"))
        try rig.suggestions.write(products: products)
        let header = CatalogHeader(
            source: "example-other", termsVersion: "2026-12-01", complete: true,
            terms: CatalogTerms(mayStoreProducts: true, mayKeepPhotos: true, mayKeepModels: false, mayShowInApp: true))
        try CatalogWriter.write(
            try CatalogWriter.encode(header: header, products: []),
            to: rig.suggestions.sourceFolder("example-other").appending(path: "20261201-000000.catalog.jsonl"))
        let outcome = try await PluginUpdaterTests.update(rig, mock) { _ in }
        #expect(outcome.stored.photosDeleted == products.count - 1)
        #expect(PluginUpdaterTests.photoCount(rig) == 1)
    }

    @Test func aHeaderThatCannotBeRewrittenIsAProblemAndTheUpdateIsDone() async throws {
        let rig = try Rig()
        defer { rig.clean() }
        let mock = try await PluginUpdaterTests.installRunAndIndex(rig) { $0.terms.mayKeepPhotos = true }
        let file = try #require(SourceRegistry.newestCatalogFile(in: rig.suggestions.sourceFolder(mock.id)))
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: file.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: file.path) }
        let outcome = try await PluginUpdaterTests.update(rig, mock) { _ in }
        #expect(outcome.problems.contains { $0.contains("the header could not be rewritten") })
        #expect(try rig.plugins.verify(mock.id).record.acceptedTerms?.mayKeepPhotos == false)
    }
}
