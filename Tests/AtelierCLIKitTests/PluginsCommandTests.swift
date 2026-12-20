import ArgumentParser
import AtelierCore
import AtelierStudio
import Foundation
import Synchronization
import Testing

@testable import AtelierCLIKit

/// `atelier plugins` over made-up plugins in temporary folders, a stand-in transport, in-memory secrets, a stand-in git
/// and a fixed clock: no test reaches the network, the Keychain or a real merchant.
struct PluginsCommandTests {
    static let now = Date(timeIntervalSince1970: 1_797_315_300)
    static let secret = "tok_9f8e7d6c"
    static let feedURL = "https://feeds.example.com/products.csv?token=\(secret)"
    static let csv = """
        id,title,link,image_link,price
        A1,Example Sofa 1,https://shop.example.com/p/1,https://img.example.com/1.jpg,1001.00 USD
        A2,Example Sofa 2,https://shop.example.com/p/2,https://img.example.com/2.jpg,1002.00 USD
        """

    /// What one command run printed, and how it ended.
    struct Result {
        var output: String
        var errors: String
        var exit: Int32?
        var asked: [String]
    }

    /// A world for one test: a data directory, a folder to make plugins in, and the stand-ins.
    struct World {
        var data: URL
        var scratch: URL
        var transport: StandInTransport
        var secrets = InMemoryPluginSecrets()
        var fetcher = StandInSourceFetcher()
        var host = StandInProgramHost()

        init(stubs: [String: StandInTransport.Stub] = [:]) throws {
            data = try temporaryDirectory()
            scratch = try temporaryDirectory()
            transport = StandInTransport(stubs)
        }

        func clean() {
            for url in [data, scratch] { try? FileManager.default.removeItem(at: url) }
            try? PluginStore(dataDirectory: data).remove("example-feed")
        }

        /// A made-up plugin folder, with one test case; `edit` changes its manifest.
        @discardableResult
        func plugin(named name: String = "example-feed", edit: (inout PluginManifest) -> Void = { _ in }) throws -> URL
        {
            var manifest = PluginManifest(
                id: "example-feed", name: "Example Feed", version: "1.0.0", license: "Apache-2.0 OR MIT",
                terms: PluginTerms(
                    termsVersion: "2026-12-01", mayStoreProducts: true, mayKeepPhotos: false, mayKeepModels: false,
                    mayShowInApp: true, refreshDays: 30, removalDeadlineDays: 5, automatedAccess: .feed),
                network: PluginNetwork(hosts: ["feeds.example.com", "img.example.com"], maxRecords: 100),
                settings: [
                    PluginSetting(key: "feedToken", label: "Feed token", secret: true, required: true),
                    PluginSetting(key: "storeID", label: "Store", secret: false, required: false),
                ],
                feed: PluginFeed(
                    url: "https://feeds.example.com/products.csv?token={feedToken}", format: .csv,
                    headers: ["X-Store": "{storeID}"],
                    fields: [
                        "itemID": .column("id"), "name": .column("title"), "pageURL": .column("link"),
                        "photos": .column("image_link"),
                    ]))
            edit(&manifest)
            let folder = scratch.appending(path: name, directoryHint: .isDirectory)
            try FileManager.default.createDirectory(
                at: folder.appending(path: "tests/basic"), withIntermediateDirectories: true)
            try ContractCoding.encoder.encode(manifest).write(to: folder.appending(path: "plugin.json"))
            try Data(PluginsCommandTests.csv.utf8).write(to: folder.appending(path: "tests/basic/feed.csv"))
            return folder
        }

        func run(
            _ arguments: [String], answer: Bool? = true, secretLine: String? = nil
        ) async throws -> Result {
            let captured = CapturedConsole()
            let asked = Mutex<[String]>([])
            let environment = CommandEnvironment(
                variables: ["ATELIER_DATA_DIR": data.path], knownModels: [],
                resolveModel: { _ in throw ArgumentParser.ValidationError("No model here.") })
            var exit: Int32?
            do {
                try await PluginsCommand.$transport.withValue(transport) {
                    try await PluginsCommand.$secrets.withValue(secrets) {
                        try await PluginsCommand.$sourceFetcher.withValue(fetcher) {
                            try await PluginsCommand.$programHost.withValue(host) {
                                try await PluginsCommand.$confirm.withValue({ question in
                                    asked.withLock { $0.append(question) }
                                    return answer
                                }) {
                                    try await PluginsCommand.$secretLine.withValue({ secretLine }) {
                                        try await PluginsCommand.$now.withValue(PluginsCommandTests.now) {
                                            try await PluginsCommand.$sleep.withValue({ _ in }) {
                                                try await CommandEnvironment.$current.withValue(environment) {
                                                    try await PluginsCommand.execute(
                                                        arguments, console: captured.console)
                                                }
                                            }
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            } catch let code as ExitCode {
                exit = code.rawValue
            }
            return Result(
                output: captured.outputText, errors: captured.errorText, exit: exit, asked: asked.withLock { $0 })
        }
    }

    @Test func installShowsTheTermsAndHostsAndAsks() async throws {
        let world = try World()
        defer { world.clean() }
        let folder = try world.plugin()
        let declined = try await world.run(["install", folder.path], answer: false)
        #expect(declined.exit == 1 && declined.asked == ["Install? [y/N]"])
        for text in [
            "Example Feed 1.0.0", "Apache-2.0 OR MIT", "feeds.example.com, img.example.com",
            "photos deleted once judged",
            "terms version 2026-12-01", "files hash:", "enforces these terms but does not verify them",
            "Not installed.",
        ] {
            #expect(declined.output.contains(text), "\(text) in \(declined.output)")
        }
        #expect(try PluginStore(dataDirectory: world.data).installedIDs().isEmpty)
        let accepted = try await world.run(["install", folder.path, "--yes"], answer: nil)
        #expect(accepted.exit == nil && accepted.asked.isEmpty)
        #expect(accepted.output.contains("Installed example-feed."))
        #expect(accepted.output.contains("atelier plugins set example-feed feedToken"))
        #expect(try PluginStore(dataDirectory: world.data).installedIDs() == ["example-feed"])
    }

    /// A plugin that reads only the pages the owner sends is not told to run (decision 1172).
    @Test func installOfASendOnlyPluginNamesSendToDrawingRoom() async throws {
        let world = try World()
        defer {
            world.clean()
            try? PluginStore(dataDirectory: world.data).remove("example-user-pages")
        }
        let fixture = BakeoffCommandSupport.playbookRoot.deletingLastPathComponent()
            .appending(path: "Fixtures/plugins/example-user-pages")
        let result = try await world.run(["install", fixture.path, "--yes"])
        #expect(result.exit == nil, "\(result.errors)")
        #expect(result.output.contains("send it a product page from pages.example.com with Send to Drawing Room"))
        #expect(!result.output.contains("plugins run"))
        let feed = try await world.run(["install", try world.plugin().path, "--yes"])
        #expect(feed.output.contains("Run it with `atelier plugins run example-feed`."))
    }

    @Test func installWithNoTerminalAsksNothingAndInstallsNothing() async throws {
        let world = try World()
        defer { world.clean() }
        let result = try await world.run(["install", try world.plugin().path], answer: nil)
        #expect(result.exit == 1 && result.errors.contains("--yes"))
        #expect(try PluginStore(dataDirectory: world.data).installedIDs().isEmpty)
    }

    @Test func installRefusesAnInvalidManifest() async throws {
        let world = try World()
        defer { world.clean() }
        let folder = try world.plugin { $0.network.hosts = ["127.0.0.1"] }
        let result = try await world.run(["install", folder.path, "--yes"])
        #expect(result.exit == 1)
        #expect(result.output.contains("/network/hosts/0") && result.errors.contains("nothing is installed"))
        #expect(try PluginStore(dataDirectory: world.data).installedIDs().isEmpty)
    }

    @Test func installRefusesASourceThatIsNotAFolderOrAnHttpsAddress() async throws {
        let world = try World()
        defer { world.clean() }
        for source in ["http://git.example.com/x.git", "git@git.example.com:o/p.git", "--upload-pack=x"] {
            let result = try await world.run(["install", "--yes", "--", source])
            #expect(result.exit == 2, "\(source)")
        }
        #expect(world.fetcher.requests.isEmpty)
    }

    @Test func installFetchesAnHttpsAddressThroughTheStandInGit() async throws {
        let world = try World()
        defer { world.clean() }
        let remote = "https://git.example.com/owner/plugin.git"
        let made = try world.plugin()
        let fetcher = StandInSourceFetcher([remote: (made, "0123456789abcdef0123456789abcdef01234567")])
        var bound = world
        bound.fetcher = fetcher
        let result = try await bound.run(["install", remote, "--yes"])
        #expect(result.exit == nil && result.output.contains("0123456789ab"), "\(result.output) \(result.errors)")
        #expect(fetcher.requests.count == 1)
    }

    @Test func updateShowsWhatChangedAndAsks() async throws {
        let world = try World()
        defer { world.clean() }
        let folder = try world.plugin()
        _ = try await world.run(["install", folder.path, "--yes"])
        try world.secrets.save(Self.secret, plugin: "example-feed", key: "feedToken")
        let unchanged = try await world.run(["update", "example-feed"])
        #expect(unchanged.exit == nil && unchanged.asked.isEmpty)
        #expect(unchanged.output.contains("Nothing changed; example-feed is as you accepted it."))
        try world.plugin {
            $0.version = "1.1.0"
            $0.terms.termsVersion = "2026-12-15"
            $0.settings = [PluginSetting(key: "feedToken", label: "Feed token", secret: true, required: true)]
            $0.feed?.headers = [:]
        }
        let declined = try await world.run(["update", "example-feed"], answer: false)
        #expect(declined.exit == 1 && declined.asked == ["Update? [y/N]"])
        for text in [
            "Example Feed 1.0.0 -> 1.1.0", "manifest fields changed:", "/terms/termsVersion", "/version",
            "setting removed: storeID", "terms were:", "terms version 2026-12-01", "terms version 2026-12-15",
            "files hash:", "Asking because the terms version changed, its files changed.", "Not updated.",
        ] {
            #expect(declined.output.contains(text), "\(text) in \(declined.output)")
        }
        #expect(try PluginStore(dataDirectory: world.data).verify("example-feed").manifest.version == "1.0.0")
        let noTerminal = try await world.run(["update", "example-feed"], answer: nil)
        #expect(noTerminal.exit == 1 && noTerminal.errors.contains("--yes"))
        let accepted = try await world.run(["update", "example-feed", "--yes"], answer: nil)
        #expect(accepted.exit == nil && accepted.asked.isEmpty, "\(accepted.errors)")
        #expect(accepted.output.contains("Updated example-feed to 1.1.0."))
        #expect(accepted.output.contains("Settings the new version dropped: storeID."))
        #expect(try PluginStore(dataDirectory: world.data).verify("example-feed").manifest.version == "1.1.0")
        #expect(world.secrets.hasSecret(plugin: "example-feed", key: "feedToken"))
    }

    @Test func tightenNoStoreDeletesWhatWasStored() async throws {
        let world = try World(stubs: [
            Self.feedURL: .body(Data(Self.csv.utf8))
        ])
        defer { world.clean() }
        _ = try await world.run(["install", try world.plugin().path, "--yes"])
        try world.secrets.save(Self.secret, plugin: "example-feed", key: "feedToken")
        #expect(try await world.run(["run", "example-feed"]).exit == nil)
        let store = SuggestionStore(dataDirectory: world.data)
        _ = try CatalogIndexer.index(
            "example-feed", store: store, registry: SourceRegistry.loadInstalled(store: store), now: Self.now)
        #expect(try store.products().count == 2)
        let result = try await world.run(["tighten", "example-feed", "--no-store"])
        #expect(
            result.exit == nil && result.output.contains("Products are no longer kept: 2 products"), "\(result.output)")
        #expect(try store.products().isEmpty)
    }

    @Test func updateWithYesRefusesANewHostUnlessAcceptedByName() async throws {
        let world = try World()
        defer { world.clean() }
        _ = try await world.run(["install", try world.plugin().path, "--yes"])
        try world.plugin { $0.network.hosts.append("cdn.example.com") }
        let refused = try await world.run(["update", "example-feed", "--yes"], answer: nil)
        #expect(refused.exit == 1 && refused.errors.contains("--accept-new-reach"), "\(refused.errors)")
        #expect(try PluginStore(dataDirectory: world.data).verify("example-feed").manifest.network.hosts.count == 2)
        let asked = try await world.run(["update", "example-feed"], answer: true)
        #expect(asked.exit == nil && asked.asked == ["Update? [y/N]"], "\(asked.errors)")
        try world.plugin { $0.network.hosts.append(contentsOf: ["cdn.example.com", "media.example.com"]) }
        let named = try await world.run(
            ["update", "example-feed", "--yes", "--accept-new-reach"], answer: nil)
        #expect(named.exit == nil && named.output.contains("Updated example-feed"), "\(named.errors)")
    }

    @Test func refreshRunsWhatIsDueAndIndexesIt() async throws {
        let world = try World(stubs: [Self.feedURL: .body(Data(Self.csv.utf8))])
        defer { world.clean() }
        #expect(try await world.run(["refresh"]).output.contains("No plugins are installed."))
        _ = try await world.run(["install", try world.plugin().path, "--yes"])
        let blocked = try await world.run(["refresh"])
        #expect(blocked.exit == nil && blocked.output.contains("example-feed: cannot run: set feedToken first"))
        try world.secrets.save(Self.secret, plugin: "example-feed", key: "feedToken")
        let first = try await world.run(["refresh"])
        #expect(first.exit == nil, "\(first.errors)")
        for text in ["example-feed: due, it was never run.", "2 products", "complete; 2 indexed"] {
            #expect(first.output.contains(text), "\(text) in \(first.output)")
        }
        #expect(try SuggestionStore(dataDirectory: world.data).products().count == 2)
        let second = try await world.run(["refresh"])
        #expect(second.output.contains("example-feed: not due, fresh until") && second.output.contains("Nothing"))
        let forced = try await world.run(["refresh", "--all"])
        #expect(forced.output.contains("example-feed: due, every plugin was asked for."))
    }

    @Test func anUnchangedUpdateAsksBeforeItDeletesWhatAnOldTighteningLeft() async throws {
        let world = try World(stubs: [Self.feedURL: .body(Data(Self.csv.utf8))])
        defer { world.clean() }
        _ = try await world.run(["install", try world.plugin().path, "--yes"])
        try world.secrets.save(Self.secret, plugin: "example-feed", key: "feedToken")
        _ = try await world.run(["refresh"])
        let store = SuggestionStore(dataDirectory: world.data)
        #expect(try store.products().count == 2)
        // A `--no-store` made before decision 992, which kept what was stored.
        try PluginStore(dataDirectory: world.data).updateTrust {
            $0.plugins["example-feed"]?.tightenings = TermsTightenings(storeProducts: false)
        }
        let declined = try await world.run(["update", "example-feed"], answer: false)
        #expect(declined.exit == 1 && declined.asked == ["Apply the terms and delete it? [y/N]"])
        #expect(declined.output.contains("accepting deletes its 2 stored listings"), "\(declined.output)")
        #expect(declined.output.contains("Nothing was deleted."))
        #expect(try store.products().count == 2)
        let accepted = try await world.run(["update", "example-feed"], answer: true)
        #expect(accepted.exit == nil && accepted.output.contains("Nothing changed"), "\(accepted.errors)")
        #expect(try store.products().isEmpty)
    }

    @Test func updateWithYesRefusesAChangedProgram() async throws {
        var world = try World()
        defer { world.clean() }
        world.host = StandInProgramHost(script: Self.programScript)
        let folder = try Self.programPlugin(world)
        _ = try await world.run(["install", folder.path, "--yes"])
        var manifest = try PluginManifest.read(Data(contentsOf: folder.appending(path: "plugin.json")))
        manifest.program?.executable = "bin/other"
        try FileManager.default.copyItem(
            at: folder.appending(path: "bin/plugin"), to: folder.appending(path: "bin/other"))
        try ContractCoding.encoder.encode(manifest).write(to: folder.appending(path: "plugin.json"))
        let refused = try await world.run(["update", "example-feed", "--yes"], answer: nil)
        #expect(refused.exit == 1 && refused.errors.contains("changes the program"), "\(refused.output)")
    }

    @Test func updateRefusesWhatItCannotRead() async throws {
        let world = try World()
        defer { world.clean() }
        #expect(try await world.run(["update", "example-feed", "--yes"]).exit == 1)
        _ = try await world.run(["install", try world.plugin().path, "--yes"])
        let badSource = try await world.run(["update", "example-feed", "--from", "http://git.example.com/x.git"])
        #expect(badSource.exit == 2)
        let other = try world.plugin(named: "other") { $0.id = "example-other" }
        let wrongID = try await world.run(["update", "example-feed", "--from", other.path, "--yes"])
        #expect(wrongID.exit == 1 && wrongID.errors.contains("holds the plugin example-other"))
    }

    @Test func listShowsTermsAndWhatIsMissing() async throws {
        let world = try World()
        defer { world.clean() }
        #expect(try await world.run(["list"]).output.contains("No plugins are installed."))
        _ = try await world.run(["install", try world.plugin().path, "--yes"])
        let result = try await world.run(["list"])
        #expect(result.exit == nil)
        for text in [
            "example-feed  Example Feed 1.0.0", "hosts: feeds.example.com", "products kept", "not run yet",
            "missing settings: feedToken", "atelier plugins set example-feed",
        ] {
            #expect(result.output.contains(text), "\(text) in \(result.output)")
        }
    }

    @Test func listJsonIsStable() async throws {
        let world = try World()
        defer { world.clean() }
        _ = try await world.run(["install", try world.plugin().path, "--yes"])
        let first = try await world.run(["list", "--json"])
        let second = try await world.run(["list", "--json"])
        #expect(first.output == second.output)
        let object = try #require(
            (try JSONSerialization.jsonObject(with: Data(first.output.utf8)) as? [[String: Any]])?.first)
        #expect(object["id"] as? String == "example-feed" && object["missingSettings"] as? [String] == ["feedToken"])
        #expect(first.output.range(of: "\"hosts\"")!.lowerBound < first.output.range(of: "\"id\"")!.lowerBound)
    }

    @Test func checkRunsTheOfflineCasesAndMakesNoRequest() async throws {
        let world = try World()
        defer { world.clean() }
        let folder = try world.plugin()
        let plain = try await world.run(["check", folder.path])
        #expect(plain.exit == nil && plain.output.contains("Manifest: clean."))
        #expect(plain.output.contains("Case basic: 2 rows, 2 products, 0 rows skipped."))
        #expect(plain.output.contains("no expected.jsonl"))
        let wrote = try await world.run(["check", folder.path, "--write-expected"])
        #expect(wrote.output.contains("Wrote basic/expected.jsonl: 2 products"))
        #expect((try await world.run(["check", folder.path])).output.contains("expected.jsonl: matches."))
        // Change the expected file: the check exits 1 and names the line.
        let expected = folder.appending(path: "tests/basic/expected.jsonl")
        let text = try String(contentsOf: expected, encoding: .utf8).replacingOccurrences(
            of: "Sofa 2", with: "Sofa Two")
        try Data(text.utf8).write(to: expected)
        let differs = try await world.run(["check", folder.path])
        #expect(differs.exit == 1 && differs.output.contains("line 2"), "\(differs.output)")
        #expect(world.transport.requests.isEmpty)
    }

    @Test func checkNeedsNoInstall() async throws {
        let world = try World()
        defer { world.clean() }
        let result = try await world.run(["check", try world.plugin().path, "--json"])
        #expect(result.exit == nil && result.output.contains("\"clean\" : true"))
        let missing = try await world.run(["check", "example-nothing"])
        #expect(missing.exit == 2)
        #expect(try PluginStore(dataDirectory: world.data).installedIDs().isEmpty)
        let bad = try await world.run(["check", try world.plugin(named: "bad") { $0.tier = 2 }.path])
        #expect(bad.exit == 1 && bad.output.contains("is required for a tier 2 plugin"))
    }

    @Test func checkAnInstalledPluginById() async throws {
        let world = try World()
        defer { world.clean() }
        _ = try await world.run(["install", try world.plugin().path, "--yes"])
        let result = try await world.run(["check", "example-feed"])
        #expect(result.exit == nil && result.output.contains("Case basic"))
    }

    @Test func runWritesTheSnapshotAndPrintsTheNextStep() async throws {
        let world = try World(stubs: [Self.feedURL: .body(Data(Self.csv.utf8))])
        defer { world.clean() }
        _ = try await world.run(["install", try world.plugin().path, "--yes"])
        try world.secrets.save(Self.secret, plugin: "example-feed", key: "feedToken")
        let result = try await world.run(["run", "example-feed"])
        #expect(result.exit == nil, "\(result.errors)")
        #expect(result.output.contains("2 products (2 added, 0 removed), complete; 1 request,"))
        #expect(result.output.contains("atelier suggestions index example-feed"))
        #expect(!result.output.contains(Self.secret) && !result.errors.contains(Self.secret))
        let store = SuggestionStore(dataDirectory: world.data)
        #expect(SourceRegistry.load(store: store).source(id: "example-feed") != nil)
        let list = try await world.run(["list"])
        #expect(list.output.contains("2 products, complete") && !list.output.contains("missing settings"))
    }

    @Test func runWithoutARequiredSettingNamesTheCommandThatSetsIt() async throws {
        let world = try World(stubs: [Self.feedURL: .body(Data(Self.csv.utf8))])
        defer { world.clean() }
        _ = try await world.run(["install", try world.plugin().path, "--yes"])
        let result = try await world.run(["run", "example-feed"])
        #expect(result.exit == 1)
        #expect(result.errors.contains("atelier plugins set example-feed feedToken"))
        #expect(world.transport.requests.isEmpty)
        let unknown = try await world.run(["run", "example-nothing"])
        #expect(unknown.exit == 1 && unknown.errors.contains("No plugin example-nothing is installed."))
        let limit = try await world.run(["run", "example-feed", "--limit", "0"])
        #expect(limit.exit == 2)
    }

    @Test func setReadsASecretFromStandardInputNotAnArgument() async throws {
        let world = try World()
        defer { world.clean() }
        _ = try await world.run(["install", try world.plugin().path, "--yes"])
        let saved = try await world.run(["set", "example-feed", "feedToken"], secretLine: Self.secret)
        #expect(saved.exit == nil && saved.output.contains("Saved the secret feedToken"))
        #expect(!saved.output.contains(Self.secret) && !saved.errors.contains(Self.secret))
        #expect(world.secrets.hasSecret(plugin: "example-feed", key: "feedToken"))
        // A secret is never an argument.
        let argument = try await world.run(["set", "example-feed", "feedToken", "--value", Self.secret])
        #expect(argument.exit == 1 && !argument.errors.contains(Self.secret) && !argument.output.contains(Self.secret))
        // A short one is refused, and an undeclared key too.
        let short = try await world.run(["set", "example-feed", "feedToken"], secretLine: "abc12")
        #expect(short.exit == 1 && !short.errors.contains("abc12"))
        let undeclared = try await world.run(["set", "example-feed", "nothing", "--value", "x"])
        #expect(undeclared.exit == 1 && undeclared.errors.contains("feedToken"))
        let none = try await world.run(["set", "example-feed", "feedToken"], secretLine: nil)
        #expect(none.exit == 1)
        // A plain setting takes its value as an argument.
        let plain = try await world.run(["set", "example-feed", "storeID", "--value", "123"])
        #expect(plain.exit == nil)
        #expect(try PluginStore(dataDirectory: world.data).readSettings().values["example-feed"] == ["storeID": "123"])
        let missing = try await world.run(["set", "example-feed", "storeID"])
        #expect(missing.exit == 1)
    }

    @Test func tightenRefusesALoosening() async throws {
        let world = try World()
        defer { world.clean() }
        _ = try await world.run(["install", try world.plugin().path, "--yes"])
        let loosen = try await world.run(["tighten", "example-feed", "--refresh-days", "90"])
        #expect(loosen.exit == 1 && loosen.errors.contains("tightening only"))
        let removal = try await world.run(["tighten", "example-feed", "--removal-days", "6"])
        #expect(removal.exit == 1)
        let tight = try await world.run([
            "tighten", "example-feed", "--refresh-days", "7", "--no-photos", "--access", "none",
        ])
        #expect(tight.exit == nil && tight.output.contains("refreshed within 7 days"))
        #expect(tight.output.contains("automated access not allowed"))
        // A later, larger number does not undo it, and --clear does.
        let again = try await world.run(["tighten", "example-feed", "--refresh-days", "20"])
        #expect(again.output.contains("refreshed within 7 days"))
        let cleared = try await world.run(["tighten", "example-feed", "--clear"])
        #expect(cleared.output.contains("refreshed within 30 days") && !cleared.output.contains("automated access"))
        let zero = try await world.run(["tighten", "example-feed", "--refresh-days", "0"])
        #expect(zero.exit == 2)
    }

    @Test func tightenThenRunUsesTheTighterTerms() async throws {
        let world = try World(stubs: [Self.feedURL: .body(Data(Self.csv.utf8))])
        defer { world.clean() }
        _ = try await world.run(["install", try world.plugin().path, "--yes"])
        try world.secrets.save(Self.secret, plugin: "example-feed", key: "feedToken")
        _ = try await world.run(["tighten", "example-feed", "--refresh-days", "3", "--no-show"])
        let ran = try await world.run(["run", "example-feed"])
        #expect(ran.exit == nil, "\(ran.errors)")
        let store = SuggestionStore(dataDirectory: world.data)
        let file = try #require(SourceRegistry.newestCatalogFile(in: store.sourceFolder("example-feed")))
        let header = try #require(CatalogReader.read(try Data(contentsOf: file), expectedSource: "example-feed").header)
        #expect(header.terms.refreshDays == 3 && header.terms.mayShowInApp == false)
        // A tightening that forbids automated access stops the next run before any request.
        _ = try await world.run(["tighten", "example-feed", "--access", "none"])
        let before = world.transport.requests.count
        let refused = try await world.run(["run", "example-feed"])
        #expect(refused.exit == 1 && world.transport.requests.count == before)
    }

    @Test func removeAsksThenDeletes() async throws {
        let world = try World(stubs: [Self.feedURL: .body(Data(Self.csv.utf8))])
        defer { world.clean() }
        _ = try await world.run(["install", try world.plugin().path, "--yes"])
        try world.secrets.save(Self.secret, plugin: "example-feed", key: "feedToken")
        _ = try await world.run(["run", "example-feed"])
        let declined = try await world.run(["remove", "example-feed"], answer: false)
        #expect(declined.exit == 1 && declined.asked.count == 1 && declined.output.contains("Not removed."))
        #expect(try PluginStore(dataDirectory: world.data).installedIDs() == ["example-feed"])
        let removed = try await world.run(["remove", "example-feed"], answer: true)
        #expect(removed.exit == nil && removed.output.contains("Removed example-feed"))
        #expect(try PluginStore(dataDirectory: world.data).installedIDs().isEmpty)
        #expect(world.secrets.accounts.isEmpty)
        let store = SuggestionStore(dataDirectory: world.data)
        #expect(SourceRegistry.newestCatalogFile(in: store.sourceFolder("example-feed")) == nil)
        let again = try await world.run(["remove", "example-feed", "--yes"])
        #expect(again.exit == 1 && again.errors.contains("No plugin example-feed is installed."))
    }

    @Test func setAndTightenRefuseAChangedCopy() async throws {
        let world = try World()
        defer { world.clean() }
        _ = try await world.run(["install", try world.plugin().path, "--yes"])
        let readme = PluginStore(dataDirectory: world.data).folder("example-feed").appending(
            path: "tests/basic/feed.csv")
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: readme.path)
        try Data("changed".utf8).write(to: readme)
        let set = try await world.run(["set", "example-feed", "storeID", "--value", "1"])
        #expect(set.exit == 1 && set.errors.contains("changed since you accepted it"))
        let tighten = try await world.run(["tighten", "example-feed", "--no-photos"])
        #expect(tighten.exit == 1 && tighten.errors.contains("changed since you accepted it"))
        #expect(try PluginStore(dataDirectory: world.data).readSettings().values.isEmpty)
    }

    @Test func aCommandWithNothingBoundFailsClearlyAndReachesNothing() async throws {
        // No stand-in is bound here, and the defaults are unbound: the run stops before any network or Keychain.
        let data = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: data) }
        let captured = CapturedConsole()
        let environment = CommandEnvironment(
            variables: ["ATELIER_DATA_DIR": data.path], knownModels: [],
            resolveModel: { _ in throw ArgumentParser.ValidationError("No model here.") })
        #expect(
            PluginsCommand.transport == nil && PluginsCommand.secrets == nil && PluginsCommand.sourceFetcher == nil
                && PluginsCommand.programHost == nil)
        var exit: Int32?
        do {
            try await CommandEnvironment.$current.withValue(environment) {
                try await PluginsCommand.execute(["run", "example-feed"], console: captured.console)
            }
        } catch let code as ExitCode { exit = code.rawValue }
        #expect(exit == 1 && captured.errorText.contains("No network transport"))
    }

    // MARK: Program plugins (tier 2)

    /// The made-up program's side of the conversation: hello, a check reply, or two products and done.
    static let programScript: StandInProgramHost.Script = { index, line in
        let hello =
            #"{"type":"hello","protocol":1,"formatVersion":1,"id":"example-feed","version":"1.0.0","capabilities":["read","check"]}"#
        switch index {
        case 0: return [.line(hello)]
        case 1:
            if line.contains("\"type\":\"check\"") { return [.line(#"{"type":"check","ok":true}"#)] }
            return (1...2).map {
                .line(
                    #"{"type":"product","itemID":"P\#($0)","name":"Example Chair \#($0)","pageURL":"https://shop.example.com/p/\#($0)"}"#
                )
            } + [.line(#"{"type":"done","count":2,"complete":true,"fetches":0}"#)]
        default: return []
        }
    }

    /// A program plugin folder: a script, and one test case whose recorded exchange is empty (the stand-in host is the
    /// program here) and whose expected products are the two the script makes.
    static func programPlugin(_ world: World, tests: Bool = true) throws -> URL {
        let folder = try world.plugin(named: "program") {
            $0.tier = 2
            $0.feed = nil
            $0.program = PluginProgram(
                executable: "bin/plugin", interpreter: "/bin/sh", feeds: ["https://\($0.network.hosts[0])/feed"])
        }
        try FileManager.default.removeItem(at: folder.appending(path: "tests"))
        try FileManager.default.createDirectory(at: folder.appending(path: "bin"), withIntermediateDirectories: true)
        try Data("#!/bin/sh\n".utf8).write(to: folder.appending(path: "bin/plugin"))
        if tests {
            try FileManager.default.createDirectory(
                at: folder.appending(path: "tests/basic"), withIntermediateDirectories: true)
            try Data().write(to: folder.appending(path: "tests/basic/responses.jsonl"))
        }
        return folder
    }

    @Test func installingAProgramShowsItsSandboxAndAsksForTrust() async throws {
        var world = try World()
        defer { world.clean() }
        world.host = StandInProgramHost(script: Self.programScript)
        let folder = try Self.programPlugin(world)
        let declined = try await world.run(["install", folder.path], answer: false)
        #expect(
            declined.exit == 1 && declined.asked == ["Trust this program to run on this Mac, in the sandbox? [y/N]"])
        for text in ["a script, run by /bin/sh (bin/plugin)", "no network", "of CPU", "tier 2"] {
            #expect(declined.output.contains(text), "\(text): \(declined.output)")
        }
        #expect(world.host.quarantineCleared.isEmpty)
        let accepted = try await world.run(["install", folder.path])
        #expect(accepted.exit == nil && accepted.output.contains("Installed example-feed."))
        #expect(world.host.quarantineCleared.count == 1)
    }

    @Test func aProgramIsNotInstalledWithoutTheSandbox() async throws {
        var world = try World()
        defer { world.clean() }
        world.host = StandInProgramHost(probe: .unavailable("the sandbox is not here"), script: Self.programScript)
        let result = try await world.run(["install", try Self.programPlugin(world).path, "--yes"])
        #expect(result.exit == 1 && result.errors.contains("sandbox") && result.errors.contains("not installed"))
        #expect(try PluginStore(dataDirectory: world.data).installedIDs().isEmpty)
        #expect(world.host.launches.isEmpty && world.host.quarantineCleared.isEmpty)
    }

    @Test func checkingAProgramFolderAsksBeforeItRunsAnything() async throws {
        var world = try World()
        defer { world.clean() }
        world.host = StandInProgramHost(script: Self.programScript)
        let folder = try Self.programPlugin(world)
        let declined = try await world.run(["check", folder.path], answer: false)
        #expect(declined.exit == 1 && declined.asked == ["Run it? [y/N]"] && declined.output.contains("Not run."))
        #expect(world.host.launches.isEmpty && world.host.signatureChecks.isEmpty)
        let noTerminal = try await world.run(["check", folder.path], answer: nil)
        #expect(noTerminal.exit == 1 && noTerminal.errors.contains("--trust") && world.host.launches.isEmpty)
        let trusted = try await world.run(["check", folder.path, "--trust"])
        #expect(
            trusted.exit == nil && trusted.asked.isEmpty && trusted.output.contains("Case basic"), "\(trusted.output)")
        #expect(trusted.output.contains("Case (check)") && !trusted.output.contains("columns read"))
        #expect(world.host.launches.count == 2)
    }

    @Test func checkingAnInstalledProgramNeedsNoQuestionButItsCopyMustBeIntact() async throws {
        var world = try World()
        defer { world.clean() }
        world.host = StandInProgramHost(script: Self.programScript)
        _ = try await world.run(["install", try Self.programPlugin(world).path, "--yes"])
        let checked = try await world.run(["check", "example-feed"])
        #expect(checked.exit == nil && checked.asked.isEmpty, "\(checked.output) \(checked.errors)")
        let written = try await world.run(["check", "example-feed", "--write-expected"])
        #expect(written.exit == 2)
        let file = PluginStore(dataDirectory: world.data).folder("example-feed").appending(path: "bin/plugin")
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: file.path)
        try Data("#!/bin/sh\necho owned\n".utf8).write(to: file)
        let launches = world.host.launches.count
        let changed = try await world.run(["check", "example-feed"])
        #expect(changed.exit == 1 && changed.errors.contains("changed since you accepted it"))
        #expect(world.host.launches.count == launches)
    }

    @Test func removingAProgramDeletesItsReadOnlyCopyAndEverythingItOwns() async throws {
        var world = try World()
        defer { world.clean() }
        world.host = StandInProgramHost(script: Self.programScript)
        _ = try await world.run(["install", try Self.programPlugin(world).path, "--yes"])
        try world.secrets.save(Self.secret, plugin: "example-feed", key: "feedToken")
        _ = try await world.run(["run", "example-feed"])
        let removed = try await world.run(["remove", "example-feed", "--yes"])
        #expect(removed.exit == nil, "\(removed.errors)")
        #expect(try PluginStore(dataDirectory: world.data).installedIDs().isEmpty)
        #expect(!world.secrets.hasSecret(plugin: "example-feed", key: "feedToken"))
        #expect(
            !FileManager.default.fileExists(
                atPath: SuggestionStore(dataDirectory: world.data).sourceFolder("example-feed").path))
    }

    @Test func runningAProgramWritesTheSnapshotLikeAFeedsAndWithoutAHostItRefuses() async throws {
        var world = try World()
        defer { world.clean() }
        world.host = StandInProgramHost(script: Self.programScript)
        _ = try await world.run(["install", try Self.programPlugin(world).path, "--yes"])
        try world.secrets.save(Self.secret, plugin: "example-feed", key: "feedToken")
        let run = try await world.run(["run", "example-feed"])
        #expect(
            run.exit == nil && run.output.contains("2 products") && run.output.contains("complete"),
            "\(run.output) \(run.errors)")
        let registry = SourceRegistry.load(store: SuggestionStore(dataDirectory: world.data))
        #expect(registry.source(id: "example-feed") != nil)
        world.host = StandInProgramHost(probe: .unavailable("gone"), script: Self.programScript)
        let refused = try await world.run(["run", "example-feed"])
        #expect(refused.exit == 1 && refused.errors.contains("sandbox"))
    }
}
