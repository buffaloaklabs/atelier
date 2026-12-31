import AtelierCore
import Foundation

extension SuggestionMatcher {
    /// The sized product closest to the item among those of its kind that the size tolerances alone hid (decision
    /// 1223); every other filter of `candidates` applies (dismissed, off-style unless shown, budget). Distance: the
    /// mean over the axes both know of |difference| / tolerance, with no cap; a rug tried both ways; a product sold in
    /// several sizes by its nearest variant. Ties by name, then ID. `nil` when there is none. Its `sizeCloseness` is 0.
    public static func nearestOutsideTolerance(
        _ query: SuggestionQuery, products: [SuggestionProduct], judgments: [String: SuggestionJudgmentLine],
        pageSizes: SuggestionPageSizes = .none
    ) -> SuggestionCandidate? {
        outsideTolerance(query, products: products, judgments: judgments, pageSizes: pageSizes, dismissed: false)
            .min(by: isNearer)?.candidate
    }

    /// The dismissed products nearer than `nearestOutsideTolerance`'s, nearest first, or every one outside the
    /// tolerances when it finds none: each would be the nearest if it were shown again (decision 2100).
    static func dismissedNearest(
        _ query: SuggestionQuery, products: [SuggestionProduct], judgments: [String: SuggestionJudgmentLine],
        pageSizes: SuggestionPageSizes = .none
    ) -> [SuggestionCandidate] {
        let dismissed = outsideTolerance(
            query, products: products, judgments: judgments, pageSizes: pageSizes, dismissed: true)
        guard !dismissed.isEmpty else { return [] }
        let nearest = outsideTolerance(
            query, products: products, judgments: judgments, pageSizes: pageSizes, dismissed: false
        ).min(by: isNearer)
        return dismissed.filter { candidate in nearest.map { isNearer(candidate, than: $0) } ?? true }
            .sorted(by: isNearer).map(\.candidate)
    }

    /// The products of the item's kind that the size tolerances alone hid, each with its distance: those dismissed, or
    /// those not.
    private static func outsideTolerance(
        _ query: SuggestionQuery, products: [SuggestionProduct], judgments: [String: SuggestionJudgmentLine],
        pageSizes: SuggestionPageSizes, dismissed: Bool
    ) -> [(candidate: SuggestionCandidate, distance: Double)] {
        let item = query.item
        let taste = TastePieces(query.tastePieces)
        var outside: [(candidate: SuggestionCandidate, distance: Double)] = []
        for stored in products where stored.kind == item.kind && query.dismissed.contains(stored.id) == dismissed {
            var (product, pageSize) = pageSizes.applied(to: stored)
            let measured: (distance: Double, swapped: Bool)
            var choice: SuggestionSizeChoice?
            let options = product.sizeVariants
            if !options.isEmpty {
                // A size within the tolerances lists the product; only a product every size of which is outside them
                // is a nearest candidate.
                guard closestVariant(options, item: item) == nil,
                    let nearest = nearestVariant(options, item: item)
                else { continue }
                measured = (nearest.distance, nearest.swapped)
                choice = SuggestionSizeChoice(
                    variant: nearest.variant, sizeCount: SuggestionProduct.distinctSizeCount(options))
                product = product.presenting(nearest.variant)
            } else if let size = product.size, size.isMatchable(as: item.kind) {
                guard sizeFit(size, item: item) == nil, let distance = sizeDistance(size, item: item) else { continue }
                measured = distance
            } else {
                continue
            }
            let judgment = judgments[product.id]
            guard case .admitted(let style) = admission(product, judgment: judgment, query: query) else { continue }
            let candidate = candidate(
                product, judgment: judgment, style: style, closeness: 0, swapped: measured.swapped, query: query,
                taste: taste, pageSize: pageSize, choice: choice)
            outside.append((candidate, measured.distance))
        }
        return outside
    }

    /// The nearer: the smaller distance; then name and ID, so the choice never depends on the file's order.
    private static func isNearer(
        _ a: (candidate: SuggestionCandidate, distance: Double),
        than b: (candidate: SuggestionCandidate, distance: Double)
    ) -> Bool {
        if abs(a.distance - b.distance) > 1e-9 { return a.distance < b.distance }
        if a.candidate.product.name != b.candidate.product.name {
            return a.candidate.product.name < b.candidate.product.name
        }
        return a.candidate.product.id < b.candidate.product.id
    }

    /// The variant nearest `item`: the smallest distance; on a tie, the lower US dollar price, an unpriced one last;
    /// then the earlier, as `closestVariant` breaks its ties.
    static func nearestVariant(
        _ variants: [ProductVariant], item: PlacedItem
    ) -> (variant: ProductVariant, distance: Double, swapped: Bool)? {
        var best: (variant: ProductVariant, distance: Double, swapped: Bool)?
        for variant in variants {
            guard let size = variant.size, size.isMatchable(as: item.kind),
                let measured = sizeDistance(size, item: item)
            else { continue }
            guard let current = best else {
                best = (variant, measured.distance, measured.swapped)
                continue
            }
            if measured.distance < current.distance - 1e-9
                || (abs(measured.distance - current.distance) <= 1e-9 && isCheaper(variant, than: current.variant))
            {
                best = (variant, measured.distance, measured.swapped)
            }
        }
        return best
    }

    /// How far `size` is from the item: the mean over the axes both know of the difference over the item's tolerance
    /// on that axis, uncapped. A rug is tried both ways round, the nearer kept. `nil` when no axis is known.
    static func sizeDistance(_ size: ProductSize, item: PlacedItem) -> (distance: Double, swapped: Bool)? {
        let straight = distance(width: size.width, depth: size.depth, height: size.height, item: item)
        guard item.kind == .rug else { return straight.map { ($0, false) } }
        let across = distance(width: size.depth, depth: size.width, height: size.height, item: item)
        switch (straight, across) {
        case (let a?, let b?): return b < a - 1e-9 ? (b, true) : (a, false)
        case (let a?, nil): return (a, false)
        case (nil, let b?): return (b, true)
        default: return nil
        }
    }

    private static func distance(width: Double?, depth: Double?, height: Double?, item: PlacedItem) -> Double? {
        let axes = axes(width: width, depth: depth, height: height, item: item)
        guard !axes.isEmpty else { return nil }
        return axes.map { $0.difference / $0.tolerance }.reduce(0, +) / Double(axes.count)
    }
}
