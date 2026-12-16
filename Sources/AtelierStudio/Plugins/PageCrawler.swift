import AtelierCore
import Foundation

/// Reads the product pages a feed or a sitemap lists, for the JSON-LD they carry (decision 943). Every request,
/// `robots.txt` included, goes through the one policed transport, so the declared hosts, the pace, the size and time
/// caps apply; a page request carries no header of the feed, so no secret reaches a page. A crawl cut short, or with a
/// page that could not be read, is never complete.
struct PageCrawler {
    let transport: any HTTPTransport
    let manifest: PluginManifest
    let feed: PluginFeed
    let pages: PluginPages
    let gate: URLGate
    let redactor: SecretRedactor
    let limits: (requestsPerSecond: Double, maxBytes: Int64, maxRecords: Int, timeoutSeconds: Double)
    let now: @Sendable () -> Date
    let limit: Int?
    let fetchedAt: Date
    let sitemapIndexSeen: Bool
    /// When the run began: the crawl shares the run's hour with the feed's own requests.
    let started: Date
    /// The page addresses the last snapshot had a product from: a page that now answers with no product record is
    /// not a page that never had one, so the crawl is not complete (decision 947).
    let previousPages: Set<String>

    /// What a crawl made of the pages `stubs` lists.
    func crawl(_ stubs: TranslationResult) async -> TranslationResult {
        var state = State(
            result: TranslationResult(), maxPages: min(pages.maxPages, PluginCeilings.maxCrawledPages),
            maxRecords: min(limits.maxRecords, limit ?? .max), started: started)
        state.result.problems = stubs.problems
        state.result.deletes = []
        var queue = stubs.products
        var complete = stubs.reachedEnd

        if sitemapIndexSeen {
            var pagesOfIndex: [CatalogProduct] = []
            for sitemap in queue {
                guard state.canRequest(now: now()) else {
                    complete = false
                    state.note("The crawl reached its limit before every sitemap was read.")
                    break
                }
                switch await fetchSitemap(sitemap.pageURL, state: &state) {
                case .urls(let urls): pagesOfIndex.append(contentsOf: urls)
                case .failed: complete = false
                }
            }
            queue = pagesOfIndex
        }

        var robots: [String: RobotsRules] = [:]
        var index = 0
        while index < queue.count {
            let stub = queue[index]
            index += 1
            if state.result.products.count >= state.maxRecords {
                state.result.stoppedAtMaximum = true
                complete = false
                break
            }
            guard state.canRequest(now: now()) else {
                complete = false
                state.note("The crawl reached its limit with \(queue.count - index + 1) pages unread.")
                break
            }
            guard let url = URL(string: stub.pageURL), gate.verdict(forFetching: url).isAllowed else {
                state.note("A page is on a host the plugin did not declare; skipped.")
                state.countInvalid()
                state.unreadPages += 1
                continue
            }
            let host = HostNames.normalized(url.host ?? "")
            if robots[host] == nil {
                robots[host] = await fetchRobots(for: url, state: &state)
                // The robots request counted; the page may now be over the limit.
                guard state.canRequest(now: now()) else {
                    complete = false
                    state.note("The crawl reached its limit with \(queue.count - index + 1) pages unread.")
                    break
                }
            }
            let encodedPath = url.path(percentEncoded: true)
            let path =
                (encodedPath.isEmpty ? "/" : encodedPath) + (url.query(percentEncoded: true).map { "?" + $0 } ?? "")
            if robots[host]?.allows(path) == false {
                state.note("robots.txt does not allow a page; skipped.")
                continue
            }
            await read(stub, url: url, state: &state)
        }
        // A page that could not be read leaves its product unseen, however few pages that is.
        state.result.reachedEnd = complete && !state.result.stoppedAtMaximum && state.unreadPages == 0
        if state.suppressed > 0 { state.result.problems.append("\(state.suppressed) more problems are not listed.") }
        return state.result
    }

    // MARK: State

    private struct State {
        var result: TranslationResult
        let maxPages: Int
        let maxRecords: Int
        let started: Date
        var requests = 0
        /// Pages and `robots.txt` files that could not be read, and pages that lost a product they once had.
        var unreadPages = 0
        var suppressed = 0
        var seen: Set<String> = []

        func canRequest(now: Date) -> Bool {
            requests < maxPages && now.timeIntervalSince(started) <= PluginCeilings.maxRunSeconds
        }

        mutating func note(_ text: String) {
            guard result.problems.count < FeedTranslator.maximumProblems else {
                suppressed += 1
                return
            }
            result.problems.append(text)
        }

        mutating func countInvalid() {
            result.rows += 1
            result.invalidRows += 1
        }
    }

    // MARK: Requests

    private func get(_ url: URL, state: inout State) async -> HTTPResponse? {
        state.requests += 1
        do {
            return try await transport.data(
                for: HTTPRequest(url: url, maximumBytes: limits.maxBytes, timeoutSeconds: limits.timeoutSeconds))
        } catch {
            state.note("A page could not be fetched: \(redactor.redact(error.description))")
            state.unreadPages += 1
            return nil
        }
    }

    /// The `robots.txt` of `page`'s host: missing means everything is allowed, and any other trouble means nothing is.
    private func fetchRobots(for page: URL, state: inout State) async -> RobotsRules {
        guard var components = URLComponents(url: page, resolvingAgainstBaseURL: false) else { return .refuseAll }
        components.path = "/robots.txt"
        components.query = nil
        guard let url = components.url else { return .refuseAll }
        guard let response = await get(url, state: &state) else { return .refuseAll }
        switch response.status {
        case 200: return RobotsRules(parsing: String(decoding: response.body.prefix(500_000), as: UTF8.self))
        case 404, 410: return .allowAll
        default:
            state.note("robots.txt answered with status \(response.status), so no page of its host is read.")
            state.unreadPages += 1
            return .refuseAll
        }
    }

    private enum SitemapReading {
        case urls([CatalogProduct])
        case failed
    }

    private func fetchSitemap(_ address: String, state: inout State) async -> SitemapReading {
        guard let url = URL(string: address), gate.verdict(forFetching: url).isAllowed else {
            state.note("A sitemap is on a host the plugin did not declare; skipped.")
            return .failed
        }
        guard let response = await get(url, state: &state), response.status == 200 else {
            state.note("A sitemap could not be read.")
            return .failed
        }
        if address.lowercased().hasSuffix(".gz") || response.body.starts(with: [0x1F, 0x8B]) {
            state.note("A sitemap is gzip-compressed, which is not read; use its uncompressed address.")
            return .failed
        }
        if Int64(response.body.count) > PluginManifestValidator.documentLimit(manifest.network) {
            state.note("A sitemap is larger than the document limit.")
            return .failed
        }
        var nested = FeedFetcherSupport.sitemapAccumulator(
            feed: feed, manifest: manifest, fetchedAt: fetchedAt, gate: gate, redactor: redactor)
        nested.add(response.body, maxRecords: limits.maxRecords)
        if nested.sawSitemapIndex {
            state.note("A sitemap lists other sitemaps; only one level is read.")
            return .failed
        }
        let result = nested.finish(paginationEnded: true)
        return result.reachedEnd ? .urls(result.products) : .failed
    }

    private func read(_ stub: CatalogProduct, url: URL, state: inout State) async {
        guard let response = await get(url, state: &state) else {
            state.countInvalid()
            return
        }
        guard response.status == 200 else {
            state.note("A page answered with status \(response.status); skipped.")
            state.countInvalid()
            state.unreadPages += 1
            return
        }
        let html = String(decoding: response.body, as: UTF8.self)
        switch PageProductReader.read(
            html: html, pageURL: url, source: manifest.id, fetchedAt: fetchedAt, gate: gate)
        {
        case .none(let why):
            if previousPages.contains(stub.pageURL) {
                state.note(
                    "A page that had a product answered with none (\(why)); the product is kept and the crawl is incomplete."
                )
                state.unreadPages += 1
            } else {
                state.note("A page was skipped: \(why).")
            }
        case .product(let found):
            state.result.rows += 1
            let product = PageProductReader.merged(feed: stub, page: found)
            if let size = CatalogWriter.lineBytes(of: product), size > CatalogReader.maximumLineBytes {
                state.note("A page's product is \(size) bytes as a catalog line, over the limit; skipped.")
                state.result.invalidRows += 1
                return
            }
            guard state.seen.insert(product.itemID).inserted else {
                state.note("The item \(product.itemID) is listed twice; the first is kept.")
                return
            }
            state.result.products.append(product)
        }
    }
}

/// Builds the accumulator that reads a nested sitemap.
enum FeedFetcherSupport {
    static func sitemapAccumulator(
        feed: PluginFeed, manifest: PluginManifest, fetchedAt: Date, gate: URLGate, redactor: SecretRedactor
    ) -> FeedTranslator.Accumulator {
        FeedTranslator.Accumulator(
            feed: feed, source: manifest.id, fetchedAt: fetchedAt, gate: gate, redactor: redactor, pageMode: true)
    }
}
