import Foundation

/// The wall art sheet's words (decision 1196).
public enum ArtText {
    /// Shown under a photo the art was found in.
    public static let found = "Cropped to the artwork. Drag a corner to adjust."

    /// Shown under a photo kept whole, for `reason`.
    public static func whole(_ reason: ArtworkFinding.Whole) -> String {
        switch reason {
        case .alreadyTheArt: "The photo is the artwork already, so it is used whole."
        case .noPlainMargin, .faintEdge, .tooSmall:
            "No clear edge around the artwork was found. Drag the corners to crop it."
        }
    }

    /// Shown when the cropped picture's shape and the piece's width and height differ by `disagreement`
    /// (`ArtAspect.disagreement`): wider for its height when it is positive, taller for its width when it is negative.
    public static func aspectDisagrees(_ disagreement: Double) -> String {
        let percent = Int((abs(disagreement) * 100).rounded())
        let direction = disagreement < 0 ? "taller for its width" : "wider for its height"
        return "The picture is \(percent)% \(direction) than the piece's size. Check the size or the crop."
    }

    /// Shown for wall art with both a picture and a model.
    public static let imageIsDrawn = "The picture is drawn, so the model is kept but not shown."
    /// The listing review's line for wall art.
    public static let reviewLine = "Wall art is drawn as its picture, so no model is looked for."
    /// Ends each reason a wall art import found no photo to crop (decision 1199).
    public static let dropThePhoto = "Drop the artwork's photo on the piece sheet."
    /// Shown when the artwork's size is not known.
    public static let typeTheSize = "Type the artwork's width and height, frame included."
}
