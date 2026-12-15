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
    /// 1 for a manifest Drawing Room runs; 2 is a program plugin, which this version refuses.
    public var tier: Int
    public var terms: PluginTerms
    public var network: PluginNetwork
    public var settings: [PluginSetting]
    /// What to fetch and how to read it; tier 2 omits it.
    public var feed: PluginFeed?

    public init(
        manifestVersion: Int = PluginManifest.currentManifestVersion, id: String, name: String, version: String,
        license: String, tier: Int = 1, terms: PluginTerms, network: PluginNetwork, settings: [PluginSetting] = [],
        feed: PluginFeed? = nil
    ) {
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
        case manifestVersion, id, name, version, license, tier, terms, network, settings, feed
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
        let unknown = unknownKeys(in: object)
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
    ]
    private static let termsKeys: Set<String> = [
        "termsVersion", "mayStoreProducts", "mayKeepPhotos", "mayKeepModels", "mayShowInApp", "refreshDays",
        "removalDeadlineDays", "automatedAccess", "attribution",
    ]
    private static let networkKeys: Set<String> = [
        "hosts", "requestsPerSecond", "maxBytes", "maxRecords", "timeoutSeconds",
    ]
    private static let settingKeys: Set<String> = ["key", "label", "secret", "required"]
    private static let feedKeys: Set<String> = ["url", "format", "delimiter", "defaultUnit", "headers", "fields"]
    private static let specKeys: Set<String> = ["column", "columns", "split", "constant", "pattern", "group", "unit"]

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
        if let feed = object["feed"] as? [String: Any] {
            check(feed, known: feedKeys, at: "/feed")
            let fields = (feed["fields"] as? [String: Any]) ?? [:]
            for key in fields.keys.sorted() {
                check(fields[key], known: specKeys, at: "/feed/fields/\(key)")
            }
        }
        return found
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

    public init(
        hosts: [String], requestsPerSecond: Double? = nil, maxBytes: Int64? = nil, maxRecords: Int? = nil,
        timeoutSeconds: Double? = nil
    ) {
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

/// A feed to fetch and how its columns map to catalog fields (decision 917).
public struct PluginFeed: Codable, Sendable, Equatable {
    public enum Format: String, Codable, Sendable, CaseIterable { case csv, tsv, xml, json }
    public enum LengthUnit: String, Codable, Sendable, CaseIterable { case `in`, cm, mm, ft, m }

    public var url: String
    public var format: Format
    /// One character, in place of the format's own comma or tab.
    public var delimiter: String?
    /// The unit a bare number takes in a dimension.
    public var defaultUnit: LengthUnit?
    public var headers: [String: String]
    /// Catalog field name (`itemID`, `identifiers.gtin`, `dimensions.width`) to where its value comes from.
    public var fields: [String: FieldMapping]

    public init(
        url: String, format: Format, delimiter: String? = nil, defaultUnit: LengthUnit? = nil,
        headers: [String: String] = [:], fields: [String: FieldMapping] = [:]
    ) {
        self.url = url
        self.format = format
        self.delimiter = delimiter
        self.defaultUnit = defaultUnit
        self.headers = headers
        self.fields = fields
    }

    private enum CodingKeys: String, CodingKey { case url, format, delimiter, defaultUnit, headers, fields }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        url = try container.decode(String.self, forKey: .url)
        format = try container.decode(Format.self, forKey: .format)
        delimiter = try container.decodeIfPresent(String.self, forKey: .delimiter)
        defaultUnit = try container.decodeIfPresent(LengthUnit.self, forKey: .defaultUnit)
        headers = try container.decodeIfPresent([String: String].self, forKey: .headers) ?? [:]
        fields = try container.decodeIfPresent([String: FieldMapping].self, forKey: .fields) ?? [:]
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

/// One field's source in full: exactly one of `column`, `columns` or `constant`, then optionally `split`, one anchored
/// `pattern` with a capture `group`, and a `unit` for a dimension.
public struct FieldSpec: Codable, Sendable, Equatable {
    public var column: String?
    public var columns: [String]?
    /// Splits each cell into several values (photos).
    public var split: String?
    public var constant: String?
    public var pattern: String?
    /// The capture group a `pattern` takes; 1 when absent.
    public var group: Int?
    public var unit: PluginFeed.LengthUnit?

    public init(
        column: String? = nil, columns: [String]? = nil, split: String? = nil, constant: String? = nil,
        pattern: String? = nil, group: Int? = nil, unit: PluginFeed.LengthUnit? = nil
    ) {
        self.column = column
        self.columns = columns
        self.split = split
        self.constant = constant
        self.pattern = pattern
        self.group = group
        self.unit = unit
    }
}
