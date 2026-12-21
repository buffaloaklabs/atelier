import AtelierCore
import Foundation

/// Made-up photos of wall art drawn in pure Swift (decision 1195): a print on a plain wall, with a frame, a mat, a drop
/// shadow, uneven light and noise; a room with a picture in it; and a print whose motif runs off every edge. For the
/// artwork finder's tests and the screenshots. Nothing here comes from a real product.
public enum MadeUpArtwork {
    typealias Color = (Double, Double, Double)

    static let frameColor: Color = (0.12, 0.10, 0.09)
    static let matColor: Color = (0.97, 0.96, 0.94)
    static let printGround: Color = (0.18, 0.26, 0.40)
    static let diskColor: Color = (0.85, 0.70, 0.35)
    static let blockColor: Color = (0.70, 0.30, 0.24)

    /// A `size` photo of a plain wall in `margin`'s color with the art over `art`: its outer `frame` pixels a dark
    /// frame, then `mat` pixels of a white mat, then a print (a dark blue ground with a gold disk and a red block). A
    /// `shadow` falls down and to the right of the art, darkest beside it and gone `shadow` pixels out. `gradient` dims
    /// the light from the top-left corner to the bottom-right, by that fraction at the far corner; `noise` adds a seeded
    /// jitter of up to that much (in 0…1 units) to every pixel's three channels alike. With `paleLeftThird`, the print's
    /// left third is within 0.05 of the margin, crossed by one thin dark line, so the art's left edge is faint.
    public static func photo(
        size: (width: Int, height: Int), art: SurfaceTile.PixelRect, frame: Int = 0, mat: Int = 0,
        margin: (r: Double, g: Double, b: Double) = (0.93, 0.92, 0.90), shadow: Int = 0, gradient: Double = 0,
        noise: Double = 0, seed: UInt64 = 1, paleLeftThird: Bool = false
    ) -> SwatchImage {
        let width = max(size.width, 0)
        let height = max(size.height, 0)
        let wall: Color = (margin.r, margin.g, margin.b)
        let pale: Color = (margin.r - 0.04, margin.g - 0.01, margin.b)
        let printLeft = art.x + frame + mat
        let printTop = art.y + frame + mat
        let printWidth = max(art.width - 2 * (frame + mat), 1)
        let printHeight = max(art.height - 2 * (frame + mat), 1)
        let diskRadius = 0.2 * Double(min(printWidth, printHeight))
        let diskX = Double(printLeft) + 0.6 * Double(printWidth)
        let diskY = Double(printTop) + 0.4 * Double(printHeight)
        let shadowLeft = Double(art.x) + Double(shadow) / 4
        let shadowTop = Double(art.y) + Double(shadow) / 3
        var random = SplitMix(state: seed)
        var rgba = [UInt8](repeating: 255, count: width * height * 4)
        rgba.withUnsafeMutableBufferPointer { bytes in
            for y in 0..<height {
                for x in 0..<width {
                    var color = wall
                    let insideArt = x >= art.x && x < art.x + art.width && y >= art.y && y < art.y + art.height
                    if insideArt {
                        let inset = min(x - art.x, y - art.y, art.x + art.width - 1 - x, art.y + art.height - 1 - y)
                        if inset < frame {
                            color = frameColor
                        } else if inset < frame + mat {
                            color = matColor
                        } else {
                            let u = Double(x - printLeft) / Double(printWidth)
                            let v = Double(y - printTop) / Double(printHeight)
                            let dx = Double(x) + 0.5 - diskX
                            let dy = Double(y) + 0.5 - diskY
                            if paleLeftThird && u < 1.0 / 3 {
                                color = v >= 0.49 && v < 0.51 ? frameColor : pale
                            } else if dx * dx + dy * dy <= diskRadius * diskRadius {
                                color = diskColor
                            } else if u >= 0.65 && u < 0.88 && v >= 0.68 && v < 0.86 {
                                color = blockColor
                            } else {
                                color = printGround
                            }
                        }
                    } else if shadow > 0 {
                        let px = Double(x) + 0.5
                        let py = Double(y) + 0.5
                        let outX = max(shadowLeft - px, 0, px - (shadowLeft + Double(art.width)))
                        let outY = max(shadowTop - py, 0, py - (shadowTop + Double(art.height)))
                        let distance = (outX * outX + outY * outY).squareRoot()
                        let darkening = 0.35 * max(0, 1 - distance / Double(shadow))
                        color = (color.0 * (1 - darkening), color.1 * (1 - darkening), color.2 * (1 - darkening))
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

    /// A print drawn as `photo` draws it, hung on a plain wall above a piece of furniture: a dark wood box over
    /// `furniture` standing on four legs `legHeight` pixels long, which reach the photo's bottom when the box's bottom
    /// plus `legHeight` does.
    public static func hungAboveFurniture(
        size: (width: Int, height: Int), art: SurfaceTile.PixelRect, frame: Int = 0,
        furniture: SurfaceTile.PixelRect, legHeight: Int, seed: UInt64 = 1
    ) -> SwatchImage {
        var image = photo(size: size, art: art, frame: frame, seed: seed)
        let wood: Color = (0.36, 0.24, 0.16)
        let legWidth = max(furniture.width / 30, 2)
        let legLefts = [
            furniture.x + legWidth, furniture.x + furniture.width / 3, furniture.x + 2 * furniture.width / 3,
            furniture.x + furniture.width - 2 * legWidth,
        ]
        func paint(_ x: Int, _ y: Int) {
            guard x >= 0 && x < image.width && y >= 0 && y < image.height else { return }
            let offset = (y * image.width + x) * 4
            image.rgba[offset] = byte(wood.0)
            image.rgba[offset + 1] = byte(wood.1)
            image.rgba[offset + 2] = byte(wood.2)
        }
        for y in furniture.y..<(furniture.y + furniture.height) {
            for x in furniture.x..<(furniture.x + furniture.width) { paint(x, y) }
        }
        for y in (furniture.y + furniture.height)..<(furniture.y + furniture.height + legHeight) {
            for left in legLefts {
                for x in left..<(left + legWidth) { paint(x, y) }
            }
        }
        return image
    }

    /// A made-up room: a beige wall over a wood floor, a window at the left, a sofa running off the left edge, a lamp,
    /// and a framed picture on the wall, so no border of the photo is plain.
    public static func roomShot(size: (width: Int, height: Int), seed: UInt64 = 1) -> SwatchImage {
        let width = max(size.width, 0)
        let height = max(size.height, 0)
        let wallColor: Color = (0.82, 0.76, 0.66)
        let floorColor: Color = (0.45, 0.32, 0.22)
        let windowColor: Color = (0.75, 0.85, 0.95)
        let sofaColor: Color = (0.30, 0.36, 0.32)
        let lampColor: Color = (0.95, 0.88, 0.62)
        var random = SplitMix(state: seed)
        var rgba = [UInt8](repeating: 255, count: width * height * 4)
        rgba.withUnsafeMutableBufferPointer { bytes in
            for y in 0..<height {
                for x in 0..<width {
                    let u = Double(x) / Double(max(width, 1))
                    let v = Double(y) / Double(max(height, 1))
                    var color = v < 0.62 ? wallColor : floorColor
                    if u >= 0.05 && u < 0.30 && v >= 0.10 && v < 0.50 {
                        color = windowColor
                    }
                    if u >= 0.60 && u < 0.80 && v >= 0.15 && v < 0.40 {
                        let edge = min(u - 0.60, 0.80 - u, v - 0.15, 0.40 - v)
                        color = edge < 0.01 ? frameColor : (v < 0.28 ? printGround : diskColor)
                    }
                    if u < 0.55 && v >= 0.55 && v < 0.85 {
                        color = sofaColor
                    }
                    if u >= 0.85 && u < 0.92 && v >= 0.30 && v < 0.40 {
                        color = lampColor
                    } else if u >= 0.880 && u < 0.890 && v >= 0.40 && v < 0.75 {
                        color = frameColor
                    }
                    let jitter = (random.nextUnit() * 2 - 1) * 0.02
                    let offset = (y * width + x) * 4
                    bytes[offset] = byte(color.0 + jitter)
                    bytes[offset + 1] = byte(color.1 + jitter)
                    bytes[offset + 2] = byte(color.2 + jitter)
                }
            }
        }
        return SwatchImage(width: width, height: height, rgba: rgba)
    }

    /// A made-up print with nothing around it: a pale ground under a dark cross whose arms run off all four edges and a
    /// gold disk at its center, as a poster whose design bleeds is photographed or scanned edge to edge.
    public static func poster(size: (width: Int, height: Int), seed: UInt64 = 1) -> SwatchImage {
        let width = max(size.width, 0)
        let height = max(size.height, 0)
        let ground: Color = (0.94, 0.93, 0.89)
        let armHalf = 0.03
        var random = SplitMix(state: seed)
        var rgba = [UInt8](repeating: 255, count: width * height * 4)
        rgba.withUnsafeMutableBufferPointer { bytes in
            for y in 0..<height {
                for x in 0..<width {
                    let u = (Double(x) + 0.5) / Double(max(width, 1))
                    let v = (Double(y) + 0.5) / Double(max(height, 1))
                    var color = ground
                    if abs(u - 0.5) < armHalf || abs(v - 0.5) < armHalf {
                        color = printGround
                    }
                    let dx = (u - 0.5) * Double(width)
                    let dy = (v - 0.5) * Double(height)
                    let radius = 0.18 * Double(min(width, height))
                    if dx * dx + dy * dy <= radius * radius {
                        color = diskColor
                    }
                    let jitter = (random.nextUnit() * 2 - 1) * 0.01
                    let offset = (y * width + x) * 4
                    bytes[offset] = byte(color.0 + jitter)
                    bytes[offset + 1] = byte(color.1 + jitter)
                    bytes[offset + 2] = byte(color.2 + jitter)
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
