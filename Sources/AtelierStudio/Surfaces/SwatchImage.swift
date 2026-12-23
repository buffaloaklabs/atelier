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

    /// The image scaled down, its shape kept, to at most `maximumSide` pixels on its long side, each pixel the mean of
    /// the source pixels it covers; an image already within it as it is (decision 1190).
    public func scaled(toFit maximumSide: Int) -> SwatchImage {
        let long = max(width, height)
        guard maximumSide > 0, long > maximumSide else { return self }
        let factor = Double(maximumSide) / Double(long)
        let newWidth = max(1, width == long ? maximumSide : Int((Double(width) * factor).rounded()))
        let newHeight = max(1, height == long ? maximumSide : Int((Double(height) * factor).rounded()))
        // Each target column and row covers a run of source ones, at least one.
        func spans(_ source: Int, _ target: Int) -> [Range<Int>] {
            (0..<target).map { index in
                let start = index * source / target
                let end = max((index + 1) * source / target, start + 1)
                return start..<min(end, source)
            }
        }
        let columns = spans(width, newWidth)
        let rows = spans(height, newHeight)
        var bytes = [UInt8](repeating: 0, count: newWidth * newHeight * 4)
        rgba.withUnsafeBufferPointer { source in
            bytes.withUnsafeMutableBufferPointer { target in
                for (y, rowSpan) in rows.enumerated() {
                    for (x, columnSpan) in columns.enumerated() {
                        var sums = (0, 0, 0, 0)
                        for row in rowSpan {
                            for column in columnSpan {
                                let from = (row * width + column) * 4
                                sums.0 += Int(source[from])
                                sums.1 += Int(source[from + 1])
                                sums.2 += Int(source[from + 2])
                                sums.3 += Int(source[from + 3])
                            }
                        }
                        let count = rowSpan.count * columnSpan.count
                        let to = (y * newWidth + x) * 4
                        target[to] = UInt8((sums.0 + count / 2) / count)
                        target[to + 1] = UInt8((sums.1 + count / 2) / count)
                        target[to + 2] = UInt8((sums.2 + count / 2) / count)
                        target[to + 3] = UInt8((sums.3 + count / 2) / count)
                    }
                }
            }
        }
        return SwatchImage(width: newWidth, height: newHeight, rgba: bytes)
    }

    /// The mean of its opaque pixels (alpha ≥ 128) in L*a*b*, after `scaled(toFit: 64)`; `nil` with none (decision
    /// 1270). The coders give premultiplied pixels, so each is divided by its alpha first and a see-through edge does
    /// not darken the mean.
    public func meanColor() -> LabColor? {
        let small = scaled(toFit: 64)
        var sum = (l: 0.0, a: 0.0, b: 0.0)
        var count = 0.0
        for offset in stride(from: 0, to: small.rgba.count, by: 4) where small.rgba[offset + 3] >= 128 {
            let alpha = Double(small.rgba[offset + 3])
            let color = LabColor(
                red: Double(small.rgba[offset]) / alpha, green: Double(small.rgba[offset + 1]) / alpha,
                blue: Double(small.rgba[offset + 2]) / alpha)
            sum = (sum.l + color.l, sum.a + color.a, sum.b + color.b)
            count += 1
        }
        guard count > 0 else { return nil }
        return LabColor(l: sum.l / count, a: sum.a / count, b: sum.b / count)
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
