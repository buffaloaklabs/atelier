import AtelierCore
import Foundation

/// Two made-up catalog plugins installed into a data directory for screenshots (`--catalogs-demo`, decision 954): the
/// hosts are under `example.com`, the products are made up, the network is a `StandInTransport` and the secrets are in
/// memory, so nothing reaches the network, the login keychain or the owner's plugins.
///
/// - `example-furniture` ("Example Furniture") requires a credit, declares a secret setting nobody has entered and a
///   plain one, and was run two days ago. The run had a made-up secret of its own; the pane's secret store holds none,
///   so the pane shows the token as still needed.
/// - `example-home` ("Example Home") was run 35 days ago, so its 30-day listings expired five days ago, within its seven-day removal deadline: expired but kept.
///
/// Both plugins' products are indexed into `suggestions`, beside whatever the store already holds. Each is installed from
/// its own folder under `demo-plugin-sources/`, which stays as its recorded origin, so `publishUpdate(of:in:)` can write
/// a new version there for Update… to read (`--catalogs-update`, decision 1033).
public enum CatalogsDemo {
    struct Plugin {
        var id: String
        var name: String
        var host: String
        var attribution: String?
        var settings: [PluginSetting]
        /// How many days before `now` the plugin last ran.
        var ranDaysAgo: Int
        var products: [(id: String, name: String, category: String, size: [Double], price: String)]
    }

    static let plugins: [Plugin] = [
        Plugin(
            id: "example-furniture", name: "Example Furniture", host: "feeds.example.com",
            attribution: "Products from Example Furniture",
            settings: [
                PluginSetting(key: "feedToken", label: "Feed token", secret: true, required: true),
                PluginSetting(key: "storeID", label: "Store number", secret: false, required: false),
            ],
            ranDaysAgo: 2,
            products: [
                ("EF-1", "Example Harbor Sofa", "Furniture > Living Room > Sofas", [84, 37, 34], "1899.00 USD"),
                ("EF-2", "Example Cloud Sofa", "Furniture > Living Room > Sofas", [90, 40, 32], "2499.00 USD"),
                ("EF-3", "Example Slim Sofa", "Furniture > Living Room > Sofas", [80, 34, 33], "1299.00 USD"),
                ("EF-4", "Example Wing Chair", "Furniture > Living Room > Accent Chairs", [31, 33, 38], "749.00 USD"),
            ]),
        Plugin(
            id: "example-home", name: "Example Home", host: "feeds.example.com", attribution: nil, settings: [],
            ranDaysAgo: 35,
            products: [
                ("EH-1", "Example Home Lawson Sofa", "Furniture > Living Room > Sofas", [86, 37, 33], "1599.00 USD"),
                ("EH-2", "Example Home Track Sofa", "Furniture > Living Room > Sofas", [87, 38, 33], "999.00 USD"),
            ]),
    ]

    /// Installs both plugins into `dataDirectory`'s plugin store as an owner who accepted them, runs each over its
    /// stand-in network at its own time and indexes the products into `suggestions`.
    public static func install(into dataDirectory: URL, suggestions: SuggestionStore, now: Date) throws {
        let store = PluginStore(dataDirectory: dataDirectory)
        for plugin in plugins {
            let ran = now.addingTimeInterval(-Double(plugin.ranDaysAgo) * 86_400)
            let folder = sourceFolder(plugin.id, in: dataDirectory)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try ContractCoding.encoder.encode(manifest(plugin)).write(to: folder.appending(path: "plugin.json"))
            let installer = PluginInstaller(
                store: store, fetcher: StandInSourceFetcher(), now: { ran }, suggestionStore: suggestions)
            let plan = try runBlocking { try await installer.prepare(.folder(folder)) }
            _ = try installer.accept(plan)
            let transport = StandInTransport(["https://\(plugin.host)/\(plugin.id).csv": .body(Data(csv(plugin).utf8))])
            // The run had its secrets; the pane's own store holds none, so it still shows them as needed.
            let secrets = InMemoryPluginSecrets()
            for setting in plugin.settings where setting.secret {
                try secrets.save("a-made-up-demo-secret", plugin: plugin.id, key: setting.key)
            }
            let runner = PluginRunner(
                store: suggestions, plugins: store, transport: transport, secrets: secrets, now: { ran },
                sleep: { _ in })
            _ = try runBlocking { try await runner.run(plugin.id) }
            _ = try CatalogIndexer.index(
                plugin.id, store: suggestions, registry: SourceRegistry.loadInstalled(store: suggestions), now: ran)
        }
    }

    /// Where plugin `id` is installed from: `<dataDirectory>/demo-plugin-sources/<id>/`.
    public static func sourceFolder(_ id: String, in dataDirectory: URL) -> URL {
        dataDirectory.appending(path: "demo-plugin-sources/\(id)", directoryHint: .isDirectory)
    }

    /// Writes version 1.1.0 of plugin `id` where it was installed from, as its source publishing a new version would:
    /// new terms (a later terms version, a removal deadline of three days in place of seven), one more declared host,
    /// `images.example.com`, and one more optional setting. Under it `example-home`'s listings, expired five days ago,
    /// are past their removal deadline, so the update's summary says it deletes them.
    public static func publishUpdate(of id: String, in dataDirectory: URL) throws {
        guard let plugin = plugins.first(where: { $0.id == id }) else {
            throw CocoaError(.fileNoSuchFile, userInfo: [NSFilePathErrorKey: id])
        }
        try ContractCoding.encoder.encode(updatedManifest(plugin)).write(
            to: sourceFolder(id, in: dataDirectory).appending(path: "plugin.json"))
    }

    static func updatedManifest(_ plugin: Plugin) -> PluginManifest {
        var manifest = manifest(plugin)
        manifest.version = "1.1.0"
        manifest.terms.termsVersion = "2026-12-15"
        manifest.terms.removalDeadlineDays = 3
        manifest.network.hosts.append("images.example.com")
        manifest.settings.append(PluginSetting(key: "region", label: "Region", secret: false, required: false))
        return manifest
    }

    static func manifest(_ plugin: Plugin) -> PluginManifest {
        PluginManifest(
            id: plugin.id, name: plugin.name, version: "1.0.0", license: "Apache-2.0 OR MIT",
            terms: PluginTerms(
                termsVersion: "2026-12-01", mayStoreProducts: true, mayKeepPhotos: false, mayKeepModels: false,
                mayShowInApp: true, refreshDays: 30, removalDeadlineDays: 7, automatedAccess: .feed,
                attribution: plugin.attribution),
            network: PluginNetwork(hosts: [plugin.host], requestsPerSecond: 1, maxBytes: 1_000_000, maxRecords: 1_000),
            settings: plugin.settings,
            feed: PluginFeed(
                url: "https://\(plugin.host)/\(plugin.id).csv", format: .csv, defaultUnit: .in,
                fields: [
                    "itemID": .column("id"), "name": .column("title"), "pageURL": .column("link"),
                    "category": .column("category"),
                    "offers.amount": .spec(FieldSpec(column: "price", pattern: "^([0-9.]+) [A-Z]{3}$", group: 1)),
                    "offers.currency": .spec(FieldSpec(column: "price", pattern: "([A-Z]{3})$", group: 1)),
                    "dimensions.width": .column("width"), "dimensions.depth": .column("depth"),
                    "dimensions.height": .column("height"),
                ]))
    }

    static func csv(_ plugin: Plugin) -> String {
        var lines = ["id,title,link,price,category,width,depth,height"]
        for product in plugin.products {
            let size = product.size.map { "\(Int($0)) in" }
            lines.append(
                [
                    product.id, product.name, "https://shop.example.com/p/\(product.id.lowercased())", product.price,
                    "\"\(product.category)\"",
                ].joined(separator: ",") + "," + size.joined(separator: ","))
        }
        return lines.joined(separator: "\n") + "\n"
    }

    /// Runs `body` to completion on this thread's behalf; the demo is built once at launch, before any window.
    private static func runBlocking<Result: Sendable>(
        _ body: @escaping @Sendable () async throws -> Result
    ) throws -> Result {
        let box = ResultBox<Result>()
        let done = DispatchSemaphore(value: 0)
        Task.detached {
            do { box.set(.success(try await body())) } catch { box.set(.failure(error)) }
            done.signal()
        }
        done.wait()
        return try box.get()
    }

    private final class ResultBox<Value: Sendable>: @unchecked Sendable {
        private let lock = NSLock()
        private var result: Swift.Result<Value, any Error>?
        func set(_ value: Swift.Result<Value, any Error>) { lock.withLock { result = value } }
        func get() throws -> Value { try lock.withLock { result }!.get() }
    }
}
