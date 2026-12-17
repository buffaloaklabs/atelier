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
    /// A program plugin cannot run because the sandbox is not available (decision 960).
    case sandboxUnavailable(String)
    /// A program plugin's files or signature are not what a run needs, with why.
    case programRefused(String)
    /// A program plugin's run failed before it made anything, with why.
    case programFailed(String)
    /// A run or an update of the plugin is under way (decision 993).
    case busy(String)
    /// The plugin reads only the pages the owner sends, so there is nothing to run (decision 999).
    case sentPagesOnly(String)

    public var description: String {
        switch self {
        case .notInstalled(let id): "No plugin \(id) is installed."
        case .changedSinceTrusted(let id):
            "The plugin \(id) changed since you accepted it, so it will not run. Update it from its source with "
                + "`atelier plugins update \(id)`, or remove it and install it again."
        case .termsForbid(let why): "The plugin's terms do not allow a run: \(why)"
        case .settingMissing(let key): "The setting \(key) has no value."
        case .fetchFailed(let why): "The feed could not be fetched: \(why)"
        case .unreadableFeed(let why): "The feed could not be read: \(why)"
        case .nothingReadable(let why): "The feed holds no product that reads: \(why)"
        case .storeFailed(let why): "The catalog could not be written: \(why)"
        case .sandboxUnavailable(let why):
            "The sandbox a program plugin must run in is not available, so it did not run: \(why)"
        case .programRefused(let why): "The program will not run: \(why)"
        case .programFailed(let why): "The program failed: \(why)"
        case .busy(let id): "A run or an update of the plugin \(id) is under way; try again when it ends."
        case .sentPagesOnly(let id):
            "The plugin \(id) reads only the pages you send to Drawing Room from its site, so there is nothing to run."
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
    private let programs: (any PluginProgramHosting)?
    private let elapsed: @Sendable () -> Double

    /// `programs` runs a tier-2 plugin (decision 965); without one such a plugin does not run.
    public init(
        store: SuggestionStore, plugins: PluginStore, transport: any HTTPTransport, secrets: any PluginSecretStore,
        now: @escaping @Sendable () -> Date, sleep: @escaping @Sendable (Duration) async throws -> Void,
        programs: (any PluginProgramHosting)? = nil,
        elapsed: @escaping @Sendable () -> Double = { ProcessInfo.processInfo.systemUptime }
    ) {
        self.programs = programs
        self.elapsed = elapsed
        self.store = store
        self.plugins = plugins
        self.transport = transport
        self.secrets = secrets
        self.now = now
        self.sleep = sleep
    }

    public func run(_ id: String, limit: Int? = nil) async throws(PluginRunError) -> PluginRunSummary {
        // The plugin's lock is held for the whole run, so an update cannot swap the copy under it (decision 993).
        let lock: PluginLock
        do { lock = try plugins.lockPlugin(id) } catch {
            if case .busy = error { throw .busy(id) }
            if case .invalidID = error { throw .notInstalled(id) }
            throw .storeFailed(error.description)
        }
        defer { lock.release() }
        let installed: InstalledPlugin
        do { installed = try plugins.verify(id) } catch {
            switch error {
            case .notInstalled: throw .notInstalled(id)
            case .changedSinceTrusted: throw .changedSinceTrusted(id)
            default: throw .storeFailed(error.description)
            }
        }
        let manifest = installed.manifest
        // A plugin that reads the pages the owner sends fetches nothing, so it has no run (decision 999).
        if manifest.feed?.pages?.from == .user { throw .sentPagesOnly(id) }
        let terms = installed.record.tightenings.effectiveTerms(of: manifest.terms)
        guard terms.mayStoreProducts else { throw .termsForbid("they do not allow keeping its products") }
        guard terms.automatedAccess != .none else { throw .termsForbid("they do not allow automated access") }
        if manifest.tier == 2 { return try await runProgram(installed, terms: terms, limit: limit) }
        guard let feed = manifest.feed else { throw .unreadableFeed("the plugin names no feed") }
        if feed.pages != nil, terms.automatedAccess != .allowed {
            throw .termsForbid("reading its pages is a crawl, which they do not allow")
        }

        let settings = try resolveSettings(manifest)
        let redactor = SecretRedactor(secrets: settings.secretValues)
        func redacted(_ text: String) -> String { redactor.redact(text) }

        let limits = PluginManifestValidator.effectiveLimits(manifest.network)
        let counting = CountingTransport(base: transport)
        let policed = PolicedTransport(
            base: counting, gate: URLGate(hosts: manifest.network.hosts),
            pacer: RequestPacer(requestsPerSecond: limits.requestsPerSecond, sleep: sleep),
            limits: (limits.maxBytes, limits.timeoutSeconds), redactor: redactor,
            secretHeaderNames: Self.secretHeaderNames(feed, settings: settings, manifest: manifest),
            allowsPost: feed.method == .post)
        let fetchedAt = now()
        let previous = Self.previousSnapshot(in: store.sourceFolder(id), source: id)
        var fetcher = FeedFetcher(
            transport: policed, manifest: manifest, feed: feed, settings: settings, limits: limits,
            gate: URLGate(hosts: manifest.network.hosts), redactor: redactor,
            secretHeaderNames: Self.secretHeaderNames(feed, settings: settings, manifest: manifest), now: now,
            limit: limit, fetchedAt: fetchedAt)
        fetcher.previousPages = Set(previous.map(\.pageURL))
        let result = try await fetcher.fetch()
        return try writeSnapshot(
            id: id, manifest: manifest, terms: terms, result: result, limit: limit, fetchedAt: fetchedAt,
            previous: previous, counts: counting.counts, redacted: redacted,
            acceptedHash: installed.record.treeSHA256)
    }

    /// Merges `result` with the last snapshot and writes the new one (decision 917), the same for a feed and a program.
    private func writeSnapshot(
        id: String, manifest: PluginManifest, terms: SuggestionSourceTerms, result: TranslationResult, limit: Int?,
        fetchedAt: Date, previous: [CatalogProduct], counts: (requests: Int, bytes: Int64),
        redacted: (String) -> String, acceptedHash: String
    ) throws(PluginRunError) -> PluginRunSummary {
        guard !result.products.isEmpty || !result.deletes.isEmpty else {
            throw .nothingReadable(redacted(result.problems.first ?? "no row gave an item, a name and a page link"))
        }
        let complete =
            result.reachedEnd && !result.stoppedAtMaximum && limit == nil && result.invalidRows * 2 <= result.rows
            // Pages that repeat an item overlapped, so the feed likely skipped others: nothing may be dropped (1008).
            && !(manifest.feed?.pagination != nil && result.duplicateRows > 0)

        // The feed took time; the plugin may have been removed or its copy changed meanwhile, and a removed plugin's
        // late write must not bring its catalog folder back (decision 958).
        do throws(PluginInstallError) {
            // The copy must still be the one the run started with, not merely one the owner accepted.
            guard try plugins.verify(id).record.treeSHA256 == acceptedHash else {
                throw PluginInstallError.changedSinceTrusted(id)
            }
        } catch {
            switch error {
            case .notInstalled: throw .notInstalled(id)
            case .changedSinceTrusted: throw .changedSinceTrusted(id)
            default: throw .storeFailed(error.description)
            }
        }
        let folder = store.sourceFolder(id)
        let products =
            complete
            ? result.products
            : CatalogSnapshot.merged(previous: previous, upserts: result.products, deletes: Set(result.deletes))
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
        return PluginRunSummary(
            file: file, products: products.count, added: after.subtracting(before).count,
            removed: before.subtracting(after).count, complete: complete, requests: counts.requests,
            bytes: counts.bytes, problems: result.problems.map(redacted))
    }

    // MARK: A program plugin

    /// Runs a tier-2 plugin (decisions 960 to 966): the sandbox probed, the program's files and signature checked, one run
    /// folder made for its scratch space and removed after, the session run over the one policed transport, and its
    /// outcome written as a snapshot like a feed's. Never unconfined: no host, or a failed probe, is a refusal.
    private func runProgram(
        _ installed: InstalledPlugin, terms: SuggestionSourceTerms, limit: Int?
    ) async throws(PluginRunError) -> PluginRunSummary {
        let manifest = installed.manifest
        let id = manifest.id
        guard let programs else { throw .sandboxUnavailable("no program host is bound") }
        let settings = try resolveSettings(manifest)
        let redactor = SecretRedactor(secrets: settings.secretValues)
        func redacted(_ text: String) -> String { redactor.redact(text) }
        let prepared = try await ProgramLaunchBuilder.make(manifest: manifest, folder: installed.folder, host: programs)
        defer { prepared.cleanUp() }
        let launch = prepared.launch
        guard let program = manifest.program else { throw .programRefused("the manifest names no program") }

        let limits = PluginManifestValidator.effectiveLimits(manifest.network)
        let counting = CountingTransport(base: transport)
        let policed = PolicedTransport(
            base: counting, gate: URLGate(hosts: manifest.network.hosts),
            pacer: RequestPacer(requestsPerSecond: limits.requestsPerSecond, sleep: sleep),
            limits: (limits.maxBytes, limits.timeoutSeconds), redactor: redactor, secretHeaderNames: ["*"],
            allowsPost: program.allowsPost)
        let fetchedAt = now()
        let previous = Self.previousSnapshot(in: store.sourceFolder(id), source: id)
        let session = ProgramSession(
            manifest: manifest, settings: settings, host: programs, launch: launch, transport: policed,
            redactor: redactor,
            expectedHeader: CatalogHeader(
                source: id, termsVersion: manifest.terms.termsVersion, complete: true,
                terms: manifest.terms.catalogTerms),
            fetchedAt: fetchedAt, maxRecords: limits.maxRecords, elapsed: elapsed)
        let outcome = await session.run(.read(limit: limit, offline: false))
        var result = outcome.translation
        if let failure = outcome.failure { result.problems.append("The run ended early: \(failure).") }
        guard !result.products.isEmpty || !result.deletes.isEmpty else {
            if let failure = outcome.failure { throw .programFailed(redacted(failure)) }
            throw .nothingReadable(redacted(result.problems.first ?? "the program sent no product that reads"))
        }
        return try writeSnapshot(
            id: id, manifest: manifest, terms: terms, result: result, limit: limit, fetchedAt: fetchedAt,
            previous: previous, counts: counting.counts, redacted: redacted,
            acceptedHash: installed.record.treeSHA256)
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
    static func checkReadable(_ body: Data, format: PluginFeed.Format) throws(PluginRunError) {
        guard !body.isEmpty else { throw .unreadableFeed("the response is empty") }
        let head = String(decoding: body.prefix(512), as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "\u{FEFF}"))).lowercased()
        let isXML = format == .xml
        if head.hasPrefix("<html") || head.hasPrefix("<!doctype html") || (!isXML && head.hasPrefix("<!doctype"))
            || (!isXML && head.hasPrefix("<?xml"))
        {
            throw .unreadableFeed("the response is a web page or markup, not a feed")
        }
    }

    /// The newest catalog file's products, or none when the source has no readable file.
    static func previousSnapshot(in folder: URL, source: String) -> [CatalogProduct] {
        guard let file = SourceRegistry.newestCatalogFile(in: folder), let data = try? Data(contentsOf: file) else {
            return []
        }
        return CatalogReader.read(data, expectedSource: source).products
    }

    /// The headers that carry a secret, so a redirect to another host drops them: the ones whose value fills a secret
    /// setting's slot, and the usual credential headers.
    static func secretHeaderNames(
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
