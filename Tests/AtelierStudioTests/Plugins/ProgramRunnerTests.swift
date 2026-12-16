import AtelierCore
import Foundation
import Synchronization
import Testing

@testable import AtelierStudio

/// A program plugin installed through the installer over a stand-in host, and a runner over the same host.
struct ProgramRig {
    var data: URL
    var scratch: URL
    var store: SuggestionStore
    var plugins: PluginStore
    var host: StandInProgramHost
    var transport: StandInTransport
    var secrets = InMemoryPluginSecrets()
    var clock = StepClock()
    var manifest: PluginManifest

    /// `files` are written into the plugin's folder beside its script.
    init(
        host: StandInProgramHost, manifest: PluginManifest = ProgramFixture.manifest(),
        script: Data = Data("#!/bin/sh\nexit 0\n".utf8), transport: StandInTransport = StandInTransport()
    ) async throws {
        data = try pluginTestFolder("program-data")
        scratch = try pluginTestFolder("program-source")
        store = SuggestionStore(dataDirectory: data)
        plugins = PluginStore(dataDirectory: data)
        self.host = host
        self.transport = transport
        self.manifest = manifest
        try secrets.save(ProgramFixture.secret, plugin: manifest.id, key: "apiKey")
        let folder = try writeMadeUpPlugin(in: scratch, named: manifest.id, manifest: manifest)
        try FileManager.default.createDirectory(
            at: folder.appending(path: "bin"), withIntermediateDirectories: true)
        try script.write(to: folder.appending(path: manifest.program?.executable ?? "bin/plugin"))
        let installer = PluginInstaller(
            store: plugins, fetcher: StandInSourceFetcher(), now: { Self.now }, programs: host)
        let plan = try await installer.prepare(.folder(folder))
        _ = try installer.accept(plan)
    }

    static let now = Date(timeIntervalSince1970: 1_797_315_300)

    func runner(host override: StandInProgramHost? = nil, withHost: Bool = true) -> PluginRunner {
        let clock = clock
        return PluginRunner(
            store: store, plugins: plugins, transport: transport, secrets: secrets, now: { clock.now },
            sleep: { _ in }, programs: withHost ? (override ?? host) : nil, elapsed: { 0 })
    }

    func clean() {
        try? plugins.remove(manifest.id)
        for url in [data, scratch] { try? FileManager.default.removeItem(at: url) }
    }
}

@Suite("ProgramRunner")
struct ProgramRunnerTests {
    typealias Fixture = ProgramFixture

    func goodScript(products: [String] = ["EX-1", "EX-2"]) -> StandInProgramHost.Script {
        { index, _ in
            switch index {
            case 0: [.line(Fixture.hello)]
            case 1: products.map { .line(Fixture.product($0)) } + [.line(Fixture.done(count: products.count))]
            default: []
            }
        }
    }

    @Test func aRunWritesAFullSnapshotLikeAFeedsAndRemovesItsScratch() async throws {
        let host = StandInProgramHost(script: goodScript())
        let rig = try await ProgramRig(host: host)
        defer { rig.clean() }
        let summary = try await rig.runner().run("example-program")
        #expect(summary.products == 2 && summary.complete && summary.added == 2)
        let read = CatalogReader.read(try Data(contentsOf: summary.file), expectedSource: "example-program")
        #expect(read.header?.complete == true && read.header?.terms == rig.manifest.terms.catalogTerms)
        #expect(read.products.map(\.itemID) == ["EX-1", "EX-2"])
        let launch = try #require(host.launches.first)
        #expect(launch.executable == "/bin/sh" && launch.arguments.count == 1)
        #expect(launch.arguments[0].hasSuffix("/example-program/bin/plugin"))
        #expect(launch.profile.contains("(deny network*)") && launch.environment["HOME"] == nil)
        #expect(launch.limits == ProgramLimits())
        #expect(!FileManager.default.fileExists(atPath: launch.scratchFolder))
        #expect(
            !FileManager.default.fileExists(
                atPath: URL(fileURLWithPath: launch.scratchFolder).deletingLastPathComponent().path))
        #expect(host.signatureChecks.isEmpty)
        let registry = SourceRegistry.load(store: rig.store)
        #expect(
            try #require(registry.source(id: "example-program")).read(try Data(contentsOf: summary.file)).records.count
                == 2)
    }

    @Test func aRunWithNoHostOrNoSandboxIsRefusedAndNothingStarts() async throws {
        let host = StandInProgramHost(script: goodScript())
        let rig = try await ProgramRig(host: host)
        defer { rig.clean() }
        do {
            _ = try await rig.runner(withHost: false).run("example-program")
            Issue.record("ran with no host")
        } catch {
            #expect(error == .sandboxUnavailable("no program host is bound"))
        }
        let blind = StandInProgramHost(probe: .unavailable("the sandbox is gone"), script: goodScript())
        do {
            _ = try await rig.runner(host: blind).run("example-program")
            Issue.record("ran without the sandbox")
        } catch {
            #expect(error == .sandboxUnavailable("the sandbox is gone") && blind.launches.isEmpty)
        }
        #expect(host.launches.isEmpty)
    }

    @Test func aTamperedCopyDoesNotRun() async throws {
        let host = StandInProgramHost(script: goodScript())
        let rig = try await ProgramRig(host: host)
        defer { rig.clean() }
        let file = rig.plugins.folder("example-program").appending(path: "bin/plugin")
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: file.path)
        try Data("#!/bin/sh\necho owned\n".utf8).write(to: file)
        do {
            _ = try await rig.runner().run("example-program")
            Issue.record("ran a changed copy")
        } catch {
            #expect(error == .changedSinceTrusted("example-program") && host.launches.isEmpty)
        }
    }

    @Test func aCompiledProgramMustBeSigned() async throws {
        let compiled = try Data(contentsOf: URL(fileURLWithPath: "/usr/bin/true"))
        var manifest = ProgramFixture.manifest()
        manifest.program?.interpreter = nil
        let unsigned = StandInProgramHost(signature: .unsigned, script: goodScript())
        let rig = try await ProgramRig(host: unsigned, manifest: manifest, script: compiled)
        defer { rig.clean() }
        do {
            _ = try await rig.runner().run("example-program")
            Issue.record("ran an unsigned program")
        } catch {
            if case .programRefused(let why) = error {
                #expect(why.contains("not signed"))
            } else {
                Issue.record("\(error)")
            }
        }
        #expect(unsigned.launches.isEmpty && unsigned.signatureChecks.count == 1)
        let signed = StandInProgramHost(signature: .valid, script: goodScript())
        let summary = try await rig.runner(host: signed).run("example-program")
        #expect(summary.complete)
        #expect(
            signed.launches.first?.arguments == [] && signed.launches.first?.executable.hasSuffix("/bin/plugin") == true
        )
    }

    @Test func aRunThatFailsPartWayWritesWhatItReadIncompleteAndDropsNothing() async throws {
        let first = StandInProgramHost(script: goodScript(products: ["EX-1", "EX-2", "EX-3"]))
        let rig = try await ProgramRig(host: first)
        defer { rig.clean() }
        _ = try await rig.runner().run("example-program")
        rig.clock.advance(60)
        let broken = StandInProgramHost { index, _ in
            switch index {
            case 0: [.line(Fixture.hello)]
            case 1: [.line(Fixture.product("EX-1", name: "Renamed")), .line("not json")]
            default: []
            }
        }
        let summary = try await rig.runner(host: broken).run("example-program")
        #expect(!summary.complete && summary.products == 3 && summary.removed == 0)
        #expect(summary.problems.contains { $0.contains("ended early") })
        let read = CatalogReader.read(try Data(contentsOf: summary.file), expectedSource: "example-program")
        #expect(read.header?.complete == false && read.products.first { $0.itemID == "EX-1" }?.name == "Renamed")
    }

    @Test func aRunThatReadNothingAndFailedThrowsItsReason() async throws {
        let host = StandInProgramHost { index, _ in index == 0 ? [.line("garbage")] : [] }
        let rig = try await ProgramRig(host: host)
        defer { rig.clean() }
        do {
            _ = try await rig.runner().run("example-program")
            Issue.record("wrote nothing and did not fail")
        } catch {
            if case .programFailed(let why) = error {
                #expect(why.contains("broke the protocol"))
            } else {
                Issue.record("\(error)")
            }
        }
        let empty = StandInProgramHost(script: goodScript(products: []))
        do {
            _ = try await rig.runner(host: empty).run("example-program")
            Issue.record("wrote an empty snapshot")
        } catch {
            if case .nothingReadable = error {} else { Issue.record("\(error)") }
        }
        #expect(try SourceRegistry.newestCatalogFile(in: rig.store.sourceFolder("example-program")) == nil)
    }

    @Test func aLimitMakesTheSnapshotIncompleteAndTheFetchesAreCounted() async throws {
        let fetch = #"{"type":"fetch","id":"f","method":"GET","url":"https://api.example.com/v1/items"}"#
        let host = StandInProgramHost { index, _ in
            switch index {
            case 0: [.line(Fixture.hello)]
            case 1: [.line(fetch)]
            case 2:
                [
                    .line(Fixture.product("EX-1")), .line(Fixture.product("EX-2")),
                    .line(Fixture.done(count: 2, fetches: 1)),
                ]
            default: []
            }
        }
        let transport = StandInTransport(["https://api.example.com/v1/items": .body(Data("[]".utf8))])
        let rig = try await ProgramRig(host: host, transport: transport)
        defer { rig.clean() }
        let summary = try await rig.runner().run("example-program", limit: 1)
        #expect(summary.products == 1 && !summary.complete && summary.requests == 1)
        #expect(transport.requests.count == 1)
    }

    @Test func theOwnersTermsStillGateAProgram() async throws {
        let host = StandInProgramHost(script: goodScript())
        let rig = try await ProgramRig(host: host)
        defer { rig.clean() }
        try rig.plugins.updateTrust {
            $0.plugins["example-program"]?.tightenings = TermsTightenings(
                automatedAccess: CatalogTerms.AutomatedAccess.none)
        }
        do {
            _ = try await rig.runner().run("example-program")
            Issue.record("ran against the owner's terms")
        } catch {
            if case .termsForbid = error {} else { Issue.record("\(error)") }
        }
        #expect(host.launches.isEmpty)
    }
}

@Suite("ProgramInstall")
struct ProgramInstallTests {
    @Test func installingAProgramClearsQuarantineOnlyAfterAcceptAndRecordsTheCopysHash() async throws {
        let host = StandInProgramHost()
        let data = try pluginTestFolder("program-data")
        let scratch = try pluginTestFolder("program-source")
        defer { for url in [data, scratch] { try? FileManager.default.removeItem(at: url) } }
        let plugins = PluginStore(dataDirectory: data)
        let folder = try writeMadeUpPlugin(in: scratch, named: "example-program", manifest: ProgramFixture.manifest())
        try FileManager.default.createDirectory(at: folder.appending(path: "bin"), withIntermediateDirectories: true)
        try Data("#!/bin/sh\n".utf8).write(to: folder.appending(path: "bin/plugin"))
        let installer = PluginInstaller(
            store: plugins, fetcher: StandInSourceFetcher(), now: { ProgramRig.now }, programs: host)
        let plan = try await installer.prepare(.folder(folder))
        #expect(plan.findings.isEmpty && host.quarantineCleared.isEmpty)
        let installed = try installer.accept(plan)
        #expect(host.quarantineCleared == [plugins.folder("example-program")])
        #expect(installed.record.treeSHA256 == (try TreeHash.of(plugins.folder("example-program"))))
        #expect(installed.record.treeSHA256 == plan.treeHash)
        #expect(installed.record.program == AcceptedProgram(executable: "bin/plugin", interpreter: "/bin/sh"))
        #expect(installed.record.program?.kind == "script")
        let mode =
            try FileManager.default.attributesOfItem(
                atPath: plugins.folder("example-program").appending(path: "bin/plugin").path)[.posixPermissions] as? Int
        #expect(mode == 0o444)
        try plugins.remove("example-program")
    }

    @Test func aCompiledProgramIsTheOneExecutableFile() async throws {
        var manifest = ProgramFixture.manifest()
        manifest.program?.interpreter = nil
        let data = try pluginTestFolder("program-data")
        let scratch = try pluginTestFolder("program-source")
        defer { for url in [data, scratch] { try? FileManager.default.removeItem(at: url) } }
        let plugins = PluginStore(dataDirectory: data)
        let folder = try writeMadeUpPlugin(in: scratch, named: "example-program", manifest: manifest)
        try FileManager.default.createDirectory(at: folder.appending(path: "bin"), withIntermediateDirectories: true)
        try Data(contentsOf: URL(fileURLWithPath: "/usr/bin/true")).write(to: folder.appending(path: "bin/plugin"))
        let installer = PluginInstaller(
            store: plugins, fetcher: StandInSourceFetcher(), now: { ProgramRig.now }, programs: StandInProgramHost())
        let plan = try await installer.prepare(.folder(folder))
        #expect(plan.findings.isEmpty, "\(plan.findings)")
        _ = try installer.accept(plan)
        let attributes = try FileManager.default.attributesOfItem(
            atPath: plugins.folder("example-program").appending(path: "bin/plugin").path)
        #expect(attributes[.posixPermissions] as? Int == 0o555)
        let readme = try FileManager.default.attributesOfItem(
            atPath: plugins.folder("example-program").appending(path: "README.md").path)
        #expect(readme[.posixPermissions] as? Int == 0o444)
        try plugins.remove("example-program")
    }

    @Test func theProgramsFilesAreChecked() async throws {
        let data = try pluginTestFolder("program-data")
        let scratch = try pluginTestFolder("program-source")
        defer { for url in [data, scratch] { try? FileManager.default.removeItem(at: url) } }
        let plugins = PluginStore(dataDirectory: data)
        let installer = PluginInstaller(
            store: plugins, fetcher: StandInSourceFetcher(), now: { ProgramRig.now }, programs: StandInProgramHost())
        // No file at the executable path.
        var plan = try await installer.prepare(
            .folder(
                try writeMadeUpPlugin(
                    in: scratch, named: "a-missing", manifest: ProgramFixture.manifest { $0.id = "a-missing" })))
        #expect(plan.findings.contains { $0.path == "/program/executable" })
        installer.discard(plan)
        // A compiled program that is a script.
        var manifest = ProgramFixture.manifest { $0.id = "b-script" }
        manifest.program?.interpreter = nil
        plan = try await installer.prepare(
            .folder(
                try writeMadeUpPlugin(
                    in: scratch, named: "b-script", manifest: manifest, extra: ["bin/plugin": "#!/bin/sh\n"])))
        #expect(plan.findings.contains { $0.path == "/program/executable" && $0.message.contains("Mach-O") })
        #expect(throws: PluginInstallError.self) { try installer.accept(plan) }
        installer.discard(plan)
        // An interpreter that is not here, and one that is a link.
        let link = scratch.appending(path: "sh-link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: URL(fileURLWithPath: "/bin/sh"))
        for interpreter in ["/opt/nowhere/bin/ruby", link.path] {
            var broken = ProgramFixture.manifest { $0.id = "c-interp" }
            broken.program?.interpreter = interpreter
            let name = "c-interp-\(interpreter.count)"
            plan = try await installer.prepare(
                .folder(try writeMadeUpPlugin(in: scratch, named: name, manifest: broken, extra: ["bin/plugin": "x"])))
            #expect(plan.findings.contains { $0.path == "/program/interpreter" }, "\(interpreter): \(plan.findings)")
            installer.discard(plan)
        }
    }

    @Test func noSandboxMeansNoInstall() async throws {
        let data = try pluginTestFolder("program-data")
        let scratch = try pluginTestFolder("program-source")
        defer { for url in [data, scratch] { try? FileManager.default.removeItem(at: url) } }
        let plugins = PluginStore(dataDirectory: data)
        let folder = try writeMadeUpPlugin(
            in: scratch, named: "example-program", manifest: ProgramFixture.manifest(), extra: ["bin/plugin": "x"])
        for host: (any PluginProgramHosting)? in [StandInProgramHost(probe: .unavailable("denied")), nil] {
            let installer = PluginInstaller(
                store: plugins, fetcher: StandInSourceFetcher(), now: { ProgramRig.now }, programs: host)
            do {
                _ = try await installer.prepare(.folder(folder))
                Issue.record("prepared without a sandbox")
            } catch {
                if case .sandboxUnavailable = error {} else { Issue.record("\(error)") }
            }
        }
        #expect(plugins.installedIDs().isEmpty)
        let staged = ((try? FileManager.default.contentsOfDirectory(atPath: plugins.root.path)) ?? []).filter {
            $0.hasPrefix(".staging")
        }
        #expect(staged.isEmpty)
    }
}
