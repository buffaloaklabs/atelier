import AtelierCore
import Foundation

/// The straight unit stored for a tiled surface, built from one repeat (decisions 1183 and 1187): drawn as plain copies
/// side by side, it lays the repeats out as their match does.
public enum TileBuilder {
    /// The straight unit from one repeat: straight as is; halfDrop twice as wide, the right half shifted down cyclically
    /// by half the repeat's height; offset(n) n times as tall, row k shifted right cyclically by k × width / n.
    /// Half a height and a row's shift are whole pixels, rounded down.
    public static func unit(from repeatImage: SwatchImage, match: SurfaceTile.Match) -> SwatchImage {
        let width = repeatImage.width
        let height = repeatImage.height
        guard width > 0, height > 0 else { return repeatImage }
        switch match {
        case .straight:
            return repeatImage
        case .halfDrop:
            let unitWidth = 2 * width
            var bytes = [UInt8](repeating: 0, count: unitWidth * height * 4)
            let drop = height / 2
            for y in 0..<height {
                let sourceRow = ((y - drop) % height + height) % height
                for x in 0..<width {
                    copy(repeatImage, x, y, into: &bytes, unitWidth, x, y)
                    copy(repeatImage, x, sourceRow, into: &bytes, unitWidth, width + x, y)
                }
            }
            return SwatchImage(width: unitWidth, height: height, rgba: bytes)
        case .offset(let denominator):
            let rows = max(denominator, 1)
            var bytes = [UInt8](repeating: 0, count: width * height * rows * 4)
            for row in 0..<rows {
                let shift = row * width / rows
                for y in 0..<height {
                    for x in 0..<width {
                        copy(repeatImage, x, y, into: &bytes, width, (x + shift) % width, row * height + y)
                    }
                }
            }
            return SwatchImage(width: width, height: height * rows, rgba: bytes)
        }
    }

    private static func copy(
        _ source: SwatchImage, _ x: Int, _ y: Int, into bytes: inout [UInt8], _ unitWidth: Int, _ toX: Int, _ toY: Int
    ) {
        let from = (y * source.width + x) * 4
        let to = (toY * unitWidth + toX) * 4
        for channel in 0..<4 {
            bytes[to + channel] = source.rgba[from + channel]
        }
    }
}
