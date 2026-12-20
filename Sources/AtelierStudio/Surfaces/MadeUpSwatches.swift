import Foundation

/// Made-up swatches drawn in pure Swift (decision 1187): a repeating motif on a lattice, for the repeat finder's tests
/// and the `--surface-page` screenshots. Nothing here comes from a real product.
public enum MadeUpSwatches {
    /// `across × down` cells of `cell` pixels, each holding the same motif: an ellipse and a smaller rectangle off its
    /// center, on a pale ground, so the motif has no symmetry the finder could mistake for a repeat.
    ///
    /// `shear` places the cells: 1 is a straight grid; 2 is a half drop, each column dropped by half a cell's height
    /// from the one to its left; 3 or 4 is an offset, each row of cells shifted right by `1/shear` of a cell's width
    /// from the row above. `gradient` dims the light from the top-left corner to the bottom-right, by that fraction at
    /// the far corner, as a swatch photographed under a lamp is; `noise` adds a seeded uniform jitter of up to that much
    /// (in 0…1 units) to every pixel's three channels alike.
    public static func lattice(
        cell: (width: Int, height: Int), shear: Int, across: Int, down: Int, gradient: Double = 0, noise: Double = 0,
        seed: UInt64 = 1
    ) -> SwatchImage {
        let cellWidth = max(cell.width, 1)
        let cellHeight = max(cell.height, 1)
        let width = max(cellWidth * across, 0)
        let height = max(cellHeight * down, 0)
        var rgba = [UInt8](repeating: 255, count: width * height * 4)
        var random = SplitMix(state: seed)
        let ground = (0.86, 0.80, 0.70)
        let ellipseColor = (0.22, 0.33, 0.55)
        let blockColor = (0.72, 0.30, 0.24)
        let centerX = 0.34 * Double(cellWidth)
        let centerY = 0.38 * Double(cellHeight)
        let radiusX = 0.22 * Double(cellWidth)
        let radiusY = 0.24 * Double(cellHeight)
        let blockLeft = 0.64 * Double(cellWidth)
        let blockRight = 0.86 * Double(cellWidth)
        let blockTop = 0.70 * Double(cellHeight)
        let blockBottom = 0.88 * Double(cellHeight)
        rgba.withUnsafeMutableBufferPointer { bytes in
            for y in 0..<height {
                for x in 0..<width {
                    var localX = x
                    var localY = y
                    if shear == 2 {
                        let column = x / cellWidth
                        localY = y - column * (cellHeight / 2)
                    } else if shear >= 3 {
                        let row = y / cellHeight
                        localX = x - row * cellWidth / shear
                    }
                    localX = ((localX % cellWidth) + cellWidth) % cellWidth
                    localY = ((localY % cellHeight) + cellHeight) % cellHeight
                    let u = Double(localX) + 0.5
                    let v = Double(localY) + 0.5
                    let ex = (u - centerX) / radiusX
                    let ey = (v - centerY) / radiusY
                    var color = ground
                    if ex * ex + ey * ey <= 1 {
                        color = ellipseColor
                    } else if u >= blockLeft && u < blockRight && v >= blockTop && v < blockBottom {
                        color = blockColor
                    }
                    var light = 1.0
                    if gradient != 0 {
                        light = 1 - gradient * (Double(x) / Double(width) + Double(y) / Double(height)) / 2
                    }
                    var jitter = 0.0
                    if noise != 0 {
                        jitter = (random.nextUnit() * 2 - 1) * noise
                    }
                    let offset = (y * width + x) * 4
                    bytes[offset] = byte(color.0 * light + jitter)
                    bytes[offset + 1] = byte(color.1 * light + jitter)
                    bytes[offset + 2] = byte(color.2 * light + jitter)
                }
            }
        }
        return SwatchImage(width: width, height: height, rgba: rgba)
    }

    private static func byte(_ value: Double) -> UInt8 {
        UInt8((min(max(value, 0), 1) * 255).rounded())
    }

    /// SplitMix64, so a seed draws the same noise on every machine.
    private struct SplitMix {
        var state: UInt64

        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }

        /// A value in [0, 1).
        mutating func nextUnit() -> Double {
            Double(next() >> 11) / Double(UInt64(1) << 53)
        }
    }
}
