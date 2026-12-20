import AtelierCore
import Foundation

/// A swatch's pixels for finding its repeat (decision 1187): 8-bit RGBA, row-major, the top row first. Decoding a file
/// into one is the app's; this type only holds and rearranges the bytes, so the finder stays Foundation only.
public struct SwatchImage: Sendable, Equatable {
    public var width: Int
    public var height: Int
    /// `width × height × 4` bytes: red, green, blue and alpha for each pixel.
    public var rgba: [UInt8]

    public init(width: Int, height: Int, rgba: [UInt8]) {
        precondition(
            width >= 0 && height >= 0 && rgba.count == width * height * 4, "rgba must hold width × height pixels")
        self.width = width
        self.height = height
        self.rgba = rgba
    }

    /// Rec. 709's luma weights applied to the sRGB bytes as they are, with no linearizing.
    static let lumaWeights = (red: 0.2126, green: 0.7152, blue: 0.0722)

    /// Each pixel's luma, Rec. 709's weights on the sRGB bytes, from 0 to 1, row-major.
    public func luminance() -> [Double] {
        let count = width * height
        var result = [Double](repeating: 0, count: count)
        let weights = Self.lumaWeights
        rgba.withUnsafeBufferPointer { bytes in
            result.withUnsafeMutableBufferPointer { out in
                for index in 0..<count {
                    let offset = index * 4
                    out[index] =
                        (weights.red * Double(bytes[offset]) + weights.green * Double(bytes[offset + 1])
                            + weights.blue * Double(bytes[offset + 2])) / 255
                }
            }
        }
        return result
    }

    /// The pixels inside `rect`, cut to the image's bounds: a rect reaching outside gives only the part inside, and one
    /// wholly outside gives an empty image.
    public func cropped(_ rect: SurfaceTile.PixelRect) -> SwatchImage {
        let left = min(max(rect.x, 0), width)
        let top = min(max(rect.y, 0), height)
        let right = max(min(rect.x + rect.width, width), left)
        let bottom = max(min(rect.y + rect.height, height), top)
        let cropWidth = right - left
        let cropHeight = bottom - top
        var bytes = [UInt8]()
        bytes.reserveCapacity(cropWidth * cropHeight * 4)
        for y in top..<bottom {
            let start = (y * width + left) * 4
            bytes.append(contentsOf: rgba[start..<start + cropWidth * 4])
        }
        return SwatchImage(width: cropWidth, height: cropHeight, rgba: bytes)
    }

    /// The image turned a quarter clockwise: its top row becomes its right column.
    public func turnedQuarter() -> SwatchImage {
        let newWidth = height
        let newHeight = width
        var bytes = [UInt8](repeating: 0, count: rgba.count)
        rgba.withUnsafeBufferPointer { source in
            bytes.withUnsafeMutableBufferPointer { target in
                for y in 0..<height {
                    for x in 0..<width {
                        let from = (y * width + x) * 4
                        let to = (x * newWidth + (newWidth - 1 - y)) * 4
                        for channel in 0..<4 {
                            target[to + channel] = source[from + channel]
                        }
                    }
                }
            }
        }
        return SwatchImage(width: newWidth, height: newHeight, rgba: bytes)
    }
}
