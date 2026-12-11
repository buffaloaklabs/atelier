import Foundation

/// A product photo's pixel statistics on a 64 by 64 reduction (decision 445).
public struct PhotoStats: Sendable, Equatable, Codable {
    public var pixelWidth: Int
    public var pixelHeight: Int
    /// The share of the 4% border whose every channel is at least 235: near 1 for a product on white.
    public var borderWhiteness: Double
    /// The share of the image that is not white: the product's size in the frame.
    public var coverage: Double

    public init(pixelWidth: Int, pixelHeight: Int, borderWhiteness: Double, coverage: Double) {
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
        self.borderWhiteness = borderWhiteness
        self.coverage = coverage
    }
}

/// Reads a photo's statistics: `PhotoSampler` in the app and the CLI, a stand-in in tests.
public protocol PhotoSampling: Sendable {
    func stats(of url: URL) async -> PhotoStats?
}

/// Which product photo to generate from (P13, decision 445): a clean one shows the product alone on white, with a
/// white border (whiteness at least 0.95) and the product filling 8% to 85% of the frame. Clean photos come first,
/// coverage nearest 0.45 first, then the larger; photos under 512 pixels on the short side come last.
public enum ProductPhotoRanking {
    public static let minimumBorderWhiteness = 0.95
    public static let coverageRange = 0.08...0.85
    public static let idealCoverage = 0.45
    public static let minimumShortSide = 512

    public static func isClean(_ stats: PhotoStats) -> Bool {
        stats.borderWhiteness >= minimumBorderWhiteness && coverageRange.contains(stats.coverage)
    }

    static func isTiny(_ stats: PhotoStats) -> Bool {
        min(stats.pixelWidth, stats.pixelHeight) < minimumShortSide
    }

    /// The photos' indexes, best first; ties keep the page's order.
    public static func rank(_ stats: [PhotoStats]) -> [Int] { rank(stats, matches: [], contents: []) }

    /// The photos' indexes, best first (decision 543): tiny photos last; then the selection's hand, an unknown hand,
    /// the other hand, a photo of a feature or detail (decision 567); then the selection's legs, legs not named, other legs; then the fabric likewise; then clean
    /// first, coverage nearest the ideal, the larger, and the page's order. `matches` is parallel to `stats`; a
    /// missing or `nil` match is an unknown hand with nothing named. With `contents` (decision 544), a busy photo
    /// (words, or several pieces) ranks after every photo that is not, just above the tiny ones.
    public static func rank(
        _ stats: [PhotoStats], matches: [SelectionPhotoMatch?], contents: [PhotoContent?] = []
    ) -> [Int] {
        func busy(_ index: Int) -> Bool { contents.indices.contains(index) && contents[index]?.isBusy == true }
        func match(_ index: Int) -> SelectionPhotoMatch? { matches.indices.contains(index) ? matches[index] : nil }
        // A photo of a feature or detail ranks below the other hand's, which can be mirrored (decision 567).
        func handTier(_ index: Int) -> Int {
            if match(index)?.showsDetail == true { return 3 }
            return switch match(index)?.hand {
            case .same: 0
            case .other: 2
            case .unknown, nil: 1
            }
        }
        func tier(_ value: Bool?) -> Int { value == true ? 0 : value == nil ? 1 : 2 }
        return stats.indices.sorted { a, b in
            let left = stats[a]
            let right = stats[b]
            if isTiny(left) != isTiny(right) { return !isTiny(left) }
            // A photo of another product ranks below every photo of this one or of nothing named (decision 565).
            let (otherA, otherB) = (match(a)?.namesOtherProduct == true, match(b)?.namesOtherProduct == true)
            if otherA != otherB { return !otherA }
            if busy(a) != busy(b) { return !busy(a) }
            if handTier(a) != handTier(b) { return handTier(a) < handTier(b) }
            if tier(match(a)?.legs) != tier(match(b)?.legs) { return tier(match(a)?.legs) < tier(match(b)?.legs) }
            if tier(match(a)?.fabric) != tier(match(b)?.fabric) {
                return tier(match(a)?.fabric) < tier(match(b)?.fabric)
            }
            if isClean(left) != isClean(right) { return isClean(left) }
            if isClean(left) {
                let leftDistance = abs(left.coverage - idealCoverage)
                let rightDistance = abs(right.coverage - idealCoverage)
                if abs(leftDistance - rightDistance) > 1e-9 { return leftDistance < rightDistance }
            }
            let leftArea = left.pixelWidth * left.pixelHeight
            let rightArea = right.pixelWidth * right.pixelHeight
            if leftArea != rightArea { return leftArea > rightArea }
            return a < b
        }
    }

    /// The best clean photo that is not tiny, or `nil` when none is clean.
    public static func preselected(_ stats: [PhotoStats]) -> Int? { preselected(stats, matches: [], contents: []) }

    /// The first clean photo that is not tiny in `rank(_:matches:)`'s order: a clean photo of the other hand is
    /// preselected over an unclean one of the selection's hand only when no clean one of that hand exists, since
    /// mirroring is exact and a cluttered photo is not (decision 543). A busy photo is preselected only when every
    /// clean photo is busy (decision 544).
    public static func preselected(
        _ stats: [PhotoStats], matches: [SelectionPhotoMatch?], contents: [PhotoContent?] = []
    ) -> Int? {
        rank(stats, matches: matches, contents: contents).first { isClean(stats[$0]) && !isTiny(stats[$0]) }
    }
}
