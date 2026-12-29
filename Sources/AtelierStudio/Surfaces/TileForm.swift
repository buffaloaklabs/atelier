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
    /// Every seam the plank finder found, across the grain in the original's pixels, so a plank box dragged smaller
    /// can be dragged back out to seams it dropped (decision 1190); empty for a form that is not planks.
    public private(set) var foundSeams: [Double]
    /// The lattice found in the original, so a match chosen by hand finds its box again (decision 1683); `nil` for
    /// planks, a swatch with no lattice and a stored tile not read again.
    private var finding: RepeatFinding?
    /// The notes about the match proposed, which go once the owner chooses another.
    private var matchNotes: [String] = []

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
        foundSeams = plank?.seams ?? []
    }

    /// A proposal from a reading and the stored original's pixels, re-analyzed on those pixels so `crop` is in them.
    ///
    /// - A plank floor whose page gives one face width and whose planks are counted: the scale is the face width over
    ///   the spacing, the repeat is the count times the face width across the grain and the crop's length times the
    ///   scale along it, both `counted`, the match straight.
    /// - A plank floor with several widths named, none, or no planks counted: the whole swatch, its size asked of the
    ///   owner with the page's widths as a hint.
    /// - A lattice: the page's match when the swatch shows it (decision 1683; a wallpaper's straight match always
    ///   stands), else one from the lattice's shear (a wallpaper's shear 2 a half drop, shear 1 straight, any other an
    ///   offset), with a note when the page says otherwise. Rows stepping left, which no offset draws, are the whole
    ///   straight unit, straight, the page's one tile counted once for each row in it; so are a wallpaper's strips
    ///   dropped by a third or a quarter either way, its width counted once for each strip (decision 1680). The repeat's
    ///   size is the page's (`page`), the horizontal one falling back to a wallpaper's roll width and a tile's to its
    ///   face size; a side the page lacks follows from the crop's shape, `counted`. A roll width that, with the
    ///   page's vertical repeat, is more than `aspectTolerance` from the crop's shape holds several repeats, so it is not
    ///   used and the width is counted (decision 1946). A repeat the page states that far from the crop's shape is
    ///   said, and the page's size kept.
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
        foundSeams = finding.seams
        repeatWidth = LengthEntry(Double(along) * scale)
        repeatHeight = LengthEntry(Double(finding.count) * faceWidth)
        widthSource = .counted
        heightSource = .counted
    }

    private mutating func proposeLattice(_ finding: RepeatFinding, reading: SurfacePageReading) {
        self.finding = finding
        let isWallpaper = reading.product == .wallpaper
        let shown: SurfaceTile.Match =
            switch finding.shear {
            case 1: .straight
            case 2 where isWallpaper: .halfDrop
            default: .offset(denominator: finding.shear)
            }
        // A wallpaper's straight repeat holds whatever is drawn inside it, so the page's word for it stands.
        let isPageStraight = isWallpaper && reading.match == .straight
        // Rows stepping left, which no offset draws, and a wallpaper's strips dropped by a third or a quarter, whose one
        // repeat is a strip and not a row, are kept whole: the straight unit, holding `shear` of them.
        let holdsSeveral = !isPageStraight && (finding.step != 1 || (isWallpaper && finding.shear > 2))
        if isPageStraight || holdsSeveral {
            match = .straight
        } else if let named = reading.match, RepeatFinder.shows(finding, named) {
            match = named
        } else {
            match = shown
        }
        if let named = reading.match, !isPageStraight, named != shown, !RepeatFinder.shows(finding, named) {
            matchNotes.append(TileText.matchDisagrees(page: named, swatch: shown))
        }
        if holdsSeveral {
            matchNotes.append(
                isWallpaper ? TileText.stripsDrop(strips: finding.shear) : TileText.stepsLeft(rows: finding.shear))
        }
        notes += matchNotes
        crop = RepeatFinder.crop(of: finding, as: match)
        guard crop.width > 0, crop.height > 0 else { return }
        let pixelAspect = Double(crop.width) / Double(crop.height)
        // The page's repeats in the box: one, or several, a tile for each row or a wallpaper's strips side by side.
        let held = holdsSeveral ? Double(finding.shear) : 1
        let across = isWallpaper ? held : 1
        let down = isWallpaper ? 1 : held
        let repeatAspect = pixelAspect * down / across
        var (width, height) = Self.pageSize(reading)
        // A rectangular tile's face size is written either way round: it is turned to the swatch's shape.
        if reading.repeatWidth == nil, reading.repeatHeight == nil, reading.product != .wallpaper,
            let tileWidth = width, let tileHeight = height, (tileWidth > tileHeight) != (repeatAspect > 1),
            tileWidth != tileHeight
        {
            (width, height) = (tileHeight, tileWidth)
        }
        width = width.map { $0 * across }
        height = height.map { $0 * down }
        // A roll holds one repeat across or several: beside a vertical repeat, the swatch says which (decision 1946).
        if isWallpaper, reading.repeatWidth == nil, let roll = width, let tall = height,
            abs((roll / tall) / pixelAspect - 1) > Self.aspectTolerance
        {
            width = nil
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

// MARK: The correction view's edits (decision 1190)

extension TileForm {
    /// The longest side, in pixels, of a unit as stored. A half drop's unit is twice its crop across and an offset's
    /// several crops down, so a unit can reach 4 × the original's 4,096 pixels; the stored unit is scaled down to this,
    /// its real size unchanged. Changeable.
    public static let maximumUnitSide = 4_096

    /// A stored tile as the form that made it, for marking it again: its crop, match, sizes and where each came from,
    /// its page, its planks and a floor's direction, with no notes.
    public init(_ tile: SurfaceTile, surface: TileSurface) {
        self.init(
            original: tile.original, crop: tile.crop, match: tile.match, repeatWidth: LengthEntry(tile.repeatWidth),
            repeatHeight: LengthEntry(tile.repeatHeight), widthSource: tile.widthSource,
            heightSource: tile.heightSource, page: tile.page, plank: tile.plank, surface: surface,
            directionDegrees: surface == .floor ? tile.directionDegrees : nil, notes: [])
    }

    /// A stored tile opened again with its original's pixels, which are read again for their lattice, so a match chosen
    /// by hand finds its box (decision 1683). Reading takes a moment: call it off the main actor.
    public static func reopened(_ tile: SurfaceTile, pixels: SwatchImage, surface: TileSurface) -> TileForm {
        var form = TileForm(tile, surface: surface)
        if tile.plank == nil, case .success(let finding) = RepeatFinder.find(in: pixels) { form.finding = finding }
        return form
    }

    /// The unit as stored: `unit(from:)` scaled down, its shape kept, to at most `maximumSide` pixels on its long
    /// side; a unit already within it as it is.
    public func storedUnit(from original: SwatchImage, maximumSide: Int = TileForm.maximumUnitSide) -> SwatchImage {
        unit(from: original).scaled(toFit: maximumSide)
    }

    /// The box dragged to `newCrop` by hand. A plank floor stays planks (decision 1190): the box's two edges across the
    /// grain snap to the nearest seams found, at least `minimumPlanks` apart when the seams allow it, the seams between
    /// them kept and counted; its length along the grain is left as it was, since the unit uses the swatch's full
    /// length; a counted side across the grain becomes the planks kept times the face width, and an accepted or typed
    /// one is scaled by the planks kept over the planks before; the unit is still built by `TileBuilder.plankUnit`.
    /// Any other box keeps the swatch's scale for a counted side, which grows or shrinks with it, and a side from the
    /// page or the owner keeps its size.
    public mutating func recrop(to newCrop: SurfaceTile.PixelRect) {
        if let plank {
            recropPlanks(plank, to: newCrop)
            return
        }
        if widthSource == .counted, let width = repeatWidth?.value, crop.width > 0 {
            repeatWidth = LengthEntry(width * Double(newCrop.width) / Double(crop.width))
        }
        if heightSource == .counted, let height = repeatHeight?.value, crop.height > 0 {
            repeatHeight = LengthEntry(height * Double(newCrop.height) / Double(crop.height))
        }
        crop = newCrop
    }

    /// The box's `corner` moved by whole pixels with the keys (decision 1707). On a plank floor, whose box a drag snaps
    /// to seams, one press across the grain moves that edge to the next seam however many pixels it asks for, while at
    /// least `minimumPlanks` stay, and one along the grain does nothing.
    public mutating func nudge(_ corner: TileCropGeometry.Corner, dx: Int, dy: Int, in geometry: TileCropGeometry) {
        guard let plank else {
            let moved = geometry.nudging(corner, of: crop, dx: dx, dy: dy)
            if moved != crop { recrop(to: moved) }
            return
        }
        let seams = foundSeams.count >= 2 ? foundSeams : plank.seams
        let across = plank.grainVertical ? dx : dy
        guard across != 0, let first = plank.seams.first.flatMap(seams.firstIndex(of:)),
            let last = plank.seams.last.flatMap(seams.firstIndex(of:))
        else { return }
        let movesLow =
            plank.grainVertical
            ? corner == .topLeft || corner == .bottomLeft : corner == .topLeft || corner == .topRight
        let low = first + (movesLow ? across.signum() : 0)
        let high = last + (movesLow ? 0 : across.signum())
        guard seams.indices.contains(low), seams.indices.contains(high),
            high - low >= min(Self.minimumPlanks, seams.count - 1)
        else { return }
        let start = Int(seams[low].rounded())
        let side = Int(seams[high].rounded()) - start
        recrop(
            to: plank.grainVertical
                ? SurfaceTile.PixelRect(x: start, y: crop.y, width: side, height: crop.height)
                : SurfaceTile.PixelRect(x: crop.x, y: start, width: crop.width, height: side))
    }

    private mutating func recropPlanks(_ plank: SurfaceTile.Plank, to newCrop: SurfaceTile.PixelRect) {
        let seams = foundSeams.count >= 2 ? foundSeams : plank.seams
        guard seams.count >= 2 else { return }
        let vertical = plank.grainVertical
        let low = Double(vertical ? newCrop.x : newCrop.y)
        let high = Double(vertical ? newCrop.x + newCrop.width : newCrop.y + newCrop.height)
        func nearest(_ edge: Double) -> Int {
            seams.indices.min { abs(seams[$0] - edge) < abs(seams[$1] - edge) } ?? 0
        }
        var first = nearest(low)
        var last = nearest(high)
        // At least two planks where the seams allow it: one strip alone repeats with its seam straight across the
        // floor, so the far edge takes later seams, then the near edge earlier ones.
        let minimum = min(Self.minimumPlanks, seams.count - 1)
        if last < first { swap(&first, &last) }
        if last - first < minimum { last = min(first + minimum, seams.count - 1) }
        if last - first < minimum { first = last - minimum }
        let kept = Array(seams[first...last])
        var updated = plank
        updated.seams = kept
        updated.count = kept.count - 1
        self.plank = updated
        let start = Int(kept[0].rounded())
        let end = Int(kept[kept.count - 1].rounded())
        crop =
            vertical
            ? SurfaceTile.PixelRect(x: start, y: crop.y, width: end - start, height: crop.height)
            : SurfaceTile.PixelRect(x: crop.x, y: start, width: crop.width, height: end - start)
        // The side across the grain follows the planks kept, whoever set it: counted, it is the planks times the
        // face width; accepted or typed, it is scaled by the planks kept over the planks before.
        if heightSource == .counted {
            repeatHeight = LengthEntry(Double(updated.count) * updated.faceWidth)
        } else if let height = repeatHeight?.value, plank.count > 0, updated.count != plank.count {
            repeatHeight = LengthEntry(height * Double(updated.count) / Double(plank.count))
        }
    }

    /// The fewest planks a dragged plank box keeps when the seams found allow it (decision 1190). Changeable.
    public static let minimumPlanks = 2

    /// The match chosen by hand; a plank floor's is straight, and the sheet offers none while it is planks. A box still
    /// as the finder cut it is cut again for the new match, both sides scaled with it whoever set them, so the pattern
    /// keeps its real size on the wall (decision 1683); a box drawn by hand is left as it is.
    public mutating func choose(_ newMatch: SurfaceTile.Match) {
        guard newMatch != match, plank == nil else { return }
        let outdated = matchNotes
        notes.removeAll { outdated.contains($0) }
        matchNotes = []
        if let finding {
            let old = RepeatFinder.cut(of: finding, toLay: match)
            let new = RepeatFinder.cut(of: finding, toLay: newMatch)
            if crop == RepeatFinder.crop(of: finding, as: old), old != new {
                let before = RepeatFinder.repeatSize(of: finding, as: old)
                let after = RepeatFinder.repeatSize(of: finding, as: new)
                if let width = repeatWidth?.value { repeatWidth = LengthEntry(width * (after.width / before.width)) }
                if let height = repeatHeight?.value {
                    repeatHeight = LengthEntry(height * (after.height / before.height))
                }
                crop = RepeatFinder.crop(of: finding, as: new)
            }
        }
        match = newMatch
    }

    /// "Not planks", the owner's explicit choice: the box is tiled as cut, the planks and their stagger dropped, the
    /// match straight, and a swatch read turned has its sides swapped to the box as it lies, since the plank unit was
    /// turned so its width ran along the grain.
    public mutating func notPlanks() {
        guard let plank else { return }
        if plank.grainVertical {
            swap(&repeatWidth, &repeatHeight)
            swap(&widthSource, &heightSource)
        }
        self.plank = nil
        foundSeams = []
        match = .straight
    }

    /// One choice of a floor's direction: along the longest wall (`wallID` `nil`, the tile's default), or along a wall.
    public struct DirectionChoice: Sendable, Equatable {
        public var wallID: String?
        public var title: String
        public var degrees: Double
    }

    /// The floor's direction choices: along the longest wall first, then along each wall in the room's order.
    public static func directionChoices(in room: Room) -> [DirectionChoice] {
        let longest = DirectionChoice(
            wallID: nil, title: TileText.alongTheLongestWall, degrees: SurfaceTile.floorDirection(of: room))
        return [longest]
            + room.walls.map {
                DirectionChoice(
                    wallID: $0.id, title: TileText.along($0.id),
                    degrees: SurfaceTile.degrees(alongLineOf: $0.end - $0.start))
            }
    }
}
