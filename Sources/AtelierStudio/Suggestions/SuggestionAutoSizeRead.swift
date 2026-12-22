import Foundation

/// Reading sizes from pages on its own while Suggest… is open (decision 1130, amending 981): the products of the open
/// sheet's Size unknown section, as if the owner had clicked Read Size from Page on each, under the limits the owner
/// approved, with no limit on how many an opening reads (decision 1170); and, while Products is open, the size-unknown
/// products of the whole product plan, gap rows first (decision 1232). This is the plan and its words; the studio runs
/// it one page at a time (`StudioModel+AutoSizeRead`).
public enum SuggestionAutoSizeRead {
    /// The pause before each page load after the first of a run.
    public static let pause: Duration = .seconds(5)

    /// The products of `sizeUnknown` to read, in the order shown: each current under a source whose
    /// terms let the studio show it (`readable`), on an `https` page, with no size kept from its page and not
    /// `skipping` (one under way, failed this launch, or already considered in this opening).
    public static func plan(
        sizeUnknown: [SuggestionCandidate], readable: Set<String>, skipping: (String) -> Bool
    ) -> [SuggestionProduct] {
        sizeUnknown.filter { isEligible($0, readable: readable, skipping: skipping) }.map(\.product)
    }

    /// Whether one product of the section may be read on its own now.
    public static func isEligible(
        _ candidate: SuggestionCandidate, readable: Set<String>, skipping: (String) -> Bool
    ) -> Bool {
        let product = candidate.product
        guard readable.contains(product.id), candidate.pageSize == nil, product.size?.readFrom != .page,
            !skipping(product.id), let url = URL(string: product.pageURL), url.scheme == "https", url.host() != nil
        else { return false }
        return true
    }

    /// The products of `products` the studio shows under a current entry, which a read on its own may load: an
    /// expired product, or one whose every current entry's terms keep it out of the app, is never read.
    public static func readable(_ products: [SuggestionProduct], registry: SourceRegistry, now: Date) -> Set<String> {
        Set(
            products.filter { product in
                product.sources.contains {
                    SuggestionSources.isShown($0, registry: registry, now: now, includeExpired: false)
                }
            }.map(\.id))
    }

    /// How many products the open sheet is still finding sizes for (decision 1144): those its run on its own has queued,
    /// is about to read or is reading, and those whose Read Size from Page the owner clicked and is under way, each
    /// counted once.
    public static func remaining(queued: [String], reading: [String]) -> Int {
        Set(queued).union(reading).count
    }

    /// The plan's rows in the order their size-unknown products are read across Products (decision 1232): the rows
    /// with no proposal and no piece first, then the rest, each in plan order.
    public static func readOrder(of plan: ProductPlan) -> [ProductPlanRow] {
        let gaps = plan.rows.filter { if case .gap = $0.content { true } else { false } }
        let rest = plan.rows.filter { if case .gap = $0.content { false } else { true } }
        return gaps + rest
    }

    /// The plan's size-unknown products to read: gap rows first, then the rest, each in plan order; within a row the
    /// matcher's order; each product once, under the first row that lists it; each eligible as `isEligible` says.
    public static func plan(across plan: ProductPlan, readable: Set<String>, skipping: (String) -> Bool)
        -> [(product: SuggestionProduct, rowID: String)]
    {
        var seen: Set<String> = []
        var order: [(product: SuggestionProduct, rowID: String)] = []
        for row in readOrder(of: plan) {
            for candidate in row.sizeUnknown where seen.insert(candidate.product.id).inserted {
                guard isEligible(candidate, readable: readable, skipping: skipping) else { continue }
                order.append((candidate.product, row.id))
            }
        }
        return order
    }

    /// The row's products still being found, for its last line (decision 1144's words,
    /// `SuggestionSheetText.findingSizes`): those the row lists that the run has queued, is about to read or is
    /// reading, and those whose Read Size from Page was clicked and is under way, each counted once.
    public static func remaining(in row: ProductPlanRow, queued: [String], reading: [String]) -> Int {
        Set(row.sizeUnknown.map(\.product.id)).intersection(Set(queued).union(reading)).count
    }

    /// The sheet's one line while sizes are read on their own.
    public static let readingLine = "Reading sizes from the merchants' pages, one at a time."
    /// The setting's label and help: one setting for Suggest… and Products (decision 1232).
    public static let settingLabel = "Read sizes from pages automatically"
    public static let settingHelp =
        "While Suggest… or Products is open, read each size that is unknown from the product's page, one at a time, "
        + "skipping a page the site's robots.txt does not allow"
}

/// Whether Suggest… and Products read sizes from pages on their own (decisions 1130 and 1232): on unless the owner
/// turned it off, kept in the app's own defaults under `readsSuggestionSizesAutomatically`.
/// `nil` defaults keep nothing and read as on.
public struct SuggestionAutoSizeReadSetting: @unchecked Sendable {
    public static let key = "readsSuggestionSizesAutomatically"

    private let defaults: UserDefaults?

    public init(defaults: UserDefaults?) {
        self.defaults = defaults
    }

    public var isOn: Bool { defaults?.object(forKey: Self.key) as? Bool ?? true }

    public func set(_ on: Bool) {
        defaults?.set(on, forKey: Self.key)
    }
}

/// The `robots.txt` of each host a read on its own loads a page from, fetched through the listing services' transport
/// and kept for the app's launch (decision 1131). Read as the catalog plugins' crawler reads it (decision 943): the `*`
/// group, a missing file (404 or 410) allowing every page. Any other answer, or no answer, is `unavailable` and is not
/// kept, so the caller skips that host's pages for the opening and a later opening asks again.
public actor SuggestionRobotsCache {
    public enum Verdict: Sendable, Equatable {
        case allowed
        case disallowed
        case unavailable(String)
    }

    /// The most bytes of a `robots.txt` read, as the crawler reads.
    static let maximumBytes: Int64 = 500_000
    static let timeoutSeconds = 15.0

    private var rules: [String: RobotsRules] = [:]

    public init() {}

    /// Whether `page` may be loaded under its host's `robots.txt`.
    public func verdict(for page: URL, transport: any HTTPTransport) async -> Verdict {
        guard var components = URLComponents(url: page, resolvingAgainstBaseURL: false), let host = components.host
        else { return .unavailable("The page's address has no host.") }
        let key = "\(components.scheme ?? "https")://\(host.lowercased()):\(components.port ?? -1)"
        let path = RobotsRules.path(of: page)
        if let known = rules[key] { return known.allows(path) ? .allowed : .disallowed }
        components.path = "/robots.txt"
        components.query = nil
        components.fragment = nil
        components.user = nil
        components.password = nil
        guard let url = components.url else { return .unavailable("The robots.txt address could not be made.") }
        let fetched: RobotsRules
        do throws(TransportError) {
            let response = try await transport.data(
                for: HTTPRequest(url: url, maximumBytes: Self.maximumBytes, timeoutSeconds: Self.timeoutSeconds))
            switch response.status {
            case 200: fetched = RobotsRules(parsing: String(decoding: response.body, as: UTF8.self))
            case 404, 410: fetched = .allowAll
            default: return .unavailable("robots.txt answered with status \(response.status).")
            }
        } catch {
            return .unavailable(error.description)
        }
        rules[key] = fetched
        return fetched.allows(path) ? .allowed : .disallowed
    }
}
