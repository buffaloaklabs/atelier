import AtelierCore
import Foundation

/// Reads the product pages a feed or a sitemap lists, for the JSON-LD they carry (decision 943). Every request,
/// `robots.txt` included, goes through the run's policed transports, which share one pace, so the declared hosts, the pace, the size and time
/// caps apply; a page request carries no header of the feed, so no secret reaches a page. A crawl cut short, or with a
/// page that could not be read, is never complete.
struct PageCrawler {
    let transport: any HTTPTransport
    /// Fetches the pages: `transport`'s policy, and each redirect's target held to `robots` too (decision 1588).
    let pageTransport: any HTTPTransport
    let robots: CrawlRobots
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
    /// The page addresses the last snapshot had a product from, each with that product's item ID: a page that now answers
    /// with no product record is not a page that never had one, so the crawl is not complete (decision 947), and one whose
    /// address names a variant keeps its ID (decision 2021).
    let previousPages: [String: String]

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
                state.note("The crawl reached its limit with \(Self.pages(queue.count - index + 1)) unread.")
                break
            }
            guard let url = URL(string: stub.pageURL), gate.verdict(forFetching: url).isAllowed else {
                state.note("A page is on a host the plugin did not declare; skipped.")
                state.countInvalid()
                state.unreadPages += 1
                continue
            }
            let allowed = await robots.allows(url)
            await countRobots(state: &state)
            // A robots.txt request counts; the page may now be over the limit.
            guard state.canRequest(now: now()) else {
                complete = false
                state.note("The crawl reached its limit with \(Self.pages(queue.count - index + 1)) unread.")
                break
            }
            if !allowed {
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
        /// The `robots.txt` requests among the crawl's, as `CrawlRobots` counts them.
        var robotsRequests = 0
        /// Pages and `robots.txt` files that could not be read, and pages that lost a product they once had.
        var unreadPages = 0
        var suppressed = 0
        var seen: Set<String> = []
        /// The item IDs kept from the last snapshot on a page whose record gives another.
        var kept: Set<String> = []

        func canRequest(now: Date) -> Bool {
            requests + robotsRequests < maxPages && now.timeIntervalSince(started) <= PluginCeilings.maxRunSeconds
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

    /// Counts the `robots.txt` requests made since the last call and notes each that could not be read.
    private func countRobots(state: inout State) async {
        state.robotsRequests = await robots.requests
        for trouble in await robots.takeTroubles() {
            state.note(redactor.redact(trouble))
            state.unreadPages += 1
        }
    }

    private enum PageReading {
        case response(HTTPResponse)
        case failed
        /// It redirects to an address `robots.txt` does not allow, and is skipped as such a page is.
        case disallowed
    }

    private func getPage(_ url: URL, state: inout State) async -> PageReading {
        state.requests += 1
        do {
            let response = try await pageTransport.data(
                for: HTTPRequest(url: url, maximumBytes: limits.maxBytes, timeoutSeconds: limits.timeoutSeconds))
            await countRobots(state: &state)
            return .response(response)
        } catch {
            await countRobots(state: &state)
            if await robots.takeRefusedRedirect() {
                state.note("robots.txt does not allow the address a page redirects to; skipped.")
                return .disallowed
            }
            state.note("A page could not be fetched: \(redactor.redact(error.description))")
            state.unreadPages += 1
            return .failed
        }
    }

    private func get(_ url: URL, state: inout State) async -> HTTPResponse? {
        state.requests += 1
        do {
            return try await transport.data(
                for: HTTPRequest(url: url, maximumBytes: limits.maxBytes, timeoutSeconds: limits.timeoutSeconds))
        } catch {
            state.note("A sitemap could not be fetched: \(redactor.redact(error.description))")
            state.unreadPages += 1
            return nil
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
        let response: HTTPResponse
        switch await getPage(url, state: &state) {
        case .response(let answered): response = answered
        case .disallowed: return
        case .failed:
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
            if previousPages[stub.pageURL] != nil {
                state.note(
                    "A page that had a product answered with none (\(why)); the product is kept and the crawl is incomplete."
                )
                state.unreadPages += 1
            } else {
                state.note("A page was skipped: \(why).")
            }
        case .product(let found):
            state.result.rows += 1
            var product = PageProductReader.merged(feed: stub, page: found)
            if stub.itemID.isEmpty { product.itemID = itemID(of: product, state: &state) }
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

    /// The item ID of a page's product when the feed maps none. A page whose address names a variant keeps the ID the last
    /// snapshot gave it, though its record's is another: an earlier build read the page's first record there, and the
    /// owner's pins, dismissals and page sizes are kept by that ID (decision 2021). A variant whose own ID is kept by
    /// another's page takes its address, so neither is dropped.
    private func itemID(of product: CatalogProduct, state: inout State) -> String {
        guard SelectionReader.queryValue("variant", in: product.pageURL) != nil else { return product.itemID }
        if let stored = previousPages[product.pageURL], !state.seen.contains(stored) {
            if stored != product.itemID { state.kept.insert(stored) }
            return stored
        }
        return state.kept.contains(product.itemID) ? product.pageURL : product.itemID
    }

    private static func pages(_ count: Int) -> String { "\(count) page\(count == 1 ? "" : "s")" }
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
