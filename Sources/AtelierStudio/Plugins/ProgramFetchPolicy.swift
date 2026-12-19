import AtelierCore
import Foundation
import Synchronization

/// Judges one hop of a request after the `URLGate` has: why it may not be fetched, or `nil`.
public protocol FetchHopChecking: Sendable {
    /// Why `url`, hop `hop` of a request (0 the first, then each redirect), may not be fetched; `nil` when it may.
    func refusal(forHop url: URL, hop: Int) async -> String?
}

/// What a program's fetches are held to beyond the gate (decisions 1152 and 1153), for one run.
///
/// - `robots.txt`: before any address of a host is fetched for the program, the host reads that host's `robots.txt`
///   once a run, as the tier-1 crawler does (`RobotsRules.reading`): a 404 or 410 allows everything, and any other
///   status or a failed request allows nothing of that host for the rest of the run. A disallowed address is refused.
///   A `robots.txt` the program fetches itself fills the same cache. Never checked: `robots.txt` itself, an address a
///   `Sitemap` line of a `robots.txt` read in the run names, and the manifest's feed addresses (`program.feeds`).
/// - `automatedAccess: feed`: the first hop of a fetch must be `robots.txt`, a feed address (the same host and path,
///   any query), or an address an earlier answer to such a fetch gave, whole and absolute in its body or headers
///   (`\/`, `/`, `&` and `&amp;` read as written out). A redirect the server answers with is followed, the
///   answer having given it. `none` allows nothing.
/// - `allowed`: everything the gate and `robots.txt` allow.
public final class ProgramFetchPolicy: FetchHopChecking {
    public let access: CatalogTerms.AutomatedAccess
    private let feeds: [URL]
    private let gate: URLGate
    private let robotsTransport: any HTTPTransport
    private let redactor: SecretRedactor

    private struct Robots {
        var rules: RobotsRules
        /// Why nothing of the host is fetched, when its `robots.txt` could not be read.
        var failure: String?
    }

    private struct State {
        var robots: [String: Robots] = [:]
        var sitemaps: Set<String> = []
        var given: Set<String> = []
    }

    private let state = Mutex(State())

    /// `feeds` are the manifest's `program.feeds` with their `{key}` slots filled from `settings`; `robotsTransport`
    /// fetches a `robots.txt` the program has not, under the same gate and pace as its own fetches.
    public init(
        access: CatalogTerms.AutomatedAccess, manifest: PluginManifest, settings: ResolvedSettings,
        robotsTransport: any HTTPTransport, redactor: SecretRedactor
    ) {
        self.access = access
        self.feeds = (manifest.program?.feeds ?? []).compactMap { URL(string: settings.substitute(url: $0)) }
        self.gate = URLGate(hosts: manifest.network.hosts)
        self.robotsTransport = robotsTransport
        self.redactor = redactor
    }

    /// The policed transport a program's fetches go through, judging every redirect by the run's `ProgramFetchPolicy`,
    /// and that policy, whose own `robots.txt` requests share the gate and the pace (decisions 1152 and 1153).
    static func transport(
        base: any HTTPTransport, manifest: PluginManifest, access: CatalogTerms.AutomatedAccess,
        settings: ResolvedSettings, redactor: SecretRedactor, sleep: @escaping @Sendable (Duration) async throws -> Void
    ) -> (PolicedTransport, ProgramFetchPolicy) {
        let limits = PluginManifestValidator.effectiveLimits(manifest.network)
        let gate = URLGate(hosts: manifest.network.hosts)
        let pacer = RequestPacer(requestsPerSecond: limits.requestsPerSecond, sleep: sleep)
        let robots = PolicedTransport(
            base: base, gate: gate, pacer: pacer, limits: (limits.maxBytes, limits.timeoutSeconds),
            redactor: redactor, secretHeaderNames: ["*"])
        let policy = ProgramFetchPolicy(
            access: access, manifest: manifest, settings: settings, robotsTransport: robots, redactor: redactor)
        let policed = PolicedTransport(
            base: base, gate: gate, pacer: pacer, limits: (limits.maxBytes, limits.timeoutSeconds),
            redactor: redactor, secretHeaderNames: ["*"], allowsPost: manifest.program?.allowsPost ?? false,
            hopCheck: policy)
        return (policed, policy)
    }

    // MARK: Judging

    public func refusal(forHop url: URL, hop: Int) async -> String? {
        guard access != .none else { return "the terms allow no automated access" }
        if Self.isRobots(url) || isFeed(url) { return nil }
        let key = url.absoluteString
        if access == .feed, hop == 0, !state.withLock({ $0.given.contains(key) }) {
            return "the terms allow only the source's feed, and this address is neither one of the manifest's "
                + "program.feeds nor one the feed's answers gave"
        }
        if state.withLock({ $0.sitemaps.contains(key) }) { return nil }
        let robots = await robots(for: url)
        if let failure = robots.failure { return failure }
        if !robots.rules.allows(RobotsRules.path(of: url)) {
            return "robots.txt of \(Self.shown(url)) does not allow this address"
        }
        return nil
    }

    // MARK: Learning from answers

    /// Reads what an answer delivered to the program tells the policy: a `robots.txt`'s rules and sitemaps, and under
    /// `feed` access the addresses a feed answer gives.
    func learn(from response: HTTPResponse, for url: URL) {
        if Self.isRobots(url) {
            let host = Self.hostKey(url)
            let read = RobotsRules.reading(status: response.status, body: response.body)
            let entry =
                read.map { Robots(rules: $0, failure: nil) }
                ?? Robots(
                    rules: .refuseAll, failure: Self.statusFailure(url, status: response.status))
            state.withLock { state in
                state.robots[host] = entry
                for sitemap in read?.sitemaps ?? [] {
                    if let address = URL(string: sitemap) { state.sitemaps.insert(address.absoluteString) }
                }
            }
            return
        }
        guard access == .feed else { return }
        let found = Self.addresses(in: response).filter { gate.verdict(forFetching: $0).isAllowed }
        guard !found.isEmpty else { return }
        state.withLock { state in
            for address in found where state.given.count < PluginCeilings.programGivenAddresses {
                state.given.insert(address.absoluteString)
            }
        }
    }

    // MARK: robots.txt

    private func robots(for url: URL) async -> Robots {
        let host = Self.hostKey(url)
        if let known = state.withLock({ $0.robots[host] }) { return known }
        let entry: Robots
        if let address = RobotsRules.address(for: url) {
            do {
                let response = try await robotsTransport.data(for: HTTPRequest(url: address))
                if let rules = RobotsRules.reading(status: response.status, body: response.body) {
                    entry = Robots(rules: rules, failure: nil)
                    state.withLock { state in
                        for sitemap in rules.sitemaps {
                            if let address = URL(string: sitemap) { state.sitemaps.insert(address.absoluteString) }
                        }
                    }
                } else {
                    entry = Robots(rules: .refuseAll, failure: Self.statusFailure(url, status: response.status))
                }
            } catch {
                entry = Robots(
                    rules: .refuseAll,
                    failure:
                        "robots.txt of \(Self.shown(url)) could not be read (\(redactor.redact(error.description))), "
                        + "so no address of that host is fetched in this run")
            }
        } else {
            entry = Robots(rules: .refuseAll, failure: "robots.txt of this address's host has no address")
        }
        state.withLock { $0.robots[host] = $0.robots[host] ?? entry }
        return entry
    }

    private static func statusFailure(_ url: URL, status: Int) -> String {
        "robots.txt of \(shown(url)) answered with status \(status), so no address of that host is fetched in this run"
    }

    // MARK: Addresses

    static func isRobots(_ url: URL) -> Bool {
        url.path(percentEncoded: true) == "/robots.txt" && url.query(percentEncoded: true) == nil
    }

    /// The same host and path as one of the feed addresses; any query.
    private func isFeed(_ url: URL) -> Bool {
        feeds.contains { feed in
            feed.scheme?.lowercased() == url.scheme?.lowercased() && Self.hostKey(feed) == Self.hostKey(url)
                && (feed.port ?? 443) == (url.port ?? 443)
                && Self.pathOnly(feed) == Self.pathOnly(url)
        }
    }

    private static func pathOnly(_ url: URL) -> String {
        let path = url.path(percentEncoded: true)
        return path.isEmpty ? "/" : path
    }

    private static func hostKey(_ url: URL) -> String { HostNames.normalized(url.host(percentEncoded: false) ?? "") }

    private static func shown(_ url: URL) -> String {
        String(hostKey(url).unicodeScalars.filter { $0.isASCII && $0.value > 32 && $0.value < 127 }.prefix(100))
    }

    /// Every absolute `https` address written whole in an answer's headers and body.
    static func addresses(in response: HTTPResponse) -> [URL] {
        var text = String(decoding: response.body, as: UTF8.self)
        text += "\n" + response.headers.values.joined(separator: "\n")
        for (written, meant) in [("\\/", "/"), ("\\u002F", "/"), ("\\u002f", "/"), ("\\u0026", "&"), ("&amp;", "&")] {
            text = text.replacingOccurrences(of: written, with: meant)
        }
        let stops = CharacterSet.whitespacesAndNewlines.union(.controlCharacters)
            .union(CharacterSet(charactersIn: "\"'<>\\`^|{}"))
        var found: [URL] = []
        var searchStart = text.startIndex
        while let start = text.range(of: "https://", options: .caseInsensitive, range: searchStart..<text.endIndex) {
            var end = start.upperBound
            while end < text.endIndex, !text[end].unicodeScalars.contains(where: stops.contains) {
                end = text.index(after: end)
            }
            let raw = String(text[start.lowerBound..<end])
            let trimmed = String(raw.reversed().drop { ".,;:)]".contains($0) }.reversed())
            for candidate in Set([raw, trimmed]) {
                if let url = URL(string: candidate), url.host != nil { found.append(url) }
            }
            searchStart = end
        }
        return found
    }
}
