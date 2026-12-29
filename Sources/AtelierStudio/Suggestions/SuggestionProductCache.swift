import Foundation
import Synchronization

/// The index's products as last decoded, shared by every product plan's build while Products is open or a run card's
/// products wait (decision 1231), and by every refresh of Suggest… while it is open (decision 1978): `products.json` may hold many thousands, and a run of edits would decode it each
/// time. Kept for the file's modification date and size, so a file written again is read again.
public final class SuggestionProductCache: Sendable {
    private struct Stamp: Equatable {
        var path: String
        var modified: Date
        var size: Int
    }

    private struct State {
        var kept: (stamp: Stamp, products: [SuggestionProduct])?
        /// Counts the drops, so a read under way when the products were dropped keeps nothing.
        var drops = 0
        var reads = 0
    }

    private let state = Mutex(State())
    /// Held through a read, so builds asking at once wait for one decode; `drop()` never takes it.
    private let reading = Mutex(())

    public init() {}

    /// How many times the file was decoded.
    var reads: Int { state.withLock { $0.reads } }
    var isEmpty: Bool { state.withLock { $0.kept == nil } }

    /// Every product of `store`'s index, decoded only when the file differs from the one kept; `nil` when the task was
    /// canceled, checked before the decode and after it.
    public func products(of store: SuggestionStore) throws(SuggestionStoreError) -> [SuggestionProduct]? {
        try reading.withLock { _ throws(SuggestionStoreError) -> [SuggestionProduct]? in
            guard !Task.isCancelled else { return nil }
            // Taken before the read: a file replaced meanwhile is read again the next time.
            let stamp = Self.stamp(of: store.productsFile)
            let (kept, drops) = state.withLock { state in
                (stamp != nil && state.kept?.stamp == stamp ? state.kept?.products : nil, state.drops)
            }
            if let kept { return kept }
            let products = try store.products()
            state.withLock { state in
                state.reads += 1
                if let stamp, state.drops == drops { state.kept = (stamp, products) }
            }
            return Task.isCancelled ? nil : products
        }
    }

    /// Lets the products go.
    public func drop() {
        state.withLock { state in
            state.kept = nil
            state.drops += 1
        }
    }

    private static func stamp(of url: URL) -> Stamp? {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
            let modified = attributes[.modificationDate] as? Date, let size = attributes[.size] as? Int
        else { return nil }
        return Stamp(path: url.path, modified: modified, size: size)
    }
}
