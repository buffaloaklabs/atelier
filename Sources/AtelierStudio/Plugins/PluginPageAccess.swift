import Foundation

/// How a plugin's product pages are read in bulk (decision 2139): its declared hosts only, each host's `robots.txt`
/// first and for every redirect, and one request at a time at the plugin's own pace, never above one a second.
public struct PluginPageAccess: Sendable {
    static let maximumRequestsPerSecond = 1.0
    static let maximumPageBytes: Int64 = 10_000_000

    let gate: URLGate
    let robots: CrawlRobots
    let hops: PageHops
    let pages: PolicedTransport
}

/// Asks `robots.txt` about each redirect of a page, and remembers where the last one led.
actor PageHops: FetchHopChecking {
    private let robots: CrawlRobots
    private var last: URL?

    init(robots: CrawlRobots) { self.robots = robots }

    func refusal(forHop url: URL, hop: Int) async -> String? {
        if let why = await robots.refusal(forHop: url, hop: hop) { return why }
        if hop > 0 { last = url }
        return nil
    }

    /// The address the page fetched since the last call was redirected to, if it was.
    func takeLast() -> URL? {
        defer { last = nil }
        return last
    }
}

extension PluginStore {
    /// The access to `id`'s pages over `base`, from its verified manifest; `nil` when `id` has no trust record, as a
    /// catalog file placed by hand has none, so no host or pace is declared for it.
    public func pageAccess(
        for id: String, base: any HTTPTransport,
        now: @escaping @Sendable () -> ContinuousClock.Instant = { .now },
        sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) }
    ) throws(PluginInstallError) -> PluginPageAccess? {
        guard try readTrust().plugins[id] != nil else { return nil }
        let manifest = try verify(id).manifest
        var limits = PluginManifestValidator.effectiveLimits(manifest.network)
        limits.requestsPerSecond = min(limits.requestsPerSecond, PluginPageAccess.maximumRequestsPerSecond)
        limits.maxBytes = min(limits.maxBytes, PluginPageAccess.maximumPageBytes)
        let gate = URLGate(hosts: manifest.network.hosts)
        // One pacer for the pages and `robots.txt` alike.
        let pacer = RequestPacer(requestsPerSecond: limits.requestsPerSecond, now: now, sleep: sleep)
        func policed(_ hopCheck: (any FetchHopChecking)?) -> PolicedTransport {
            PolicedTransport(
                base: base, gate: gate, pacer: pacer, limits: (limits.maxBytes, limits.timeoutSeconds),
                redactor: SecretRedactor(secrets: []), secretHeaderNames: [], hopCheck: hopCheck)
        }
        let robots = CrawlRobots(transport: policed(nil), limits: limits)
        let hops = PageHops(robots: robots)
        return PluginPageAccess(gate: gate, robots: robots, hops: hops, pages: policed(hops))
    }
}
