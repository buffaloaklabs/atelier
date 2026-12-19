import Foundation

// SPDX-License-Identifier: Apache-2.0 (the manifest's schema, decision 929); the Swift contract is part of the AGPL
// program and only carries the data.

/// A tier-1 catalog plugin's manifest, `plugin.json` (decision 915): who the plugin is, what its source's terms allow,
/// which hosts it may reach, which settings it needs and how its feed's columns map to catalog fields. Nothing in it is
/// executed. Core only carries and shapes it: the host's rules (ceilings, the URL gate, hostile patterns) live in
/// `AtelierStudio` (`PluginManifestValidator`).
public struct PluginManifest: Codable, Sendable, Equatable {
    public static let currentManifestVersion = 1
    /// The largest `plugin.json`, in bytes.
    public static let maximumSize = 256 * 1024

    public var manifestVersion: Int
    /// The plugin's source name (`CatalogHeader.sourcePattern`), which is also its folder.
    public var id: String
    public var name: String
    public var version: String
    /// An SPDX license expression for the plugin as a work of its author.
    public var license: String
    /// 1 for a declarative plugin Drawing Room fetches for; 2 for a program it runs in a sandbox (decision 960).
    public var tier: Int
    public var terms: PluginTerms
    public var network: PluginNetwork
    public var settings: [PluginSetting]
    /// What to fetch and how to read it; tier 2 omits it.
    public var feed: PluginFeed?
    /// The program a tier-2 plugin is (decision 960); tier 1 omits it.
    public var program: PluginProgram?

    public init(
        manifestVersion: Int = PluginManifest.currentManifestVersion, id: String, name: String, version: String,
        license: String, tier: Int = 1, terms: PluginTerms, network: PluginNetwork, settings: [PluginSetting] = [],
        feed: PluginFeed? = nil, program: PluginProgram? = nil
    ) {
        self.program = program
        self.manifestVersion = manifestVersion
        self.id = id
        self.name = name
        self.version = version
        self.license = license
        self.tier = tier
        self.terms = terms
        self.network = network
        self.settings = settings
        self.feed = feed
    }

    private enum CodingKeys: String, CodingKey {
        case manifestVersion, id, name, version, license, tier, terms, network, settings, feed, program
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        manifestVersion = try container.decode(Int.self, forKey: .manifestVersion)
        id = try container.decode(String.self, forKey: .id)
        name = try container.decode(String.self, forKey: .name)
        version = try container.decode(String.self, forKey: .version)
        license = try container.decode(String.self, forKey: .license)
        tier = try container.decode(Int.self, forKey: .tier)
        terms = try container.decode(PluginTerms.self, forKey: .terms)
        network = try container.decode(PluginNetwork.self, forKey: .network)
        settings = try container.decodeIfPresent([PluginSetting].self, forKey: .settings) ?? []
        feed = try container.decodeIfPresent(PluginFeed.self, forKey: .feed)
        program = try container.decodeIfPresent(PluginProgram.self, forKey: .program)
    }

    /// The manifest `data` holds, or every problem that refuses it: too large, not JSON, a newer `manifestVersion`, a
    /// key the manifest does not have (at any level) or a value of the wrong shape. Shape checks only: the host's rules
    /// are `PluginManifestValidator`'s.
    public static func read(_ data: Data) throws(PluginManifestError) -> PluginManifest {
        guard data.count <= maximumSize else {
            throw PluginManifestError(issues: [
                ValidationIssue(path: "", problem: "is larger than \(maximumSize / 1024) KiB")
            ])
        }
        guard let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            throw PluginManifestError(issues: [ValidationIssue(path: "", problem: "is not a JSON object")])
        }
        if let version = object["manifestVersion"] as? Int, version != currentManifestVersion {
            throw PluginManifestError(issues: [
                ValidationIssue(
                    path: "/manifestVersion",
                    problem: "is \(version); this version reads manifest version \(currentManifestVersion)")
            ])
        }
        let unknown = unknownKeys(in: object) + misplacedJoins(in: object) + misplacedTemplates(in: object)
        guard unknown.isEmpty else { throw PluginManifestError(issues: unknown) }
        do {
            return try ContractCoding.decoder.decode(PluginManifest.self, from: data)
        } catch let error as DecodingError {
            throw PluginManifestError(issues: [issue(for: error)])
        } catch {
            throw PluginManifestError(issues: [ValidationIssue(path: "", problem: "does not read")])
        }
    }

    // MARK: Shape checks

    private static let rootKeys: Set<String> = [
        "manifestVersion", "id", "name", "version", "license", "tier", "terms", "network", "settings", "feed",
        "program",
    ]
    private static let termsKeys: Set<String> = [
        "termsVersion", "mayStoreProducts", "mayKeepPhotos", "mayKeepModels", "mayShowInApp", "refreshDays",
        "removalDeadlineDays", "automatedAccess", "attribution",
    ]
    private static let networkKeys: Set<String> = [
        "hosts", "requestsPerSecond", "maxBytes", "maxRecords", "timeoutSeconds", "maxDocumentBytes",
    ]
    private static let settingKeys: Set<String> = ["key", "label", "secret", "required"]
    private static let feedKeys: Set<String> = [
        "url", "format", "delimiter", "defaultUnit", "headers", "fields", "rowPath", "pagination", "pages", "method",
        "body", "errorPath",
    ]
    private static let paginationKeys: Set<String> = [
        "type", "maxPages", "path", "param", "sizeParam", "size", "start", "in", "tokenPath", "totalPath",
    ]
    private static let pagesKeys: Set<String> = ["from", "extract", "maxPages"]
    private static let programKeys: Set<String> = [
        "executable", "interpreter", "allowsPost", "maxRunSeconds", "feeds",
    ]
    private static let specKeys: Set<String> = [
        "column", "columns", "split", "constant", "pattern", "group", "unit", "join", "template",
    ]

    /// Each key of `object` the manifest does not have, at any level, as an issue at its path.
    private static func unknownKeys(in object: [String: Any]) -> [ValidationIssue] {
        var found: [ValidationIssue] = []
        func check(_ value: Any?, known: Set<String>, at path: String) {
            guard let dictionary = value as? [String: Any] else { return }
            for key in dictionary.keys.sorted() where !known.contains(key) {
                found.append(ValidationIssue(path: "\(path)/\(key)", problem: "is not a key of the manifest"))
            }
        }
        check(object, known: rootKeys, at: "")
        check(object["terms"], known: termsKeys, at: "/terms")
        check(object["network"], known: networkKeys, at: "/network")
        for (index, setting) in ((object["settings"] as? [Any]) ?? []).enumerated() {
            check(setting, known: settingKeys, at: "/settings/\(index)")
        }
        check(object["program"], known: programKeys, at: "/program")
        if let feed = object["feed"] as? [String: Any] {
            check(feed, known: feedKeys, at: "/feed")
            check(feed["pagination"], known: paginationKeys, at: "/feed/pagination")
            check(feed["pages"], known: pagesKeys, at: "/feed/pages")
            let fields = (feed["fields"] as? [String: Any]) ?? [:]
            for key in fields.keys.sorted() {
                check(fields[key], known: specKeys, at: "/feed/fields/\(key)")
            }
        }
        return found
    }

    /// Each field mapping other than `itemID` that has a `join` (decision 1009), as an issue at its path.
    private static func misplacedJoins(in object: [String: Any]) -> [ValidationIssue] {
        let fields = ((object["feed"] as? [String: Any])?["fields"] as? [String: Any]) ?? [:]
        return fields.keys.sorted().compactMap { key in
            guard key != FieldSpec.joinTarget, let spec = fields[key] as? [String: Any], spec["join"] != nil else {
                return nil
            }
            return ValidationIssue(
                path: "/feed/fields/\(key)/join", problem: "applies to \(FieldSpec.joinTarget) only")
        }
    }

    /// Each field mapping other than `pageURL`, `affiliateURL` and `photos` that has a `template` (decision 1100), as an
    /// issue at its path.
    private static func misplacedTemplates(in object: [String: Any]) -> [ValidationIssue] {
        let fields = ((object["feed"] as? [String: Any])?["fields"] as? [String: Any]) ?? [:]
        return fields.keys.sorted().compactMap { key in
            guard !FieldSpec.templateTargets.contains(key), let spec = fields[key] as? [String: Any],
                spec["template"] != nil
            else { return nil }
            return ValidationIssue(
                path: "/feed/fields/\(key)/template", problem: "applies to \(FieldSpec.templateTargetList) only")
        }
    }

    private static func issue(for error: DecodingError) -> ValidationIssue {
        func path(_ codingPath: [any CodingKey]) -> String {
            codingPath.map { "/" + ($0.intValue.map(String.init) ?? $0.stringValue) }.joined()
        }
        switch error {
        case .keyNotFound(let key, let context):
            return ValidationIssue(path: path(context.codingPath + [key]), problem: "is required")
        case .typeMismatch(_, let context), .valueNotFound(_, let context):
            return ValidationIssue(path: path(context.codingPath), problem: "has the wrong type")
        case .dataCorrupted(let context):
            return ValidationIssue(path: path(context.codingPath), problem: "is not a valid value")
        @unknown default:
            return ValidationIssue(path: "", problem: "does not read")
        }
    }
}

/// Why a manifest was refused: each problem with its JSON Pointer path.
public struct PluginManifestError: Error, Sendable, Equatable, CustomStringConvertible {
    public var issues: [ValidationIssue]

    public init(issues: [ValidationIssue]) { self.issues = issues }

    public var description: String { issues.map(\.description).joined(separator: "; ") }
}

/// What a source's terms allow, as the manifest states them: flat, with `termsVersion` beside the permissions.
public struct PluginTerms: Codable, Sendable, Equatable {
    public var termsVersion: String
    public var mayStoreProducts: Bool
    public var mayKeepPhotos: Bool
    public var mayKeepModels: Bool
    public var mayShowInApp: Bool
    public var refreshDays: Int?
    public var removalDeadlineDays: Int?
    public var automatedAccess: CatalogTerms.AutomatedAccess
    public var attribution: String?

    public init(
        termsVersion: String, mayStoreProducts: Bool, mayKeepPhotos: Bool, mayKeepModels: Bool, mayShowInApp: Bool,
        refreshDays: Int? = nil, removalDeadlineDays: Int? = nil,
        automatedAccess: CatalogTerms.AutomatedAccess = .feed, attribution: String? = nil
    ) {
        self.termsVersion = termsVersion
        self.mayStoreProducts = mayStoreProducts
        self.mayKeepPhotos = mayKeepPhotos
        self.mayKeepModels = mayKeepModels
        self.mayShowInApp = mayShowInApp
        self.refreshDays = refreshDays
        self.removalDeadlineDays = removalDeadlineDays
        self.automatedAccess = automatedAccess
        self.attribution = attribution
    }

    /// The terms as a catalog header carries them (without the version, which the header holds apart).
    public var catalogTerms: CatalogTerms {
        CatalogTerms(
            mayStoreProducts: mayStoreProducts, mayKeepPhotos: mayKeepPhotos, mayKeepModels: mayKeepModels,
            mayShowInApp: mayShowInApp, refreshDays: refreshDays, removalDeadlineDays: removalDeadlineDays,
            automatedAccess: automatedAccess, attribution: attribution)
    }
}

/// The hosts a plugin may reach and its limits, under the host's ceilings, which no manifest can raise.
public struct PluginNetwork: Codable, Sendable, Equatable {
    public var hosts: [String]
    public var requestsPerSecond: Double?
    public var maxBytes: Int64?
    public var maxRecords: Int?
    public var timeoutSeconds: Double?
    /// The largest JSON or XML response that is parsed, under the host's 64 MB ceiling (decision 948).
    public var maxDocumentBytes: Int64?

    public init(
        hosts: [String], requestsPerSecond: Double? = nil, maxBytes: Int64? = nil, maxRecords: Int? = nil,
        timeoutSeconds: Double? = nil, maxDocumentBytes: Int64? = nil
    ) {
        self.maxDocumentBytes = maxDocumentBytes
        self.hosts = hosts
        self.requestsPerSecond = requestsPerSecond
        self.maxBytes = maxBytes
        self.maxRecords = maxRecords
        self.timeoutSeconds = timeoutSeconds
    }
}

/// A value the owner supplies once: a `{key}` slot in the feed's URL or headers. A secret lives in the Keychain.
public struct PluginSetting: Codable, Sendable, Equatable {
    public var key: String
    public var label: String
    public var secret: Bool
    public var required: Bool

    public init(key: String, label: String, secret: Bool = false, required: Bool = false) {
        self.key = key
        self.label = label
        self.secret = secret
        self.required = required
    }

    private enum CodingKeys: String, CodingKey { case key, label, secret, required }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        key = try container.decode(String.self, forKey: .key)
        label = try container.decode(String.self, forKey: .label)
        secret = try container.decodeIfPresent(Bool.self, forKey: .secret) ?? false
        required = try container.decodeIfPresent(Bool.self, forKey: .required) ?? false
    }
}

/// A tier-2 plugin's program (decision 960): what the host runs, and how. A script is run as `interpreter executable`;
/// a compiled binary (no `interpreter`) is run itself and must be signed.
public struct PluginProgram: Codable, Sendable, Equatable {
    /// The program, a path relative to the plugin's folder.
    public var executable: String
    /// The interpreter that runs a script: an absolute path that is its own real path, shown in the trust prompt.
    public var interpreter: String?
    /// Whether the program may ask the host for a `POST`.
    public var allowsPost: Bool
    /// The longest a run may take, in seconds, under the host's ceiling.
    public var maxRunSeconds: Int?
    /// The source's published feed or API: https addresses on the declared hosts, which may hold `{key}` slots of
    /// declared settings. Under `automatedAccess: feed` a program may fetch only these (any query), `robots.txt` and the
    /// addresses their answers give; under `allowed` they are fetched without a `robots.txt` check (decision 1153).
    public var feeds: [String]

    public init(
        executable: String, interpreter: String? = nil, allowsPost: Bool = false, maxRunSeconds: Int? = nil,
        feeds: [String] = []
    ) {
        self.executable = executable
        self.interpreter = interpreter
        self.allowsPost = allowsPost
        self.maxRunSeconds = maxRunSeconds
        self.feeds = feeds
    }

    private enum CodingKeys: String, CodingKey { case executable, interpreter, allowsPost, maxRunSeconds, feeds }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        executable = try container.decode(String.self, forKey: .executable)
        interpreter = try container.decodeIfPresent(String.self, forKey: .interpreter)
        allowsPost = try container.decodeIfPresent(Bool.self, forKey: .allowsPost) ?? false
        maxRunSeconds = try container.decodeIfPresent(Int.self, forKey: .maxRunSeconds)
        feeds = try container.decodeIfPresent([String].self, forKey: .feeds) ?? []
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(executable, forKey: .executable)
        try container.encodeIfPresent(interpreter, forKey: .interpreter)
        try container.encode(allowsPost, forKey: .allowsPost)
        try container.encodeIfPresent(maxRunSeconds, forKey: .maxRunSeconds)
        if !feeds.isEmpty { try container.encode(feeds, forKey: .feeds) }
    }
}

/// A feed to fetch and how its columns map to catalog fields (decision 917).
public struct PluginFeed: Codable, Sendable, Equatable {
    public enum Format: String, Codable, Sendable, CaseIterable { case csv, tsv, xml, json }
    public enum LengthUnit: String, Codable, Sendable, CaseIterable { case `in`, cm, mm, ft, m }
    public enum Method: String, Codable, Sendable, CaseIterable {
        case get = "GET"
        case post = "POST"
    }

    public var url: String
    public var format: Format
    /// One character, in place of the format's own comma or tab.
    public var delimiter: String?
    /// The unit a bare number takes in a dimension.
    public var defaultUnit: LengthUnit?
    public var headers: [String: String]
    /// Catalog field name (`itemID`, `identifiers.gtin`, `dimensions.width`) to where its value comes from: a column
    /// of a CSV or TSV feed, a path from the record of an XML or JSON one.
    public var fields: [String: FieldMapping]
    /// An XML or JSON feed's path to its records (decision 940); never on a CSV or TSV feed.
    public var rowPath: String?
    /// `GET` (the default) or `POST` (decision 945).
    public var method: Method?
    /// The JSON body of a `POST`, in which `{key}` slots of declared settings are filled inside string values.
    public var body: PluginJSON?
    /// A path in the response that, when it reads something, makes the response an error (GraphQL's `errors`).
    public var errorPath: String?
    /// How to reach the feed's next page (decision 941).
    public var pagination: PluginPagination?
    /// Product pages the feed or a sitemap lists, read for their JSON-LD (decision 943).
    public var pages: PluginPages?

    public init(
        url: String, format: Format, delimiter: String? = nil, defaultUnit: LengthUnit? = nil,
        headers: [String: String] = [:], fields: [String: FieldMapping] = [:], rowPath: String? = nil,
        pagination: PluginPagination? = nil, pages: PluginPages? = nil, method: Method? = nil, body: PluginJSON? = nil,
        errorPath: String? = nil
    ) {
        self.method = method
        self.body = body
        self.errorPath = errorPath
        self.url = url
        self.format = format
        self.delimiter = delimiter
        self.defaultUnit = defaultUnit
        self.headers = headers
        self.fields = fields
        self.rowPath = rowPath
        self.pagination = pagination
        self.pages = pages
    }

    private enum CodingKeys: String, CodingKey {
        case url, format, delimiter, defaultUnit, headers, fields, rowPath, pagination, pages, method, body, errorPath
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        url = try container.decode(String.self, forKey: .url)
        format = try container.decode(Format.self, forKey: .format)
        delimiter = try container.decodeIfPresent(String.self, forKey: .delimiter)
        defaultUnit = try container.decodeIfPresent(LengthUnit.self, forKey: .defaultUnit)
        headers = try container.decodeIfPresent([String: String].self, forKey: .headers) ?? [:]
        fields = try container.decodeIfPresent([String: FieldMapping].self, forKey: .fields) ?? [:]
        rowPath = try container.decodeIfPresent(String.self, forKey: .rowPath)
        pagination = try container.decodeIfPresent(PluginPagination.self, forKey: .pagination)
        pages = try container.decodeIfPresent(PluginPages.self, forKey: .pages)
        method = try container.decodeIfPresent(Method.self, forKey: .method)
        body = try container.decodeIfPresent(PluginJSON.self, forKey: .body)
        errorPath = try container.decodeIfPresent(String.self, forKey: .errorPath)
    }
}

/// How a feed continues past its first response (decision 941). `maxPages` is required and under the host's ceiling.
public struct PluginPagination: Codable, Sendable, Equatable {
    public enum Kind: String, Codable, Sendable, CaseIterable {
        /// The response's `Link` header names the next page with `rel="next"`.
        case linkHeader = "link-header"
        /// A path in the response body holds the next page's address.
        case nextURLPath = "next-url-path"
        /// The host sets a query parameter to the number of records read so far.
        case offset
        /// The host sets a query parameter to the page number.
        case page
        /// A path in the response holds a token the host writes at `param` for the next request (decision 945).
        case token
    }
    /// Where `param` points: a query parameter of the URL, or a dotted path into the request's JSON body.
    public enum Target: String, Codable, Sendable, CaseIterable { case url, body }

    public var type: Kind
    /// The most pages one run reads.
    public var maxPages: Int
    /// `next-url-path`: the path in the body (same language as a field's) to the next address.
    public var path: String?
    /// `offset` and `page`: the query parameter the host sets.
    public var param: String?
    /// `offset` and `page`: a query parameter that carries `size`, set by the host when both are given.
    public var sizeParam: String?
    /// `offset` and `page`: the records a page holds; a page with fewer is the last.
    public var size: Int?
    /// `page`: the number of the first page; 1 when absent.
    public var start: Int?
    /// Where `param` and `sizeParam` point; the URL when absent.
    public var `in`: Target?
    /// `token`: the path in the response to the next page's token.
    public var tokenPath: String?
    /// `offset`: the path in the response to the total number of records; the offset stops when it reaches it.
    public var totalPath: String?

    public init(
        type: Kind, maxPages: Int, path: String? = nil, param: String? = nil, sizeParam: String? = nil,
        size: Int? = nil, start: Int? = nil, in target: Target? = nil, tokenPath: String? = nil,
        totalPath: String? = nil
    ) {
        self.in = target
        self.tokenPath = tokenPath
        self.totalPath = totalPath
        self.type = type
        self.maxPages = maxPages
        self.path = path
        self.param = param
        self.sizeParam = sizeParam
        self.size = size
        self.start = start
    }
}

/// Product pages read for the JSON-LD `Product` or `ProductGroup` they carry (decision 943).
public struct PluginPages: Codable, Sendable, Equatable {
    public enum Source: String, Codable, Sendable, CaseIterable {
        /// The feed's records give the pages' addresses (`pageURL`).
        case feed
        /// The feed is an XML sitemap.
        case sitemap
        /// The pages the owner sends to Drawing Room from the plugin's hosts, read from what was captured and never
        /// fetched (decision 999). `feed.url` names the site and is never fetched either.
        case user
    }
    public enum Extract: String, Codable, Sendable, CaseIterable { case jsonld }

    public var from: Source
    public var extract: Extract
    /// The most requests a crawl makes, sitemaps included.
    public var maxPages: Int

    public init(from: Source, extract: Extract = .jsonld, maxPages: Int) {
        self.from = from
        self.extract = extract
        self.maxPages = maxPages
    }
}

/// Where a field's value comes from: a string is shorthand for one column.
public enum FieldMapping: Codable, Sendable, Equatable {
    case column(String)
    case spec(FieldSpec)

    public init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let name = try? container.decode(String.self) {
            self = .column(name)
        } else {
            self = .spec(try container.decode(FieldSpec.self))
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .column(let name): try container.encode(name)
        case .spec(let spec): try container.encode(spec)
        }
    }
}

/// One field's source in full: exactly one of `column`, `columns`, `constant` or `template`, then optionally `split`,
/// one anchored `pattern` with a capture `group`, and a `unit` for a dimension. `columns` with `join` builds one value
/// from several paths, for `itemID` alone (decision 1009); `template` builds an address from fixed text and
/// placeholders, for `pageURL`, `affiliateURL` and `photos` alone (decision 1100).
public struct FieldSpec: Codable, Sendable, Equatable {
    /// The one field a `join` may build.
    public static let joinTarget = "itemID"
    /// The longest `join` text, in characters.
    public static let maximumJoinLength = 4
    /// The fields a `template` may build: addresses (decision 1100).
    public static let templateTargets: Set<String> = ["pageURL", "affiliateURL", "photos"]
    /// `templateTargets` in words, for an issue.
    public static let templateTargetList = "pageURL, affiliateURL and photos"
    /// The longest `template`, in characters.
    public static let maximumTemplateLength = 500
    /// The most placeholders a `template` may hold.
    public static let maximumTemplatePlaceholders = 8

    public var column: String?
    /// Several columns or paths: each one's values, for `photos`; with `join`, one value from all of them.
    public var columns: [String]?
    /// Joins the one value of each of `columns`, in order, with this text; a part missing or holding several values
    /// leaves the row without one.
    public var join: String?
    /// Splits each cell into several values (photos).
    public var split: String?
    public var constant: String?
    /// Fixed text with `{<path>}` placeholders, each filled with its path's one value, percent-encoded; `{{` and `}}`
    /// are literal braces (`FieldTemplate`, decision 1100).
    public var template: String?
    public var pattern: String?
    /// The capture group a `pattern` takes; 1 when absent.
    public var group: Int?
    public var unit: PluginFeed.LengthUnit?

    public init(
        column: String? = nil, columns: [String]? = nil, join: String? = nil, split: String? = nil,
        constant: String? = nil, template: String? = nil, pattern: String? = nil, group: Int? = nil,
        unit: PluginFeed.LengthUnit? = nil
    ) {
        self.column = column
        self.columns = columns
        self.join = join
        self.split = split
        self.constant = constant
        self.template = template
        self.pattern = pattern
        self.group = group
        self.unit = unit
    }
}

/// Any JSON value, for a request body a manifest writes (decision 945).
public enum PluginJSON: Codable, Sendable, Equatable {
    case null
    case bool(Bool)
    case number(Double)
    case string(String)
    case array([PluginJSON])
    case object([String: PluginJSON])

    public init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
        } else if let value = try? container.decode(Bool.self) {
            self = .bool(value)
        } else if let value = try? container.decode(Double.self) {
            self = .number(value)
        } else if let value = try? container.decode(String.self) {
            self = .string(value)
        } else if let value = try? container.decode([PluginJSON].self) {
            self = .array(value)
        } else {
            self = .object(try container.decode([String: PluginJSON].self))
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .null: try container.encodeNil()
        case .bool(let value): try container.encode(value)
        case .number(let value): try container.encode(value)
        case .string(let value): try container.encode(value)
        case .array(let value): try container.encode(value)
        case .object(let value): try container.encode(value)
        }
    }
}
