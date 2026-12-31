import Foundation

/// The `robots.txt` files of one crawl, each host's read once, before any page of it (decision 943): the crawler asks
/// about the address it is about to fetch, and the transport its pages go through asks about each redirect's target
/// (decision 1588), as a program's transport asks its `ProgramFetchPolicy`. The feed, the sitemaps and `robots.txt`
/// itself go through a transport that does not ask.
actor CrawlRobots: FetchHopChecking {
    /// Reads `robots.txt`: the run's policed transport, with no hop check of its own.
    private let transport: any HTTPTransport
    private let limits: (requestsPerSecond: Double, maxBytes: Int64, maxRecords: Int, timeoutSeconds: Double)
    private var rules: [String: RobotsRules] = [:]
    private var troubles: [String] = []
    /// The hosts whose `robots.txt` could not be read, so nothing of them is.
    private var unreadable: Set<String> = []
    private var refusedARedirect = false
    /// The `robots.txt` requests made, which count toward the crawl's pages.
    private(set) var requests = 0

    init(
        transport: any HTTPTransport,
        limits: (requestsPerSecond: Double, maxBytes: Int64, maxRecords: Int, timeoutSeconds: Double)
    ) {
        self.transport = transport
        self.limits = limits
    }

    /// Whether `url`'s host lets the crawl fetch it, its `robots.txt` read first: missing means everything is allowed,
    /// and any other trouble means nothing is.
    func allows(_ url: URL) async -> Bool {
        let host = HostNames.normalized(url.host ?? "")
        if rules[host] == nil { rules[host] = await read(for: url) }
        return rules[host]?.allows(RobotsRules.path(of: url)) == true
    }

    func refusal(forHop url: URL, hop: Int) async -> String? {
        guard hop > 0, await !allows(url) else { return nil }
        refusedARedirect = true
        return "robots.txt does not allow the address a page redirects to"
    }

    /// What was wrong with each `robots.txt` read since the last call.
    func takeTroubles() -> [String] {
        defer { troubles = [] }
        return troubles
    }

    /// Whether `url`'s host is kept out only because its `robots.txt` could not be read.
    func isUnreadable(_ url: URL) -> Bool { unreadable.contains(HostNames.normalized(url.host ?? "")) }

    /// Whether a redirect was refused since the last call.
    func takeRefusedRedirect() -> Bool {
        defer { refusedARedirect = false }
        return refusedARedirect
    }

    private func read(for page: URL) async -> RobotsRules {
        guard let url = RobotsRules.address(for: page) else { return .refuseAll }
        requests += 1
        do {
            let response = try await transport.data(
                for: HTTPRequest(url: url, maximumBytes: limits.maxBytes, timeoutSeconds: limits.timeoutSeconds))
            if let rules = RobotsRules.reading(status: response.status, body: response.body) { return rules }
            troubles.append("robots.txt answered with status \(response.status), so no page of its host is read.")
        } catch {
            troubles.append("robots.txt could not be fetched, so no page of its host is read: \(error.description)")
        }
        unreadable.insert(HostNames.normalized(page.host ?? ""))
        return .refuseAll
    }
}
