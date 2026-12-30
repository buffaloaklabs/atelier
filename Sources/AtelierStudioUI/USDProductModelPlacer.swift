#if os(macOS)
    import AtelierCore
    import AtelierStudio
    import AtelierUSD
    import Foundation

    /// Writes a product's model at its size with `PieceModelNormalizer`, in USD's one turn (decision 1720).
    struct USDProductModelPlacer: ProductModelPlacing {
        func place(
            _ source: URL, turn: Double?, trying steps: [Double], size: ItemSize, name: String, in folder: URL
        ) async -> Result<PlacedProductModel, ProductLookRefusal> {
            await Task.detached(executorPreference: USDWork.executor, priority: .userInitiated) {
                Self.write(source, turn: turn, trying: steps, size: size, name: name, in: folder)
            }.value
        }

        /// `place`, for a caller already on USD's executor.
        static func write(
            _ source: URL, turn: Double?, trying steps: [Double], size: ItemSize, name: String, in folder: URL
        ) -> Result<PlacedProductModel, ProductLookRefusal> {
            var start = turn ?? 0
            if turn == nil, let shape = try? PieceModelCheck.shape(modelAt: source) {
                start = shape.footprint.startingTurn()
            }
            var reason = "its model could not be read."
            for step in steps {
                let turn = Angle.normalized(start + step)
                let file = folder.appending(path: "model-\(name)-\(UUID().uuidString).usdz")
                do throws(PieceModelNormalizeError) {
                    _ = try PieceModelNormalizer.write(modelAt: source, turnedBy: turn, scaledTo: size, to: file)
                    return .success(PlacedProductModel(file: file, turn: turn))
                } catch {
                    reason = error.description
                    guard case .distorted = error else { break }
                    reason = ProductPreviewText.anotherShape
                }
            }
            return .failure(ProductLookRefusal(reason: reason))
        }
    }
#endif
