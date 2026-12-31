import AtelierCore
import Foundation

/// A covering catalog entry matched to a window covering, with why it differs (decision 886).
public struct CoveringMatch: Sendable, Equatable {
    public var catalogID: String
    public var catalogTitle: String
    public var maker: String
    public var entry: CoveringCatalogEntry
    /// CIEDE2000 color difference between the covering's color and the entry's, or `nil` when either has no color.
    public var colorDifference: Double?
    /// Lowercased material words shared between the covering and the entry, in sorted order.
    public var sharedMaterialWords: [String]
    /// Short words describing how this entry differs from or matches the covering (such as "a little darker").
    public var differenceText: String

    public init(
        catalogID: String,
        catalogTitle: String,
        maker: String,
        entry: CoveringCatalogEntry,
        colorDifference: Double?,
        sharedMaterialWords: [String],
        differenceText: String
    ) {
        self.catalogID = catalogID
        self.catalogTitle = catalogTitle
        self.maker = maker
        self.entry = entry
        self.colorDifference = colorDifference
        self.sharedMaterialWords = sharedMaterialWords
        self.differenceText = differenceText
    }

    /// The catalog reference stored on `WindowCovering.product` when the owner takes this match.
    public var product: CoveringProduct {
        CoveringCatalogProduct(self).product
    }
}

/// Matches a window covering against covering catalogs by type, opacity, opening size, color and material
/// (decision 886).
public enum CoveringMatcher {
    /// How many matches are returned by default.
    public static let defaultLimit = 3
    /// Outside mount allowance added to each side of the opening: 3″ (changeable).
    public static let outsideSideAllowance = 3.0 * Length.metersPerInch
    /// Outside mount allowance added above the opening: 4″ (changeable).
    public static let outsideTopAllowance = 4.0 * Length.metersPerInch
    /// Floating-point tolerance for opening size comparisons in meters.
    public static let sizeTolerance = 1e-9
    /// CIEDE2000 tie tolerance below which two color differences count as equal.
    public static let colorTieTolerance = 1e-6

    // Color-difference wording thresholds, changeable.
    /// CIEDE2000 below which two colors count as close when no single axis dominates.
    public static let closeColorDifference = 2.0
    /// L* difference above which an entry reads as "a little lighter" or "a little darker".
    public static let slightLightnessDifference = 3.0
    /// L* difference above which an entry reads as "lighter" or "darker".
    public static let noticeableLightnessDifference = 10.0
    /// b* (or a* when b* is quiet) difference above which an entry reads as "warmer" or "cooler".
    public static let slightWarmthDifference = 3.0
    /// Chroma difference above which an entry reads as "more saturated" or "more muted".
    public static let slightChromaDifference = 5.0

    private static let ignoredMaterialWords: Set<String> = ["and", "in", "of", "or", "the", "with"]

    /// Returns up to `limit` best matches for `covering` at `opening`, ranked by CIEDE2000 then shared material words.
    /// A product only a person picks (`suggested` is `false`) is never one (decision 2144).
    public static func matches(
        for covering: WindowCovering,
        opening: Opening?,
        in catalogs: [CoveringCatalog],
        limit: Int = defaultLimit
    ) -> [CoveringMatch] {
        matches(
            for: covering,
            openingWidth: opening?.width,
            openingHeight: opening?.height,
            in: catalogs,
            limit: limit)
    }

    /// Returns up to `limit` best matches for `covering` given optional opening dimensions in meters.
    public static func matches(
        for covering: WindowCovering,
        openingWidth: Double? = nil,
        openingHeight: Double? = nil,
        in catalogs: [CoveringCatalog],
        limit: Int = defaultLimit
    ) -> [CoveringMatch] {
        guard limit > 0, covering.type != .none else { return [] }
        let effective = effectiveSize(for: covering, openingWidth: openingWidth, openingHeight: openingHeight)

        var candidates: [CoveringMatch] = []
        for catalog in catalogs {
            for entry in catalog.entries {
                guard entry.type == covering.type, entry.suggested != false else { continue }
                if let requiredOpacity = covering.opacity, entry.opacity != requiredOpacity {
                    continue
                }
                guard fits(entry: entry, width: effective.width, height: effective.height) else { continue }

                let colorDifference =
                    if let targetColor = covering.color, let entryColor = entry.color {
                        targetColor.deltaE2000(entryColor)
                    } else {
                        Double?.none
                    }
                let shared = sharedMaterialWords(between: covering.material, and: entry.material)
                let text = differenceText(
                    for: covering,
                    entry: entry,
                    colorDifference: colorDifference,
                    sharedMaterialWords: shared)
                candidates.append(
                    CoveringMatch(
                        catalogID: catalog.id,
                        catalogTitle: catalog.title,
                        maker: catalog.maker,
                        entry: entry,
                        colorDifference: colorDifference,
                        sharedMaterialWords: shared,
                        differenceText: text))
            }
        }

        candidates.sort(by: rankOrder)
        return Array(candidates.prefix(limit))
    }

    /// The width and height used to check catalog size limits: outside mounts add `outsideSideAllowance` on each side
    /// and `outsideTopAllowance` above.
    public static func effectiveSize(
        for covering: WindowCovering,
        openingWidth: Double?,
        openingHeight: Double?
    ) -> (width: Double?, height: Double?) {
        guard covering.mount == .outside else {
            return (openingWidth, openingHeight)
        }
        return (
            openingWidth.map { $0 + 2.0 * outsideSideAllowance },
            openingHeight.map { $0 + outsideTopAllowance }
        )
    }

    /// Lowercased alphanumeric words shared by two material descriptions.
    public static func sharedMaterialWords(between lhs: String?, and rhs: String?) -> [String] {
        let leftWords = materialWords(lhs)
        guard !leftWords.isEmpty else { return [] }
        let rightWords = materialWords(rhs)
        return leftWords.intersection(rightWords).sorted()
    }

    /// Words describing how `entry` differs from or matches `covering`.
    public static func differenceText(
        for covering: WindowCovering,
        entry: CoveringCatalogEntry,
        colorDifference: Double?,
        sharedMaterialWords: [String]
    ) -> String {
        guard let target = covering.color else {
            if !sharedMaterialWords.isEmpty {
                return "matches \(sharedMaterialWords.joined(separator: ", "))"
            }
            if let material = entry.material { return material }
            if let colorName = entry.colorName { return colorName }
            return "same type"
        }

        guard let candidate = entry.color, let deltaE = colorDifference else {
            if !sharedMaterialWords.isEmpty {
                return "no color listed, matches \(sharedMaterialWords.joined(separator: ", "))"
            }
            return "no color listed"
        }

        var parts: [String] = []
        let deltaL = candidate.l - target.l
        if deltaL <= -noticeableLightnessDifference {
            parts.append("darker")
        } else if deltaL <= -slightLightnessDifference {
            parts.append("a little darker")
        } else if deltaL >= noticeableLightnessDifference {
            parts.append("lighter")
        } else if deltaL >= slightLightnessDifference {
            parts.append("a little lighter")
        }

        let deltaB = candidate.b - target.b
        let deltaA = candidate.a - target.a
        if deltaB >= slightWarmthDifference {
            parts.append("warmer")
        } else if deltaB <= -slightWarmthDifference {
            parts.append("cooler")
        } else if deltaA >= slightWarmthDifference {
            parts.append("warmer")
        } else if deltaA <= -slightWarmthDifference {
            parts.append("cooler")
        }

        if parts.isEmpty {
            let targetChroma = hypot(target.a, target.b)
            let candidateChroma = hypot(candidate.a, candidate.b)
            let deltaChroma = candidateChroma - targetChroma
            if deltaChroma >= slightChromaDifference {
                parts.append("more saturated")
            } else if deltaChroma <= -slightChromaDifference {
                parts.append("more muted")
            } else if deltaE < 0.5 {
                parts.append("same color")
            } else if deltaE < closeColorDifference {
                parts.append("close color")
            } else {
                parts.append("slightly different tone")
            }
        }

        return parts.joined(separator: ", ")
    }

    static func fits(entry: CoveringCatalogEntry, width: Double?, height: Double?) -> Bool {
        if let width {
            if let minWidth = entry.minWidth, width + sizeTolerance < minWidth { return false }
            if let maxWidth = entry.maxWidth, width - sizeTolerance > maxWidth { return false }
        }
        if let height {
            if let maxHeight = entry.maxHeight, height - sizeTolerance > maxHeight { return false }
        }
        return true
    }

    private static func materialWords(_ text: String?) -> Set<String> {
        guard let text else { return [] }
        let tokens = text.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)
        return Set(tokens.filter { !$0.isEmpty && !ignoredMaterialWords.contains($0) })
    }

    private static func rankOrder(_ lhs: CoveringMatch, _ rhs: CoveringMatch) -> Bool {
        switch (lhs.colorDifference, rhs.colorDifference) {
        case (let left?, let right?):
            if abs(left - right) > colorTieTolerance { return left < right }
        case (_?, nil):
            return true
        case (nil, _?):
            return false
        case (nil, nil):
            break
        }
        if lhs.sharedMaterialWords.count != rhs.sharedMaterialWords.count {
            return lhs.sharedMaterialWords.count > rhs.sharedMaterialWords.count
        }
        if lhs.entry.name != rhs.entry.name {
            return lhs.entry.name < rhs.entry.name
        }
        if lhs.catalogID != rhs.catalogID {
            return lhs.catalogID < rhs.catalogID
        }
        return lhs.entry.id < rhs.entry.id
    }
}

/// Formats covering matches for display in the studio.
public enum CoveringMatchText {
    /// A single match line, such as "Closest: Example Walnut, a little darker".
    public static func line(for match: CoveringMatch, isClosest: Bool = false) -> String {
        let prefix = isClosest ? "Closest: " : ""
        return "\(prefix)\(match.entry.name), \(match.differenceText)"
    }
}
