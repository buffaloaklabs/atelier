#if os(macOS)
    import AtelierCore
    import AtelierStudio
    import AtelierUSD
    import Foundation
    import Synchronization

    /// The seats pieces' models show (`PieceModelCheck.seat`), each read once for a model's file and the size it is drawn
    /// at, since a held arrow key asks again for every step (decision 1921). A model replaced or turned has a new
    /// modification date and is read again.
    final class SeatReadings: Sendable {
        private struct Key: Hashable {
            var path: String
            var modified: Date?
            var bytes: Int?
            var kind: FurnitureKind
            var measures: [Double]
        }

        /// More seats than a room holds; past it every reading is dropped.
        private static let limit = 64

        private let readings = Mutex<[Key: SeatFinder.Seat?]>([:])

        /// The seat the model of `item`'s piece shows; `nil` without a piece, a model or a seat in it. It reads files, so
        /// it is called off the main actor.
        func seat(of item: PlacedItem, in catalog: PieceCatalog) -> SeatFinder.Seat? {
            guard let id = item.pieceID, let piece = try? catalog.piece(id),
                case .success(let url) = catalog.modelURL(for: piece)
            else { return nil }
            let file = try? FileManager.default.attributesOfItem(atPath: url.path)
            let key = Key(
                path: url.path, modified: file?[.modificationDate] as? Date, bytes: file?[.size] as? Int,
                kind: item.kind, measures: [item.size.width, item.size.depth, item.size.height])
            if let known = readings.withLock({ $0[key] }) { return known }
            let seat = PieceModelCheck.seat(modelAt: url, kind: item.kind, size: item.size)
            readings.withLock { readings in
                if readings.count >= Self.limit { readings.removeAll() }
                readings[key] = .some(seat)
            }
            return seat
        }
    }
#endif
