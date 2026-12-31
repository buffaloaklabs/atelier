import Foundation
import Testing

@testable import AtelierStudio

@Suite("PolicedTransport")
struct PolicedTransportTests {
    static let secret = "tok_9f8e7d6c"

    static func transport(
        _ base: StandInTransport, clock: FakeClock = FakeClock(), requestsPerSecond: Double = 10,
        maxBytes: Int64 = 1_000_000, secretHeaders: Set<String> = ["Authorization"]
    ) -> PolicedTransport {
        PolicedTransport(
            base: base, gate: URLGate(hosts: ["feeds.example.com", "img.example.com"]),
            pacer: clock.pacer(requestsPerSecond: requestsPerSecond), limits: (maxBytes, 30),
            redactor: SecretRedactor(secrets: [secret]), secretHeaderNames: secretHeaders)
    }

    static func url(_ text: String) -> URL { URL(string: text)! }

    static func redirect(to location: String) -> StandInTransport.Stub {
        .body(Data(), status: 302, headers: ["location": location])
    }

    @Test func requestsDefaultToTheOldBehavior() {
        let request = HTTPRequest(url: Self.url("https://feeds.example.com/p.csv"))
        #expect(request.redirects == .followPublic)
        #expect(request.maximumBytes == nil && request.timeoutSeconds == nil)
    }

    @Test func aRedirectToADeclaredHostIsFollowedAndCounted() async throws {
        let base = StandInTransport([
            "https://feeds.example.com/a": Self.redirect(to: "https://img.example.com/b"),
            "https://img.example.com/b": .body(Data("done".utf8)),
        ])
        let response = try await Self.transport(base).data(
            for: HTTPRequest(url: Self.url("https://feeds.example.com/a")))
        #expect(String(decoding: response.body, as: UTF8.self) == "done")
        #expect(
            base.requests.map(\.url.absoluteString) == ["https://feeds.example.com/a", "https://img.example.com/b"])
        #expect(base.requests.allSatisfy { $0.redirects == .report })
    }

    @Test func aRelativeRedirectResolvesAgainstTheCurrentAddress() async throws {
        let base = StandInTransport([
            "https://feeds.example.com/a/b": Self.redirect(to: "/c"),
            "https://feeds.example.com/c": .body(Data("ok".utf8)),
        ])
        _ = try await Self.transport(base).data(for: HTTPRequest(url: Self.url("https://feeds.example.com/a/b")))
        #expect(base.requests.count == 2)
    }

    @Test func aRedirectToAnUndeclaredHostIsRefused() async throws {
        let base = StandInTransport([
            "https://feeds.example.com/a": Self.redirect(to: "https://evil.example.net/x?token=\(Self.secret)")
        ])
        do {
            _ = try await Self.transport(base).data(for: HTTPRequest(url: Self.url("https://feeds.example.com/a")))
            Issue.record("followed")
        } catch {
            guard case .unreachable(let reason) = error else {
                Issue.record("\(error)")
                return
            }
            #expect(reason.contains("evil.example.net") && !reason.contains(Self.secret) && !reason.contains("token"))
        }
        #expect(base.requests.count == 1)
    }

    @Test func aRedirectToAnIpLiteralOrPlainHttpIsRefused() async throws {
        for target in [
            "https://93.184.216.34/x", "http://img.example.com/x", "https://[2001:db8::1]/x", "https://2130706433/",
        ] {
            let base = StandInTransport(["https://feeds.example.com/a": Self.redirect(to: target)])
            await #expect(throws: TransportError.self) {
                try await Self.transport(base).data(for: HTTPRequest(url: Self.url("https://feeds.example.com/a")))
            }
            #expect(base.requests.count == 1, "\(target)")
        }
    }

    @Test func aRedirectToPlainHttpOnTheSameHostIsAskedForOverHttps() async throws {
        for target in ["http://feeds.example.com/", "http://FEEDS.example.com:80/"] {
            let base = StandInTransport([
                "https://feeds.example.com/robots.txt": Self.redirect(to: target),
                "https://feeds.example.com/": .body(Data("<html>home</html>".utf8)),
                "https://FEEDS.example.com/": .body(Data("<html>home</html>".utf8)),
            ])
            let response = try await Self.transport(base).data(
                for: HTTPRequest(url: Self.url("https://feeds.example.com/robots.txt")))
            #expect(response.status == 200 && base.requests.count == 2)
            #expect(base.requests.allSatisfy { $0.url.scheme == "https" && $0.url.port == nil })
            // A page with no rules in it is a file that bars nothing.
            let rules = RobotsRules.reading(status: response.status, body: response.body)
            #expect(rules?.allows("/chairs/1") == true)
        }
    }

    @Test func aRedirectToAnotherPortToItselfOrWithCredentialsEnds() async throws {
        for (target, requests) in [
            ("http://feeds.example.com:8080/", 1), ("http://feeds.example.com/a", 1),
            ("https://feeds.example.com/a", 1),
            ("http://user:pw@feeds.example.com/", 1), ("http://feeds.example.com/#x", 1),
        ] {
            let base = StandInTransport(["https://feeds.example.com/a": Self.redirect(to: target)])
            await #expect(throws: TransportError.self) {
                try await Self.transport(base).data(for: HTTPRequest(url: Self.url("https://feeds.example.com/a")))
            }
            #expect(base.requests.count == requests, "\(target)")
        }
    }

    @Test func aFirstRequestToAnUndeclaredHostIsRefusedWithoutAnyRequest() async throws {
        let base = StandInTransport()
        await #expect(throws: TransportError.self) {
            try await Self.transport(base).data(for: HTTPRequest(url: Self.url("https://evil.example.net/p.csv")))
        }
        #expect(base.requests.isEmpty)
    }

    @Test func redirectLoopsEndAtTheLimit() async throws {
        let base = StandInTransport([
            "https://feeds.example.com/a": Self.redirect(to: "https://feeds.example.com/b"),
            "https://feeds.example.com/b": Self.redirect(to: "https://feeds.example.com/a"),
        ])
        await #expect(throws: TransportError.self) {
            try await Self.transport(base).data(for: HTTPRequest(url: Self.url("https://feeds.example.com/a")))
        }
        // The request and five followed redirects; the sixth redirect is refused.
        #expect(base.requests.count == PluginCeilings.maximumRedirects + 1)
    }

    @Test func secretHeadersAreDroppedOnACrossHostRedirect() async throws {
        let base = StandInTransport([
            "https://feeds.example.com/a": Self.redirect(to: "https://img.example.com/b"),
            "https://img.example.com/b": Self.redirect(to: "https://img.example.com/c"),
            "https://img.example.com/c": .body(Data("x".utf8)),
        ])
        let headers = ["Authorization": "Bearer \(Self.secret)", "Accept": "text/csv"]
        _ = try await Self.transport(base).data(
            for: HTTPRequest(url: Self.url("https://feeds.example.com/a"), headers: headers))
        #expect(base.requests[0].headers["Authorization"] != nil)
        #expect(base.requests[1].headers["Authorization"] == nil && base.requests[1].headers["Accept"] != nil)
        let same = StandInTransport([
            "https://feeds.example.com/a": Self.redirect(to: "https://feeds.example.com/b"),
            "https://feeds.example.com/b": .body(Data("x".utf8)),
        ])
        _ = try await Self.transport(same).data(
            for: HTTPRequest(url: Self.url("https://feeds.example.com/a"), headers: headers))
        #expect(same.requests[1].headers["Authorization"] != nil)
    }

    @Test func theByteCapRefusesALargeBody() async throws {
        let declaring = StandInTransport(["https://feeds.example.com/a": .declaring(length: 2_000_000_000)])
        await #expect(throws: TransportError.tooLarge(limit: 512 * 1024)) {
            try await Self.transport(declaring, maxBytes: 512 * 1024).data(
                for: HTTPRequest(url: Self.url("https://feeds.example.com/a")))
        }
        let body = StandInTransport(["https://feeds.example.com/a": .body(Data(count: 1_000_000))])
        await #expect(throws: TransportError.tooLarge(limit: 512 * 1024)) {
            try await Self.transport(body, maxBytes: 512 * 1024).data(
                for: HTTPRequest(url: Self.url("https://feeds.example.com/a")))
        }
        // A caller's smaller cap wins over the plugin's larger one.
        let small = StandInTransport(["https://feeds.example.com/a": .body(Data(count: 2_000))])
        await #expect(throws: TransportError.tooLarge(limit: 1_000)) {
            try await Self.transport(small).data(
                for: HTTPRequest(url: Self.url("https://feeds.example.com/a"), maximumBytes: 1_000))
        }
    }

    @Test func everyRequestIsPaced() async throws {
        let clock = FakeClock()
        let base = StandInTransport([
            "https://feeds.example.com/a": Self.redirect(to: "https://feeds.example.com/b"),
            "https://feeds.example.com/b": .body(Data("x".utf8)),
        ])
        _ = try await Self.transport(base, clock: clock, requestsPerSecond: 1).data(
            for: HTTPRequest(url: Self.url("https://feeds.example.com/a")))
        #expect(clock.sleeps == [.seconds(1)])
    }

    @Test func errorTextNeverCarriesTheSecret() async throws {
        let base = StandInTransport([
            "https://feeds.example.com/p.csv?token=\(Self.secret)": .failure(
                .unreachable("GET https://feeds.example.com/p.csv?token=\(Self.secret) failed"))
        ])
        do {
            _ = try await Self.transport(base).data(
                for: HTTPRequest(url: Self.url("https://feeds.example.com/p.csv?token=\(Self.secret)")))
            Issue.record("answered")
        } catch {
            guard case .unreachable(let reason) = error else {
                Issue.record("\(error)")
                return
            }
            #expect(!reason.contains(Self.secret) && reason.contains("[redacted]"), "\(reason)")
            #expect(!error.description.contains(Self.secret))
        }
    }

    @Test func photoDownloadsFollowThePolicy() async throws {
        let folder = try pluginTestFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let base = StandInTransport([
            "https://img.example.com/a.jpg": .body(Data("jpg".utf8)),
            "https://cdn.example.net/a.jpg": .body(Data("jpg".utf8)),
        ])
        let transport = Self.transport(base)
        let good = folder.appending(path: "good.jpg")
        try await transport.download(Self.url("https://img.example.com/a.jpg"), to: good, maximumBytes: 1_000) { _ in }
        #expect(try Data(contentsOf: good) == Data("jpg".utf8))
        let bad = folder.appending(path: "bad.jpg")
        await #expect(throws: TransportError.self) {
            try await transport.download(Self.url("https://cdn.example.net/a.jpg"), to: bad, maximumBytes: 1_000) { _ in
            }
        }
        #expect(!FileManager.default.fileExists(atPath: bad.path))
        #expect(base.requests.count == 1)
        let big = folder.appending(path: "big.jpg")
        await #expect(throws: TransportError.tooLarge(limit: 2)) {
            try await transport.download(Self.url("https://img.example.com/a.jpg"), to: big, maximumBytes: 2) { _ in }
        }
        #expect(!FileManager.default.fileExists(atPath: big.path))
    }

    @Test func onlyGetIsAllowed() async throws {
        let base = StandInTransport(["https://feeds.example.com/a": .body(Data())])
        for request in [
            HTTPRequest(url: Self.url("https://feeds.example.com/a"), method: "POST"),
            HTTPRequest(url: Self.url("https://feeds.example.com/a"), body: Data("x".utf8)),
        ] {
            await #expect(throws: TransportError.self) { try await Self.transport(base).data(for: request) }
        }
        #expect(base.requests.isEmpty)
    }

    /// Advances the fake clock by `seconds` for each answer, as a slow server would.
    private struct SlowTransport: HTTPTransport {
        let base: StandInTransport
        let clock: FakeClock
        let seconds: Double

        func data(for request: HTTPRequest) async throws(TransportError) -> HTTPResponse {
            clock.sleep(.seconds(seconds))
            return try await base.data(for: request)
        }

        func download(
            _ url: URL, to file: URL, maximumBytes: Int64, progress: @escaping @Sendable (Double) -> Void
        ) async throws(TransportError) {
            try await base.download(url, to: file, maximumBytes: maximumBytes, progress: progress)
        }
    }

    @Test func oneDeadlineCoversEveryRedirectHop() async throws {
        let base = StandInTransport([
            "https://feeds.example.com/a": Self.redirect(to: "https://feeds.example.com/b"),
            "https://feeds.example.com/b": Self.redirect(to: "https://feeds.example.com/c"),
            "https://feeds.example.com/c": .body(Data("done".utf8)),
        ])
        // Each answer takes 20 fake seconds: the second hop starts with 10 of the 30 left, and a third would start past
        // the deadline, so it is never sent.
        let clock = FakeClock()
        let transport = PolicedTransport(
            base: SlowTransport(base: base, clock: clock, seconds: 20), gate: URLGate(hosts: ["feeds.example.com"]),
            pacer: clock.pacer(requestsPerSecond: 1), limits: (1_000_000, 30),
            redactor: SecretRedactor(secrets: []), secretHeaderNames: [], clock: { clock.now })
        do {
            _ = try await transport.data(for: HTTPRequest(url: Self.url("https://feeds.example.com/a")))
            Issue.record("the deadline did not hold")
        } catch {
            #expect(error == .timedOut)
        }
        #expect(base.requests.count == 2)
        // The second hop was given what was left of the deadline, not a fresh 30 seconds.
        #expect(base.requests[1].timeoutSeconds.map { $0 <= 10.5 } == true)
    }

    /// A store read once every 80 seconds, under a 30-second deadline: each request waits its turn and then has the whole
    /// deadline, a redirect's hop included (decision 1392).
    @Test func waitingForThePacersTurnDoesNotUseTheDeadline() async throws {
        let base = StandInTransport([
            "https://feeds.example.com/a": .body(Data("a".utf8)),
            "https://feeds.example.com/b": .body(Data("b".utf8)),
            "https://feeds.example.com/c": Self.redirect(to: "https://feeds.example.com/a"),
        ])
        let clock = FakeClock()
        let transport = PolicedTransport(
            base: base, gate: URLGate(hosts: ["feeds.example.com"]),
            pacer: clock.pacer(requestsPerSecond: 0.0125), limits: (1_000_000, 30),
            redactor: SecretRedactor(secrets: []), secretHeaderNames: [], clock: { clock.now })
        let start = clock.now
        for path in ["a", "b", "c"] {
            let response = try await transport.data(
                for: HTTPRequest(url: Self.url("https://feeds.example.com/\(path)")))
            #expect(response.status == 200)
        }
        #expect(base.requests.count == 4)
        #expect(base.requests.allSatisfy { ($0.timeoutSeconds ?? 0) > 29 })
        #expect(start.duration(to: clock.now) >= .seconds(239))
    }
}
