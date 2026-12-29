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
    /// The products and deletes the run itself read: a feed's, or those a program sent.
    public var sent = 0
    /// For a program plugin (decision 1151): the cursor its run was handed, `nil` at the start of a pass.
    public var passCursorBefore: String?
    /// For a program plugin: the cursor kept for its next run, `nil` when no pass is under way after the run (it ended,
    /// or none began). `plugins refresh` runs the plugin again while it changes (decision 1161).
    public var passCursorAfter: String?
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
    private let pacers: PluginPacers?

    /// `programs` runs a tier-2 plugin (decision 965); without one such a plugin does not run. With `pacers` a run
    /// takes its turns from the plugin's shared pacer, over that one's clock (decision 1790); without, each run paces
    /// itself over `sleep`.
    public init(
        store: SuggestionStore, plugins: PluginStore, transport: any HTTPTransport, secrets: any PluginSecretStore,
        now: @escaping @Sendable () -> Date, sleep: @escaping @Sendable (Duration) async throws -> Void,
        programs: (any PluginProgramHosting)? = nil, pacers: PluginPacers? = nil,
        elapsed: @escaping @Sendable () -> Double = { ProcessInfo.processInfo.systemUptime }
    ) {
        self.pacers = pacers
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
        let pacer = pacer(for: manifest)
        func policedTransport(hopCheck: (any FetchHopChecking)?) -> PolicedTransport {
            PolicedTransport(
                base: counting, gate: URLGate(hosts: manifest.network.hosts), pacer: pacer,
                limits: (limits.maxBytes, limits.timeoutSeconds), redactor: redactor,
                secretHeaderNames: Self.secretHeaderNames(feed, settings: settings, manifest: manifest),
                allowsPost: feed.method == .post, hopCheck: hopCheck)
        }
        let policed = policedTransport(hopCheck: nil)
        let robots = CrawlRobots(transport: policed, limits: limits)
        let fetchedAt = now()
        let previous = Self.previousCatalog(in: store.sourceFolder(id), source: id, fallback: fetchedAt)
        var fetcher = FeedFetcher(
            transport: policed, pageTransport: policedTransport(hopCheck: robots), robots: robots, manifest: manifest,
            feed: feed, settings: settings, limits: limits,
            gate: URLGate(hosts: manifest.network.hosts), redactor: redactor,
            secretHeaderNames: Self.secretHeaderNames(feed, settings: settings, manifest: manifest), now: now,
            limit: limit, fetchedAt: fetchedAt)
        fetcher.previousPages = Dictionary(
            previous.products.map { ($0.pageURL, $0.itemID) }, uniquingKeysWith: { first, _ in first })
        let result = try await fetcher.fetch()
        return try writeSnapshot(
            id: id, manifest: manifest, terms: terms, result: result, limit: limit, fetchedAt: fetchedAt,
            previous: previous.products, counts: counting.counts, redacted: redacted,
            acceptedHash: installed.record.treeSHA256, times: SnapshotTimes(previous: previous.times)
        ).summary
    }

    /// The pacer of a run of `manifest`'s plugin: the shared one, or one for this run alone.
    private func pacer(for manifest: PluginManifest) -> RequestPacer {
        let rate = PluginManifestValidator.effectiveLimits(manifest.network).requestsPerSecond
        return pacers?.pacer(for: manifest.id, requestsPerSecond: rate)
            ?? RequestPacer(requestsPerSecond: rate, sleep: sleep)
    }

    /// When each product of the last snapshot was fetched, and a program's pass under way, if any (decisions 1151, 1154
    /// and 1866).
    struct SnapshotTimes {
        var previous: [String: Date]
        var pass: ProgramPassState?
    }

    /// Merges `result` with the last snapshot and writes the new one (decision 917), the same for a feed and a program.
    /// `times` carries each product's own fetch time into the header, so a product an incomplete run did not reach is not
    /// stamped as fetched by it (decision 1866), and lets a program's pass over several runs end complete with the products
    /// of all its runs; the second value is whether the header kept those times.
    private func writeSnapshot(
        id: String, manifest: PluginManifest, terms: SuggestionSourceTerms, result: TranslationResult, limit: Int?,
        fetchedAt: Date, previous: [CatalogProduct], counts: (requests: Int, bytes: Int64),
        redacted: (String) -> String, acceptedHash: String, times: SnapshotTimes
    ) throws(PluginRunError) -> (summary: PluginRunSummary, timesKept: Bool) {
        guard !result.products.isEmpty || !result.deletes.isEmpty || (times.pass != nil && result.reachedEnd) else {
            throw .nothingReadable(redacted(result.problems.first ?? "no row gave an item, a name and a page link"))
        }
        var complete =
            result.reachedEnd && !result.stoppedAtMaximum && limit == nil && result.invalidRows * 2 <= result.rows
            // Pages that repeat an item overlapped, so the feed likely skipped others: nothing may be dropped (1008).
            && !(manifest.feed?.pagination != nil && result.duplicateRows > 0)
        var problems = result.problems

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
        var carried = previous
        if complete, let pass = times.pass {
            // The pass's earlier runs wrote their products into the snapshot; those are the pass's too (decision 1151).
            if pass.fetchTimesKept {
                carried = previous.filter { (times.previous[$0.itemID] ?? .distantPast) >= pass.passStartedAt }
            } else {
                complete = false
                problems.append(
                    "The pass ended, but a catalog file of it could not keep each product's fetch time, so products "
                        + "it did not list were kept; the next pass drops them.")
            }
        }
        let products =
            complete && times.pass == nil
            ? result.products
            : CatalogSnapshot.merged(
                previous: complete ? carried : previous, upserts: result.products, deletes: Set(result.deletes))
        let before = Set(previous.map(\.itemID))
        let after = Set(products.map(\.itemID))
        var header = CatalogHeader(
            source: id, termsVersion: manifest.terms.termsVersion, complete: complete, terms: CatalogTerms(terms),
            fetchedAt: fetchedAt)
        var timesKept = true
        // Each product's own fetch: the oldest is the header's, the later ones listed by time (decision 1154).
        let upserted = Set(result.products.map(\.itemID))
        let fetched = products.map {
            upserted.contains($0.itemID) ? fetchedAt : times.previous[$0.itemID] ?? fetchedAt
        }
        let oldest = fetched.min() ?? fetchedAt
        var groups: [Date: [String]] = [:]
        for (product, time) in zip(products, fetched) where time > oldest {
            groups[time, default: []].append(product.itemID)
        }
        header.fetchedAt = oldest
        header.laterFetches =
            groups.isEmpty
            ? nil : groups.keys.sorted().map { CatalogFetchGroup(fetchedAt: $0, itemIDs: groups[$0] ?? []) }
        if header.laterFetches != nil, (Self.headerLineBytes(header) ?? .max) > CatalogReader.maximumLineBytes {
            header.laterFetches = nil
            timesKept = false
            problems.append(
                "The catalog's header could not list each product's fetch time within the line limit, so every "
                    + "product is stamped with the oldest.")
        }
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
        let summary = PluginRunSummary(
            file: file, products: products.count, added: after.subtracting(before).count,
            removed: before.subtracting(after).count, complete: complete, requests: counts.requests,
            bytes: counts.bytes, problems: problems.map(redacted), sent: result.products.count + result.deletes.count)
        return (summary, timesKept)
    }

    /// The bytes of `header`'s line, without its line feed.
    static func headerLineBytes(_ header: CatalogHeader) -> Int? {
        let encoder = ContractCoding.encoder
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return (try? encoder.encode(CatalogLine.header(header)))?.count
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

        // Under `feed` access a program may fetch only its declared feed and what the feed's answers give (1153).
        if terms.automatedAccess == .feed, program.feeds.isEmpty {
            throw .termsForbid(
                "they allow only the source's feed, and the program names no feed address in program.feeds")
        }

        let limits = PluginManifestValidator.effectiveLimits(manifest.network)
        let counting = CountingTransport(base: transport)
        let (policed, policy) = ProgramFetchPolicy.transport(
            base: counting, manifest: manifest, access: terms.automatedAccess, settings: settings,
            redactor: redactor, pacer: pacer(for: manifest))
        let fetchedAt = now()
        let folder = store.sourceFolder(id)
        let previous = Self.previousCatalog(in: folder, source: id, fallback: fetchedAt)
        // The pass under way, if the copy that saved it is the one running (decision 1151).
        let pass = ProgramPassState.read(in: folder, treeSHA256: installed.record.treeSHA256)
        let session = ProgramSession(
            manifest: manifest, settings: settings, host: programs, launch: launch, transport: policed,
            policy: policy, redactor: redactor,
            expectedHeader: CatalogHeader(
                source: id, termsVersion: manifest.terms.termsVersion, complete: true,
                terms: manifest.terms.catalogTerms),
            fetchedAt: fetchedAt, maxRecords: limits.maxRecords, elapsed: elapsed)
        let outcome = await session.run(.read(limit: limit, offline: false, state: pass?.cursor))
        var result = outcome.translation
        if let failure = outcome.failure { result.problems.append("The run ended early: \(failure).") }
        let endsPass = outcome.reachedEnd && pass != nil
        guard !result.products.isEmpty || !result.deletes.isEmpty || endsPass else {
            savePass(outcome, pass: pass, folder: folder, fetchedAt: fetchedAt, timesKept: true, installed: installed)
            if let failure = outcome.failure { throw .programFailed(redacted(failure)) }
            throw .nothingReadable(redacted(result.problems.first ?? "the program sent no product that reads"))
        }
        var (summary, timesKept) = try writeSnapshot(
            id: id, manifest: manifest, terms: terms, result: result, limit: limit, fetchedAt: fetchedAt,
            previous: previous.products, counts: counting.counts, redacted: redacted,
            acceptedHash: installed.record.treeSHA256,
            times: SnapshotTimes(previous: previous.times, pass: pass))
        let kept = savePass(
            outcome, pass: pass, folder: folder, fetchedAt: fetchedAt, timesKept: timesKept, installed: installed)
        if let problem = kept.problem { summary.problems.append(redacted(problem)) }
        summary.passCursorBefore = pass?.cursor
        summary.passCursorAfter = kept.cursor
        return summary
    }

    /// Keeps or clears the pass after a run (decision 1151): a run whose program said `done` with `complete: true` ends
    /// the pass; one that sent a `state` keeps its cursor for the next run; one that sent none leaves the pass as it was.
    /// Returns why the cursor could not be kept, when it could not, and the cursor kept for the next run, if any.
    @discardableResult
    private func savePass(
        _ outcome: ProgramOutcome, pass: ProgramPassState?, folder: URL, fetchedAt: Date, timesKept: Bool,
        installed: InstalledPlugin
    ) -> (problem: String?, cursor: String?) {
        if outcome.reachedEnd {
            ProgramPassState.clear(in: folder)
            return (nil, nil)
        }
        var next: ProgramPassState
        if let cursor = outcome.state {
            next = ProgramPassState(
                cursor: cursor, passStartedAt: pass?.passStartedAt ?? fetchedAt, savedAt: now(),
                treeSHA256: installed.record.treeSHA256, fetchTimesKept: pass?.fetchTimesKept ?? true)
        } else if let pass {
            next = pass
        } else {
            return (nil, nil)
        }
        next.fetchTimesKept = next.fetchTimesKept && timesKept
        guard next != pass else { return (nil, next.cursor) }
        do {
            try next.write(in: folder)
            return (nil, next.cursor)
        } catch {
            // The file still holds the earlier cursor, if any.
            return (
                "Where the program got to could not be kept, so its next run starts its pass again: "
                    + error.localizedDescription, pass?.cursor
            )
        }
    }

    /// The newest catalog file's products and when each was fetched: its header's `itemFetchTimes`, else its
    /// `fetchedAt`, else `fallback` (decision 1154).
    static func previousCatalog(
        in folder: URL, source: String, fallback: Date
    ) -> (products: [CatalogProduct], times: [String: Date]) {
        guard let file = SourceRegistry.newestCatalogFile(in: folder), let data = try? Data(contentsOf: file) else {
            return ([], [:])
        }
        let read = CatalogReader.read(data, expectedSource: source)
        let base = read.header?.fetchedAt ?? fallback
        let later = read.header?.itemFetchTimes ?? [:]
        var times: [String: Date] = [:]
        for product in read.products { times[product.itemID] = later[product.itemID] ?? base }
        return (read.products, times)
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
