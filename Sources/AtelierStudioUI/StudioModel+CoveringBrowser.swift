#if os(macOS)
    import AtelierCore
    import AtelierStudio
    import Foundation

    /// The covering sheet's open catalog (decision 2132).
    struct CoveringBrowsing: Equatable {
        /// Whether it chooses the drapery over the covering, which is always a drapery.
        var isDrapery: Bool
        var browse: CoveringBrowse
    }

    extension StudioModel {
        /// Opens the catalog in the covering sheet, on the layer's kind of covering.
        func browseCoverings(isDrapery: Bool, search: String = "") {
            guard let state = coveringSheet, !state.isSaving, !state.isTaking, let form = state.form else { return }
            let types = CoveringBrowse.types(in: coveringCatalogScan.catalogs)
            var type = isDrapery ? .drapery : form.base.type
            if !isDrapery, !types.contains(type), let first = types.first { type = first }
            coveringSheet?.browsing = CoveringBrowsing(
                isDrapery: isDrapery, browse: CoveringBrowse(type: type, search: search))
        }

        /// Gives the sheet's covering, or the drapery over it, the product `product`: its swatch is stored in the
        /// house's images first, so the covering is drawn without the catalog. One whose swatch cannot be stored is
        /// taken in its color, and the sheet says why. A sheet closed meanwhile takes nothing.
        @discardableResult
        func takeCovering(
            _ product: CoveringCatalogProduct, isDrapery: Bool, keepingFields: Bool = false
        ) -> Task<Void, Never>? {
            guard let state = coveringSheet, !state.isSaving, !state.isTaking, state.form != nil,
                !refusesWhileHouseMoves()
            else { return nil }
            coveringSheet?.isTaking = true
            coveringSheet?.refusal = nil
            return Task {
                let stored = await storeSwatch(of: product)
                guard coveringSheet?.id == state.id else { return }
                coveringSheet?.isTaking = false
                coveringSheet?.browsing = nil
                var texture: CoveringTexture?
                switch stored {
                case .success(let made): texture = made
                case .failure(let error): coveringSheet?.refusal = CoveringText.noSwatch(error.description)
                }
                if isDrapery {
                    coveringSheet?.form?.over?.take(product, texture: texture, keepingFields: keepingFields)
                } else {
                    coveringSheet?.form?.base.take(product, texture: texture, keepingFields: keepingFields)
                }
            }
        }

        /// The texture of a covering in `product`, its swatch stored in the house; `nil` for a product with no swatch.
        func storeSwatch(of product: CoveringCatalogProduct) async -> Result<CoveringTexture?, SurfaceImageError> {
            guard let path = product.entry.image else { return .success(nil) }
            guard let source = coveringCatalogSource else { return .success(nil) }
            let library = surfaceImageLibrary
            let preparer = surfaceImagePreparer
            return await Task.detached(priority: .userInitiated) {
                () -> Result<CoveringTexture?, SurfaceImageError> in
                do throws(SurfaceImageError) {
                    guard let url = source.imageURL(for: path) else {
                        throw .unreadable(name: path, reason: "it is not in the catalog's folder")
                    }
                    let image = try library.store(try await preparer.prepare(.file(url)))
                    return .success(product.entry.texture(storedAs: image))
                } catch {
                    return .failure(error)
                }
            }.value
        }
    }
#endif
