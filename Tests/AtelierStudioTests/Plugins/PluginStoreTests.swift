import AtelierCore
import Foundation
import Testing

@testable import AtelierStudio

@Suite("PluginStore")
struct PluginStoreTests {
    /// A store in a temporary data directory, and a folder to make plugins in.
    static func fixture() throws -> (store: PluginStore, scratch: URL, data: URL) {
        let data = try pluginTestFolder("plugin-data")
        let scratch = try pluginTestFolder("plugin-source")
        return (PluginStore(dataDirectory: data), scratch, data)
    }

    static func record(for staged: StagedPlugin, tightenings: TermsTightenings = TermsTightenings())
        -> PluginTrustRecord
    {
        PluginTrustRecord(
            manifestSHA256: staged.manifestHash, treeSHA256: staged.treeHash,
            acceptedTermsVersion: staged.manifest.terms.termsVersion, acceptedHosts: staged.manifest.network.hosts,
            acceptedAt: Date(timeIntervalSince1970: 1_797_315_300), origin: .folder("/made/up"),
            tightenings: tightenings, secretKeys: staged.manifest.settings.filter(\.secret).map(\.key))
    }

    /// Stages, commits and records a made-up plugin; returns its id.
    @discardableResult
    static func install(
        _ store: PluginStore, from folder: URL, tightenings: TermsTightenings = TermsTightenings()
    ) throws -> String {
        let staged = try store.stage(folder)
        try store.commit(staged, id: staged.manifest.id)
        try store.updateTrust { $0.plugins[staged.manifest.id] = record(for: staged, tightenings: tightenings) }
        return staged.manifest.id
    }

    @Test func stagingCopiesAndHashesTheFolder() throws {
        let (store, scratch, data) = try Self.fixture()
        defer { for url in [scratch, data] { try? FileManager.default.removeItem(at: url) } }
        let source = try writeMadeUpPlugin(in: scratch, extra: ["tests/basic/feed.csv": "id,title\n"])
        let staged = try store.stage(source)
        #expect(staged.manifest.id == "example-furniture")
        #expect(staged.treeHash == (try TreeHash.of(source)))
        #expect(staged.treeHash.count == 64)
        #expect(
            FileManager.default.fileExists(atPath: staged.folder.appending(path: "tests/basic/feed.csv").path))
        #expect(staged.folder.deletingLastPathComponent().standardizedFileURL == store.root.standardizedFileURL)
        #expect(try store.installed().isEmpty)
        store.discard(staged)
        #expect(!FileManager.default.fileExists(atPath: staged.folder.path))
    }

    @Test func theHashChangesWithAnyByteOrName() throws {
        let (_, scratch, data) = try Self.fixture()
        defer { for url in [scratch, data] { try? FileManager.default.removeItem(at: url) } }
        let source = try writeMadeUpPlugin(in: scratch)
        let base = try TreeHash.of(source)
        #expect(try TreeHash.of(source) == base)
        let readme = source.appending(path: "README.md")
        try Data("A made-up plugin!\n".utf8).write(to: readme)
        let edited = try TreeHash.of(source)
        #expect(edited != base)
        try FileManager.default.moveItem(at: readme, to: source.appending(path: "README.txt"))
        let renamed = try TreeHash.of(source)
        #expect(renamed != edited)
        try Data().write(to: source.appending(path: "empty"))
        #expect(try TreeHash.of(source) != renamed)
        try FileManager.default.createDirectory(at: source.appending(path: "dir"), withIntermediateDirectories: true)
        let withDirectory = try TreeHash.of(source)
        #expect(withDirectory != renamed)
    }

    @Test func aSymlinkIsRefused() throws {
        let (store, scratch, data) = try Self.fixture()
        defer { for url in [scratch, data] { try? FileManager.default.removeItem(at: url) } }
        let source = try writeMadeUpPlugin(in: scratch)
        try FileManager.default.createSymbolicLink(
            at: source.appending(path: "link"), withDestinationURL: URL(fileURLWithPath: "/etc/hosts"))
        #expect(throws: PluginInstallError.notAPlainFile("link")) { try store.stage(source) }
        let staged = try? FileManager.default.contentsOfDirectory(atPath: store.root.path).filter {
            $0.hasPrefix(".staging")
        }
        #expect(staged?.isEmpty != false)
    }

    @Test func aPathThatEscapesIsRefused() throws {
        let (store, scratch, data) = try Self.fixture()
        defer { for url in [scratch, data] { try? FileManager.default.removeItem(at: url) } }
        let source = try writeMadeUpPlugin(in: scratch)
        try FileManager.default.createSymbolicLink(
            at: source.appending(path: "up"), withDestinationURL: URL(fileURLWithPath: ".."))
        #expect(throws: PluginInstallError.self) { try store.stage(source) }
        try FileManager.default.removeItem(at: source.appending(path: "up"))
        // A name with a control character is not an ordinary name.
        try Data().write(to: source.appending(path: "bad\u{07}name"))
        #expect(throws: PluginInstallError.self) { try store.stage(source) }
    }

    @Test func tooManyFilesAreRefused() throws {
        let (store, scratch, data) = try Self.fixture()
        defer { for url in [scratch, data] { try? FileManager.default.removeItem(at: url) } }
        let source = try writeMadeUpPlugin(in: scratch)
        for index in 0..<PluginStore.maximumFiles {
            try Data().write(to: source.appending(path: "f\(index)"))
        }
        #expect(throws: PluginInstallError.tooManyFiles(limit: PluginStore.maximumFiles)) { try store.stage(source) }
        let big = try writeMadeUpPlugin(in: scratch, named: "big")
        try Data(count: PluginStore.maximumBytes + 1).write(to: big.appending(path: "blob"))
        #expect(throws: PluginInstallError.tooLarge(limitBytes: PluginStore.maximumBytes)) { try store.stage(big) }
    }

    @Test func gitFoldersAreSkipped() throws {
        let (store, scratch, data) = try Self.fixture()
        defer { for url in [scratch, data] { try? FileManager.default.removeItem(at: url) } }
        let source = try writeMadeUpPlugin(in: scratch, extra: [".git/config": "[core]\n", ".git/objects/x": "x"])
        let staged = try store.stage(source)
        #expect(!FileManager.default.fileExists(atPath: staged.folder.appending(path: ".git").path))
        #expect(staged.treeHash != (try TreeHash.of(source)))
    }

    @Test func aMissingOrBadManifestIsRefused() throws {
        let (store, scratch, data) = try Self.fixture()
        defer { for url in [scratch, data] { try? FileManager.default.removeItem(at: url) } }
        let empty = scratch.appending(path: "empty")
        try FileManager.default.createDirectory(at: empty, withIntermediateDirectories: true)
        #expect(throws: PluginInstallError.missingManifest) { try store.stage(empty) }
        try Data("{\"extra\": 1}".utf8).write(to: empty.appending(path: "plugin.json"))
        #expect(throws: PluginInstallError.self) { try store.stage(empty) }
        #expect(throws: PluginInstallError.self) { try store.stage(scratch.appending(path: "nowhere")) }
    }

    @Test func committedPluginsAreReadOnly() throws {
        let (store, scratch, data) = try Self.fixture()
        defer {
            try? store.remove("example-furniture")
            for url in [scratch, data] { try? FileManager.default.removeItem(at: url) }
        }
        let id = try Self.install(store, from: try writeMadeUpPlugin(in: scratch, extra: ["tests/a.csv": "x"]))
        let folder = store.folder(id)
        #expect(throws: (any Error).self) { try Data("x".utf8).write(to: folder.appending(path: "plugin.json")) }
        #expect(throws: (any Error).self) { try Data("x".utf8).write(to: folder.appending(path: "new.txt")) }
        #expect(throws: (any Error).self) { try Data("x".utf8).write(to: folder.appending(path: "tests/new.txt")) }
        try store.remove(id)
        #expect(!FileManager.default.fileExists(atPath: folder.path))
        try store.remove(id)
    }

    @Test func aChangedFileIsRefusedByVerify() throws {
        let (store, scratch, data) = try Self.fixture()
        defer {
            try? store.remove("example-furniture")
            for url in [scratch, data] { try? FileManager.default.removeItem(at: url) }
        }
        let id = try Self.install(store, from: try writeMadeUpPlugin(in: scratch))
        #expect(try store.verify(id).intact)
        #expect(try store.installed().map(\.intact) == [true])
        let file = store.folder(id).appending(path: "plugin.json")
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: file.path)
        try Data("{}".utf8).write(to: file)
        #expect(throws: PluginInstallError.changedSinceTrusted(id)) { try store.verify(id) }
        #expect(try store.installed().isEmpty || store.installed().first?.intact == false)
    }

    @Test func aFileAddedToTheCopyIsRefusedByVerify() throws {
        let (store, scratch, data) = try Self.fixture()
        defer {
            try? store.remove("example-furniture")
            for url in [scratch, data] { try? FileManager.default.removeItem(at: url) }
        }
        let id = try Self.install(store, from: try writeMadeUpPlugin(in: scratch))
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: store.folder(id).path)
        try Data().write(to: store.folder(id).appending(path: "extra"))
        #expect(throws: PluginInstallError.changedSinceTrusted(id)) { try store.verify(id) }
    }

    @Test func verifyNamesAnUnknownOrUntrustedPlugin() throws {
        let (store, scratch, data) = try Self.fixture()
        defer {
            try? store.remove("example-furniture")
            for url in [scratch, data] { try? FileManager.default.removeItem(at: url) }
        }
        #expect(throws: PluginInstallError.notInstalled("example-furniture")) { try store.verify("example-furniture") }
        let staged = try store.stage(try writeMadeUpPlugin(in: scratch))
        try store.commit(staged, id: "example-furniture")
        #expect(throws: PluginInstallError.untrusted("example-furniture")) { try store.verify("example-furniture") }
        #expect(throws: PluginInstallError.self) { try store.verify("../x") }
    }

    @Test func anExistingIdIsRefused() throws {
        let (store, scratch, data) = try Self.fixture()
        defer {
            try? store.remove("example-furniture")
            for url in [scratch, data] { try? FileManager.default.removeItem(at: url) }
        }
        let source = try writeMadeUpPlugin(in: scratch)
        try Self.install(store, from: source)
        let again = try store.stage(source)
        #expect(throws: PluginInstallError.idTaken("example-furniture")) {
            try store.commit(again, id: "example-furniture")
        }
        #expect(throws: PluginInstallError.invalidID("made-up")) { try store.commit(again, id: "made-up") }
        #expect(throws: PluginInstallError.invalidID("../x")) { try store.commit(again, id: "../x") }
        store.discard(again)
    }

    @Test func trustRoundTripsAndRefusesANewerVersion() throws {
        let (store, scratch, data) = try Self.fixture()
        defer { for url in [scratch, data] { try? FileManager.default.removeItem(at: url) } }
        #expect(try store.readTrust() == PluginTrustFile())
        let record = PluginTrustRecord(
            manifestSHA256: "a", treeSHA256: "b", acceptedTermsVersion: "2026-12-01",
            acceptedHosts: ["feeds.example.com"],
            acceptedAt: Date(timeIntervalSince1970: 1_797_315_300),
            origin: .git(url: "https://git.example.com/owner/plugin.git", commit: "abc123"),
            tightenings: TermsTightenings(keepPhotos: false, refreshDays: 3))
        try store.updateTrust { $0.plugins["example-furniture"] = record }
        #expect(try store.readTrust().plugins["example-furniture"] == record)
        let text = try String(contentsOf: store.trustFile, encoding: .utf8)
        #expect(text.contains("\"type\" : \"git\""))
        try Data("{\"schemaVersion\": 2, \"plugins\": {}}".utf8).write(to: store.trustFile)
        #expect(throws: PluginInstallError.newerTrustVersion(2)) { try store.readTrust() }
        #expect(throws: PluginInstallError.newerTrustVersion(2)) { try store.updateTrust { _ in } }
    }

    @Test func settingsValuesRoundTrip() throws {
        let (store, scratch, data) = try Self.fixture()
        defer { for url in [scratch, data] { try? FileManager.default.removeItem(at: url) } }
        try store.updateSettings { $0.values["example-furniture", default: [:]]["storeID"] = "123" }
        #expect(try store.readSettings().values == ["example-furniture": ["storeID": "123"]])
    }

    @Test func tighteningsOnlyTighten() {
        let terms = PluginTerms(
            termsVersion: "2026-12-01", mayStoreProducts: true, mayKeepPhotos: false, mayKeepModels: true,
            mayShowInApp: true, refreshDays: 30, removalDeadlineDays: 5, automatedAccess: .feed,
            attribution: "Example credit")
        // The tightening asks to keep photos; the manifest does not allow them.
        #expect(TermsTightenings(keepPhotos: true).effectiveTerms(of: terms).mayKeepPhotos == false)
        #expect(TermsTightenings(keepPhotos: false, keepModels: false).effectiveTerms(of: terms).mayKeepModels == false)
        #expect(TermsTightenings(refreshDays: 7).effectiveTerms(of: terms).refreshDays == 7)
        #expect(TermsTightenings(refreshDays: 90).effectiveTerms(of: terms).refreshDays == 30)
        #expect(TermsTightenings(removalDeadlineDays: 2).effectiveTerms(of: terms).removalDeadlineDays == 2)
        #expect(TermsTightenings(automatedAccess: .allowed).effectiveTerms(of: terms).automatedAccess == .feed)
        #expect(
            TermsTightenings(automatedAccess: CatalogTerms.AutomatedAccess.none).effectiveTerms(of: terms)
                .automatedAccess == .none)
        #expect(TermsTightenings(storeProducts: false).effectiveTerms(of: terms).mayStoreProducts == false)
        #expect(TermsTightenings(showInApp: false).effectiveTerms(of: terms).mayShowInApp == false)
        #expect(
            TermsTightenings().effectiveTerms(of: terms)
                == SuggestionSourceTerms(terms.catalogTerms, termsVersion: "2026-12-01"))
    }

    @Test func anOverrideNeverLoosens() throws {
        let (store, scratch, data) = try Self.fixture()
        defer { for url in [scratch, data] { try? FileManager.default.removeItem(at: url) } }
        // A hand-edited trust file that loosens every field.
        let loosened = """
            {"schemaVersion":1,"plugins":{"example-furniture":{"manifestSHA256":"a","treeSHA256":"b",
            "acceptedTermsVersion":"2026-12-01","acceptedHosts":[],"acceptedAt":"2026-12-15T06:15:00.000Z",
            "origin":{"type":"folder","path":"/x"},
            "tightenings":{"storeProducts":true,"keepPhotos":true,"keepModels":true,"showInApp":true,
            "refreshDays":9999,"removalDeadlineDays":9999,"automatedAccess":"allowed"}}}}
            """
        try FileManager.default.createDirectory(at: store.root, withIntermediateDirectories: true)
        try Data(loosened.utf8).write(to: store.trustFile)
        let record = try #require(try store.readTrust().plugins["example-furniture"])
        let terms = PluginManifestValidatorTests.manifest { $0.terms.mayKeepPhotos = false }.terms
        let effective = record.tightenings.effectiveTerms(of: terms)
        #expect(effective.mayKeepPhotos == false)
        #expect(effective.refreshDays == 7 && effective.removalDeadlineDays == 2)
        #expect(effective.automatedAccess == .feed)
    }

    @Test func theTermsVersionIsTheManifests() {
        let terms = PluginManifestValidatorTests.manifest { $0.terms.attribution = "Example credit" }.terms
        let tight = TermsTightenings(
            keepPhotos: false, refreshDays: 1, automatedAccess: CatalogTerms.AutomatedAccess.none)
        let effective = tight.effectiveTerms(of: terms)
        #expect(effective.termsVersion == terms.termsVersion)
        #expect(effective.attribution == "Example credit")
    }
}
