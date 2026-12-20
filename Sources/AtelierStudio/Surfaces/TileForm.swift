import AtelierCore
import Foundation

/// Which surface a tile is for: a floor's tile has a direction, a wall's never does.
public enum TileSurface: Sendable, Equatable {
    case floor
    case wall
}

/// Why a tile form makes no tile.
public enum TileFormError: Error, Sendable, Equatable, CustomStringConvertible {
    /// A repeat's width or height is not entered, or is not a length.
    case sizeMissing
    /// A repeat or the unit it makes lies outside `SurfaceTile.minimumSize` to `maximumSize`.
    case sizeOutOfRange
    /// The crop is empty or reaches outside the original.
    case cropOutside

    public var description: String {
        switch self {
        case .sizeMissing: "Type the repeat's width and height."
        case .sizeOutOfRange:
            "A repeat must be from \(Length.feetAndInches(SurfaceTile.minimumSize)) to "
                + "\(Length.feetAndInches(SurfaceTile.maximumSize)) on each side."
        case .cropOutside: "The repeat's box reaches outside the swatch."
        }
    }
}

/// The tile sheet's editable tile (decision 1189; the tiled-surfaces spec's "Finding the tiling", steps 3 to 5): the
/// stored original, the box one repeat was cut from, the match, the repeat's size with where each side came from, and
/// a plank floor's count.
public struct TileForm: Sendable, Equatable {
    public var original: SurfaceTile.Original
    /// One repeat, in the original's pixels; for a plank floor in the frame its slope sheared straight.
    public var crop: SurfaceTile.PixelRect
    public var match: SurfaceTile.Match
    public var repeatWidth: LengthEntry?
    public var repeatHeight: LengthEntry?
    public var widthSource: SurfaceTile.SizeSource
    public var heightSource: SurfaceTile.SizeSource
    public var page: String?
    public var plank: SurfaceTile.Plank?
    public var surface: TileSurface
    /// A floor's direction, counterclockwise from +x as seen from above, in [0, 180); `nil` on a wall.
    public var directionDegrees: Double?
    /// What the sheet says beside the tile: the aspect disagreeing, a layout not drawn as laid, the fallback.
    public var notes: [String]

    /// How far the page's repeat and the swatch's may differ in shape, `|page aspect / swatch aspect − 1|`, before the
    /// sheet says so. Changeable.
    public static let aspectTolerance = 0.10

    public init(
        original: SurfaceTile.Original, crop: SurfaceTile.PixelRect, match: SurfaceTile.Match,
        repeatWidth: LengthEntry?, repeatHeight: LengthEntry?, widthSource: SurfaceTile.SizeSource,
        heightSource: SurfaceTile.SizeSource, page: String?, plank: SurfaceTile.Plank?, surface: TileSurface,
        directionDegrees: Double?, notes: [String]
    ) {
        self.original = original
        self.crop = crop
        self.match = match
        self.repeatWidth = repeatWidth
        self.repeatHeight = repeatHeight
        self.widthSource = widthSource
        self.heightSource = heightSource
        self.page = page
        self.plank = plank
        self.surface = surface
        self.directionDegrees = directionDegrees
        self.notes = notes
    }

    /// A proposal from a reading and the stored original's pixels, re-analyzed on those pixels so `crop` is in them.
    ///
    /// - A plank floor whose page gives one face width and whose planks are counted: the scale is the face width over
    ///   the spacing, the repeat is the count times the face width across the grain and the crop's length times the
    ///   scale along it, both `counted`, the match straight.
    /// - A plank floor with several widths named, none, or no planks counted: the whole swatch, its size asked of the
    ///   owner with the page's widths as a hint.
    /// - A lattice: the page's match, else one from the lattice's shear (a wallpaper's shear 2 a half drop, shear 1
    ///   straight, any other an offset). The repeat's size is the page's (`page`), the horizontal one falling back to
    ///   a wallpaper's roll width and a tile's to its face size; a side the page lacks follows from the crop's shape,
    ///   `counted`. A page's shape more than `aspectTolerance` from the crop's is said, and the page's size kept.
    /// - No lattice, or too few repeats: the whole swatch, straight, its size asked of the owner with the page's
    ///   numbers as a hint.
    public static func proposed(
        original: SurfaceTile.Original, pixels: SwatchImage, reading: SurfacePageReading, surface: TileSurface,
        room: Room
    ) -> TileForm {
        var form = TileForm(
            original: original, crop: SurfaceTile.PixelRect(x: 0, y: 0, width: pixels.width, height: pixels.height),
            match: .straight, repeatWidth: nil, repeatHeight: nil, widthSource: .owner, heightSource: .owner,
            page: reading.page, plank: nil, surface: surface,
            directionDegrees: surface == .floor ? SurfaceTile.floorDirection(of: room) : nil, notes: [])
        if reading.product == .plank {
            form.proposePlanks(pixels: pixels, reading: reading)
        } else if case .success(let finding) = RepeatFinder.find(in: pixels) {
            form.proposeLattice(finding, reading: reading)
        } else {
            let (width, height) = pageSize(reading)
            form.notes.append(TileText.typeTheSize(hintWidth: width, hintHeight: height))
        }
        if let layout = reading.layoutNotDrawn { form.notes.append(TileText.notDrawnAsLaid(layout)) }
        return form
    }

    /// The page's repeat size: its repeat, the horizontal one falling back to a wallpaper's roll width; else a tile's
    /// face size.
    static func pageSize(_ reading: SurfacePageReading) -> (width: Double?, height: Double?) {
        if reading.repeatWidth != nil || reading.repeatHeight != nil {
            return (
                reading.repeatWidth ?? (reading.product == .wallpaper ? reading.rollWidth : nil), reading.repeatHeight
            )
        }
        if reading.product == .wallpaper { return (reading.rollWidth, nil) }
        return (reading.tileWidth, reading.tileHeight)
    }

    private mutating func proposePlanks(pixels: SwatchImage, reading: SurfacePageReading) {
        guard let faceWidth = reading.plankFaceWidth, case .success(let finding) = PlankFinder.find(in: pixels),
            finding.spacing > 0
        else {
            notes.append(TileText.typeTheSwatchWidth(plankWidths: reading.plankWidthsNamed))
            return
        }
        let scale = faceWidth / finding.spacing
        let along = finding.grainVertical ? finding.crop.height : finding.crop.width
        crop = finding.crop
        match = .straight
        plank = finding.plank(faceWidth: faceWidth)
        repeatWidth = LengthEntry(Double(along) * scale)
        repeatHeight = LengthEntry(Double(finding.count) * faceWidth)
        widthSource = .counted
        heightSource = .counted
    }

    private mutating func proposeLattice(_ finding: RepeatFinding, reading: SurfacePageReading) {
        match =
            reading.match
            ?? {
                switch finding.shear {
                case 1: .straight
                case 2 where reading.product == .wallpaper: .halfDrop
                default: .offset(denominator: finding.shear)
                }
            }()
        crop = RepeatFinder.crop(of: finding, as: match)
        guard crop.width > 0, crop.height > 0 else { return }
        let pixelAspect = Double(crop.width) / Double(crop.height)
        var (width, height) = Self.pageSize(reading)
        // A rectangular tile's face size is written either way round: it is turned to the swatch's shape.
        if reading.repeatWidth == nil, reading.repeatHeight == nil, reading.product != .wallpaper,
            let tileWidth = width, let tileHeight = height, (tileWidth > tileHeight) != (pixelAspect > 1),
            tileWidth != tileHeight
        {
            (width, height) = (tileHeight, tileWidth)
        }
        switch (width, height) {
        case (let width?, let height?):
            repeatWidth = LengthEntry(width)
            repeatHeight = LengthEntry(height)
            widthSource = .page
            heightSource = .page
            let difference = abs((width / height) / pixelAspect - 1)
            if difference > Self.aspectTolerance {
                notes.append(TileText.aspectDisagrees(percent: Int((difference * 100).rounded())))
            }
        case (let width?, nil):
            repeatWidth = LengthEntry(width)
            repeatHeight = LengthEntry(width / pixelAspect)
            widthSource = .page
            heightSource = .counted
        case (nil, let height?):
            repeatWidth = LengthEntry(height * pixelAspect)
            repeatHeight = LengthEntry(height)
            widthSource = .counted
            heightSource = .page
        case (nil, nil):
            notes.append(TileText.typeTheSize(hintWidth: nil, hintHeight: nil))
        }
    }

    /// The owner accepts the counted sizes: `counted` becomes `owner`.
    public mutating func accept() {
        if widthSource == .counted { widthSource = .owner }
        if heightSource == .counted { heightSource = .owner }
    }

    /// The owner types a size: each side given takes the text and becomes the owner's.
    public mutating func typed(width: String?, height: String?) {
        if let width {
            repeatWidth = Self.entry(typed: width, over: repeatWidth)
            widthSource = .owner
        }
        if let height {
            repeatHeight = Self.entry(typed: height, over: repeatHeight)
            heightSource = .owner
        }
    }

    private static func entry(typed text: String, over entry: LengthEntry?) -> LengthEntry {
        var result = entry ?? LengthEntry(Length.parse(text) ?? 0)
        result.text = text
        return result
    }

    /// The tile the form makes, its unit sized as its match makes it of the repeat.
    public func tile() -> Result<SurfaceTile, TileFormError> {
        guard let width = repeatWidth?.value, let height = repeatHeight?.value else { return .failure(.sizeMissing) }
        let (columns, rows): (Double, Double) =
            switch match {
            case .straight: (1, 1)
            case .halfDrop: (2, 1)
            case .offset(let denominator): (1, Double(denominator))
            }
        let range = SurfaceTile.minimumSize...SurfaceTile.maximumSize
        guard [width, height, columns * width, rows * height].allSatisfy({ $0.isFinite && range.contains($0) }) else {
            return .failure(.sizeOutOfRange)
        }
        guard crop.x >= 0, crop.y >= 0, crop.width > 0, crop.height > 0,
            crop.width <= original.pixelWidth - crop.x, crop.height <= original.pixelHeight - crop.y
        else { return .failure(.cropOutside) }
        let address = page.flatMap {
            $0.count <= SurfaceTile.maximumPageLength && Piece.isWebAddress($0) ? $0 : nil
        }
        return .success(
            SurfaceTile(
                width: columns * width, height: rows * height, match: match, repeatWidth: width,
                repeatHeight: height, widthSource: widthSource, heightSource: heightSource, original: original,
                crop: crop, page: address, plank: plank, directionDegrees: surface == .floor ? directionDegrees : nil))
    }

    /// The straight unit drawn: `TileBuilder.plankUnit` for a plank floor, else `TileBuilder.unit` of the crop.
    public func unit(from original: SwatchImage) -> SwatchImage {
        if let plank {
            return TileBuilder.plankUnit(from: original, plank: plank, crop: crop, seedDigest: self.original.digest)
        }
        return TileBuilder.unit(from: original.cropped(crop), match: match)
    }
}
