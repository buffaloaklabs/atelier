import AtelierCore
import Foundation

/// What indexing a plugin's catalog with no model did.
public struct CatalogIndexResult: Sendable, Equatable {
    public var products: Int
    /// Why nothing was indexed, when nothing was.
    public var skipped: String?
}

/// Puts a source's newest catalog file into the suggestion index with no model at all (decision 956): products are
/// normalized and stamped as `SuggestionIndexPass` does, but no category is proposed a kind, nothing is judged and no
/// photo is fetched, so a product with an unmapped category stays unmapped and every product stays unjudged, which
/// Suggest… ranks with a neutral style term. `atelier suggestions index <id>` still judges them. Only a complete
/// snapshot is indexed, a source whose terms keep no products never is, and a catalog file placed by hand or a source
/// the registry does not know is refused.
public enum CatalogIndexer {
    public static func index(
        _ id: String, store: SuggestionStore, registry: SourceRegistry, now: Date
    ) throws(SuggestionStoreError) -> CatalogIndexResult {
        guard let source = registry.source(id: id) as? PluginSource else {
            return CatalogIndexResult(products: 0, skipped: "its catalog is not a known source")
        }
        guard source.terms.mayStoreProducts else {
            return CatalogIndexResult(products: 0, skipped: "its terms do not allow keeping products")
        }
        guard let file = SourceRegistry.newestCatalogFile(in: store.sourceFolder(id)),
            let data = try? Data(contentsOf: file)
        else { return CatalogIndexResult(products: 0, skipped: "it has no catalog file") }
        let catalog = CatalogReader.read(data, expectedSource: id)
        guard let header = catalog.header else {
            return CatalogIndexResult(products: 0, skipped: "its catalog has no readable header")
        }
        guard header.complete else {
            return CatalogIndexResult(products: 0, skipped: "its catalog is incomplete")
        }
        let stamp = SourceStamp(
            fetchedAt: header.fetchedAt ?? now, refreshDays: source.terms.refreshDays,
            termsVersion: header.termsVersion)
        let records = catalog.products.map(FeedRecord.init)
        let products = SuggestionNormalizer.normalize(
            records, source: id, into: try store.products(), seenAt: stamp.fetchedAt, complete: true, stamp: stamp)
        try store.write(products: products)
        return CatalogIndexResult(products: records.count, skipped: nil)
    }
}
