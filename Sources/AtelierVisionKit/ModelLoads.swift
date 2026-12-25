import Foundation

/// What to load and what to let go of so that `pieces` can be drawn, each file once however many pieces share it
/// (decision 1634). A file in the cache is named by its digest, so one already loaded is never out of date.
public struct ModelLoads: Sendable, Equatable {
    /// The files to load, in the pieces' order.
    public var needed: [URL]
    /// The files loaded that no piece names.
    public var stale: Set<URL>

    init(needed: [URL], stale: Set<URL>) {
        self.needed = needed
        self.stale = stale
    }

    public init(for pieces: [PlacedPiece], loaded: Set<URL>) {
        var seen = loaded
        needed = pieces.compactMap(\.model).filter { seen.insert($0).inserted }
        stale = loaded.subtracting(pieces.compactMap(\.model))
    }
}
