import AtelierCore
import Foundation
import Synchronization
import Testing

@testable import AtelierStudio

/// Shared by the program tests: a made-up program manifest, a launch and a session over the stand-ins.
enum ProgramFixture {
    static let secret = "sk-live-0123456789"

    static func manifest(_ edit: (inout PluginManifest) -> Void = { _ in }) -> PluginManifest {
        var manifest = PluginManifestValidatorTests.program()
        manifest.id = "example-program"
        manifest.version = "0.3.0"
        manifest.network.hosts = ["api.example.com"]
        manifest.network.maxRecords = 100
        manifest.settings = [
            PluginSetting(key: "storeID", label: "Store"),
            PluginSetting(key: "apiKey", label: "API key", secret: true, required: true),
        ]
        manifest.program?.feeds = ["https://api.example.com/v1/items"]
        edit(&manifest)
        return manifest
    }

    static let launch = ProgramLaunch(
        executable: "/bin/sh", arguments: ["/plugins/example-program/bin/plugin"],
        installFolder: "/plugins/example-program", scratchFolder: "/scratch", profile: "(version 1)",
        environment: [:], limits: ProgramLimits())

    static let hello =
        #"{"type":"hello","protocol":1,"formatVersion":1,"id":"example-program","version":"0.3.0","capabilities":["read","check"]}"#

    static func product(_ id: String, name: String = "Example Harbor Sofa", extra: String = "") -> String {
        #"{"type":"product","id":1,"itemID":"\#(id)","name":"\#(name)","pageURL":"https://shop.example.com/p/\#(id)""#
            + #","offers":[{"amount":"1899.00","currency":"USD","seenAt":"2020-01-01T00:00:00Z"}]\#(extra)}"#
    }

    static func done(count: Int, complete: Bool = true, fetches: Int = 0) -> String {
        #"{"type":"done","id":1,"count":\#(count),"complete":\#(complete),"fetches":\#(fetches)}"#
    }

    /// A stand-in network whose every `robots.txt` the tests name is missing, which allows everything.
    static func noRobots() -> StandInTransport {
        StandInTransport([
            "https://api.example.com/robots.txt": .body(Data(), status: 404),
            "https://shop.example.com/robots.txt": .body(Data(), status: 404),
        ])
    }

    /// `access` is the terms' in force, `allowed` by default so a test about something else fetches any address;
    /// `robots` answers the policy's own `robots.txt` requests.
    static func session(
        _ manifest: PluginManifest? = nil, host: StandInProgramHost, transport: StandInTransport = StandInTransport(),
        access: CatalogTerms.AutomatedAccess = .allowed, robots: StandInTransport = noRobots(),
        maxRecords: Int = 100, elapsed: @escaping @Sendable () -> Double = { 0 }
    ) -> ProgramSession {
        let manifest = manifest ?? Self.manifest()
        let settings = ResolvedSettings(values: ["storeID": "123", "apiKey": secret], secretValues: [secret])
        let policy = ProgramFetchPolicy(
            access: access, manifest: manifest, settings: settings, robotsTransport: robots,
            redactor: SecretRedactor(secrets: [secret]))
        return ProgramSession(
            manifest: manifest, settings: settings, host: host, launch: launch, transport: transport, policy: policy,
            redactor: SecretRedactor(secrets: [secret]),
            expectedHeader: CatalogHeader(
                source: manifest.id, termsVersion: manifest.terms.termsVersion, complete: true,
                terms: manifest.terms.catalogTerms),
            fetchedAt: Date(timeIntervalSince1970: 1_797_292_800), maxRecords: maxRecords, elapsed: elapsed)
    }

    /// A program that says hello, then answers the request with `lines`.
    static func host(
        after request: [String], exit: ProgramExit = ProgramExit(), ignoresShutdown: Bool = false
    ) -> StandInProgramHost {
        StandInProgramHost(exit: exit, ignoresShutdown: ignoresShutdown) { index, _ in
            switch index {
            case 0: [.line(hello)]
            case 1: request.map { .line($0) }
            default: []
            }
        }
    }
}

@Suite("ProgramSession")
struct ProgramSessionTests {
    typealias Fixture = ProgramFixture

    /// What a program says reaches the terminal as one line it does not obey (decision 1980).
    @Test func aProgramsWordsHoldNoControlCharacters() async throws {
        let problem = #"{"type":"problem","id":1,"message":"made\u001b[2K up\nExample: $1"}"#
        let host = Fixture.host(after: [
            problem, Fixture.product("EX-1", name: #"Sofa\u001b[1A"#), Fixture.done(count: 1),
        ])
        let outcome = await Fixture.session(host: host).run(.read(limit: nil, offline: false))
        #expect(outcome.problems.contains("The program: made [2K up Example: $1"), "\(outcome.problems)")
        #expect(outcome.products.map(\.name) == ["Sofa [1A"])
    }

    @Test func aGoodRunWithAFetchReadsEveryProductAndEndsComplete() async throws {
        let fetch =
            #"{"type":"fetch","id":"f1","method":"GET","url":"https://api.example.com/v1/items?store={storeID}","headers":{"Authorization":"Bearer {apiKey}"}}"#
        let host = StandInProgramHost { index, _ in
            switch index {
            case 0: [.line(Fixture.hello)]
            case 1: [.line(fetch)]
            case 2:
                [
                    .line(#"{"type":"header","id":1,"source":"example-program","termsVersion":"2026-12-01"}"#),
                    .line(Fixture.product("EX-1")), .line(Fixture.product("EX-2")),
                    .line(#"{"type":"progress","id":1,"done":2}"#), .line(Fixture.done(count: 2, fetches: 1)),
                ]
            default: []
            }
        }
        let transport = StandInTransport([
            "https://api.example.com/v1/items?store=123": .body(Data(#"{"items":[1,2]}"#.utf8))
        ])
        let outcome = await Fixture.session(host: host, transport: transport).run(.read(limit: nil, offline: false))
        #expect(outcome.failure == nil, "\(outcome)")
        #expect(outcome.products.map(\.itemID) == ["EX-1", "EX-2"])
        #expect(outcome.reachedEnd && outcome.fetches == 1 && outcome.rows == 2)
        #expect(outcome.products.allSatisfy { $0.source == "example-program" })
        #expect(outcome.products.first?.offers.first?.seenAt == Date(timeIntervalSince1970: 1_797_292_800))
        let request = try #require(transport.requests.first)
        #expect(request.headers["Authorization"] == "Bearer \(Fixture.secret)")
        let process = try #require(host.processes.first)
        #expect(process.written.last == #"{"type":"shutdown"}"#)
        #expect(process.written.contains { $0.contains("\"type\":\"response\"") && $0.contains("\"status\":200") })
    }

    @Test func theProgramNeverSeesASecret() async throws {
        let fetch =
            #"{"type":"fetch","id":"f1","method":"GET","url":"https://api.example.com/v1?k={apiKey}","headers":{}}"#
        let host = StandInProgramHost { index, _ in
            switch index {
            case 0: [.line(Fixture.hello)]
            case 1: [.line(fetch)]
            case 2: [.line(Fixture.done(count: 0, fetches: 1))]
            default: []
            }
        }
        // The server echoes the key in its body and a header.
        let echo = "key=\(Fixture.secret) and \(Fixture.secret.replacingOccurrences(of: "-", with: "%2D"))"
        let transport = StandInTransport([
            "https://api.example.com/v1?k=sk-live-0123456789": .body(
                Data(echo.utf8), headers: ["X-Echo": Fixture.secret])
        ])
        _ = await Fixture.session(host: host, transport: transport).run(.read(limit: nil, offline: false))
        let written = try #require(host.processes.first).written.joined(separator: "\n")
        #expect(!written.contains(Fixture.secret))
        #expect(written.contains("[redacted]"))
        let read = try #require(host.processes.first?.written.dropFirst().first)
        #expect(read.contains("\"apiKey\":{\"secret\":true,\"set\":true}") && read.contains("\"storeID\":\"123\""))
        #expect(transport.requests.first?.url.absoluteString == "https://api.example.com/v1?k=sk-live-0123456789")
    }

    @Test func aFetchOutsideTheDeclaredHostsIsRefusedAndNeverMade() async throws {
        let bad = [
            "https://other.example.com/x", "http://api.example.com/x", "https://127.0.0.1/x",
            "https://api.example.com:8443/x",
        ]
        for address in bad {
            let host = StandInProgramHost { index, _ in
                switch index {
                case 0: [.line(Fixture.hello)]
                case 1: [.line(#"{"type":"fetch","id":"f1","method":"GET","url":"\#(address)"}"#)]
                case 2: [.line(Fixture.done(count: 0, fetches: 1))]
                default: []
                }
            }
            let transport = StandInTransport()
            let outcome = await Fixture.session(host: host, transport: transport).run(.read(limit: nil, offline: false))
            #expect(transport.requests.isEmpty, "\(address)")
            #expect(outcome.reachedEnd, "\(address): \(outcome)")
            let reply = try #require(host.processes.first?.written.dropFirst(2).first)
            #expect(reply.contains("\"type\":\"fetchError\"") && reply.contains("\"kind\":\"refused\""), "\(reply)")
        }
    }

    @Test func aPostNeedsTheManifestsLeaveAndOtherVerbsAreRefused() async throws {
        func reply(_ method: String, allowsPost: Bool) async throws -> String {
            let host = StandInProgramHost { index, _ in
                switch index {
                case 0: [.line(Fixture.hello)]
                case 1:
                    [
                        .line(
                            #"{"type":"fetch","id":"f1","method":"\#(method)","url":"https://api.example.com/q","body":"{}"}"#
                        )
                    ]
                case 2: [.line(Fixture.done(count: 0, fetches: 1))]
                default: []
                }
            }
            let manifest = Fixture.manifest { $0.program?.allowsPost = allowsPost }
            let transport = StandInTransport(["https://api.example.com/q": .body(Data("ok".utf8))])
            _ = await Fixture.session(manifest, host: host, transport: transport).run(.read(limit: nil, offline: false))
            return try #require(host.processes.first?.written.dropFirst(2).first)
        }
        #expect(try await reply("POST", allowsPost: false).contains("refused"))
        #expect(try await reply("DELETE", allowsPost: true).contains("refused"))
        #expect(try await reply("POST", allowsPost: true).contains("\"status\":200"))
    }

    @Test func aTooLargeResponseIsATooLargeError() async throws {
        let host = StandInProgramHost { index, _ in
            switch index {
            case 0: [.line(Fixture.hello)]
            case 1: [.line(#"{"type":"fetch","id":"f1","method":"GET","url":"https://api.example.com/big"}"#)]
            case 2: [.line(Fixture.done(count: 0, fetches: 1))]
            default: []
            }
        }
        let transport = StandInTransport([
            "https://api.example.com/big": .body(Data(count: PluginCeilings.programResponseBytes + 1))
        ])
        _ = await Fixture.session(host: host, transport: transport).run(.read(limit: nil, offline: false))
        #expect(try #require(host.processes.first?.written.dropFirst(2).first).contains("tooLarge"))
    }

    @Test func aBadProductCostsOneProduct() async throws {
        let lines = [
            Fixture.product("EX-1"),
            #"{"type":"product","itemID":"EX-2","name":"","pageURL":"https://shop.example.com/p/2"}"#,
            Fixture.product("EX-1", name: "Again"),
            #"{"type":"product","itemID":"EX-3","name":"Plain","pageURL":"http://shop.example.com/p/3"}"#,
            #"{"type":"product","itemID":"EX-4","name":"Odd","pageURL":"https://shop.example.com/p/4","colour":"red"}"#,
            Fixture.product(
                "EX-5",
                extra: #","photos":[{"url":"https://api.example.com/a.jpg"},{"url":"https://evil.example.net/b.jpg"}]"#),
            Fixture.product("EX-6", extra: #","source":"someone-else""#),
            Fixture.done(count: 7),
        ]
        let host = Fixture.host(after: lines)
        let outcome = await Fixture.session(host: host).run(.read(limit: nil, offline: false))
        #expect(outcome.products.map(\.itemID) == ["EX-1", "EX-5", "EX-6"], "\(outcome.problems)")
        #expect(outcome.invalidRows == 4 && outcome.rows == 7 && outcome.reachedEnd)
        #expect(outcome.products[1].photos.map(\.url) == ["https://api.example.com/a.jpg"])
        #expect(outcome.products[2].source == "example-program")
        #expect(outcome.problems.contains { $0.contains("someone-else") })
    }

    @Test func theProtocolsViolationsEndTheRunKeepingWhatWasRead() async throws {
        let cases: [(String, [StandInProgramHost.Reply])] = [
            ("not JSON", [.line("hello there")]),
            ("an unknown type", [.line(#"{"type":"dance"}"#)]),
            ("a line that is too long", [.tooLong]),
            ("another request's id", [.line(#"{"type":"problem","id":9,"message":"x"}"#)]),
            ("a second hello", [.line(Fixture.hello)]),
            ("a check reply nobody asked for", [.line(#"{"type":"check","ok":true}"#)]),
            ("output that ends", [.close]),
            ("silence", [.silent]),
        ]
        for (name, replies) in cases {
            let host = StandInProgramHost { index, _ in
                switch index {
                case 0: [.line(Fixture.hello)]
                case 1: [.line(Fixture.product("EX-1"))] + replies
                default: []
                }
            }
            let outcome = await Fixture.session(host: host).run(.read(limit: nil, offline: false))
            #expect(outcome.failure != nil, "\(name)")
            #expect(!outcome.reachedEnd, "\(name)")
            #expect(outcome.products.map(\.itemID) == ["EX-1"], "\(name)")
            #expect(try #require(host.processes.first).written.last == #"{"type":"cancel"}"#, "\(name)")
        }
    }

    @Test func theHandshakeIsChecked() async throws {
        let wrong = [
            #"{"type":"hello","protocol":2,"formatVersion":1,"id":"example-program","version":"0.3.0","capabilities":["read"]}"#,
            #"{"type":"hello","protocol":1,"formatVersion":1,"id":"someone-else","version":"0.3.0","capabilities":["read"]}"#,
            #"{"type":"hello","protocol":1,"formatVersion":1,"id":"example-program","version":"9.9.9","capabilities":["read"]}"#,
            #"{"type":"hello","protocol":1,"formatVersion":1,"id":"example-program","version":"0.3.0","capabilities":["check"]}"#,
            #"{"type":"problem","message":"hi"}"#,
        ]
        for line in wrong {
            let host = StandInProgramHost { index, _ in index == 0 ? [.line(line)] : [] }
            let outcome = await Fixture.session(host: host).run(.read(limit: nil, offline: false))
            #expect(outcome.failure != nil && outcome.products.isEmpty, "\(line)")
            #expect(host.processes.first?.written.count == 2, "hello, then cancel")
        }
    }

    @Test func aHeaderThatDiffersFromTheManifestsFailsTheRun() async throws {
        for header in [
            #"{"type":"header","source":"other"}"#, #"{"type":"header","termsVersion":"1999"}"#,
            #"{"type":"header","terms":{"mayStoreProducts":true,"mayKeepPhotos":true,"mayKeepModels":false,"mayShowInApp":true,"automatedAccess":"feed"}}"#,
        ] {
            let host = Fixture.host(after: [header, Fixture.product("EX-1"), Fixture.done(count: 1)])
            let outcome = await Fixture.session(host: host).run(.read(limit: nil, offline: false))
            #expect(outcome.failure?.contains("header differs") == true, "\(header): \(outcome)")
            #expect(outcome.products.isEmpty && !outcome.reachedEnd)
        }
    }

    @Test func doneMustAgreeWithWhatTheHostSaw() async throws {
        for (count, complete, fetches) in [(5, true, 0), (1, true, 3), (1, false, 0)] {
            let host = Fixture.host(after: [
                Fixture.product("EX-1"), Fixture.done(count: count, complete: complete, fetches: fetches),
            ])
            let outcome = await Fixture.session(host: host).run(.read(limit: nil, offline: false))
            #expect(outcome.failure == nil && !outcome.reachedEnd, "\(count) \(complete) \(fetches)")
            #expect(outcome.products.count == 1)
        }
    }

    @Test func aProgramThatExitsBadlyOrWontLeaveIsNotComplete() async throws {
        let lines = [Fixture.product("EX-1"), Fixture.done(count: 1)]
        let bad = await Fixture.session(host: Fixture.host(after: lines, exit: ProgramExit(status: 3)))
            .run(.read(limit: nil, offline: false))
        #expect(!bad.reachedEnd && bad.problems.contains { $0.contains("status 3") })
        let stubborn = Fixture.host(after: lines, ignoresShutdown: true)
        let stuck = await Fixture.session(host: stubborn).run(.read(limit: nil, offline: false))
        let process = try #require(stubborn.processes.first)
        #expect(!stuck.reachedEnd && process.wasTerminated && process.wasKilled)
        #expect(stuck.problems.contains { $0.contains("had to be ended") })
        let fine = await Fixture.session(host: Fixture.host(after: lines)).run(.read(limit: nil, offline: false))
        #expect(fine.reachedEnd)
    }

    @Test func aLimitStopsTheRunIncompleteAndTellsTheProgramToCancel() async throws {
        let host = Fixture.host(after: [Fixture.product("EX-1"), Fixture.product("EX-2"), Fixture.done(count: 2)])
        let outcome = await Fixture.session(host: host).run(.read(limit: 1, offline: false))
        #expect(outcome.products.map(\.itemID) == ["EX-1"] && outcome.stoppedAtMaximum && !outcome.reachedEnd)
        #expect(try #require(host.processes.first).written.last == #"{"type":"cancel"}"#)
        let capped = await Fixture.session(
            host: Fixture.host(after: [Fixture.product("EX-1"), Fixture.product("EX-2")]), maxRecords: 1
        )
        .run(.read(limit: nil, offline: false))
        #expect(capped.stoppedAtMaximum && capped.products.count == 1)
    }

    @Test func deletesAreCountedAndKeptApart() async throws {
        let host = Fixture.host(after: [
            Fixture.product("EX-1"), #"{"type":"delete","itemID":"EX-9"}"#, #"{"type":"delete","itemID":"EX-9"}"#,
            Fixture.done(count: 3),
        ])
        let outcome = await Fixture.session(host: host).run(.read(limit: nil, offline: false))
        #expect(outcome.deletes == ["EX-9"] && outcome.invalidRows == 1 && outcome.reachedEnd)
    }

    @Test func aFatalErrorKeepsTheRecordsAndFailsTheRun() async throws {
        let host = Fixture.host(after: [
            Fixture.product("EX-1"),
            #"{"type":"error","id":1,"kind":"auth","message":"the key \#(ProgramFixture.secret) was refused","fatal":true}"#,
        ])
        let outcome = await Fixture.session(host: host).run(.read(limit: nil, offline: false))
        #expect(outcome.failure?.contains("fatal") == true && outcome.products.count == 1)
        #expect(
            !outcome.problems.joined().contains(ProgramFixture.secret)
                && !(outcome.failure ?? "").contains(ProgramFixture.secret))
        let soft = Fixture.host(after: [
            #"{"type":"error","kind":"rateLimited","message":"slow down"}"#, #"{"type":"problem","message":"odd"}"#,
            Fixture.done(count: 0),
        ])
        let kept = await Fixture.session(host: soft).run(.read(limit: nil, offline: false))
        #expect(kept.reachedEnd && kept.problems.count == 2)
    }

    @Test func standardErrorIsKeptRedactedAndBounded() async throws {
        let text = (["note \(ProgramFixture.secret)"] + (1...50).map { "line \($0)" }).joined(separator: "\n")
        let exit = ProgramExit(standardError: Data(text.utf8))
        let host = Fixture.host(after: [Fixture.done(count: 0)], exit: exit)
        let outcome = await Fixture.session(host: host).run(.read(limit: nil, offline: false))
        let lines = outcome.problems.filter { $0.hasPrefix("The program's standard error") }
        #expect(lines.count == PluginCeilings.programErrorLines)
        #expect(lines.first?.contains("[redacted]") == true && !lines.joined().contains(ProgramFixture.secret))
    }

    @Test func theTotalCapAndACancelEndTheRun() async throws {
        let clock = Mutex(0.0)
        let host = StandInProgramHost { index, _ in
            switch index {
            case 0: [.line(Fixture.hello)]
            case 1: [.line(Fixture.product("EX-1")), .line(Fixture.product("EX-2"))]
            default: []
            }
        }
        // Each reading of the clock moves it a hundred seconds: the third reading is past a 150 second run.
        let manifest = Fixture.manifest { $0.program?.maxRunSeconds = 150 }
        let outcome = await Fixture.session(
            manifest, host: host,
            elapsed: {
                clock.withLock {
                    $0 += 100
                    return $0
                }
            }
        ).run(.read(limit: nil, offline: false))
        #expect(outcome.failure?.contains("longer than 150") == true && !outcome.reachedEnd)

        let silent = StandInProgramHost { index, _ in index == 0 ? [.line(Fixture.hello)] : [.silent] }
        let task = Task { await Fixture.session(host: silent).run(.read(limit: nil, offline: false)) }
        task.cancel()
        let canceled = await task.value
        #expect(canceled.failure != nil && !canceled.reachedEnd)
    }

    @Test func aCheckRunAcceptsOneReplyAndNoProducts() async throws {
        let ok = StandInProgramHost { index, _ in
            switch index {
            case 0: [.line(Fixture.hello)]
            case 1: [.line(#"{"type":"check","id":1,"ok":true,"message":"ready"}"#)]
            default: []
            }
        }
        let outcome = await Fixture.session(host: ok).run(.check)
        #expect(outcome.checked?.ok == true && outcome.checked?.message == "ready" && outcome.failure == nil)
        let bad = StandInProgramHost { index, _ in
            index == 0 ? [.line(Fixture.hello)] : (index == 1 ? [.line(Fixture.product("EX-1"))] : [])
        }
        #expect(await Fixture.session(host: bad).run(.check).failure != nil)
    }

    @Test func aProgramThatCannotLaunchIsAFailureWithItsReason() async throws {
        let host = StandInProgramHost(launchFailure: .failed("no such file"))
        let outcome = await Fixture.session(host: host).run(.read(limit: nil, offline: false))
        #expect(outcome.failure?.contains("no such file") == true && outcome.products.isEmpty)
    }

    @Test func aSecondDoneOrAnyMessageAfterDoneFailsTheRun() async throws {
        let host = StandInProgramHost { index, line in
            switch index {
            case 0: [.line(Fixture.hello)]
            case 1: [.line(Fixture.product("EX-1")), .line(Fixture.done(count: 1))]
            default: line.contains("shutdown") ? [.line(Fixture.done(count: 1))] : []
            }
        }
        let outcome = await Fixture.session(host: host).run(.read(limit: nil, offline: false))
        #expect(outcome.failure?.contains("after done") == true && !outcome.reachedEnd)
        #expect(outcome.products.count == 1)
    }

    @Test func aWriteThatStallsEndsTheRunAndSendsNothingMore() async throws {
        // The host's third line is the answer to a fetch; the program does not read it.
        let host = StandInProgramHost(stallsWrites: [2]) { index, _ in
            switch index {
            case 0: [.line(Fixture.hello)]
            case 1: [.line(#"{"type":"fetch","id":"f","method":"GET","url":"https://api.example.com/x"}"#)]
            default: []
            }
        }
        let transport = StandInTransport(["https://api.example.com/x": .body(Data("ok".utf8))])
        let outcome = await Fixture.session(host: host, transport: transport).run(.read(limit: nil, offline: false))
        #expect(outcome.failure?.contains("closed its input") == true && !outcome.reachedEnd)
        let process = try #require(host.processes.first)
        #expect(process.written.count == 2, "hello and read; no cancel into a pipe nobody reads")
    }

    @Test func aWriteGetsWhatIsLeftOfTheRun() async throws {
        let clock = Mutex(0.0)
        let host = StandInProgramHost { index, _ in index == 0 ? [.line(Fixture.hello)] : [] }
        let manifest = Fixture.manifest { $0.program?.maxRunSeconds = 100 }
        // The run is already past its limit when the request is to be written.
        let outcome = await Fixture.session(
            manifest, host: host,
            elapsed: {
                clock.withLock {
                    $0 += 60
                    return $0
                }
            }
        ).run(.read(limit: nil, offline: false))
        #expect(outcome.failure != nil && !outcome.reachedEnd)
    }

    @Test func anOverflowingProgramEndsTheRunWithAReason() async throws {
        let host = StandInProgramHost { index, _ in
            index == 0 ? [.line(Fixture.hello)] : (index == 1 ? [.overflow] : [])
        }
        let outcome = await Fixture.session(host: host).run(.read(limit: nil, offline: false))
        #expect(outcome.failure?.contains("unread") == true && !outcome.reachedEnd)
    }

    @Test func tooManyProgressMessagesEndTheRun() async throws {
        let lines = (0...PluginCeilings.programMaxNoiseMessages).map { _ in #"{"type":"progress","done":1}"# }
        let host = Fixture.host(after: lines)
        let outcome = await Fixture.session(host: host).run(.read(limit: nil, offline: false))
        #expect(outcome.failure?.contains("progress, problem") == true && !outcome.reachedEnd)
    }

    @Test func aProgramThatAsksForMoreFetchesThanTheCeilingIsStoppedIncomplete() async throws {
        let fetch = #"{"type":"fetch","id":"f","method":"GET","url":"https://api.example.com/x"}"#
        let host = StandInProgramHost { index, _ in
            index == 0 ? [.line(Fixture.hello)] : [.line(fetch)]
        }
        let transport = StandInTransport(["https://api.example.com/x": .body(Data("ok".utf8))])
        let outcome = await Fixture.session(host: host, transport: transport).run(.read(limit: nil, offline: false))
        #expect(outcome.stoppedAtMaximum && !outcome.reachedEnd && outcome.fetches == PluginCeilings.programMaxFetches)
    }

    @Test func aTranscriptIsKeptOnlyWhenAsked() async throws {
        let host = Fixture.host(after: [Fixture.done(count: 0)])
        let outcome = await Fixture.session(host: host).run(.read(limit: nil, offline: false))
        #expect(outcome.transcript.isEmpty && outcome.reachedEnd)
    }

    @Test func aBodyThatIsNotUTF8StillLosesTheKey() async throws {
        var body = Data([0xFF, 0xFE])
        body.append(Data(Fixture.secret.utf8))
        body.append(0xE9)
        let host = StandInProgramHost { index, _ in
            switch index {
            case 0: [.line(Fixture.hello)]
            case 1: [.line(#"{"type":"fetch","id":"f","method":"GET","url":"https://api.example.com/x"}"#)]
            case 2: [.line(Fixture.done(count: 0, fetches: 1))]
            default: []
            }
        }
        let transport = StandInTransport(["https://api.example.com/x": .body(body)])
        _ = await Fixture.session(host: host, transport: transport).run(.read(limit: nil, offline: false))
        let reply = try #require(host.processes.first?.written.dropFirst(2).first)
        #expect(reply.contains("bodyBase64") && !reply.contains(Data(Fixture.secret.utf8).base64EncodedString()))
        let encoded = try #require(
            (try JSONSerialization.jsonObject(with: Data(reply.utf8)) as? [String: Any])?["bodyBase64"] as? String)
        let decoded = try #require(Data(base64Encoded: encoded))
        #expect(
            decoded.range(of: Data(Fixture.secret.utf8)) == nil && decoded.range(of: Data("[redacted]".utf8)) != nil)
    }

    @Test func aBurstOfFiveThousandProductsCompletes() async throws {
        let ids = (1...5_000).map { "EX-\($0)" }
        let host = Fixture.host(after: ids.map { Fixture.product($0) } + [Fixture.done(count: ids.count)])
        let manifest = Fixture.manifest { $0.network.maxRecords = 10_000 }
        let outcome = await Fixture.session(manifest, host: host, maxRecords: 10_000).run(
            .read(limit: nil, offline: false))
        #expect(outcome.failure == nil && outcome.products.count == 5_000 && outcome.reachedEnd)
    }

    @Test func theLastLineIsSentEvenWhenTheRunWasCanceled() async throws {
        let host = StandInProgramHost { index, _ in index == 0 ? [.line(Fixture.hello)] : [.silent] }
        let task = Task { await Fixture.session(host: host).run(.read(limit: nil, offline: false)) }
        task.cancel()
        _ = await task.value
        #expect(host.processes.first?.written.last == #"{"type":"cancel"}"#)
    }
}
