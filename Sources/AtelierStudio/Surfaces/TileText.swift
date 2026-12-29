import AtelierCore
import Foundation

/// Every word the tile sheet shows about a tile (decision 1189).
public enum TileText {
    /// The tile in one line: "Tiled · 1′ 9″ × 2′ 3″ repeat · half drop".
    public static func summary(_ tile: SurfaceTile) -> String {
        let size = "\(Length.feetAndInches(tile.repeatWidth)) × \(Length.feetAndInches(tile.repeatHeight)) repeat"
        if let plank = tile.plank {
            return "Tiled · \(size) · \(plank.count == 1 ? "1 plank" : "\(plank.count) planks")"
        }
        return "Tiled · \(size) · \(match(tile.match))"
    }

    /// A match in words: "straight", "half drop", "½ offset", "⅓ offset", "¼ offset".
    public static func match(_ match: SurfaceTile.Match) -> String {
        switch match {
        case .straight: "straight"
        case .halfDrop: "half drop"
        case .offset(let denominator):
            switch denominator {
            case 2: "½ offset"
            case 3: "⅓ offset"
            case 4: "¼ offset"
            default: "1/\(denominator) offset"
            }
        }
    }

    /// The planks counted, as the sheet shows them beside the seams: "6 planks × 5″ = 30″ wide".
    public static func planks(count: Int, faceWidth: Double) -> String {
        let planks = count == 1 ? "1 plank" : "\(count) planks"
        return "\(planks) × \(inches(faceWidth)) = \(inches(Double(count) * faceWidth)) wide"
    }

    /// A length in inches alone, to the half inch: "5″", "5½″", "30″".
    public static func inches(_ meters: Double) -> String {
        Length.inches(meters)
    }

    /// A floor's default direction, along the room's longest wall (decision 1190).
    public static let alongTheLongestWall = "Along the longest wall"

    /// A floor's direction along one wall: "Along wall-2".
    public static func along(_ wallID: String) -> String { "Along \(wallID)" }

    /// Under a new proposal that makes no tile yet, while the form still shows an earlier tile (decision 1190).
    public static let earlierTileKept =
        "The earlier tiled image stays the surface's image until this swatch's size is entered."

    public static let unconfirmed = "Counted from the swatch: check it, then Accept."

    /// Beside the finish sheet's Save while an image is made or stored for one of its forms (decision 1947).
    public static let saveWaits = "Save waits for the image to be stored…"

    /// The page's repeat and the swatch's differ in shape by `percent`: the page's size is kept.
    public static func aspectDisagrees(percent: Int) -> String {
        "The page's repeat and the swatch's differ in shape by \(percent)%. Drawing Room kept the page's size; "
            + "check the box on the swatch."
    }

    /// The page names a match its swatch does not show: the swatch's is proposed (decision 1683).
    public static func matchDisagrees(page: SurfaceTile.Match, swatch: SurfaceTile.Match) -> String {
        "The page says \(match(page)), but its swatch shows \(match(swatch)). Drawing Room followed the swatch; "
            + "choose the page's match in Adjust… if the swatch is wrong."
    }

    /// Rows that step left, which no offset draws, are stored as one straight repeat (decision 1680).
    public static func stepsLeft(rows: Int) -> String {
        "The swatch's rows step to the left, so \(rows) of them are kept together as one straight repeat."
    }

    /// A wallpaper's strips dropped by a third or a quarter are stored as one straight repeat (decision 1680).
    public static func stripsDrop(strips: Int) -> String {
        "Each strip in the swatch hangs part of a repeat from the last, so \(strips) strips are kept together as one "
            + "straight repeat."
    }

    /// "Herringbone is drawn as its swatch repeated straight, not as laid."
    public static func notDrawnAsLaid(_ layout: String) -> String {
        "\(layout.prefix(1).uppercased())\(layout.dropFirst()) is drawn as its swatch repeated straight, not as laid."
    }

    public static let noSwatch = "No swatch image downloaded. Drop the swatch file here, or choose it."
    public static let chooseSwatch = "Choose Swatch…"

    /// The note the anchored viewer's send adds, `SceneMessage.tiledFinishesNote`, which `AtelierStudio` cannot
    /// import (decision 1186): a copy, which `TiledFinishesNoteTests` keeps equal (decision 1192).
    public static let headsetShowsColor = "Tiled finishes show as their color on the headset."

    /// No lattice, or too few repeats: the whole swatch is repeated, and the owner types its size, with the page's
    /// numbers as a hint when it gives any.
    public static func typeTheSize(hintWidth: Double?, hintHeight: Double?) -> String {
        let hint: String
        switch (hintWidth, hintHeight) {
        case (let width?, let height?):
            hint = " The page gives \(Length.feetAndInches(width)) × \(Length.feetAndInches(height))."
        case (let width?, nil): hint = " The page gives a width of \(Length.feetAndInches(width))."
        case (nil, let height?): hint = " The page gives a height of \(Length.feetAndInches(height))."
        case (nil, nil): hint = ""
        }
        return "No repeat was found, so the whole swatch is repeated: type its width and height.\(hint)"
    }

    /// No planks counted: the owner types the swatch's width across the planks, with the page's widths as a hint.
    public static func typeTheSwatchWidth(plankWidths: [Double]) -> String {
        let hint: String
        switch plankWidths.count {
        case 0: hint = ""
        case 1: hint = " The page's plank is \(inches(plankWidths[0])) wide."
        default:
            let named = plankWidths.map(inches)
            hint = " The page names planks \(named.dropLast().joined(separator: ", ")) and \(named.last ?? "") wide."
        }
        return "The planks were not counted: type the swatch's width across them and its length.\(hint)"
    }

    /// Why no repeat was found in a swatch.
    public static func noRepeat(_ refusal: RepeatRefusal) -> String {
        switch refusal {
        case .noLattice: "No repeat shows in this swatch."
        case .tooFewRepeats: "This swatch shows fewer than two repeats each way."
        case .tooSmall: "This swatch is too small to read."
        }
    }

    /// Why no planks were counted in a swatch.
    public static func noPlanks(_ refusal: PlankRefusal) -> String {
        switch refusal {
        case .grainOffAxis(let degrees):
            "The planks run at \(Int(degrees.rounded()))°, not along the swatch's sides."
        case .noConsistentSpacing: "No even plank width shows in this swatch."
        case .tooFewPlanks(let count):
            "This swatch shows \(count == 1 ? "1 plank" : "\(count) planks"), too few to count."
        }
    }
}
