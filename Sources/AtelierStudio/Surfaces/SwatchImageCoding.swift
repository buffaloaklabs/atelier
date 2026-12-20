import AtelierCore
import Foundation

/// Decoding a downloaded swatch into pixels, and its pixels into a PNG (decision 1189): behind a seam, since
/// `AtelierStudio` imports Foundation only. The app's coder uses ImageIO; tests and scripts use
/// `StandInSwatchImageCoder`.
public protocol SwatchImageCoding: Sendable {
    /// The image's pixels, or `nil` when the bytes are not an image the coder reads: an HTML error page served as an
    /// image, an empty file, a truncated one.
    func decode(_ data: Data) -> SwatchImage?
    /// The image as a file to store, or `nil` when it cannot be encoded.
    func png(_ image: SwatchImage) -> Data?
}

/// A made-up raw format for tests and scripts only (decision 1189): `SWATCH1\n`, then the width and height as
/// little-endian `UInt32`s, then the RGBA bytes. Its `png` writes this format too, not a PNG.
public struct StandInSwatchImageCoder: SwatchImageCoding {
    /// The bytes every file starts with.
    static let magic = Data("SWATCH1\n".utf8)

    public init() {}

    public func decode(_ data: Data) -> SwatchImage? {
        let bytes = [UInt8](data)
        let header = Self.magic.count + 8
        guard bytes.count >= header, Data(bytes[0..<Self.magic.count]) == Self.magic else { return nil }
        func word(at offset: Int) -> Int {
            (0..<4).reduce(0) { $0 | Int(bytes[offset + $1]) << (8 * $1) }
        }
        let width = word(at: Self.magic.count)
        let height = word(at: Self.magic.count + 4)
        guard width > 0, height > 0, width <= 1 << 15, height <= 1 << 15,
            bytes.count - header == width * height * 4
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
}
