import AtelierCore
import Foundation

/// A catalog's snapshot: always the whole catalog as the host last knew it, so a file's absence of a product means the
/// source dropped it (decision 911).
public enum CatalogSnapshot {
    /// The previous snapshot's products with `upserts` replacing or joining them and `deletes` (item IDs) removed: the
    /// previous order, new products appended in the order given. An upsert of an item twice keeps the last; a delete of
    /// an unknown item changes nothing.
    public static func merged(
        previous: [CatalogProduct], upserts: [CatalogProduct], deletes: Set<String>
    ) -> [CatalogProduct] {
        var latest: [String: CatalogProduct] = [:]
        var order: [String] = []
        for product in previous where latest[product.itemID] == nil {
            latest[product.itemID] = product
            order.append(product.itemID)
        }
        for product in upserts {
            if latest[product.itemID] == nil { order.append(product.itemID) }
            latest[product.itemID] = product
        }
        return order.filter { !deletes.contains($0) }.compactMap { latest[$0] }
    }
}
