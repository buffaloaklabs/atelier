import AtelierCore
import AtelierStudio
import Foundation

/// A made-up catalog plugin for tests (decision 935): its manifest, its feed and the stand-in network that serves it,
/// built from a few parameters, so a test installs it, runs it and indexes it in a few lines.
///
/// Everything is made up. The host is under `example.com`, the products have no photos, and nothing here names a real
/// merchant or reaches the network: `transport()` is a `StandInTransport`. The feed's columns are `id`, `title`,
/// `link`, `price`, `category`, `width`, `depth` and `height`, and the manifest maps each of them.
public struct MockCatalogPlugin: Sendable {
    /// One row of the mock's feed. A `nil` size or price leaves its column empty.
    public struct Product: Sendable, Equatable {
        public var id: String
        public var name: String
        public var category: String
        public var width: Double?
        public var depth: Double?
        public var height: Double?
        public var price: String?

        /// `category` is a category path as a store writes it, such as `Furniture > Living Room > Sofas`; sizes are
        /// in inches and `price` is written as in the feed, such as `1899.00 USD`.
        public init(
            id: String, name: String, category: String = "Furniture > Living Room > Sofas", width: Double? = 86,
            depth: Double? = 38, height: Double? = 31, price: String? = "1899.00 USD"
        ) {
            self.id = id
            self.name = name
            self.category = category
            self.width = width
            self.depth = depth
            self.height = height
            self.price = price
        }
    }

    public var id: String
    public var name: String
    public var host: String
    public var products: [Product]
    /// What the manifest's terms allow shown and kept; the mock keeps no photos.
    public var mayShowInApp = true
    /// How many days its products are kept before they expire, or `nil` for never.
    public var refreshDays: Int? = 30
    /// The credit its terms require near its products, or `nil` for none (decision 951).
    public var attribution: String?
    /// Settings the manifest declares. The feed's address names none, so a run needs none of their values, but a
    /// required one is reported missing by the pane and the CLI.
    public var settings: [PluginSetting] = []

    public init(
        id: String = "mock-catalog", name: String = "Mock Catalog", host: String = "feeds.example.com",
        products: [Product] = [
            Product(id: "MC-1", name: "Example Mock Sofa"),
            Product(id: "MC-2", name: "Example Mock Armchair", category: "Furniture > Living Room > Accent Chairs"),
        ]
    ) {
        self.id = id
        self.name = name
        self.host = host
        self.products = products
    }

    /// The address its feed is served at.
    public var feedAddress: String { "https://\(host)/products.csv" }

    /// The feed as CSV text.
    public var csv: String {
        func size(_ value: Double?) -> String { value.map { "\($0.formatted(.number.grouping(.never))) in" } ?? "" }
        func field(_ text: String) -> String {
            text.contains(where: { ",\"\n".contains($0) })
                ? "\"" + text.replacingOccurrences(of: "\"", with: "\"\"") + "\"" : text
        }
        var lines = ["id,title,link,price,category,width,depth,height"]
        for product in products {
            lines.append(
                [
                    product.id, product.name, "https://\(host)/products/\(product.id.lowercased())",
                    product.price ?? "", product.category, size(product.width), size(product.depth),
                    size(product.height),
                ].map(field).joined(separator: ","))
        }
        return lines.joined(separator: "\n") + "\n"
    }

    /// The manifest: a tier-1 plugin that maps the feed's columns, reaching only `host`.
    public var manifest: PluginManifest {
        PluginManifest(
            id: id, name: name, version: "1.0.0", license: "Apache-2.0 OR MIT",
            terms: PluginTerms(
                termsVersion: "2026-12-01", mayStoreProducts: true, mayKeepPhotos: false, mayKeepModels: false,
                mayShowInApp: mayShowInApp, refreshDays: refreshDays, automatedAccess: .feed,
                attribution: attribution),
            network: PluginNetwork(hosts: [host], requestsPerSecond: 10, maxBytes: 1_000_000, maxRecords: 1_000),
            settings: settings,
            feed: PluginFeed(
                url: feedAddress, format: .csv, defaultUnit: .in,
                fields: [
                    "itemID": .column("id"), "name": .column("title"), "pageURL": .column("link"),
                    "category": .column("category"),
                    "offers.amount": .spec(FieldSpec(column: "price", pattern: "^([0-9.]+) [A-Z]{3}$", group: 1)),
                    "offers.currency": .spec(FieldSpec(column: "price", pattern: "([A-Z]{3})$", group: 1)),
                    "dimensions.width": .column("width"), "dimensions.depth": .column("depth"),
                    "dimensions.height": .column("height"),
                ]))
    }

    /// A stand-in network that serves the feed at `feedAddress`, plus `extra` stubs.
    public func transport(extra: [String: StandInTransport.Stub] = [:]) -> StandInTransport {
        var stubs = extra
        stubs[feedAddress] = .body(Data(csv.utf8))
        return StandInTransport(stubs)
    }

    /// Writes the plugin as a folder, `plugin.json` and `tests/basic/feed.csv`, in a new subfolder of `parent`, and
    /// returns it.
    @discardableResult
    public func write(in parent: URL) throws -> URL {
        let folder = parent.appending(path: id, directoryHint: .isDirectory)
        let cases = folder.appending(path: "tests/basic", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: cases, withIntermediateDirectories: true)
        try ContractCoding.encoder.encode(manifest).write(to: folder.appending(path: "plugin.json"))
        try Data(csv.utf8).write(to: cases.appending(path: "feed.csv"))
        return folder
    }

    /// A new temporary folder for a test; the caller removes it.
    public static func temporaryFolder(_ name: String = "mock-catalog") throws -> URL {
        let url = FileManager.default.temporaryDirectory.appending(
            path: "\(name)-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// Installs the plugin into `dataDirectory`'s plugin store as an owner who accepts it, then runs it once over its
    /// stand-in network, so its catalog file is under `suggestions/sources/<id>/` ready for `suggestions index`.
    /// `scratch` is where the plugin folder is written first. Returns the run's summary.
    @discardableResult
    public func installAndRun(
        dataDirectory: URL, scratch: URL, at fetched: Date = Date(timeIntervalSince1970: 1_797_315_300),
        transport: StandInTransport? = nil
    ) async throws -> PluginRunSummary {
        let folder = try write(in: scratch)
        let plugins = PluginStore(dataDirectory: dataDirectory)
        let installer = PluginInstaller(store: plugins, fetcher: StandInSourceFetcher(), now: { fetched })
        _ = try installer.accept(try await installer.prepare(.folder(folder)))
        let runner = PluginRunner(
            store: SuggestionStore(dataDirectory: dataDirectory), plugins: plugins,
            transport: transport ?? self.transport(), secrets: InMemoryPluginSecrets(), now: { fetched },
            sleep: { _ in })
        return try await runner.run(id)
    }
}
