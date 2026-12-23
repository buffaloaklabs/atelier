import AtelierCore
import Foundation

extension PlanOptions {
    /// The options of the plans the Mac's canvas and the phone draw, at a text scale of 1 (decisions 260 and 1467).
    public static let canvas = PlanOptions(
        showCoordinateTicks: false, pixelsPerMeter: 65, margin: 1.7, showTitle: false, showLegend: false,
        look: .blueprint)
}

/// What a plan draws of the catalog's pieces, for the Mac's canvas and the phone alike.
public enum PlanPieces {
    /// Each piece's outline with the size it is fitted to, by ID (decision 426).
    public static func outlines(of pieces: [Piece]) -> [String: PieceOutline] {
        var outlines: [String: PieceOutline] = [:]
        for piece in pieces {
            if let outline = PieceOutline(piece: piece) { outlines[piece.id] = outline }
        }
        return outlines
    }

    /// Each rug item's image in `layout`, by item ID: the image of the piece it names, when that piece has one and no
    /// model, since a model is drawn in its place (decision 828).
    public static func rugImages(in layout: Layout, pieces: [Piece]) -> [String: SurfaceImage] {
        let byID = Dictionary(pieces.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var images: [String: SurfaceImage] = [:]
        for item in layout.items where item.kind == .rug {
            guard let pieceID = item.pieceID, let piece = byID[pieceID], piece.modelFile == nil,
                let image = piece.surfaceImage
            else { continue }
            images[item.id] = image
        }
        return images
    }
}
