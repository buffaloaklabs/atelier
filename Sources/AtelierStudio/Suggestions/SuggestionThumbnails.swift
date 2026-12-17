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
    /// The source has no trust record: the made-up feed or a catalog file placed by hand, which fetch as the index's
    /// photo download does.
    case noPlugin
    /// The hosts the verified manifest declares.
    case declared([String])
    /// The plugin's copy does not verify, or its record cannot be read: nothing is fetched for it.
    case unverified
}

/// Whether a product's thumbnail may be loaded, and from where (decisions 1010 and 1011). Pure: the registry carries
/// the effective terms, the owner's tightenings applied, and `hosts` says what a plugin declares.
public enum SuggestionThumbnailPolicy {
    /// The request for `product`'s thumbnail, or `nil` when none may be made. The photo is its first source's. It is
    /// loaded only when that source is in `registry`, its effective terms show its products in the app
    /// (`mayShowInApp`), and its effective `automatedAccess` is not `none` (decision 1001). The address is `http` or
    /// `https`. A plugin's photo must pass its `URLGate` (https, a declared host, no IP literal or credentials), and a
    /// plugin whose copy does not verify gets none.
    public static func request(
        for product: SuggestionProduct, registry: SourceRegistry,
        hosts: (String) -> SuggestionThumbnailHosts
    ) -> SuggestionThumbnailRequest? {
        guard let source = product.sources.first?.source, let address = product.photoURL,
            Piece.isWebAddress(address), let url = URL(string: address),
            let terms = registry.source(id: source)?.terms, terms.showableInStudio, terms.automatedAccess != .none
        else { return nil }
        switch hosts(source) {
        case .noPlugin:
            break
        case .declared(let declared):
            guard URLGate(hosts: declared).verdict(forFetching: url).isAllowed else { return nil }
        case .unverified:
            return nil
        }
        return SuggestionThumbnailRequest(productID: product.id, url: url, source: source)
    }

    /// The requests for `products`, by product ID, with each plugin looked up once in `plugins`.
    public static func requests(
        for products: [SuggestionProduct], registry: SourceRegistry, plugins: PluginStore
    ) -> [String: SuggestionThumbnailRequest] {
        var looked: [String: SuggestionThumbnailHosts] = [:]
        var trust: PluginTrustFile?
        var trustUnreadable = false
        do { trust = try plugins.readTrust() } catch { trustUnreadable = true }
        let lookup: (String) -> SuggestionThumbnailHosts = { source in
            if let known = looked[source] { return known }
            let answer: SuggestionThumbnailHosts
            if trustUnreadable {
                // As the registry fails closed: only a source with no copy under `plugins/` is fetched.
                answer = plugins.installedIDs().contains(source) ? .unverified : .noPlugin
            } else if trust?.plugins[source] == nil {
                answer = .noPlugin
            } else if let verified = try? plugins.verify(source) {
                answer = .declared(verified.manifest.network.hosts)
            } else {
                answer = .unverified
            }
            looked[source] = answer
            return answer
        }
        var requests: [String: SuggestionThumbnailRequest] = [:]
        for product in products {
            if let request = request(for: product, registry: registry, hosts: lookup) {
                requests[product.id] = request
            }
        }
        return requests
    }
}

/// What loads a thumbnail's bytes (decision 1012): `SuggestionThumbnailLoader` over the app's network, a stand-in in
/// tests and scripted launches. The bytes are kept in memory only; `nil` when the image does not load, for whatever
/// reason, and when the load is canceled.
public protocol SuggestionThumbnailLoading: Sendable {
    func load(_ request: SuggestionThumbnailRequest) async -> Data?
}

/// Loads thumbnails over an `HTTPTransport` (decisions 1011 and 1012), never writing a byte to disk: each body is read
/// into memory through `data(for:)`, capped at `maximumBytes`, and must answer 2xx.
///
/// A plugin source's photos go through `PluginStore.photoTransport(for:base:)`, the index's own policy (decision 916):
/// declared hosts, https, every redirect judged, the plugin's size and time caps, and its `requestsPerSecond`. That
/// transport is made once per source for the loader's life, so one pacer spaces all of a source's thumbnails. A source
/// with no trust record fetches over `base` as the index does, paced at `PluginCeilings.defaultRequestsPerSecond`. A
/// plugin whose copy no longer verifies loads nothing.
public actor SuggestionThumbnailLoader: SuggestionThumbnailLoading {
    /// The largest thumbnail body read: 5 MB.
    public static let maximumBytes: Int64 = 5_000_000
    /// The longest one thumbnail may take, for a source with no manifest to say.
    public static let timeoutSeconds = 30.0

    private enum Route {
        case plugin(PolicedTransport)
        case plain(RequestPacer)
        case refused
    }

    private let base: any HTTPTransport
    private let plugins: PluginStore
    private let sleep: @Sendable (Duration) async throws -> Void
    private var routes: [String: Route] = [:]

    public init(
        base: any HTTPTransport, plugins: PluginStore,
        sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) }
    ) {
        self.base = base
        self.plugins = plugins
        self.sleep = sleep
    }

    public func load(_ request: SuggestionThumbnailRequest) async -> Data? {
        let response: HTTPResponse
        do throws(TransportError) {
            switch route(for: request.source) {
            case .refused:
                return nil
            case .plugin(let transport):
                response = try await transport.data(
                    for: HTTPRequest(url: request.url, maximumBytes: Self.maximumBytes))
            case .plain(let pacer):
                do { try await pacer.wait() } catch { return nil }
                guard !Task.isCancelled else { return nil }
                response = try await base.data(
                    for: HTTPRequest(
                        url: request.url, maximumBytes: Self.maximumBytes, timeoutSeconds: Self.timeoutSeconds))
            }
        } catch {
            return nil
        }
        guard (200..<300).contains(response.status), !response.body.isEmpty,
            Int64(response.body.count) <= Self.maximumBytes, !Task.isCancelled
        else { return nil }
        return response.body
    }

    private func route(for source: String) -> Route {
        if let known = routes[source] { return known }
        let route: Route
        do {
            if let transport = try plugins.photoTransport(for: source, base: base, sleep: sleep) {
                route = .plugin(transport)
            } else {
                route = .plain(RequestPacer(requestsPerSecond: PluginCeilings.defaultRequestsPerSecond, sleep: sleep))
            }
        } catch {
            route = .refused
        }
        routes[source] = route
        return route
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

    public func load(_ request: SuggestionThumbnailRequest) async -> Data? {
        log.withLock { $0.append(request) }
        let data = await answer(request.url)
        return Task.isCancelled ? nil : data
    }
}
