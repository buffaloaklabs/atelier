import AtelierCore
import Foundation

/// The pages a bulk read would ask for: one for each address, with every product that shares it.
public struct SuggestionPagePlan: Sendable {
    public struct Page: Sendable {
        public var url: URL
        public var products: [SuggestionProduct]
    }

    public var pages: [Page] = []
    /// Products whose page has no `https` address on a host the plugin declares.
    public var outOfReach = 0

    /// `source`'s furniture with no usable size and no reading of its page that stands, in the index's order, the
    /// pages refused or not loaded before last (decision 2139). A product another source lists first is left out: its
    /// page is that source's, under that source's terms.
    static func make(
        source: String, products: [SuggestionProduct], sizes: [PageSizeRecord], attempts: [PageAttempt],
        refreshDays: Int?, gate: URLGate, now: Date
    ) -> SuggestionPagePlan {
        let known = SuggestionPageSizes(sizes)
        let tried = Dictionary(attempts.map { ($0.key, $0) }, uniquingKeysWith: { _, later in later })
        var plan = SuggestionPagePlan()
        var places: [String: Int] = [:]
        var again: Set<String> = []
        for product in products {
            guard let entry = product.sources.first, entry.source == source, product.kind != nil,
                product.size?.isMatchable(as: product.kind) != true, product.sizeVariants.isEmpty,
                known.record(for: product)?.pageURL != product.pageURL
            else { continue }
            let attempt = tried[PageSizeKey(entry)].flatMap { $0.pageURL == product.pageURL ? $0 : nil }
            if attempt?.stands(refreshDays: refreshDays, now: now) == true { continue }
            guard var parts = URLComponents(string: product.pageURL) else {
                plan.outOfReach += 1
                continue
            }
            parts.fragment = nil
            guard let url = parts.url, case .allowed = gate.verdict(forFetching: url) else {
                plan.outOfReach += 1
                continue
            }
            let address = url.absoluteString
            if attempt != nil { again.insert(address) }
            if let place = places[address] {
                plan.pages[place].products.append(product)
            } else {
                places[address] = plan.pages.count
                plan.pages.append(Page(url: url, products: [product]))
            }
        }
        plan.pages =
            plan.pages.filter { !again.contains($0.url.absoluteString) }
            + plan.pages.filter { again.contains($0.url.absoluteString) }
        return plan
    }
}

/// How a bulk read went so far, and how it ended.
public struct SuggestionPageSizeSummary: Sendable, Equatable {
    public enum Status: Sendable, Equatable {
        case finished, stoppedAtLimit, interrupted
        /// The source was removed or its terms no longer allow it; why, in words.
        case withdrawn(String)
        /// The store refused, or stopped answering; why, in words.
        case stopped(String)
    }

    public var status = Status.finished
    /// Pages the plan holds.
    public var planned = 0
    /// Pages asked for.
    public var asked = 0
    /// Pages read whole.
    public var read = 0
    /// Pages read that gave a size, and the products that got one.
    public var sized = 0
    public var productsSized = 0
    public var withoutSize = 0
    /// Pages `robots.txt` keeps out, or that redirect to one it does.
    public var disallowed = 0
    public var gone = 0
    public var refused = 0
    public var failed = 0
    /// What went wrong with a `robots.txt`.
    public var troubles: [String] = []

    /// Pages dealt with, one way or another.
    public var done: Int { sized + withoutSize + disallowed + gone + refused + failed }
}

/// Reads the sizes of one source's products from their own pages, in bulk (decisions 2139 to 2142): one page at a time
/// through `PluginPageAccess`, each page's HTML alone read by `ProductPageHTML`, `ListingParser` and
/// `SuggestionPageSizeReading`, the app's own reading, into the app's own `page-sizes.json`. Every page is kept as
/// soon as it is read, so a pass that stops anywhere is gone on with by the next. No model is called.
public struct SuggestionPageSizePass: Sendable {
    /// Pages in a row that do not load, or that all lead to one other address, before the store is taken for down or
    /// for turning visits away.
    static let maximumFailuresInARow = 5
    static let throttleWait = 60.0
    static let maximumThrottleWait = 600.0

    private let store: SuggestionStore
    private let source: String
    private let access: PluginPageAccess
    private let limit: Int?
    private let sleep: @Sendable (Duration) async throws -> Void
    private let now: @Sendable () -> Date

    public init(
        store: SuggestionStore, source: String, access: PluginPageAccess, limit: Int? = nil,
        sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) },
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.store = store
        self.source = source
        self.access = access
        self.limit = limit
        self.sleep = sleep
        self.now = now
    }

    /// Why a source's pages may not be read in bulk under `terms`, its effective ones; `nil` when they may.
    public static func refusal(of source: String, terms: SuggestionSourceTerms) -> String? {
        if !terms.mayStoreProducts {
            return "The terms of \(source) do not allow keeping its products, so no page of it is read."
        }
        switch terms.automatedAccess {
        case .allowed: return nil
        case .feed:
            return "The terms of \(source) allow automated access to its feed alone, so its pages are not read in bulk."
        case .none:
            return "The terms of \(source) allow no automated access, so its pages are not read in bulk."
        }
    }

    /// The pages to read now.
    public func plan() throws(SuggestionStoreError) -> SuggestionPagePlan {
        SuggestionPagePlan.make(
            source: source, products: try store.products(), sizes: try store.pageSizes(),
            attempts: try store.pageAttempts(),
            refreshDays: SourceRegistry.loadInstalled(store: store).source(id: source)?.terms.refreshDays,
            gate: access.gate, now: now())
    }

    /// Reads `plan`'s pages, telling `progress` after each.
    public func run(
        _ plan: SuggestionPagePlan, progress: @Sendable (SuggestionPageSizeSummary) -> Void = { _ in }
    ) async throws(SuggestionStoreError) -> SuggestionPageSizeSummary {
        var summary = SuggestionPageSizeSummary()
        summary.planned = plan.pages.count
        var listed = ListedEntries()
        var throttles = 0
        var failures = 0
        var detour: (address: String, count: Int) = ("", 0)
        var leftOut = 0
        for page in plan.pages {
            if Task.isCancelled { return summary.ending(.interrupted) }
            if let limit, summary.asked >= limit { return summary.ending(.stoppedAtLimit) }
            if let why = withdrawal() { return summary.ending(.withdrawn(why)) }
            let isAllowed = await access.robots.allows(page.url)
            if Task.isCancelled { return summary.ending(.interrupted) }
            summary.troubles += await access.robots.takeTroubles()
            guard isAllowed else {
                // A `robots.txt` that could not be read keeps its whole host out this time; other hosts go on.
                if await access.robots.isUnreadable(page.url) {
                    leftOut += 1
                    continue
                }
                summary.disallowed += 1
                progress(summary)
                continue
            }
            summary.asked += 1
            var answer = await fetch(page.url)
            if case .throttled(let wait) = answer {
                throttles += 1
                var why: String?
                if throttles > 1 {
                    why = "The store asked for fewer requests a second time (429)."
                } else if wait > Self.maximumThrottleWait {
                    why = "The store asked for fewer requests (429), and for a longer wait than this reading makes."
                } else {
                    do { try await sleep(.seconds(wait)) } catch { return summary.ending(.interrupted) }
                    answer = await fetch(page.url)
                    if case .throttled = answer { why = "The store asked for fewer requests a second time (429)." }
                }
                if let why {
                    // Asked for last next time, so one page cannot stop every run at the same place.
                    if withdrawal() == nil {
                        summary.failed += 1
                        try store.recordPage(sizes: [], attempts: attempts(page.products, .failed), listed: &listed)
                    }
                    return summary.ending(.stopped(why))
                }
            }
            summary.troubles += await access.robots.takeTroubles()
            // Asked again after the page: a source removed meanwhile keeps nothing of it.
            if let why = withdrawal() { return summary.ending(.withdrawn(why)) }
            var stop: SuggestionPageSizeSummary.Status?
            switch answer {
            case .canceled, .throttled: return summary.ending(.interrupted)
            case .page(let read, let target):
                failures = 0
                summary.read += 1
                let move = PageMove(from: page.url, to: target)
                let listing = ProductPageHTML.listing(of: read)
                let time = now()
                let sizes = page.products.compactMap { product in
                    move.isStillAbout(product, page: read, listing: listing)
                        ? SuggestionPageSizeReading.record(from: listing, product: product, readAt: time) : nil
                }
                let found = Set(sizes.map(\.key))
                let rest = attempts(
                    page.products.filter { product in
                        !product.sources.prefix(1).contains { found.contains(PageSizeKey($0)) }
                    }, .noSize)
                summary.productsSized += try store.recordPage(sizes: sizes, attempts: rest, listed: &listed)
                if sizes.isEmpty { summary.withoutSize += 1 } else { summary.sized += 1 }
                // One that leads to a product, as several variants lead to theirs, is no detour: a wall shows none.
                let isDetour = sizes.isEmpty && move.isElsewhere && PageMove.product(on: read) == nil
                let elsewhere = isDetour ? target : nil
                stop = Self.detouring(to: elsewhere, &detour)
            case .unreadableRobots:
                // Nothing is known of the page, so it is asked for again, after the others.
                failures += 1
                leftOut += 1
                summary.failed += 1
                try store.recordPage(sizes: [], attempts: attempts(page.products, .failed), listed: &listed)
                if failures >= Self.maximumFailuresInARow {
                    stop = .stopped("\(failures) pages in a row led to a host whose robots.txt could not be read.")
                }
            case .disallowed(let target):
                summary.disallowed += 1
                try store.recordPage(sizes: [], attempts: attempts(page.products, .disallowed), listed: &listed)
                stop = Self.detouring(to: target, &detour)
            case .gone:
                failures = 0
                summary.gone += 1
                try store.recordPage(sizes: [], attempts: attempts(page.products, .gone), listed: &listed)
            case .refused(let why):
                summary.refused += 1
                try store.recordPage(sizes: [], attempts: attempts(page.products, .refused), listed: &listed)
                stop = .stopped(why)
            case .failed(let why):
                failures += 1
                summary.failed += 1
                try store.recordPage(sizes: [], attempts: attempts(page.products, .failed), listed: &listed)
                if failures >= Self.maximumFailuresInARow {
                    stop = .stopped("\(failures) pages in a row did not load; the last: \(why)")
                }
            }
            progress(summary)
            if let stop { return summary.ending(stop) }
        }
        if leftOut > 0 {
            return summary.ending(.stopped("\(leftOut) pages were left, as their host's robots.txt could not be read."))
        }
        return summary.ending(.finished)
    }

    // MARK: Internals

    private enum Answer {
        /// The page, and the address it was redirected to, if it was.
        case page(ProductPage, URL?)
        /// `robots.txt` does not allow the address it redirects to.
        case disallowed(URL?)
        /// It redirects to a host whose `robots.txt` could not be read.
        case unreadableRobots
        case gone, canceled
        case refused(String)
        case failed(String)
        case throttled(wait: Double)
    }

    private func fetch(_ url: URL) async -> Answer {
        let response: HTTPResponse
        do throws(TransportError) {
            response = try await access.pages.data(for: HTTPRequest(url: url, headers: ["Accept": "text/html"]))
        } catch {
            let target = await access.hops.takeLast()
            if await access.robots.takeRefusedRedirect() {
                if let target, await access.robots.isUnreadable(target) { return .unreadableRobots }
                return .disallowed(target)
            }
            if error == .canceled || Task.isCancelled { return .canceled }
            return .failed(error.description)
        }
        let target = await access.hops.takeLast()
        func header(_ name: String) -> String? {
            response.headers.first { $0.key.lowercased() == name }?.value
        }
        switch response.status {
        case 200..<300: break
        case 401, 403: return .refused("The store refused a page (\(response.status)).")
        case 404, 410: return .gone
        case 429:
            return .throttled(wait: Self.wait(asked: header("retry-after"), now: now()))
        default: return .failed("The server answered with status \(response.status).")
        }
        let page = ProductPageHTML.page(
            response.body, contentType: header("content-type"), address: (target ?? url).absoluteString)
        if page.refusal != nil { return .refused("The store answered with a page that refuses automated visits.") }
        return .page(page, target)
    }

    /// The seconds a `Retry-After` asks for, a number or a date, at least `throttleWait`; one that cannot be read is
    /// longer than any wait made here.
    static func wait(asked: String?, now: Date) -> Double {
        guard let asked = asked?.trimmingCharacters(in: .whitespaces), !asked.isEmpty else { return throttleWait }
        if let seconds = Double(asked) { return seconds.isFinite ? max(seconds, throttleWait) : .infinity }
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.timeZone = TimeZone(identifier: "GMT")
        format.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
        guard let date = format.date(from: asked) else { return .infinity }
        return max(date.timeIntervalSince(now), throttleWait)
    }

    /// Counts pages in a row that lead to one other address, `nil` for a page that did not: a wall that turns visits
    /// away under a name of its own looks like this.
    private static func detouring(
        to target: URL?, _ detour: inout (address: String, count: Int)
    ) -> SuggestionPageSizeSummary.Status? {
        guard let target else {
            detour = ("", 0)
            return nil
        }
        let address = "\(target.host() ?? "")\(target.path())"
        detour = address == detour.address ? (address, detour.count + 1) : (address, 1)
        guard detour.count >= maximumFailuresInARow else { return nil }
        return .stopped("\(detour.count) pages in a row led to the same other page of the store.")
    }

    private func attempts(_ products: [SuggestionProduct], _ outcome: PageAttempt.Outcome) -> [PageAttempt] {
        let time = now()
        return products.compactMap { product in
            product.sources.first.map {
                PageAttempt(
                    source: $0.source, itemID: $0.itemID, pageURL: product.pageURL, outcome: outcome, readAt: time)
            }
        }
    }

    /// Why the pass may no longer read its source, as `SuggestionIndexPass` asks (decision 1593); `nil` while it may.
    private func withdrawal() -> String? {
        guard let terms = SourceRegistry.loadInstalled(store: store).source(id: source)?.terms else {
            return "The source \(source) was removed meanwhile, so the reading stopped."
        }
        return Self.refusal(of: source, terms: terms) == nil
            ? nil : "The terms of \(source) became stricter meanwhile, so the reading stopped."
    }
}

extension SuggestionPageSizeSummary {
    fileprivate func ending(_ status: Status) -> SuggestionPageSizeSummary {
        var ended = self
        ended.status = status
        return ended
    }
}

/// Where a product's page led (decision 2139): a product no longer sold often redirects to a category's page, the home
/// page or its successor, whose sizes are not its own.
enum PageMove: Equatable {
    /// The page asked for, its host or a tracking parameter aside.
    case same
    /// The same page with part of its query lost, such as the variant: the size shown may be another variant's.
    case lostQuery
    case elsewhere(losesQuery: Bool)

    /// Query keys that say where a visit came from, never what it shows.
    private static let trackingKeys: Set<String> = [
        "ref", "referrer", "source", "src", "campaign", "medium", "gclid", "fbclid", "msclkid", "srsltid", "cid",
        "cjevent", "cjdata", "affid", "aff", "affiliate",
    ]

    var isElsewhere: Bool {
        if case .elsewhere = self { return true }
        return false
    }

    init(from url: URL, to target: URL?) {
        guard let target else {
            self = .same
            return
        }
        func path(_ url: URL) -> Substring {
            let path = url.path()[...]
            return path.hasSuffix("/") ? path.dropLast() : path
        }
        func query(_ url: URL) -> Set<URLQueryItem> {
            let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
            return Set(
                items.filter { item in
                    let key = item.name.lowercased()
                    return !key.hasPrefix("utm_") && !Self.trackingKeys.contains(key)
                })
        }
        let losesQuery = !query(url).isSubset(of: query(target))
        if path(url) == path(target) {
            self = losesQuery ? .lostQuery : .same
        } else {
            self = .elsewhere(losesQuery: losesQuery)
        }
    }

    /// The page's own product record; `nil` for a list of products, a home page or a wall.
    static func product(on page: ProductPage) -> [String: Any]? {
        let nodes = page.jsonLD.compactMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) }
            .flatMap(ListingParser.flatten)
        return ListingParser.chooseProductNode(
            nodes: nodes, canonical: page.canonicalURL.flatMap(ProductIdentifier.canonicalURL), address: page.finalURL)
    }

    /// Whether the page read still shows `product`: after a move to another address, only when the page's own product
    /// record has its name or its item ID, and the item ID alone when part of the query was lost, since every variant
    /// has the product's name.
    func isStillAbout(_ product: SuggestionProduct, page: ProductPage, listing: ProductListing) -> Bool {
        let losesQuery: Bool
        switch self {
        case .same: return true
        case .lostQuery: losesQuery = true
        case .elsewhere(let loses): losesQuery = loses
        }
        func words(_ name: String) -> [Substring] {
            name.lowercased().split { !$0.isLetter && !$0.isNumber }
        }
        guard let node = Self.product(on: page) else { return false }
        if !losesQuery, let name = ListingParser.text(node["name"]), !words(name).isEmpty,
            words(name) == words(product.name)
        {
            return true
        }
        let itemID = product.sources.first?.itemID
        return [node["sku"], node["productID"]].contains { value in
            ListingParser.text(value).map { $0 == itemID } ?? false
        }
    }
}
