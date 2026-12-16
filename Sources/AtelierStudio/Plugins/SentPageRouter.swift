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
    static func read(
        jsonLD blocks: [String], pageURL: URL, manifest: PluginManifest, fetchedAt: Date
    ) -> PageProductReader.Reading {
        guard pageURL.scheme?.lowercased() == "https", URLGate.verdict(forLink: pageURL).isAllowed else {
            return .none("the page is not a public https address")
        }
        let gate = URLGate(hosts: manifest.network.hosts)
        let found = PageProductReader.read(
            blocks: blocks, pageURL: pageURL, source: manifest.id, fetchedAt: fetchedAt, gate: gate)
        guard case .product(var product) = found else { return found }
        product.pageURL = pageURL.absoluteString
        guard var feed = manifest.feed, !feed.fields.isEmpty,
            let node = PageProductReader.productNode(blocks: blocks, pageURL: pageURL),
            JSONSerialization.isValidJSONObject(["product": node]),
            let document = try? JSONSerialization.data(withJSONObject: ["product": node])
        else { return .product(product) }
        // The product node is the one record; the page's address is the page link unless the plugin maps one.
        feed.format = .json
        feed.rowPath = "product"
        feed.pagination = nil
        if feed.fields["pageURL"] == nil {
            feed.fields["pageURL"] = .spec(FieldSpec(constant: pageURL.absoluteString))
        }
        var accumulator = FeedTranslator.Accumulator(
            feed: feed, source: manifest.id, fetchedAt: fetchedAt, gate: gate, redactor: SecretRedactor(secrets: []),
            pageMode: true)
        accumulator.add(document, maxRecords: 1)
        guard let stub = accumulator.finish(paginationEnded: true).products.first else { return .product(product) }
        product = PageProductReader.merged(feed: stub, page: product)
        product.pageURL = pageURL.absoluteString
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
    public static func route(_ pages: [SentPage], dataDirectory: URL, now: Date) -> [UUID: String] {
        route(
            pages, plugins: PluginStore(dataDirectory: dataDirectory),
            suggestions: SuggestionStore(dataDirectory: dataDirectory), now: now)
    }

    public static func route(
        _ pages: [SentPage], plugins: PluginStore, suggestions: SuggestionStore, now: Date
    ) -> [UUID: String] {
        guard !pages.isEmpty, let installed = try? plugins.installed() else { return [:] }
        let readers = installed.filter { $0.manifest.tier == 1 && $0.manifest.feed?.pages?.from == .user }
        guard !readers.isEmpty else { return [:] }
        var notes: [UUID: String] = [:]
        var routed: [String: [(page: SentPage, product: CatalogProduct)]] = [:]
        for sent in pages {
            guard let url = QueuedProductPage.webURL(sent.page.finalURL) else { continue }
            let host = HostNames.normalized(url.host() ?? "")
            let claimers = readers.filter { $0.manifest.network.hosts.map(HostNames.normalized).contains(host) }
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
            guard sent.sentAt >= plugin.record.installedAt ?? plugin.record.acceptedAt else {
                refuse("the page was sent before the plugin was installed")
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
        let folder = suggestions.sourceFolder(id)
        let previous = PluginRunner.previousSnapshot(in: folder, source: id)
        var upserts: [CatalogProduct] = []
        for item in items where !upserts.contains(where: { $0.itemID == item.product.itemID }) {
            upserts.append(item.product)
        }
        let products = CatalogSnapshot.merged(previous: previous, upserts: upserts, deletes: [])
        var written = now
        while FileManager.default.fileExists(atPath: folder.appending(path: CatalogFileName.name(for: written)).path) {
            written = written.addingTimeInterval(1)
        }
        let header = CatalogHeader(
            source: id, termsVersion: current.manifest.terms.termsVersion, complete: false,
            terms: CatalogTerms(terms), fetchedAt: written)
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
        let refreshDays = SourceRegistry.loadInstalled(store: suggestions).source(id: id)?.terms.refreshDays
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
