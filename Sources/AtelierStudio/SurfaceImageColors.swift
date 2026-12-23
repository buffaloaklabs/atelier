import AtelierCore
import Foundation

/// The colors of a house's stored images, for `AppearanceNotes`' `images` (decision 1270). An image's color is the mean
/// of its pixels (`SwatchImage.meanColor()`), which the notes call "mostly": a tiled surface's image is one unit of its
/// repeat, so its mean is the whole surface's.
public enum SurfaceImageColors {
    /// By digest, each image's mean color, read from `folder/<fileName>` as `SurfaceImageLibrary` checks it and decoded
    /// by `coder`. One that is missing, unreadable or wholly see-through is left out, and so is one whose digest is not
    /// a digest: it comes from a room's or a layout's file, and only a digest may name a file here.
    public static func colors(
        of images: [SurfaceImage], in folder: URL, coder: any SwatchImageCoding
    ) -> [String: LabColor] {
        let library = SurfaceImageLibrary(url: folder)
        var colors: [String: LabColor] = [:]
        for image in images where colors[image.digest] == nil {
            guard image.digest.range(of: SurfaceImage.digestPattern, options: .regularExpression) != nil,
                case .success(let pixels) = library.pixels(of: image, coder: coder)
            else { continue }
            colors[image.digest] = pixels.meanColor()
        }
        return colors
    }
}
