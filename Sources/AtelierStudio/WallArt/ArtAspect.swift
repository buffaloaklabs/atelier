import Foundation

/// Whether a picture's shape agrees with its piece's width and height (decision 1195): the cropped picture's pixel
/// aspect, after its quarter turns, against the piece's width over its height.
public enum ArtAspect {
    /// How far the two aspects may differ, as a fraction, before they disagree: the spec's "about 5%". Changeable.
    public static let tolerance = 0.05

    /// (pixel aspect after `quarterTurns`) / (width / height) − 1; nil when a size is missing or not positive.
    public static func disagreement(
        pixelWidth: Int, pixelHeight: Int, quarterTurns: Int, width: Double?, height: Double?
    ) -> Double? {
        guard let width, let height, width > 0, height > 0, pixelWidth > 0, pixelHeight > 0 else { return nil }
        let turnedOnItsSide = ((quarterTurns % 4) + 4) % 4 % 2 == 1
        let pixelAspect =
            turnedOnItsSide ? Double(pixelHeight) / Double(pixelWidth) : Double(pixelWidth) / Double(pixelHeight)
        return pixelAspect / (width / height) - 1
    }

    /// Whether the aspects differ by more than `tolerance`; false when a size is missing or not positive.
    public static func disagrees(
        pixelWidth: Int, pixelHeight: Int, quarterTurns: Int, width: Double?, height: Double?
    ) -> Bool {
        guard
            let disagreement = disagreement(
                pixelWidth: pixelWidth, pixelHeight: pixelHeight, quarterTurns: quarterTurns, width: width,
                height: height)
        else { return false }
        return abs(disagreement) > tolerance
    }
}
