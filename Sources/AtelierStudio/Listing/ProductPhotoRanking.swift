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
    public static func rank(_ stats: [PhotoStats]) -> [Int] {
        stats.indices.sorted { a, b in
            let left = stats[a]
            let right = stats[b]
            if isTiny(left) != isTiny(right) { return !isTiny(left) }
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
    public static func preselected(_ stats: [PhotoStats]) -> Int? {
        rank(stats).first { isClean(stats[$0]) && !isTiny(stats[$0]) }
    }
}
