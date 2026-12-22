import AtelierCore
import Foundation

/// A made-up suggestion index for screenshots and tests (`--suggestion-script`, decision 873): the made-up feed's
/// products and made-up judgments, installed into a store in a temporary folder, so no launch reads or writes the
/// owner's index and no launch makes a call.
public struct SuggestionScript: Codable, Sendable, Equatable {
    public static let currentSchemaVersion = 1

    /// A made-up judgment of one feed row.
    public struct Judgment: Codable, Sendable, Equatable {
        /// The feed's item ID, `MU-0001`.
        public var item: String
        /// Verdicts by profile ID; each is recorded at the profile's current version.
        public var verdicts: [String: StyleVerdict]
        public var materials: [String]
        public var visualWeight: VisualWeight
        public var legs: Legs
        public var ornament: Ornament
    }

    /// A made-up size read from a feed row's page (decision 986), recorded as Read Size from Page records one.
    public struct PageSize: Codable, Sendable, Equatable {
        /// The feed's item ID, `MU-0102`.
        public var item: String
        /// Meters.
        public var width: Double
        public var depth: Double
        public var height: Double?
        public var readAt: Date
    }

    public var schemaVersion: Int
    /// The made-up feed, relative to `Fixtures/`.
    public var feed: String
    /// More made-up feed files of the same source, relative to `Fixtures/`, read after `feed`.
    public var moreFeeds: [String]?
    /// Made-up catalog files in the standard format, relative to `Fixtures/`, each a source of its own whose header
    /// states its terms, such as a credit; indexed after the feeds.
    public var catalogs: [String]?
    /// Sizes read from made-up pages.
    public var pageSizes: [PageSize]?
    /// When its prices were seen.
    public var seenAt: Date
    public var judgments: [Judgment]

    public static func read(_ url: URL) throws -> SuggestionScript {
        let script = try ContractCoding.decoder.decode(SuggestionScript.self, from: Data(contentsOf: url))
        guard script.schemaVersion <= currentSchemaVersion else {
            throw SuggestionStoreError.newerVersion(path: url.path, version: script.schemaVersion)
        }
        return script
    }

    /// The source a catalog file's header names.
    private struct CatalogSourceLine: Decodable {
        var source: String?
    }

    /// Writes the feeds' products, the catalogs' as a run of each source would leave them, the sizes read from their pages and the judgments into `store`, the judgments stamped
    /// with `profiles`' versions.
    public func install(into store: SuggestionStore, fixturesRoot: URL, profiles: [DesignProfile]) throws {
        let source = MadeUpFeedSource()
        var records: [FeedRecord] = []
        for name in [feed] + (moreFeeds ?? []) {
            records += source.read(try Data(contentsOf: fixturesRoot.appending(path: name))).records
        }
        let products = SuggestionNormalizer.normalize(records, source: source.id, into: [], seenAt: seenAt)
        try store.write(products: products)
        for size in pageSizes ?? [] {
            let id = SuggestionNormalizer.productID(source: source.id, itemID: size.item)
            guard let product = products.first(where: { $0.id == id }) else { continue }
            try store.recordPageSize(
                PageSizeRecord(
                    source: source.id, itemID: size.item, productID: id, width: size.width, depth: size.depth,
                    height: size.height, pageURL: product.pageURL, readAt: size.readAt))
        }
        for name in catalogs ?? [] {
            let file = fixturesRoot.appending(path: name)
            let data = try Data(contentsOf: file)
            guard let line = data.split(separator: 0x0A).first,
                let id = try ContractCoding.decoder.decode(CatalogSourceLine.self, from: Data(line)).source,
                CatalogReader.read(data, expectedSource: id).header != nil
            else { throw CocoaError(.fileReadCorruptFile, userInfo: [NSFilePathErrorKey: file.path]) }
            let folder = store.sourceFolder(id)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try data.write(to: folder.appending(path: CatalogFileName.name(for: seenAt)))
            _ = try CatalogIndexer.index(
                id, store: store, registry: SourceRegistry.loadInstalled(store: store), now: seenAt)
        }
        let versions = Dictionary(uniqueKeysWithValues: profiles.map { ($0.id, $0.version) })
        for judgment in judgments {
            let id = SuggestionNormalizer.productID(source: source.id, itemID: judgment.item)
            guard let product = products.first(where: { $0.id == id }) else { continue }
            try store.appendJudgment(
                SuggestionJudgmentLine(
                    productID: id,
                    judgment: StyleJudgment(
                        verdicts: judgment.verdicts, kind: product.kind, notFurniture: false,
                        materials: judgment.materials, visualWeight: judgment.visualWeight, legs: judgment.legs,
                        ornament: judgment.ornament, droppedMaterials: 0),
                    model: "made-up", promptVersion: 2, promptHash: "made-up",
                    profileVersions: versions.filter { judgment.verdicts[$0.key] != nil }, photoSHA256: nil,
                    date: seenAt))
        }
    }
}
