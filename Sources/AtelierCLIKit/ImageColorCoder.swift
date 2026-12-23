import AtelierCore
import AtelierStudio
import Foundation

#if os(macOS)
    import AtelierUSD
    import ImageIO

    /// The coder `--images` reads a stored image's color with (decision 1270): `FinishImage` decodes it, and an image of
    /// more than `maximumPixels` pixels is refused from its header, as `SwatchImageCoding` requires. It writes nothing.
    struct ImageColorCoder: SwatchImageCoding {
        var maximumPixels = SurfaceTileReader.maximumDecodedPixels

        func decode(_ data: Data) -> SwatchImage? {
            guard let source = CGImageSourceCreateWithData(data as CFData, nil),
                let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
                let width = properties[kCGImagePropertyPixelWidth] as? Int,
                let height = properties[kCGImagePropertyPixelHeight] as? Int, width > 0, height > 0
            else { return nil }
            let (pixels, overflow) = width.multipliedReportingOverflow(by: height)
            guard !overflow, pixels <= maximumPixels, let read = FinishImage.read(data: data) else { return nil }
            return SwatchImage(width: read.width, height: read.height, rgba: read.rgba)
        }

        func png(_ image: SwatchImage) -> Data? { nil }
        func jpeg(_ image: SwatchImage) -> Data? { nil }
    }
#endif

/// What `--images` adds to the appearance in `atelier design` and `atelier critique` (decision 1270).
enum AppearanceImages {
    /// By digest, the mean color of each of `images` in the folder `--images` names, with a note for each that has none
    /// there, as `export usdz --images` notes an image it lacks; empty without the option.
    static func colors(of images: [SurfaceImage], in folder: String?, console: Console) -> [String: LabColor] {
        guard let folder else { return [:] }
        #if os(macOS)
            let colors = SurfaceImageColors.colors(
                of: images, in: URL(fileURLWithPath: folder), coder: ImageColorCoder())
        #else
            let colors: [String: LabColor] = [:]
        #endif
        var noted: Set<String> = []
        for image in images where colors[image.digest] == nil && noted.insert(image.digest).inserted {
            console.output(
                "Note: No color could be read from the image \(image.fileName), so the prompt gives it none.")
        }
        return colors
    }
}
