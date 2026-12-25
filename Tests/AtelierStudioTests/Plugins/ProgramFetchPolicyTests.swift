import AtelierCore
import Foundation
import Synchronization
import Testing

@testable import AtelierStudio

/// A program's fetches held to `robots.txt` and to `automatedAccess` (decisions 1152 and 1153), and its response limit
/// (decision 1150), over the stand-in host and network.
@Suite("ProgramFetchPolicy")
struct ProgramFetchPolicyTests {
    typealias Fixture = ProgramFixture

    static func fetch(_ id: String, _ url: String) -> String {
        #"{"type":"fetch","id":"\#(id)","method":"GET","url":"\#(url)"}"#
    }

    /// A program that asks for each of `urls` in turn, then says done.
    static func host(fetching urls: [String]) -> StandInProgramHost {
        StandInProgramHost { index, _ in
            switch index {
            case 0: [.line(Fixture.hello)]
            case 1...urls.count: [.line(fetch("f\(index)", urls[index - 1]))]
            case urls.count + 1: [.line(Fixture.done(count: 0, complete: true, fetches: urls.count))]
            default: []
            }
        }
    }

    /// The host's answer to each fetch, in order.
    static func answers(_ host: StandInProgramHost) -> [String] {
        (host.processes.first?.written ?? []).filter { $0.contains("\"id\":\"f") }
    }

    static func robots(_ text: String, host: String = "shop.example.com") -> StandInTransport {
        StandInTransport(["https://\(host)/robots.txt": .body(Data(text.utf8))])
    }

    static func manifest(feeds: [String] = []) -> PluginManifest {
        Fixture.manifest {
            $0.network.hosts = ["api.example.com", "shop.example.com"]
            $0.program?.feeds = feeds
        }
    }

    @Test func aPageRobotsTxtDisallowsIsRefusedAndNeverFetched() async throws {
        let host = Self.host(fetching: ["https://shop.example.com/private/1", "https://shop.example.com/p/1"])
        let transport = StandInTransport(["https://shop.example.com/p/1": .body(Data("ok".utf8))])
        let robots = Self.robots("User-agent: *\nDisallow: /private/\n")
        let outcome = await Fixture.session(Self.manifest(), host: host, transport: transport, robots: robots)
            .run(.read(limit: nil, offline: false))
        #expect(outcome.failure == nil, "\(outcome)")
        let answers = Self.answers(host)
        #expect(answers.count == 2)
        #expect(answers[0].contains("\"kind\":\"refused\"") && answers[0].contains("robots.txt"))
        #expect(answers[1].contains("\"type\":\"response\""))
        #expect(transport.requests.map(\.url.absoluteString) == ["https://shop.example.com/p/1"])
        // One robots.txt request for the host, kept for the run.
        #expect(robots.requests.count == 1)
    }

    @Test func aRobotsTxtThatCannotBeReadRefusesTheHostAndAMissingOneAllowsIt() async throws {
        for (stub, allowed) in [
            (StandInTransport.Stub.body(Data(), status: 503), false), (.failure(.unreachable("down")), false),
            (.body(Data(), status: 404), true), (.body(Data(), status: 410), true),
        ] {
            let host = Self.host(fetching: ["https://shop.example.com/p/1"])
            let transport = StandInTransport(["https://shop.example.com/p/1": .body(Data("ok".utf8))])
            let robots = StandInTransport(["https://shop.example.com/robots.txt": stub])
            _ = await Fixture.session(Self.manifest(), host: host, transport: transport, robots: robots)
                .run(.read(limit: nil, offline: false))
            let answer = try #require(Self.answers(host).first)
            #expect(answer.contains("\"type\":\"response\"") == allowed, "\(stub): \(answer)")
            #expect(transport.requests.isEmpty == !allowed)
        }
    }

    @Test func theProgramsOwnRobotsTxtFillsTheCacheAndItsSitemapsAreAllowed() async throws {
        let host = Self.host(fetching: [
            "https://shop.example.com/robots.txt", "https://shop.example.com/private/sitemap.xml",
            "https://shop.example.com/private/2",
        ])
        let transport = StandInTransport([
            "https://shop.example.com/robots.txt": .body(
                Data("User-agent: *\nDisallow: /private/\nSitemap: https://shop.example.com/private/sitemap.xml\n".utf8)
            ),
            "https://shop.example.com/private/sitemap.xml": .body(Data("<urlset/>".utf8)),
        ])
        let robots = StandInTransport()
        _ = await Fixture.session(Self.manifest(), host: host, transport: transport, robots: robots)
            .run(.read(limit: nil, offline: false))
        let answers = Self.answers(host)
        #expect(answers[0].contains("\"type\":\"response\"") && answers[1].contains("\"type\":\"response\""))
        #expect(answers[2].contains("\"kind\":\"refused\""))
        #expect(robots.requests.isEmpty)
    }

    @Test func aFeedAddressIsNeverCheckedAgainstRobotsTxt() async throws {
        let host = Self.host(fetching: ["https://api.example.com/v1/items?page=2"])
        let transport = StandInTransport(["https://api.example.com/v1/items?page=2": .body(Data("ok".utf8))])
        let robots = Self.robots("User-agent: *\nDisallow: /\n", host: "api.example.com")
        _ = await Fixture.session(
            Self.manifest(feeds: ["https://api.example.com/v1/items"]), host: host, transport: transport,
            robots: robots
        ).run(.read(limit: nil, offline: false))
        #expect(Self.answers(host).first?.contains("\"type\":\"response\"") == true)
        #expect(robots.requests.isEmpty)
    }

    @Test func feedAccessReachesOnlyTheFeedAndTheAddressesItsAnswersGive() async throws {
        let host = Self.host(fetching: [
            "https://shop.example.com/p/1", "https://api.example.com/v1/items?store=123",
            "https://shop.example.com/p/1", "https://shop.example.com/p/2", "https://api.example.com/v2/other",
        ])
        let feed = #"{"items":[{"url":"https:\/\/shop.example.com\/p\/1"}],"next":"https://elsewhere.example.org/x"}"#
        let transport = StandInTransport([
            "https://api.example.com/v1/items?store=123": .body(Data(feed.utf8)),
            "https://shop.example.com/p/1": .body(Data("page".utf8)),
        ])
        _ = await Fixture.session(
            Self.manifest(feeds: ["https://api.example.com/v1/items"]), host: host, transport: transport,
            access: .feed
        ).run(.read(limit: nil, offline: false))
        let answers = Self.answers(host)
        #expect(answers.count == 5)
        // Before the feed gave it, the page is refused; after, it is fetched.
        #expect(answers[0].contains("\"kind\":\"refused\"") && answers[0].contains("feed"))
        #expect(answers[1].contains("\"type\":\"response\"") && answers[2].contains("\"type\":\"response\""))
        // An address the program built, and one the feed did not give, are refused.
        #expect(answers[3].contains("\"kind\":\"refused\"") && answers[4].contains("\"kind\":\"refused\""))
        #expect(
            transport.requests.map(\.url.absoluteString) == [
                "https://api.example.com/v1/items?store=123", "https://shop.example.com/p/1",
            ])
    }

    @Test func noAccessRefusesEverything() async throws {
        let policy = ProgramFetchPolicy(
            access: .none, manifest: Self.manifest(feeds: ["https://api.example.com/v1/items"]),
            settings: ResolvedSettings(), robotsTransport: StandInTransport(), redactor: SecretRedactor(secrets: []))
        let url = try #require(URL(string: "https://api.example.com/v1/items"))
        #expect(await policy.refusal(forHop: url, hop: 0) != nil)
    }

    @Test func aRedirectIsHeldToRobotsTxtToo() async throws {
        let base = StandInTransport([
            "https://shop.example.com/p/1": .body(
                Data(), status: 301, headers: ["Location": "https://shop.example.com/private/1"]),
            "https://shop.example.com/robots.txt": .body(Data("User-agent: *\nDisallow: /private/\n".utf8)),
        ])
        let manifest = Self.manifest()
        let (policed, policy) = ProgramFetchPolicy.transport(
            base: base, manifest: manifest, access: .allowed, settings: ResolvedSettings(),
            redactor: SecretRedactor(secrets: []), pacer: RequestPacer(requestsPerSecond: 0, sleep: { _ in }))
        let first = try #require(URL(string: "https://shop.example.com/p/1"))
        #expect(await policy.refusal(forHop: first, hop: 0) == nil)
        do {
            _ = try await policed.data(for: HTTPRequest(url: first, redirects: .report))
            Issue.record("followed a redirect robots.txt disallows")
        } catch {
            #expect(error.description.contains("robots.txt"))
        }
        #expect(!base.requests.contains { $0.url.path == "/private/1" })
    }

    @Test func addressesAreReadWholeFromBodiesAndHeaders() {
        let body =
            #"<a href="https://shop.example.com/p/1?a=1&amp;b=2">x</a> "https:\/\/shop.example.com\/p\/2" "#
            + #"(see https://shop.example.com/p/3). https://shop.example.com/p/{id} https://shop.example.com/p/4&c=3"#
        let response = HTTPResponse(
            status: 200, headers: ["Link": "<https://api.example.com/v1/items?page=2>; rel=\"next\""],
            body: Data(body.utf8))
        let found = Set(ProgramFetchPolicy.addresses(in: response).map(\.absoluteString))
        for address in [
            "https://shop.example.com/p/1?a=1&b=2", "https://shop.example.com/p/2", "https://shop.example.com/p/3",
            "https://api.example.com/v1/items?page=2", "https://shop.example.com/p/4&c=3",
        ] {
            #expect(found.contains(address), "\(address): \(found)")
        }
        #expect(!found.contains { $0.contains("{") })
    }

    // MARK: The response limit (decision 1150)

    @Test func aResponseUpToTheManifestsMaxBytesUnderTheCeilingIsDelivered() async throws {
        let big = Data(repeating: UInt8(ascii: "a"), count: 1_500_000)
        let host = Self.host(fetching: [
            "https://api.example.com/v1/items?page=1", "https://api.example.com/v1/items?page=2",
        ])
        let transport = StandInTransport([
            "https://api.example.com/v1/items?page=1": .body(big),
            "https://api.example.com/v1/items?page=2": .body(big + big),
        ])
        let manifest = Fixture.manifest { $0.network.maxBytes = 2_000_000 }
        let outcome = await Fixture.session(manifest, host: host, transport: transport)
            .run(.read(limit: nil, offline: false))
        #expect(outcome.failure == nil, "\(outcome)")
        let answers = Self.answers(host)
        // A line over 1 MiB reaches the program.
        #expect(answers[0].contains("\"type\":\"response\"") && answers[0].utf8.count > ProgramProtocol.maximumLine)
        #expect(answers[1].contains("\"kind\":\"tooLarge\""))
    }

    @Test func theCeilingHoldsWhateverTheManifestSays() async throws {
        let over = Data(repeating: UInt8(ascii: "a"), count: PluginCeilings.programResponseBytes + 1)
        let host = Self.host(fetching: ["https://api.example.com/v1/items"])
        let transport = StandInTransport(["https://api.example.com/v1/items": .body(over)])
        let manifest = Fixture.manifest { $0.network.maxBytes = 100_000_000 }
        _ = await Fixture.session(manifest, host: host, transport: transport).run(.read(limit: nil, offline: false))
        #expect(Self.answers(host).first?.contains("\"kind\":\"tooLarge\"") == true)
    }
}
