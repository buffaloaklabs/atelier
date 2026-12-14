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

    public var schemaVersion: Int
    /// The made-up feed, relative to `Fixtures/`.
    public var feed: String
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

    /// Writes the feed's products and the judgments into `store`, the judgments stamped with `profiles`' versions.
    public func install(into store: SuggestionStore, fixturesRoot: URL, profiles: [DesignProfile]) throws {
        let feedURL = fixturesRoot.appending(path: feed)
        let source = MadeUpFeedSource()
        let records = source.read(try Data(contentsOf: feedURL)).records
        let products = SuggestionNormalizer.normalize(records, source: source.id, into: [], seenAt: seenAt)
        try store.write(products: products)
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
