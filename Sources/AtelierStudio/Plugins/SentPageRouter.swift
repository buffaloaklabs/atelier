import AtelierCore
import Foundation

/// A page the owner sent to Drawing Room, as Send to Drawing Room captured it: nothing is fetched to read it.
public struct SentPage: Sendable {
    public var id: UUID
    public var page: ProductPage
    public var sentAt: Date

    public init(id: UUID, page: ProductPage, sentAt: Date) {
        self.id = id
        self.page = page
        self.sentAt = sentAt
    }
}

/// Reads a sent page for a `from: "user"` plugin (decision 999): the page's JSON-LD product through
/// `PageProductReader`, with the plugin's mappings read over that product as a JSON record and winning where they give
/// a value. Nothing is fetched.
enum SentPageReader {
    /// The page's address without its query, fragment or credentials (decision 1002): what a sent page is kept under,
    /// so a session token or an address in the query never reaches a catalog file, and one page sent twice with other
    /// tracking is one product. The product node's own `url` takes the same form (decision 1031).
    static func canonical(_ url: URL) -> URL? {
        guard case .canonicalURL(let text)? = ProductIdentifier.canonicalURL(url.absoluteString) else { return nil }
        return URL(string: text)
    }

    /// The product node's own address (decision 1031): its `url`, resolved against the page and in `canonical`'s form,
    /// when it is https on the page's own host and port and a public address; `nil` otherwise, and the page's canonical
    /// address stands.
    static func productAddress(of node: [String: Any]?, page: URL) -> URL? {
        guard let text = ListingParser.text(node?["url"]),
            let absolute = ListingParser.absolute(text, base: page.absoluteString),
            let found = URL(string: absolute), let address = canonical(found), address.scheme == "https",
            let host = address.host(), let pageHost = page.host(),
            HostNames.normalized(host) == HostNames.normalized(pageHost), address.port == page.port,
            URLGate.verdict(forLink: address).isAllowed
        else { return nil }
        return address
    }

    static func read(
        jsonLD blocks: [String], pageURL: URL, manifest: PluginManifest, fetchedAt: Date
    ) -> PageProductReader.Reading {
        guard let pageURL = canonical(pageURL), pageURL.scheme == "https",
            URLGate.verdict(forLink: pageURL).isAllowed
        else {
            return .none("the page is not a public https address")
        }
        let gate = URLGate(hosts: manifest.network.hosts)
        let node = PageProductReader.productNode(blocks: blocks, pageURL: pageURL)
        // The product's own address where the site states one on this host, else the page's (decision 1031).
        let address = productAddress(of: node, page: pageURL) ?? pageURL
        let found = PageProductReader.read(
            blocks: blocks, pageURL: pageURL, address: address, source: manifest.id, fetchedAt: fetchedAt, gate: gate)
        guard case .product(var product) = found else { return found }
        product.pageURL = address.absoluteString
        guard var feed = manifest.feed, !feed.fields.isEmpty, let node,
            JSONSerialization.isValidJSONObject(["product": node]),
            let document = try? JSONSerialization.data(withJSONObject: ["product": node])
        else { return .product(product) }
        // The product node is the one record; its address is the page link unless the plugin maps one.
        feed.format = .json
        feed.rowPath = "product"
        feed.pagination = nil
        if feed.fields["pageURL"] == nil {
            feed.fields["pageURL"] = .spec(FieldSpec(constant: address.absoluteString))
        }
        var accumulator = FeedTranslator.Accumulator(
            feed: feed, source: manifest.id, fetchedAt: fetchedAt, gate: gate, redactor: SecretRedactor(secrets: []),
            pageMode: true)
        accumulator.add(document, maxRecords: 1)
        guard let stub = accumulator.finish(paginationEnded: true).products.first else { return .product(product) }
        product = PageProductReader.merged(feed: stub, page: product)
        product.pageURL = address.absoluteString
        return .product(product)
    }
}

/// Routes the pages the owner sends to the installed plugin that reads its site's pages (decision 999). A page goes to
/// a tier-1 plugin whose `feed.pages.from` is `user` and whose declared hosts hold the page's host, only when exactly
/// one installed plugin claims that host, its copy is the one accepted, it was installed before the page was sent, and
/// its terms keep products. The product is read from what was captured (no request is made), merged into the plugin's
/// catalog as an incomplete snapshot under its effective terms, and put in the suggestion index with no model. Each
/// page gets a sentence for the waiting list: added, or why not; a page no plugin claims gets none.
public enum SentPageRouter {
    /// The host whose sent pages a plugin reads: its `feed.url`'s, for a tier-1 `from: "user"` plugin, and `nil` for any
    /// other (decision 1003). Its other declared hosts (a photo host, a shared CDN) claim nothing.
    public static func claim(of manifest: PluginManifest) -> String? {
        guard manifest.tier == 1, let feed = manifest.feed, feed.pages?.from == .user,
            let host = URL(string: feed.url)?.host(), !host.isEmpty
        else { return nil }
        return HostNames.normalized(host)
    }

    public static func route(_ pages: [SentPage], dataDirectory: URL, now: Date) -> [UUID: String] {
        route(
            pages, plugins: PluginStore(dataDirectory: dataDirectory),
            suggestions: SuggestionStore(dataDirectory: dataDirectory), now: now)
    }

    public static func route(
        _ pages: [SentPage], plugins: PluginStore, suggestions: SuggestionStore, now: Date
    ) -> [UUID: String] {
        guard !pages.isEmpty, let installed = try? plugins.installed() else { return [:] }
        let readers = installed.filter { claim(of: $0.manifest) != nil }
        guard !readers.isEmpty else { return [:] }
        var notes: [UUID: String] = [:]
        var routed: [String: [(page: SentPage, product: CatalogProduct)]] = [:]
        for sent in pages {
            guard let url = QueuedProductPage.webURL(sent.page.finalURL) else { continue }
            let host = HostNames.normalized(url.host() ?? "")
            let claimers = readers.filter { claim(of: $0.manifest) == host }
            guard let plugin = claimers.first else { continue }
            let name = plugin.manifest.name
            guard claimers.count == 1 else {
                let names = claimers.map(\.manifest.name).sorted()
                notes[sent.id] =
                    "Not added to a catalog: \(names.dropLast().joined(separator: ", ")) and \(names.last ?? "") "
                    + "both read pages from \(host)."
                continue
            }
            func refuse(_ why: String) { notes[sent.id] = "Not added to \(name)'s catalog: \(why)." }
            guard plugin.intact else {
                refuse("it changed since you accepted it")
                continue
            }
            guard sent.sentAt >= plugin.record.pageReaderSince ?? plugin.record.acceptedAt else {
                refuse("the page was sent before the plugin read this site's pages")
                continue
            }
            guard plugin.record.tightenings.effectiveTerms(of: plugin.manifest.terms).mayStoreProducts else {
                refuse("its terms do not keep products")
                continue
            }
            switch SentPageReader.read(
                jsonLD: sent.page.jsonLD, pageURL: url, manifest: plugin.manifest, fetchedAt: sent.sentAt)
            {
            case .none(let why): refuse(why)
            case .product(let product): routed[plugin.manifest.id, default: []].append((sent, product))
            }
        }
        for (id, items) in routed {
            guard let plugin = readers.first(where: { $0.manifest.id == id }) else { continue }
            let name = plugin.manifest.name
            let outcome = merge(items, into: plugin, plugins: plugins, suggestions: suggestions, now: now)
            for item in items {
                notes[item.page.id] =
                    outcome.map { "Not added to \(name)'s catalog: \($0)." } ?? "Added to \(name)'s catalog."
            }
        }
        return notes
    }

    /// Writes `items` into the plugin's catalog and the index; `nil` when it did, else why not.
    private static func merge(
        _ items: [(page: SentPage, product: CatalogProduct)], into plugin: InstalledPlugin, plugins: PluginStore,
        suggestions: SuggestionStore, now: Date
    ) -> String? {
        let id = plugin.manifest.id
        let lock: PluginLock
        do { lock = try plugins.lockPlugin(id) } catch {
            if case .busy = error { return "a run or an update of it was under way; send the page again" }
            return error.description
        }
        defer { lock.release() }
        guard let current = try? plugins.verify(id), current.record.treeSHA256 == plugin.record.treeSHA256 else {
            return "it changed since you accepted it"
        }
        let terms = current.record.tightenings.effectiveTerms(of: current.manifest.terms)
        // Checked again under the lock: a `tighten --no-store` since the page was read keeps it out (decision 1003).
        guard terms.mayStoreProducts else { return "its terms do not keep products" }
        let folder = suggestions.sourceFolder(id)
        // From the last snapshot only what the index still lists for this source within its grace, with when each was
        // fetched, so the purge reaches the catalog file and nothing past the removal deadline is carried forward
        // (decision 1002).
        let registry = SourceRegistry.loadInstalled(store: suggestions)
        let grace = registry.graceDays(of: id)
        var fetched: [String: Date] = [:]
        for product in (try? suggestions.products()) ?? [] {
            for entry in product.sources where entry.source == id && !entry.isPastGrace(at: now, graceDays: grace) {
                if let date = entry.fetchedAt { fetched[entry.itemID] = date }
            }
        }
        let previous = PluginRunner.previousSnapshot(in: folder, source: id).filter { fetched[$0.itemID] != nil }
        var upserts: [CatalogProduct] = []
        for item in items where !upserts.contains(where: { $0.itemID == item.product.itemID }) {
            upserts.append(item.product)
        }
        let products = CatalogSnapshot.merged(previous: previous, upserts: upserts, deletes: [])
        // The header's fetch time is the oldest its products carry, never the time of collection, so indexing the
        // file can expire a product early and never restamps one as fresh (decision 1002).
        let kept = Set(products.map(\.itemID))
        let times =
            previous.compactMap { kept.contains($0.itemID) ? fetched[$0.itemID] : nil } + items.map(\.page.sentAt)
        let oldest = times.min() ?? now
        var written = now
        while FileManager.default.fileExists(atPath: folder.appending(path: CatalogFileName.name(for: written)).path) {
            written = written.addingTimeInterval(1)
        }
        let header = CatalogHeader(
            source: id, termsVersion: current.manifest.terms.termsVersion, complete: false,
            terms: CatalogTerms(terms), fetchedAt: oldest)
        do {
            let data = try CatalogWriter.encode(header: header, products: products)
            guard CatalogReader.read(data, expectedSource: id).products.count == products.count else {
                return "its catalog did not read back whole"
            }
            try CatalogWriter.write(data, to: folder.appending(path: CatalogFileName.name(for: written)))
            _ = try CatalogFileName.prune(in: folder, keeping: PluginRunner.filesKept)
        } catch {
            return "its catalog could not be written (\(error.localizedDescription))"
        }
        // Indexed with no model and nothing dropped, each product stamped by when its page was sent (decision 999).
        let refreshDays =
            SourceRegistry.loadInstalled(store: suggestions).source(id: id)?.terms.refreshDays ?? terms.refreshDays
        do {
            try suggestions.updateProducts { existing in
                var index = existing
                for item in items {
                    let stamp = SourceStamp(
                        fetchedAt: item.page.sentAt, refreshDays: refreshDays,
                        termsVersion: current.manifest.terms.termsVersion)
                    index = SuggestionNormalizer.normalize(
                        [FeedRecord(item.product)], source: id, into: index, seenAt: item.page.sentAt,
                        complete: false, stamp: stamp)
                }
                return index
            }
        } catch {
            return "it was kept in the catalog but not indexed (\(error.description))"
        }
        return nil
    }
}
