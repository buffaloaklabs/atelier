import AtelierCore
import Foundation

/// The real product nearest to each window covering a designer proposes (decision 2137). A designer says what a covering
/// is like in words and a color and never names a product; this finds one that is like it and is sold in the window's
/// size.
public enum CoveringProductChoice {
    /// The CIEDE2000 past which a product is another color than the one proposed: the proposal is then left as it is.
    public static let farthestColor = CoveringStyleNote.closeColorDifference
    /// How much nearer in color another product must be to be taken over one of the material proposed.
    public static let materialAdvantage = 5.0

    /// What makes two proposals the same covering, which then get the same product where one is sold in all their sizes.
    private struct Look: Hashable {
        var type: CoveringType
        var mount: CoveringMount?
        var opacity: CoveringOpacity?
        var color: [Double]
        var material: String?

        init(_ covering: WindowCovering) {
            type = covering.type
            mount = covering.mount
            opacity = covering.opacity
            color = covering.color.map { [$0.l, $0.a, $0.b] } ?? []
            material = covering.material
        }
    }

    /// `layout` with its proposed coverings dressed, and nothing else changed.
    public static func dressed(
        _ layout: Layout, in room: Room, from catalogs: @autoclosure () -> [CoveringCatalog],
        store: (CoveringCatalogProduct) async -> CoveringTexture?
    ) async -> Layout {
        guard let proposed = layout.proposedCoverings, !proposed.isEmpty else { return layout }
        var layout = layout
        layout.proposedCoverings = await dressed(proposed, in: room, from: catalogs(), store: store)
        return layout
    }

    /// `coverings` with each layer that has a product near it made that product, its swatch's texture asked of `store`
    /// once a product; `nil` from it leaves the product in its color.
    public static func dressed(
        _ coverings: [OpeningCovering], in room: Room, from catalogs: [CoveringCatalog],
        store: (CoveringCatalogProduct) async -> CoveringTexture?
    ) async -> [OpeningCovering] {
        let openings = Dictionary(room.openings.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var sizes: [Look: [Opening]] = [:]
        for entry in coverings {
            guard let opening = openings[entry.openingID] else { continue }
            for layer in [entry.covering, entry.over].compactMap({ $0 }) {
                sizes[Look(layer), default: []].append(opening)
            }
        }
        var textures: [String: CoveringTexture?] = [:]
        func dress(_ covering: WindowCovering, at opening: Opening) async -> WindowCovering {
            let alike = sizes[Look(covering)] ?? [opening]
            guard covering.product == nil,
                let product = nearest(to: covering, at: alike, in: catalogs)
                    ?? nearest(to: covering, at: [opening], in: catalogs)
            else { return covering }
            if textures[product.id] == nil { textures[product.id] = .some(await store(product)) }
            var made = covering
            made.product = product.product
            made.color = product.entry.color ?? covering.color
            made.opacity = product.entry.opacity ?? covering.opacity
            made.construction = product.entry.construction
            made.texture = textures[product.id] ?? nil
            if made.material == nil {
                made.material = (product.entry.material ?? product.entry.family)
                    .map { String($0.prefix(WindowCovering.maximumMaterialLength)) }
            }
            return made
        }
        var result = coverings
        for index in result.indices {
            guard let opening = openings[result[index].openingID] else { continue }
            result[index].covering = await dress(result[index].covering, at: opening)
            if let over = result[index].over { result[index].over = await dress(over, at: opening) }
        }
        return result
    }

    /// The product nearest to `covering` that is sold in the size of every one of `openings`, or `nil` when none is near.
    /// A covering with no color has nothing to be near, so it gets none.
    static func nearest(
        to covering: WindowCovering, at openings: [Opening], in catalogs: [CoveringCatalog]
    ) -> CoveringCatalogProduct? {
        guard covering.type != .none, let color = covering.color else { return nil }
        var best: (score: Double, product: CoveringCatalogProduct)?
        for catalog in catalogs {
            for entry in catalog.entries where entry.type == covering.type && entry.suggested != false {
                guard let own = entry.color, lets(entry, through: covering.opacity) else { continue }
                if let mount = covering.mount, let mounts = entry.mounts, !mounts.isEmpty, !mounts.contains(mount) {
                    continue
                }
                let difference = color.deltaE2000(own)
                guard difference < farthestColor,
                    openings.allSatisfy({ opening in
                        let size = CoveringMatcher.effectiveSize(
                            for: covering, openingWidth: opening.width, openingHeight: opening.height)
                        return CoveringMatcher.fits(entry: entry, width: size.width, height: size.height)
                    })
                else { continue }
                let words = [entry.material, entry.family, entry.name].compactMap { $0 }.joined(separator: " ")
                let isMaterial = !CoveringMatcher.sharedMaterialWords(between: covering.material, and: words).isEmpty
                let score = difference - (isMaterial ? materialAdvantage : 0)
                if let best, (best.score, best.product.id) <= (score, "\(catalog.id)/\(entry.id)") { continue }
                best = (score, CoveringCatalogProduct(catalogID: catalog.id, maker: catalog.maker, entry: entry))
            }
        }
        return best?.product
    }

    /// Whether `entry` lets through the light proposed. A screen says how open it is instead: it filters light, and one
    /// at least 5% open is also see-through.
    private static func lets(_ entry: CoveringCatalogEntry, through proposed: CoveringOpacity?) -> Bool {
        guard let proposed else { return true }
        if let opacity = entry.opacity { return opacity == proposed }
        guard let openness = entry.construction?.openness, openness > 0 else { return entry.type == .woodBlind }
        return proposed == .lightFiltering || (proposed == .sheer && openness >= 0.05)
    }
}
