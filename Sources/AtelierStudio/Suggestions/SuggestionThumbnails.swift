import AtelierCore
import Foundation
import Synchronization

/// One thumbnail Suggest… may load (decision 1010): a product's main photo, `SuggestionProduct.photoURL`, and the
/// source whose terms and policy govern the fetch.
public struct SuggestionThumbnailRequest: Sendable, Hashable {
    public var productID: String
    public var url: URL
    /// The product's first source: the record whose fields, its photo included, the product shows.
    public var source: String

    public init(productID: String, url: URL, source: String) {
        self.productID = productID
        self.url = url
        self.source = source
    }
}

/// What a source's plugin declares it may fetch, for the thumbnail policy.
public enum SuggestionThumbnailHosts: Sendable, Equatable {
    /// The source has no trust record: the made-up feed or a catalog file placed by hand. With no manifest there is no
    /// declared host policy, so nothing is fetched for it (decision 1011); only a scripted launch's stand-in draws one.
    case noPlugin
    /// The hosts the verified manifest declares.
    case declared([String])
    /// The plugin's copy does not verify, or its record cannot be read: nothing is fetched for it.
    case unverified
}

/// Each source's `SuggestionThumbnailHosts`, looked up once for a sheet's life (decision 1022): a plugin's tree is
/// hashed when the sheet first reads its rows, not again on each refresh. The sheet's loader verifies the copy once
/// more when it first fetches for the source.
public final class SuggestionThumbnailHostLookup: Sendable {
    private let plugins: PluginStore
    private let known = Mutex<[String: SuggestionThumbnailHosts]>([:])

    public init(plugins: PluginStore) {
        self.plugins = plugins
    }

    /// `source`'s hosts, looked up on first asking. An unreadable `trust.json` fails closed, as the registry does:
    /// only a source with no copy under `plugins/` is `noPlugin`.
    public func hosts(of source: String) -> SuggestionThumbnailHosts {
        if let found = known.withLock({ $0[source] }) { return found }
        let answer: SuggestionThumbnailHosts
        do {
            if try plugins.readTrust().plugins[source] == nil {
                answer = .noPlugin
            } else if let verified = try? plugins.verify(source) {
                answer = .declared(verified.manifest.network.hosts)
            } else {
                answer = .unverified
            }
        } catch {
            answer = plugins.installedIDs().contains(source) ? .unverified : .noPlugin
        }
        known.withLock { $0[source] = answer }
        return answer
    }
}

/// Whether a product's thumbnail may be loaded, and from where (decisions 1010, 1011 and 1018). Pure: the registry
/// carries the effective terms, the owner's tightenings applied, and `hosts` says what a plugin declares.
public enum SuggestionThumbnailPolicy {
    /// The request for `product`'s thumbnail, or `nil` when none may be made. The photo is its first source's own
    /// record's. It is loaded only when that entry has not expired at `now`, its source is in `registry`, its
    /// effective terms show its products in the app (`mayShowInApp`), and its effective `automatedAccess` is not
    /// `none` (decision 1001). The source must be a plugin whose verified copy declares the photo's host: the photo
    /// must pass its `URLGate` (https, a declared host, no IP literal, credentials, fragment or other port), so outside
    /// a scripted launch only an `https` address passes. A source with no manifest gets none, unless `scripted`, a
    /// scripted launch whose stand-in loader draws made-up photos and reaches no network; its address must still be
    /// `http` or `https`.
    public static func request(
        for product: SuggestionProduct, registry: SourceRegistry, now: Date,
        hosts: (String) -> SuggestionThumbnailHosts, scripted: Bool = false
    ) -> SuggestionThumbnailRequest? {
        guard let first = product.sources.first, !first.isExpired(at: now), let address = product.photoURL,
            Piece.isWebAddress(address), let url = URL(string: address),
            let terms = registry.source(id: first.source)?.terms, terms.allowsThumbnails
        else { return nil }
        switch hosts(first.source) {
        case .noPlugin:
            guard scripted else { return nil }
        case .declared(let declared):
            guard URLGate(hosts: declared).verdict(forFetching: url).isAllowed else { return nil }
        case .unverified:
            return nil
        }
        return SuggestionThumbnailRequest(productID: product.id, url: url, source: first.source)
    }

    /// The requests for `products`, by product ID, each plugin looked up in `hosts`.
    public static func requests(
        for products: [SuggestionProduct], registry: SourceRegistry, now: Date, hosts: SuggestionThumbnailHostLookup,
        scripted: Bool = false
    ) -> [String: SuggestionThumbnailRequest] {
        var requests: [String: SuggestionThumbnailRequest] = [:]
        for product in products {
            if let request = request(
                for: product, registry: registry, now: now, hosts: hosts.hosts(of:), scripted: scripted)
            {
                requests[product.id] = request
            }
        }
        return requests
    }
}

extension SuggestionSourceTerms {
    /// Whether the terms let Suggest… fetch a photo to show: shown in the app, and some automated access.
    public var allowsThumbnails: Bool { showableInStudio && automatedAccess != .none }
}

/// What came of one thumbnail load (decision 1016).
public enum SuggestionThumbnailResult: Sendable, Equatable {
    /// The image's bytes, in memory.
    case loaded(Data)
    /// A request was sent, or refused, and no image came of it: remembered as a failure.
    case failed
    /// No request was sent: the load was canceled, or its time ran out while it waited for its turn.
    case notTried
}

/// What loads a thumbnail's bytes (decision 1012): `SuggestionThumbnailLoader` over the app's network, a stand-in in
/// tests and scripted launches. The bytes are kept in memory only.
public protocol SuggestionThumbnailLoading: Sendable {
    func load(_ request: SuggestionThumbnailRequest) async -> SuggestionThumbnailResult
}

/// Loads thumbnails over an `HTTPTransport` (decisions 1011, 1012 and 1019), never writing a byte to disk: each body
/// is read into memory through `data(for:)`, capped at `maximumBytes`, and must answer 2xx.
///
/// Before each fetch it reads the source's effective terms again, the owner's tightenings applied, and refuses a
/// source that is no longer shown in the app or allows no automated access. A plugin source's photos go through
/// `PluginStore.photoTransport(for:base:)`, the index's own policy (decision 916): declared hosts, https, every
/// redirect judged, the plugin's size and time caps, and its `requestsPerSecond`. That transport is made once per
/// source for the loader's life, so one pacer spaces all of a source's thumbnails. A source with no trust record has
/// no declared host policy and loads nothing (decision 1011), and neither does a plugin whose copy no longer verifies.
public actor SuggestionThumbnailLoader: SuggestionThumbnailLoading {
    /// The largest thumbnail body read: 5 MB.
    public static let maximumBytes: Int64 = 5_000_000

    private enum Route {
        case plugin(PolicedTransport)
        case refused
    }

    private let base: any HTTPTransport
    private let plugins: PluginStore
    private let suggestions: SuggestionStore
    private let now: @Sendable () -> ContinuousClock.Instant
    private let sleep: @Sendable (Duration) async throws -> Void
    private let pacers: PluginPacers?
    private var routes: [String: Route] = [:]

    /// The loader over `base` for the plugins and the index under `dataDirectory`; `now` and `sleep` are its pacers'
    /// clock, which tests replace. With `pacers` a source's photos take their turns with the plugin's runs and with
    /// every other sheet's photos, over that one's clock (decision 1790).
    public init(
        base: any HTTPTransport, dataDirectory: URL, pacers: PluginPacers? = nil,
        now: @escaping @Sendable () -> ContinuousClock.Instant = { .now },
        sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) }
    ) {
        self.now = now
        self.pacers = pacers
        self.base = SentMarkingTransport(base: base)
        self.plugins = PluginStore(dataDirectory: dataDirectory)
        self.suggestions = SuggestionStore(dataDirectory: dataDirectory)
        self.sleep = sleep
    }

    public func load(_ request: SuggestionThumbnailRequest) async -> SuggestionThumbnailResult {
        // A load released before it ran takes no turn in the pacer.
        guard !Task.isCancelled else { return .notTried }
        let registry = SourceRegistry.loadInstalled(store: suggestions)
        guard registry.source(id: request.source)?.terms.allowsThumbnails == true else { return .failed }
        guard case .plugin(let transport) = route(for: request.source) else { return .failed }
        let sent = SentMark()
        // The fetch is its own function returning a `Result`: Swift 6.4.2's release optimizer crashed (CopyPropagation)
        // on a `let` assigned inside this `do` from a task-local closure (decision 1026).
        let response: HTTPResponse
        switch await Self.fetch(request, through: transport, marking: sent) {
        case .success(let answer):
            response = answer
        case .failure(let error):
            // Canceled, or out of time while waiting in line with no request sent: not a failure. Anything else, a
            // refusal by the gate included, is (decision 1016).
            if Task.isCancelled { return .notTried }
            guard !sent.wasSent, error == .canceled || error == .timedOut else { return .failed }
            return .notTried
        }
        guard (200..<300).contains(response.status), !response.body.isEmpty,
            Int64(response.body.count) <= Self.maximumBytes
        else { return .failed }
        return .loaded(response.body)
    }

    private static func fetch(
        _ request: SuggestionThumbnailRequest, through transport: any HTTPTransport, marking sent: SentMark
    ) async -> Result<HTTPResponse, TransportError> {
        do {
            let answer = try await SentMark.$current.withValue(sent) {
                try await transport.data(for: HTTPRequest(url: request.url, maximumBytes: maximumBytes))
            }
            return .success(answer)
        } catch let error as TransportError {
            return .failure(error)
        } catch {
            return .failure(.unreachable("\(error)"))
        }
    }

    private func route(for source: String) -> Route {
        if let known = routes[source] { return known }
        let route: Route
        do {
            if let transport = try plugins.photoTransport(
                for: source, base: base, pacers: pacers, now: now, sleep: sleep)
            {
                route = .plugin(transport)
            } else {
                route = .refused
            }
        } catch {
            route = .refused
        }
        routes[source] = route
        return route
    }
}

/// Whether a load sent a request: set by `SentMarkingTransport` for the task that holds it.
final class SentMark: Sendable {
    @TaskLocal static var current: SentMark?
    private let sent = Mutex(false)

    var wasSent: Bool { sent.withLock { $0 } }
    func mark() { sent.withLock { $0 = true } }
}

/// The base transport under a thumbnail's policed transport, marking the load's `SentMark` when a request goes out.
/// A thumbnail is never saved to a file, so it answers nothing but `data(for:)`.
struct SentMarkingTransport: HTTPTransport {
    let base: any HTTPTransport

    func data(for request: HTTPRequest) async throws(TransportError) -> HTTPResponse {
        SentMark.current?.mark()
        return try await base.data(for: request)
    }

    func download(
        _ url: URL, to file: URL, maximumBytes: Int64, progress: @escaping @Sendable (Double) -> Void
    ) async throws(TransportError) {
        throw .unreachable("a thumbnail is never saved to a file")
    }
}

/// A stand-in loader for tests and scripted launches: `answer` gives each address's bytes, or `nil` for a failure, and
/// every request is recorded. It reaches no network.
public final class StandInThumbnailLoader: SuggestionThumbnailLoading {
    private let answer: @Sendable (URL) async -> Data?
    private let log = Mutex<[SuggestionThumbnailRequest]>([])

    public init(answer: @escaping @Sendable (URL) async -> Data?) {
        self.answer = answer
    }

    /// Every request made, in order.
    public var requests: [SuggestionThumbnailRequest] { log.withLock { $0 } }

    public func load(_ request: SuggestionThumbnailRequest) async -> SuggestionThumbnailResult {
        guard !Task.isCancelled else { return .notTried }
        log.withLock { $0.append(request) }
        guard let data = await answer(request.url) else { return Task.isCancelled ? .notTried : .failed }
        return .loaded(data)
    }
}
