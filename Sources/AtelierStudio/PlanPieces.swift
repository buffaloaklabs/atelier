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

    /// What the plan knows of the catalog's pieces beyond the layout: their outlines and their names, by piece ID.
    public struct Drawing: Sendable, Equatable {
        public var outlines: [String: PieceOutline]
        public var names: [String: String]

        public init(outlines: [String: PieceOutline] = [:], names: [String: String] = [:]) {
            self.outlines = outlines
            self.names = names
        }

        public init(of pieces: [Piece]) {
            self.init(outlines: PlanPieces.outlines(of: pieces), names: PlanPieces.names(of: pieces))
        }

        /// `options` drawing the pieces so.
        public func applied(to options: PlanOptions) -> PlanOptions {
            var options = options
            options.pieceOutlines = outlines
            options.pieceNames = names
            return options
        }
    }

    /// Each piece's name as a plan's label, by ID (decision 1886).
    public static func names(of pieces: [Piece]) -> [String: String] {
        Dictionary(
            pieces.map { ($0.id, label(name: $0.name, maker: $0.maker)) }, uniquingKeysWith: { first, _ in first })
    }

    /// The most characters of a name a plan shows. Source: interpretation (decision 1886).
    static let longestName = 28

    /// A piece's name short enough for a plan. A store's product name says more after a comma, a spaced dash, a bar or
    /// a parenthesis, which is left out; one still too long loses its maker's name in front, and then its last words,
    /// "…" in their place.
    static func label(name: String, maker: String?) -> String {
        var label = name.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        let cuts = [", ", " - ", " – ", " — ", " | ", " ("].compactMap { label.range(of: $0)?.lowerBound }
        if let cut = cuts.min(), cut > label.startIndex { label = String(label[..<cut]) }
        guard label.count > longestName else { return label }
        if let maker, !maker.isEmpty,
            let range = label.range(of: maker + " ", options: [.caseInsensitive, .anchored])
        {
            label = String(label[range.upperBound...])
        }
        guard label.count > longestName else { return label }
        let start = label.prefix(longestName - 1)
        let words = start.lastIndex(of: " ").map { start[..<$0] } ?? start
        return words + "…"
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
