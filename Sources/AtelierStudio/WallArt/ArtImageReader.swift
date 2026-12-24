import AtelierCore
import Foundation

/// A photo of wall art read for the piece sheet (decision 1196): prepared upright, reduced and stripped (decision 823),
/// and the artwork found in it (decision 1195). Nothing is written until the sheet is saved.
public struct ArtCandidate: Sendable, Equatable {
    /// The photo as it would be stored whole: upright, reduced, without metadata.
    public var prepared: PreparedSurfaceImage
    /// The source's base name, for the piece's name when it has none.
    public var name: String?
    /// The artwork's rectangle in `prepared`'s pixels, or the whole image and why.
    public var finding: ArtworkFinding
    /// The photo's place in the page's order; 0 for a dropped photo.
    public var pageIndex: Int

    public init(prepared: PreparedSurfaceImage, name: String?, finding: ArtworkFinding, pageIndex: Int) {
        self.prepared = prepared
        self.name = name
        self.finding = finding
        self.pageIndex = pageIndex
    }
}

/// Reads photos of wall art into candidates and crops a candidate to the bytes to store (decision 1196), behind the
/// preparer's and the coder's seams, so `AtelierStudio` imports no ImageIO. `find` takes most of a second on a large
/// image in a debug build: call it off the main actor.
public struct ArtImageReader: Sendable {
    let preparer: any SurfaceImagePreparing
    let coder: any SwatchImageCoding

    public init(preparer: any SurfaceImagePreparing, coder: any SwatchImageCoding) {
        self.preparer = preparer
        self.coder = coder
    }

    /// Prepares `source`, decodes it and finds the art; `.notAnImage` when the coder cannot read the prepared bytes.
    public func candidate(from source: SurfaceImageSource, pageIndex: Int = 0) async -> Result<
        ArtCandidate, SurfaceImageError
    > {
        let prepared: PreparedSurfaceImage
        do {
            prepared = try await preparer.prepare(source)
        } catch {
            return .failure(error)
        }
        guard let image = coder.decode(prepared.bytes), image.width > 0, image.height > 0 else {
            return .failure(.notAnImage(name: source.displayName))
        }
        let finding = ArtworkFinder.find(in: image)
        return .success(
            ArtCandidate(prepared: prepared, name: source.baseName, finding: finding, pageIndex: pageIndex))
    }

    /// Each file read as `candidate`, its index in `files` its page order, the unreadable skipped, ranked by
    /// `ArtPhotoRanking`. One file is prepared and decoded at a time, and only the prepared bytes are kept, so no
    /// more than one image's pixels are held at once.
    public func candidates(files: [URL], width: Double?, height: Double?) async -> [ArtCandidate] {
        var read: [ArtCandidate] = []
        for (index, file) in files.enumerated() {
            if case .success(let candidate) = await candidate(from: .file(file), pageIndex: index) {
                read.append(candidate)
            }
        }
        return ArtPhotoRanking.order(read, width: width, height: height)
    }

    /// The bytes to store: the prepared bytes unchanged when `crop` is the whole image, else the crop re-encoded in
    /// the prepared format (`png` or `jpeg`). `crop` is cut to the image's bounds first; a crop that keeps nothing
    /// of the image stores the whole image, so a crop is never refused for where it lies.
    public func cropped(_ candidate: ArtCandidate, to crop: SurfaceTile.PixelRect) -> Result<
        PreparedSurfaceImage, SurfaceImageError
    > {
        let prepared = candidate.prepared
        let name = candidate.name ?? "The image"
        guard let rect = Self.clamped(crop, width: prepared.pixelWidth, height: prepared.pixelHeight),
            rect != SurfaceTile.PixelRect(x: 0, y: 0, width: prepared.pixelWidth, height: prepared.pixelHeight)
        else { return .success(prepared) }
        guard let image = coder.decode(prepared.bytes) else { return .failure(.notAnImage(name: name)) }
        // The decoded size governs the cut, should it differ from the size the preparer reported.
        guard let inside = Self.clamped(rect, width: image.width, height: image.height) else {
            return .success(prepared)
        }
        let cut = image.cropped(inside)
        let encoded =
            switch prepared.fileExtension {
            case .png: coder.png(cut)
            case .jpg: coder.jpeg(cut)
            }
        guard let encoded else {
            return .failure(.unreadable(name: name, reason: "its crop could not be encoded"))
        }
        return .success(
            PreparedSurfaceImage(
                bytes: encoded, fileExtension: prepared.fileExtension, pixelWidth: cut.width, pixelHeight: cut.height))
    }

    /// `rect` cut to a `width` × `height` image, or nil when nothing of the image is left.
    static func clamped(_ rect: SurfaceTile.PixelRect, width: Int, height: Int) -> SurfaceTile.PixelRect? {
        let left = min(max(rect.x, 0), width)
        let top = min(max(rect.y, 0), height)
        let right = max(min(rect.x.addingReportingOverflow(rect.width).partialValue, width), left)
        let bottom = max(min(rect.y.addingReportingOverflow(rect.height).partialValue, height), top)
        guard right > left, bottom > top else { return nil }
        return SurfaceTile.PixelRect(x: left, y: top, width: right - left, height: bottom - top)
    }
}
