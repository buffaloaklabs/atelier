import AtelierCore
import Foundation

/// Reads a plugin's feed: its first request, then each next page its pagination names, every request through the one
/// policed transport (decisions 941 and 945). The first response failing stops the run with an error; a later one
/// failing ends it incomplete with a problem, so a partial read never stands as a complete snapshot.
struct FeedFetcher {
    let transport: any HTTPTransport
    /// Fetches the pages a crawl reads, each redirect held to `robots` (decision 1588).
    let pageTransport: any HTTPTransport
    let robots: CrawlRobots
    let manifest: PluginManifest
    let feed: PluginFeed
    let settings: ResolvedSettings
    let limits: (requestsPerSecond: Double, maxBytes: Int64, maxRecords: Int, timeoutSeconds: Double)
    let gate: URLGate
    let redactor: SecretRedactor
    let secretHeaderNames: Set<String>
    let now: @Sendable () -> Date
    let limit: Int?
    let fetchedAt: Date
    /// The pages the last snapshot had a product from, each with that product's item ID (decisions 947 and 2021).
    var previousPages: [String: String] = [:]

    /// Where a paginated feed has got to: the offset or page number to ask for next, and the tokens already used.
    private struct Cursor {
        var number: Int
        var tokens: Set<String> = []
    }

    /// What follows a page.
    private enum Next {
        case ended
        case incomplete(String)
        case request(URL, PluginJSON?)
    }

    func fetch() async throws(PluginRunError) -> TranslationResult {
        func redacted(_ text: String) -> String { redactor.redact(text) }
        guard let firstURL = URL(string: settings.substitute(url: feed.url)) else {
            throw .unreadableFeed("the feed's address does not read")
        }
        let baseHost = HostNames.normalized(firstURL.host ?? "")
        var baseHeaders: [String: String] = [:]
        for (name, value) in feed.headers { baseHeaders[name] = settings.substitute(header: value) }
        let isPost = feed.method == .post
        if isPost, !baseHeaders.keys.contains(where: { $0.lowercased() == "content-type" }) {
            baseHeaders["Content-Type"] = "application/json"
        }
        let pagination = feed.pagination
        var cursor = Cursor(number: pagination?.type == .page ? (pagination?.start ?? 1) : 0)
        var accumulator = FeedTranslator.Accumulator(
            feed: feed, source: manifest.id, fetchedAt: fetchedAt, gate: gate, redactor: redactor,
            pageMode: feed.pages != nil)
        let maxRecords = min(limits.maxRecords, limit ?? .max)
        let started = now()
        let documentLimit = PluginManifestValidator.documentLimit(manifest.network)

        var current: (url: URL, body: PluginJSON?) = (firstURL, feed.body.map { settings.substitute(body: $0) })
        if let pagination, pagination.type == .offset || pagination.type == .page {
            var items = [(pagination.param ?? "", String(cursor.number), true)]
            if let size = pagination.size, let sizeParam = pagination.sizeParam {
                items.append((sizeParam, String(size), true))
            }
            current = try place(items, pagination: pagination, in: current.url, body: current.body)
        }
        var seen: Set<String> = [Self.key(current.url, current.body)]
        var pagesRead = 0
        var ended = false

        while true {
            let first = pagesRead == 0
            // A failure on the first page is the run's; on a later one it ends the run incomplete.
            func fail(_ error: PluginRunError) throws(PluginRunError) {
                if first { throw error }
                accumulator.note("Page \(pagesRead + 1): \(redacted(error.description)) The run is incomplete.")
            }
            var headers = baseHeaders
            if HostNames.normalized(current.url.host ?? "") != baseHost {
                headers = headers.filter { !secretHeaderNames.contains($0.key.lowercased()) }
            }
            let request = HTTPRequest(
                url: current.url, method: isPost ? "POST" : "GET", headers: headers,
                body: try? current.body?.requestBody(), maximumBytes: limits.maxBytes,
                timeoutSeconds: limits.timeoutSeconds)
            let response: HTTPResponse
            do {
                response = try await transport.data(for: request)
            } catch {
                try fail(.fetchFailed(redacted(error.description)))
                break
            }
            guard response.status == 200 else {
                try fail(.fetchFailed("the server answered with status \(response.status)"))
                break
            }
            do { try PluginRunner.checkReadable(response.body, format: feed.format) } catch {
                try fail(error)
                break
            }
            var tree: RecordTree?
            if feed.format == .json || feed.format == .xml {
                if Int64(response.body.count) > documentLimit {
                    try fail(
                        .unreadableFeed("the response is larger than the document limit (\(documentLimit) bytes)."))
                    break
                }
                do { tree = try RecordTree.document(response.body, format: feed.format) } catch {
                    try fail(.unreadableFeed(redacted(error.description)))
                    break
                }
                if let message = errorMessage(in: tree) {
                    try fail(.fetchFailed("the server reported an error: \(message)"))
                    break
                }
            }
            let outcome = accumulator.add(response.body, maxRecords: maxRecords, tree: tree)
            pagesRead += 1
            if accumulator.result.stoppedAtMaximum || !outcome.readToEnd { break }
            if limit != nil, accumulator.result.products.count >= maxRecords { break }
            guard let pagination else {
                ended = true
                break
            }
            switch try next(
                after: response, tree: tree, records: outcome.records, current: current, cursor: &cursor,
                pagination: pagination)
            {
            case .ended: ended = true
            case .incomplete(let why): accumulator.note("\(why) The run is incomplete.")
            case .request(let url, let body):
                if pagesRead >= pagination.maxPages {
                    accumulator.note(
                        "The feed has more pages than maxPages (\(pagination.maxPages)). The run is incomplete.")
                } else if now().timeIntervalSince(started) > PluginCeilings.maxRunSeconds {
                    accumulator.note(
                        "The run took longer than \(Int(PluginCeilings.maxRunSeconds)) seconds. It is incomplete.")
                } else if !seen.insert(Self.key(url, body)).inserted {
                    accumulator.note("The feed's next page is one already read. The run is incomplete.")
                } else {
                    current = (url, body)
                    continue
                }
            }
            break
        }
        let result = accumulator.finish(paginationEnded: ended)
        guard let pages = feed.pages else { return result }
        return await PageCrawler(
            transport: transport, pageTransport: pageTransport, robots: robots, manifest: manifest, feed: feed,
            pages: pages, gate: gate, redactor: redactor,
            limits: limits, now: now, limit: limit, fetchedAt: fetchedAt, sitemapIndexSeen: accumulator.sawSitemapIndex,
            started: started, previousPages: previousPages
        ).crawl(result)
    }

    private static func key(_ url: URL, _ body: PluginJSON?) -> String {
        url.absoluteString + (body.flatMap { try? $0.requestBody() }.map { String(decoding: $0, as: UTF8.self) } ?? "")
    }

    /// The request after a page, or that the feed ended or cannot go on.
    private func next(
        after response: HTTPResponse, tree: RecordTree?, records: Int, current: (url: URL, body: PluginJSON?),
        cursor: inout Cursor, pagination: PluginPagination
    ) throws(PluginRunError) -> Next {
        switch pagination.type {
        case .linkHeader:
            guard let header = response.headers.first(where: { $0.key.lowercased() == "link" })?.value,
                let target = LinkHeader.next(in: header)
            else { return .ended }
            return try followed(target, from: current)
        case .nextURLPath:
            guard let target = pathText(pagination.path, in: tree) else { return .ended }
            return try followed(target, from: current)
        case .offset, .page:
            var total: Int?
            if pagination.type == .offset, let text = pathText(pagination.totalPath, in: tree) {
                guard let number = Int(text) else {
                    return .incomplete("The total at totalPath (\"\(text.prefix(20))\") is not a whole number.")
                }
                total = number
            }
            if let total {
                // The total says whether more remain, whatever the page's length: advance by what was read.
                let reached = cursor.number + records
                if reached >= total { return .ended }
                guard records > 0 else {
                    return .incomplete(
                        "The server gave no records at offset \(cursor.number) but its total is \(total).")
                }
                cursor.number = reached
            } else {
                guard records > 0, pagination.size.map({ records >= $0 }) ?? true else { return .ended }
                cursor.number += pagination.type == .offset ? records : 1
            }
            let placed = try place(
                [(pagination.param ?? "", String(cursor.number), true)], pagination: pagination, in: current.url,
                body: current.body)
            return .request(placed.0, placed.1)
        case .token:
            guard let token = pathText(pagination.tokenPath, in: tree) else { return .ended }
            guard cursor.tokens.insert(token).inserted else {
                return .incomplete("The server gave the same page token twice.")
            }
            let placed = try place(
                [(pagination.param ?? "", token, false)], pagination: pagination, in: current.url, body: current.body)
            return .request(placed.0, placed.1)
        }
    }

    // MARK: Helpers

    /// The request for a next address the server named: relative to the current one, and never a POST body to another
    /// host, since the body may carry a secret.
    private func followed(_ target: String, from current: (url: URL, body: PluginJSON?)) throws(PluginRunError) -> Next
    {
        guard let url = URL(string: target, relativeTo: current.url)?.absoluteURL else {
            return .incomplete("The next address does not read.")
        }
        if feed.method == .post, HostNames.normalized(url.host ?? "") != HostNames.normalized(current.url.host ?? "") {
            return .incomplete("The next address is on another host, and a POST body is not sent there.")
        }
        return .request(url, current.body)
    }

    /// Writes each `(name, value, isNumber)` into the query of `url` or the body, as the pagination says.
    private func place(
        _ items: [(String, String, Bool)], pagination: PluginPagination, in url: URL, body: PluginJSON?
    ) throws(PluginRunError) -> (URL, PluginJSON?) {
        if pagination.in == .body {
            var written = body ?? .object([:])
            for (name, value, isNumber) in items {
                guard let path = try? RecordPath(name),
                    case let names = path.steps.compactMap({ step -> String? in
                        if case .name(let text) = step { text } else { nil }
                    }), names.count == path.steps.count, !names.isEmpty
                else { throw .unreadableFeed("a pagination target does not read as a body path") }
                written = written.setting(names, to: isNumber ? .number(Double(value) ?? 0) : .string(value))
            }
            return (url, written)
        }
        guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            throw .unreadableFeed("the feed's address does not read")
        }
        // The query stays as written: a value already percent-encoded (`%2B`) is not decoded and encoded again.
        var query = components.percentEncodedQueryItems ?? []
        for (name, value, _) in items {
            let item = URLQueryItem(name: SecretRedactor.urlEncoded(name), value: SecretRedactor.urlEncoded(value))
            if let index = query.firstIndex(where: { $0.name == item.name }) {
                query[index] = item
            } else {
                query.append(item)
            }
        }
        components.percentEncodedQueryItems = query
        guard let placed = components.url else { throw .unreadableFeed("the feed's address does not read") }
        return (placed, body)
    }

    private func pathText(_ path: String?, in tree: RecordTree?) -> String? {
        guard let path, let tree, let parsed = try? RecordPath(path) else { return nil }
        return parsed.strings(in: tree).first { !$0.isEmpty }
    }

    /// A response's own report of an error, read at `errorPath`: the first message in it, redacted and cut short.
    private func errorMessage(in tree: RecordTree?) -> String? {
        guard let path = feed.errorPath, let tree, let parsed = try? RecordPath(path) else { return nil }
        let found = parsed.nodes(in: tree).filter { !$0.isEmpty }
        guard let first = found.first else { return nil }
        let message = Self.firstMessage(in: first) ?? "an error with no message"
        return String(PlainText.oneLine(redactor.redact(message)).prefix(200))
    }

    private static func firstMessage(in node: RecordTree) -> String? {
        switch node {
        case .scalar(let text): text
        case .array(let items): items.lazy.compactMap { firstMessage(in: $0) }.first
        case .object(let fields):
            fields["message"].flatMap { firstMessage(in: $0) } ?? fields["#text"].flatMap { firstMessage(in: $0) }
        case .null: nil
        }
    }
}

extension RecordTree {
    /// Whether the node holds nothing: null, empty text, an empty array or object.
    var isEmpty: Bool {
        switch self {
        case .null: true
        case .scalar(let text): text.isEmpty
        case .array(let items): items.allSatisfy(\.isEmpty)
        case .object(let fields): fields.isEmpty
        }
    }
}
