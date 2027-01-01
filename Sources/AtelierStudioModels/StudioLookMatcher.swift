#if os(macOS)
    import AtelierCore
    import AtelierDesigner
    import AtelierDevModels
    import AtelierStudio
    import CoreGraphics
    import Foundation
    import ImageIO

    /// Compares products' photos with what was asked for in the headset (decision 2114): one call to the model the owner
    /// chose for the designer conversation, counted against the launch's budget and in the ledger. With none chosen, or
    /// no answer in time, it answers nil and the words are matched on text alone.
    public struct StudioLookMatcher: LookMatching {
        private let budget: StudioCallBudget
        private let limit: Duration

        public init(budget: StudioCallBudget, limit: Duration = .seconds(45)) {
            self.budget = budget
            self.limit = limit
        }

        public func match(_ request: LookMatchRequest) async -> [LookMatch]? {
            guard let chosen = request.chosenModel, let descriptor = try? budget.descriptor(named: chosen),
                let model = try? descriptor.make()
            else { return nil }
            let sees = model.capabilities.contains(.vision)
            let products = request.candidates.map { candidate in
                Self.product(candidate, photo: sees ? request.photos[candidate.product.id] : nil)
            }
            let budget = budget
            let limit = limit
            return await withTaskGroup(of: [LookMatch]?.self) { group in
                group.addTask {
                    await ProcessGroups.withNewScope {
                        let answers = await LookMatchReader.match(
                            words: request.words, current: request.current, about: request.about,
                            products: products, model: model,
                            modelName: descriptor.name, billing: descriptor.billing, accounting: budget.accounting,
                            classifyFailure: descriptor.classifyFailure)
                        // However the call ended, no CLI it started outlives it (decision 374).
                        await ProcessGroups.terminateAll()
                        return answers?.map {
                            LookMatch(productID: $0.id, quality: $0.isGood ? .good : .close, misses: $0.misses)
                        }
                    }
                }
                group.addTask {
                    try? await Task.sleep(for: limit)
                    return nil
                }
                // The first to end: the canceled call ends its CLI, so the group does not wait on it for long.
                let first = await group.next() ?? nil
                group.cancelAll()
                return first
            }
        }

        private static func product(_ candidate: SuggestionCandidate, photo: URL?) -> LookProduct {
            let product = candidate.product
            let judged = candidate.judgment
            return LookProduct(
                id: product.id, name: product.name, maker: product.maker, size: SuggestionText.size(candidate),
                price: product.latestPrice?.price.words ?? "no price", materials: judged?.materials ?? [],
                look: judged.map {
                    "\($0.visualWeight.rawValue) look, legs: \($0.legs.rawValue), ornament: \($0.ornament.rawValue)"
                },
                photo: photo.flatMap(small))
        }

        /// The photo at most 512 pixels a side: enough to judge a color and a shape, and quick to send.
        private static func small(_ file: URL) -> CGImage? {
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 512,
            ]
            return CGImageSourceCreateWithURL(file as CFURL, nil).flatMap {
                CGImageSourceCreateThumbnailAtIndex($0, 0, options as CFDictionary)
            }
        }
    }
#endif
