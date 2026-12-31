#if os(macOS)
    import AtelierStudio
    import CoreGraphics
    import Foundation
    import Observation

    /// The catalog swatches the browser shows, each decoded once off the main actor and kept small (decision 2132). A
    /// view asks with `image(for:in:)`, which answers `nil` until the swatch is decoded and is asked again when it is.
    @MainActor
    @Observable
    final class CoveringSwatches {
        nonisolated static let maximumPixelSize = 200
        static let capacity = 600

        private var images: [String: CGImage] = [:]
        /// The kept swatches, the first decoded first.
        @ObservationIgnored private var order: [String] = []
        @ObservationIgnored private var decodes: [String: Task<Void, Never>] = [:]
        /// Swatches that did not decode, not tried again until the catalogs are read again.
        @ObservationIgnored private var unreadable: Set<String> = []

        func image(for product: CoveringCatalogProduct, in source: (any CoveringCatalogSource)?) -> CGImage? {
            guard let path = product.entry.image, let source else { return nil }
            if let image = images[path] { return image }
            guard decodes[path] == nil, !unreadable.contains(path) else { return nil }
            decodes[path] = Task { [weak self] in
                let image = await Task.detached(priority: .userInitiated) {
                    source.imageURL(for: path).flatMap {
                        SurfaceImageCache.decode($0, maximumPixelSize: CoveringSwatches.maximumPixelSize)
                    }
                }.value
                guard let self else { return }
                self.decodes[path] = nil
                guard let image else {
                    self.unreadable.insert(path)
                    return
                }
                self.images[path] = image
                self.order.append(path)
                if self.order.count > Self.capacity { self.images[self.order.removeFirst()] = nil }
            }
            return nil
        }

        /// Forgets every swatch, for catalogs read again.
        func forget() {
            images = [:]
            order = []
            unreadable = []
        }

        /// Waits for every decode started so far, and any they lead to; for `--screenshot` and tests.
        func waitForDecodes() async {
            while let decode = decodes.values.first { await decode.value }
        }
    }
#endif
