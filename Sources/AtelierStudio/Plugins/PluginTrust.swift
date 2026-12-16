import AtelierCore
import Foundation

/// Where an installed plugin came from (decision 915): a folder on this Mac, or a git address at a commit. Encoded as
/// `{"type": "<case>", …fields}`, as the contracts do.
public enum PluginOrigin: Codable, Sendable, Equatable {
    case folder(String)
    case git(url: String, commit: String)

    private enum CodingKeys: String, CodingKey { case type, path, url, commit }
    private enum Kind: String, Codable { case folder, git }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        switch try container.decode(Kind.self, forKey: .type) {
        case .folder: self = .folder(try container.decode(String.self, forKey: .path))
        case .git:
            self = .git(
                url: try container.decode(String.self, forKey: .url),
                commit: try container.decode(String.self, forKey: .commit))
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .folder(let path):
            try container.encode(Kind.folder, forKey: .type)
            try container.encode(path, forKey: .path)
        case .git(let url, let commit):
            try container.encode(Kind.git, forKey: .type)
            try container.encode(url, forKey: .url)
            try container.encode(commit, forKey: .commit)
        }
    }

    /// The origin in a sentence.
    public var words: String {
        switch self {
        case .folder(let path): "folder \(path)"
        case .git(let url, let commit): "\(url) at \(commit.prefix(12))"
        }
    }
}

/// The owner's tightenings of a source's terms (decision 915): each `nil` means no change, and only the restrictive
/// direction exists. A hand-edited file that loosens (a `true`, a larger number, a more permissive access) is read as
/// no change, because `effectiveTerms` takes the stricter of the manifest and these.
public struct TermsTightenings: Codable, Sendable, Equatable {
    /// Only `false` means anything: do not keep products, photos, models, or show them in the app.
    public var storeProducts: Bool?
    public var keepPhotos: Bool?
    public var keepModels: Bool?
    public var showInApp: Bool?
    public var refreshDays: Int?
    public var removalDeadlineDays: Int?
    public var automatedAccess: CatalogTerms.AutomatedAccess?

    public init(
        storeProducts: Bool? = nil, keepPhotos: Bool? = nil, keepModels: Bool? = nil, showInApp: Bool? = nil,
        refreshDays: Int? = nil, removalDeadlineDays: Int? = nil, automatedAccess: CatalogTerms.AutomatedAccess? = nil
    ) {
        self.storeProducts = storeProducts
        self.keepPhotos = keepPhotos
        self.keepModels = keepModels
        self.showInApp = showInApp
        self.refreshDays = refreshDays
        self.removalDeadlineDays = removalDeadlineDays
        self.automatedAccess = automatedAccess
    }

    /// Whether no tightening is set.
    public var isEmpty: Bool { self == TermsTightenings() }

    /// The terms these tightenings allow at most: a field with no tightening allows everything, so `stricter(than:)` with
    /// this takes the other side whole. A loosening in a hand-edited file allows no more than none does.
    public var ceiling: SuggestionSourceTerms {
        SuggestionSourceTerms(
            mayStoreProducts: storeProducts != false, mayKeepPhotos: keepPhotos != false,
            mayShowInApp: showInApp != false, refreshDays: refreshDays.flatMap { $0 >= 1 ? $0 : nil },
            mayKeepModels: keepModels != false, removalDeadlineDays: removalDeadlineDays.flatMap { $0 >= 1 ? $0 : nil },
            automatedAccess: automatedAccess ?? .allowed, attribution: nil, termsVersion: nil)
    }

    /// `terms` with every tightening applied: the stricter of the two, field by field. The version and the attribution
    /// stay `terms`'.
    public func applied(to terms: SuggestionSourceTerms) -> SuggestionSourceTerms {
        terms.stricter(than: ceiling)
    }

    /// The manifest's terms, then every tightening applied through `stricter(than:)`: the version and the attribution
    /// stay the manifest's.
    public func effectiveTerms(of manifest: PluginTerms) -> SuggestionSourceTerms {
        applied(to: SuggestionSourceTerms(manifest.catalogTerms, termsVersion: manifest.termsVersion))
    }
}

/// What a tier-2 plugin's program was when the owner accepted it (decisions 964 and 970): the file, the interpreter and
/// whether it is a script or a compiled program, for `plugins list` and the Catalogs pane when the copy no longer reads.
public struct AcceptedProgram: Codable, Sendable, Equatable {
    public var executable: String
    public var interpreter: String?
    public var kind: String

    public init(executable: String, interpreter: String?) {
        self.executable = executable
        self.interpreter = interpreter
        kind = interpreter == nil ? "compiled" : "script"
    }
}

/// What the owner accepted when installing a plugin.
public struct PluginTrustRecord: Codable, Sendable, Equatable {
    /// SHA-256 of `plugin.json` as accepted.
    public var manifestSHA256: String
    /// The tree hash of the plugin's folder as accepted.
    public var treeSHA256: String
    public var acceptedTermsVersion: String
    public var acceptedHosts: [String]
    public var acceptedAt: Date
    public var origin: PluginOrigin
    public var tightenings: TermsTightenings
    /// The keys of the plugin's secret settings, recorded at install so a removal finds their stored secrets even when
    /// the copy no longer reads.
    public var secretKeys: [String]
    /// The program the owner accepted, for a tier-2 plugin.
    public var program: AcceptedProgram?
    /// The terms the owner accepted, as the manifest stated them (decision 994); `nil` in a record written before the
    /// field, when only `acceptedTermsVersion` is known.
    public var acceptedTerms: PluginTerms?
    /// Since when the owner has accepted the plugin as the reader of its site's sent pages (decisions 999 and 1003): set
    /// when it is installed or updated as a `from: "user"` plugin, kept by an update that keeps it one for the same site.
    /// A page sent before it is never routed to the plugin. `nil` for any other plugin, and in a record written before
    /// the field, when `acceptedAt` stands in.
    public var pageReaderSince: Date?

    public init(
        manifestSHA256: String, treeSHA256: String, acceptedTermsVersion: String, acceptedHosts: [String],
        acceptedAt: Date, origin: PluginOrigin, tightenings: TermsTightenings = TermsTightenings(),
        secretKeys: [String] = [], program: AcceptedProgram? = nil, acceptedTerms: PluginTerms? = nil,
        pageReaderSince: Date? = nil
    ) {
        self.pageReaderSince = pageReaderSince
        self.acceptedTerms = acceptedTerms
        self.program = program
        self.manifestSHA256 = manifestSHA256
        self.treeSHA256 = treeSHA256
        self.acceptedTermsVersion = acceptedTermsVersion
        self.acceptedHosts = acceptedHosts
        self.acceptedAt = acceptedAt
        self.origin = origin
        self.tightenings = tightenings
        self.secretKeys = secretKeys
    }

    private enum CodingKeys: String, CodingKey {
        case manifestSHA256, treeSHA256, acceptedTermsVersion, acceptedHosts, acceptedAt, origin, tightenings,
            secretKeys, program, acceptedTerms, pageReaderSince
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        manifestSHA256 = try container.decode(String.self, forKey: .manifestSHA256)
        treeSHA256 = try container.decode(String.self, forKey: .treeSHA256)
        acceptedTermsVersion = try container.decode(String.self, forKey: .acceptedTermsVersion)
        acceptedHosts = try container.decode([String].self, forKey: .acceptedHosts)
        acceptedAt = try container.decode(Date.self, forKey: .acceptedAt)
        origin = try container.decode(PluginOrigin.self, forKey: .origin)
        tightenings = try container.decodeIfPresent(TermsTightenings.self, forKey: .tightenings) ?? TermsTightenings()
        secretKeys = try container.decodeIfPresent([String].self, forKey: .secretKeys) ?? []
        program = try container.decodeIfPresent(AcceptedProgram.self, forKey: .program)
        acceptedTerms = try container.decodeIfPresent(PluginTerms.self, forKey: .acceptedTerms)
        pageReaderSince = try container.decodeIfPresent(Date.self, forKey: .pageReaderSince)
    }
}

/// `plugins/trust.json`: each installed plugin's record, by id.
public struct PluginTrustFile: Codable, Sendable, Equatable {
    public static let currentSchemaVersion = 1

    public var schemaVersion: Int
    public var plugins: [String: PluginTrustRecord]

    public init(schemaVersion: Int = PluginTrustFile.currentSchemaVersion, plugins: [String: PluginTrustRecord] = [:]) {
        self.schemaVersion = schemaVersion
        self.plugins = plugins
    }
}

/// `plugins/settings.json`: the non-secret values of each plugin's settings, by plugin and key. Secrets are never here.
public struct PluginSettingValues: Codable, Sendable, Equatable {
    public static let currentSchemaVersion = 1

    public var schemaVersion: Int
    public var values: [String: [String: String]]

    public init(schemaVersion: Int = PluginSettingValues.currentSchemaVersion, values: [String: [String: String]] = [:])
    {
        self.schemaVersion = schemaVersion
        self.values = values
    }
}
