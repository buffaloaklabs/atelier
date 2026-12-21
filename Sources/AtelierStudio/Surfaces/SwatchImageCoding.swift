import AtelierCore
import Foundation

/// Decoding a downloaded swatch into pixels, and its pixels into a PNG (decision 1189): behind a seam, since
/// `AtelierStudio` imports Foundation only. The app's coder uses ImageIO; tests and scripts use
/// `StandInSwatchImageCoder`.
public protocol SwatchImageCoding: Sendable {
    /// The image's pixels, or `nil` when the bytes are not an image the coder reads: an HTML error page served as an
    /// image, an empty file, a truncated one. An image of more than `SurfaceTileReader.maximumDecodedPixels` pixels
    /// is refused from its header, before any pixel is decoded, since a small compressed file can hold an image of
    /// gigabytes.
    func decode(_ data: Data) -> SwatchImage?
    /// The image as a file to store, or `nil` when it cannot be encoded.
    func png(_ image: SwatchImage) -> Data?
    /// The image as a JPEG file to store, or `nil` when it cannot be encoded: a crop of a JPEG photo is stored in its
    /// photo's format (decision 1196).
    func jpeg(_ image: SwatchImage) -> Data?
}

/// A made-up raw format for tests and scripts only (decision 1189): `SWATCH1\n`, then the width and height as
/// little-endian `UInt32`s, then the RGBA bytes. Its `png` and `jpeg` write this format too, not a PNG or a JPEG.
public struct StandInSwatchImageCoder: SwatchImageCoding {
    /// The bytes every file starts with.
    static let magic = Data("SWATCH1\n".utf8)

    /// The most pixels decoded; more is refused from the header.
    public let maximumPixels: Int

    public init(maximumPixels: Int = SurfaceTileReader.maximumDecodedPixels) {
        self.maximumPixels = maximumPixels
    }

    public func decode(_ data: Data) -> SwatchImage? {
        let bytes = [UInt8](data)
        let header = Self.magic.count + 8
        guard bytes.count >= header, Data(bytes[0..<Self.magic.count]) == Self.magic else { return nil }
        func word(at offset: Int) -> Int {
            (0..<4).reduce(0) { $0 | Int(bytes[offset + $1]) << (8 * $1) }
        }
        let width = word(at: Self.magic.count)
        let height = word(at: Self.magic.count + 4)
        // The header's size is checked before the pixels are read or allocated.
        guard width > 0, height > 0, width.multipliedReportingOverflow(by: height).partialValue <= maximumPixels,
            !width.multipliedReportingOverflow(by: height).overflow, bytes.count - header == width * height * 4
        else { return nil }
        return SwatchImage(width: width, height: height, rgba: Array(bytes[header...]))
    }

    public func png(_ image: SwatchImage) -> Data? {
        guard let width = UInt32(exactly: image.width), let height = UInt32(exactly: image.height) else { return nil }
        var data = Self.magic
        for value in [width, height] {
            withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) }
        }
        data.append(contentsOf: image.rgba)
        return data
    }

    /// The same raw format as `png` (decision 1196), so a test can decode a JPEG crop and compare its pixels exactly.
    public func jpeg(_ image: SwatchImage) -> Data? {
        png(image)
    }
}
