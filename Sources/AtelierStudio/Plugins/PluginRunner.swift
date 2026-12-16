import AtelierCore
import Foundation
import Synchronization

/// What a run wrote.
public struct PluginRunSummary: Sendable, Equatable {
    public var file: URL
    /// The products in the snapshot written.
    public var products: Int
    /// Products the snapshot lists that the one before did not.
    public var added: Int
    /// Products the one before listed that this does not.
    public var removed: Int
    /// Whether the feed was read to its end with most of its rows valid (decision 917).
    public var complete: Bool
    public var requests: Int
    public var bytes: Int64
    /// Rows skipped and fields dropped, each naming its line and free of every secret.
    public var problems: [String]
}

/// Why a run wrote nothing. Every text is redacted.
public enum PluginRunError: Error, Sendable, Equatable, CustomStringConvertible {
    case notInstalled(String)
    case changedSinceTrusted(String)
    case termsForbid(String)
    /// A required setting has no value; names its key.
    case settingMissing(String)
    case fetchFailed(String)
    case unreadableFeed(String)
    case nothingReadable(String)
    case storeFailed(String)

    public var description: String {
        switch self {
        case .notInstalled(let id): "No plugin \(id) is installed."
        case .changedSinceTrusted(let id):
            "The plugin \(id) changed since you accepted it, so it will not run. Remove it and install it again."
        case .termsForbid(let why): "The plugin's terms do not allow a run: \(why)"
        case .settingMissing(let key): "The setting \(key) has no value."
        case .fetchFailed(let why): "The feed could not be fetched: \(why)"
        case .unreadableFeed(let why): "The feed could not be read: \(why)"
        case .nothingReadable(let why): "The feed holds no product that reads: \(why)"
        case .storeFailed(let why): "The catalog could not be written: \(why)"
        }
    }
}

/// Runs a tier-1 plugin (decision 917): verifies its copy, fetches its feed under the host's policy, translates it and
/// writes a full merged snapshot as `suggestions/sources/<id>/<date>.catalog.jsonl`, which `suggestions index <id>`
/// reads like any catalog file. A run that cannot read the feed, or reads no valid product, writes nothing; a run that
/// did not reach the feed's end, or whose rows were mostly invalid, writes `complete: false`, which drops nothing.
public struct PluginRunner: Sendable {
    /// How many dated catalog files a source keeps.
    public static let filesKept = 3

    private let store: SuggestionStore
    private let plugins: PluginStore
    private let transport: any HTTPTransport
    private let secrets: any PluginSecretStore
    private let now: @Sendable () -> Date
    private let sleep: @Sendable (Duration) async throws -> Void

    public init(
        store: SuggestionStore, plugins: PluginStore, transport: any HTTPTransport, secrets: any PluginSecretStore,
        now: @escaping @Sendable () -> Date, sleep: @escaping @Sendable (Duration) async throws -> Void
    ) {
        self.store = store
        self.plugins = plugins
        self.transport = transport
        self.secrets = secrets
        self.now = now
        self.sleep = sleep
    }

    public func run(_ id: String, limit: Int? = nil) async throws(PluginRunError) -> PluginRunSummary {
        let installed: InstalledPlugin
        do { installed = try plugins.verify(id) } catch {
            switch error {
            case .notInstalled: throw .notInstalled(id)
            case .changedSinceTrusted: throw .changedSinceTrusted(id)
            default: throw .storeFailed(error.description)
            }
        }
        let manifest = installed.manifest
        let terms = installed.record.tightenings.effectiveTerms(of: manifest.terms)
        guard terms.mayStoreProducts else { throw .termsForbid("they do not allow keeping its products") }
        guard terms.automatedAccess != .none else { throw .termsForbid("they do not allow automated access") }
        guard let feed = manifest.feed else { throw .unreadableFeed("the plugin names no feed") }

        let settings = try resolveSettings(manifest)
        let redactor = SecretRedactor(secrets: settings.secretValues)
        func redacted(_ text: String) -> String { redactor.redact(text) }

        let limits = PluginManifestValidator.effectiveLimits(manifest.network)
        let counting = CountingTransport(base: transport)
        let policed = PolicedTransport(
            base: counting, gate: URLGate(hosts: manifest.network.hosts),
            pacer: RequestPacer(requestsPerSecond: limits.requestsPerSecond, sleep: sleep),
            limits: (limits.maxBytes, limits.timeoutSeconds), redactor: redactor,
            secretHeaderNames: Self.secretHeaderNames(feed, settings: settings, manifest: manifest))
        guard let url = URL(string: settings.substitute(url: feed.url)) else {
            throw .unreadableFeed("the feed's address does not read")
        }
        var headers: [String: String] = [:]
        for (name, value) in feed.headers { headers[name] = settings.substitute(header: value) }

        let response: HTTPResponse
        do {
            response = try await policed.data(
                for: HTTPRequest(
                    url: url, headers: headers, maximumBytes: limits.maxBytes, timeoutSeconds: limits.timeoutSeconds))
        } catch {
            throw .fetchFailed(redacted(error.description))
        }
        guard response.status == 200 else { throw .fetchFailed("the server answered with status \(response.status)") }
        try Self.checkReadable(response.body)

        let fetchedAt = now()
        let result = FeedTranslator.translate(
            response.body, feed: feed, source: id, fetchedAt: fetchedAt,
            maxRecords: min(limits.maxRecords, limit ?? .max),
            gate: URLGate(hosts: manifest.network.hosts), redactor: redactor)
        guard !result.products.isEmpty else {
            throw .nothingReadable(redacted(result.problems.first ?? "no row gave an item, a name and a page link"))
        }
        let complete =
            result.reachedEnd && !result.stoppedAtMaximum && limit == nil && result.invalidRows * 2 <= result.rows

        // The feed took time; the plugin may have been removed or its copy changed meanwhile, and a removed plugin's
        // late write must not bring its catalog folder back (decision 958).
        do { _ = try plugins.verify(id) } catch {
            switch error {
            case .notInstalled: throw .notInstalled(id)
            case .changedSinceTrusted: throw .changedSinceTrusted(id)
            default: throw .storeFailed(error.description)
            }
        }
        let folder = store.sourceFolder(id)
        let previous = Self.previousSnapshot(in: folder, source: id)
        let products =
            complete
            ? result.products
            : CatalogSnapshot.merged(previous: previous, upserts: result.products, deletes: [])
        let before = Set(previous.map(\.itemID))
        let after = Set(products.map(\.itemID))
        let header = CatalogHeader(
            source: id, termsVersion: manifest.terms.termsVersion, complete: complete, terms: CatalogTerms(terms),
            fetchedAt: fetchedAt)
        let file = folder.appending(path: CatalogFileName.name(for: fetchedAt))
        guard !FileManager.default.fileExists(atPath: file.path) else {
            throw .storeFailed("a catalog file for this second exists; run again in a second")
        }
        do {
            let data = try CatalogWriter.encode(header: header, products: products)
            guard CatalogReader.read(data, expectedSource: id).products.count == products.count else {
                throw PluginRunError.storeFailed("the snapshot did not read back whole")
            }
            try CatalogWriter.write(data, to: file)
            try CatalogFileName.prune(in: folder, keeping: Self.filesKept)
        } catch let error as PluginRunError {
            throw error
        } catch {
            throw .storeFailed(redacted(error.localizedDescription))
        }
        let counts = counting.counts
        return PluginRunSummary(
            file: file, products: products.count, added: after.subtracting(before).count,
            removed: before.subtracting(after).count, complete: complete, requests: counts.requests,
            bytes: counts.bytes, problems: result.problems.map(redacted))
    }

    // MARK: Steps

    private func resolveSettings(_ manifest: PluginManifest) throws(PluginRunError) -> ResolvedSettings {
        let plain: [String: String]
        do { plain = try plugins.readSettings().values[manifest.id] ?? [:] } catch {
            throw .storeFailed(error.description)
        }
        do {
            return try ResolvedSettings.resolve(manifest: manifest, plain: plain, secrets: secrets)
        } catch {
            if case .missing(let key) = error { throw .settingMissing(key) }
            throw .storeFailed(error.description)
        }
    }

    /// A web page served in a feed's place, or nothing at all.
    private static func checkReadable(_ body: Data) throws(PluginRunError) {
        guard !body.isEmpty else { throw .unreadableFeed("the response is empty") }
        let head = String(decoding: body.prefix(512), as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "\u{FEFF}"))).lowercased()
        if head.hasPrefix("<html") || head.hasPrefix("<!doctype") || head.hasPrefix("<?xml") {
            throw .unreadableFeed("the response is a web page or markup, not a feed")
        }
    }

    /// The newest catalog file's products, or none when the source has no readable file.
    private static func previousSnapshot(in folder: URL, source: String) -> [CatalogProduct] {
        guard let file = SourceRegistry.newestCatalogFile(in: folder), let data = try? Data(contentsOf: file) else {
            return []
        }
        return CatalogReader.read(data, expectedSource: source).products
    }

    /// The headers that carry a secret, so a redirect to another host drops them: the ones whose value fills a secret
    /// setting's slot, and the usual credential headers.
    private static func secretHeaderNames(
        _ feed: PluginFeed, settings: ResolvedSettings, manifest: PluginManifest
    ) -> Set<String> {
        let secretKeys = Set(manifest.settings.filter(\.secret).map(\.key))
        var names: Set<String> = ["authorization", "cookie", "proxy-authorization", "x-api-key"]
        for (name, value) in feed.headers
        where !PluginManifestValidator.slotNames(in: value).isDisjoint(with: secretKeys) {
            names.insert(name.lowercased())
        }
        return names
    }
}

/// Counts the requests and bytes that reach the base transport.
private final class CountingTransport: HTTPTransport {
    private let base: any HTTPTransport
    private let state = Mutex((requests: 0, bytes: Int64(0)))

    init(base: any HTTPTransport) { self.base = base }

    var counts: (requests: Int, bytes: Int64) { state.withLock { $0 } }

    func data(for request: HTTPRequest) async throws(TransportError) -> HTTPResponse {
        state.withLock { $0.requests += 1 }
        let response = try await base.data(for: request)
        state.withLock { $0.bytes += Int64(response.body.count) }
        return response
    }

    func download(
        _ url: URL, to file: URL, maximumBytes: Int64, progress: @escaping @Sendable (Double) -> Void
    ) async throws(TransportError) {
        state.withLock { $0.requests += 1 }
        try await base.download(url, to: file, maximumBytes: maximumBytes, progress: progress)
    }
}
