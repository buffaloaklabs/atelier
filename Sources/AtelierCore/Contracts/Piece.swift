import Foundation

/// A real product the owner may put in the house: its dimensions and, optionally, a USDZ model (decision 305).
///
/// A piece carries no `schemaVersion` of its own: the file that holds the catalog, `PieceList`, carries one for all of
/// them, as `house.json` and `project.json` do.
public struct Piece: Codable, Sendable, Equatable, Identifiable {
    /// Where the owner stands with the piece.
    public enum Status: String, Codable, Sendable, CaseIterable {
        case considering
        case chosen
        case owned
    }

    /// 1 to 80 characters of `[a-z0-9-]`, the rule of a room slug; never changes once made.
    public static let idPattern = "^[a-z0-9-]{1,80}$"

    /// Whether `id` matches `idPattern`.
    public static func isValidID(_ id: String) -> Bool {
        HouseManifest.isValidSlug(id)
    }

    /// `<id>.usdz`, the only name a piece's model file may have.
    public static func modelFileName(for id: String) -> String {
        "\(id).usdz"
    }

    /// `<id>.full.usdz`, the only name a piece's full-detail model may have (decision 421). The dot cannot appear in an
    /// ID, so no piece's full model can share a name with another piece's working model, as `<id>-full.usdz` could
    /// with a piece whose ID ends `-full`.
    public static func fullModelFileName(for id: String) -> String {
        "\(id).full.usdz"
    }

    /// The most vertices a `planOutline` may have (decision 422).
    public static let maximumOutlineVertices = 48
    /// How far, in meters, a `planOutline` vertex may lie outside the piece's footprint box (decision 421).
    public static let outlineTolerance = 0.005

    /// Whether `url` is an `http` or `https` URL with a host.
    public static func isWebAddress(_ url: String) -> Bool {
        guard let components = URLComponents(string: url),
            let scheme = components.scheme?.lowercased(), scheme == "http" || scheme == "https",
            let host = components.host, !host.isEmpty
        else { return false }
        return true
    }

    public var id: String
    public var name: String
    public var maker: String?
    /// An `http` or `https` URL with a host, kept as written.
    public var productURL: String?
    public var kind: FurnitureKind
    /// Meters: width along local x, depth along local z, height along y, as `PlacedItem.size`.
    public var size: ItemSize
    /// `modelFileName(for: id)` when a model is attached, else absent: the working model, which the export, the send
    /// and the model check read.
    public var modelFile: String?
    /// `fullModelFileName(for: id)` when a full-detail model is kept beside the working one, for Quick Look and
    /// AirDrop; absent otherwise, and always absent without `modelFile` (decision 421).
    public var fullModelFile: String?
    /// The piece's silhouette seen from above, in its own frame: meters, centered on the footprint box, front toward
    /// +z, counterclockwise as seen from above, 3 to `maximumOutlineVertices` vertices, a simple polygon inside the box
    /// `size.width` by `size.depth`. Drawn in the blueprint look in place of the item's rectangle; rules still read the
    /// box (decisions 421, 422 and 426).
    public var planOutline: [Vec2]?
    public var notes: String?
    public var status: Status
    /// The local catalog entry the piece's model came from, when it was added from a product page (decision 431).
    public var catalogEntryID: String?
    /// The price the owner confirmed, when known (decision 431).
    public var price: Money?
    /// The variant the owner chose on the product page, when the piece was added from one (decision 541).
    public var selection: ProductSelection?
    /// The finishes applied to the piece's model on the Mac, each with where its color came from (decision 541).
    public var finishes: [AppliedFinish]?
    /// Whether the piece's model was mirrored from the catalog's to its chosen hand (decision 541).
    public var mirrored: Bool?
    /// The paid retexture the owner kept in place of the Mac's finish, when they did (decision 568).
    public var retexture: RetextureRecord?
    /// The MagicPlan furniture the piece was imported from, when it was (decisions 572 and 575); nothing that measures
    /// reads it.
    public var magicPlan: MagicPlanOrigin?
    /// `true` while the height is one nobody measured: MagicPlan's, or the middle of the kind's typical range; absent
    /// once the owner types or confirms it (decision 576).
    public var heightUnconfirmed: Bool?
    /// An image stretched over a rug's whole top (decision 821) or over a wall art piece's front (decision 1193), for
    /// those two kinds only (`imageKinds`): every layout and room where the piece stands shows it. A rug with a model
    /// shows the model instead; wall art shows its image over its model (`drawnImage`, `drawsModel`). No rule, plan or
    /// prompt reads it.
    public var surfaceImage: SurfaceImage?
    /// The catalog source and terms of the suggestion the piece was imported from, when it was (decision 953); nothing
    /// that measures reads it.
    public var suggestedFrom: SuggestionOrigin?
    /// The piece's style reading: the owner's choice, the style judge's reading of its photo or model, or both, the
    /// choice winning (decision 1060); nothing that measures reads it.
    public var style: PieceStyle?

    public init(
        id: String,
        name: String,
        maker: String? = nil,
        productURL: String? = nil,
        kind: FurnitureKind,
        size: ItemSize,
        modelFile: String? = nil,
        fullModelFile: String? = nil,
        planOutline: [Vec2]? = nil,
        notes: String? = nil,
        status: Status,
        catalogEntryID: String? = nil,
        price: Money? = nil,
        selection: ProductSelection? = nil,
        finishes: [AppliedFinish]? = nil,
        mirrored: Bool? = nil,
        retexture: RetextureRecord? = nil,
        magicPlan: MagicPlanOrigin? = nil,
        heightUnconfirmed: Bool? = nil,
        surfaceImage: SurfaceImage? = nil,
        suggestedFrom: SuggestionOrigin? = nil,
        style: PieceStyle? = nil
    ) {
        self.id = id
        self.name = name
        self.maker = maker
        self.productURL = productURL
        self.kind = kind
        self.size = size
        self.modelFile = modelFile
        self.fullModelFile = fullModelFile
        self.planOutline = planOutline
        self.notes = notes
        self.status = status
        self.catalogEntryID = catalogEntryID
        self.price = price
        self.selection = selection
        self.finishes = finishes
        self.mirrored = mirrored
        self.retexture = retexture
        self.magicPlan = magicPlan
        self.heightUnconfirmed = heightUnconfirmed
        self.surfaceImage = surfaceImage
        self.suggestedFrom = suggestedFrom
        self.style = style
    }
}

extension Piece {
    /// The kinds that may carry an image: rug and wall art (decisions 821 and 1193).
    public static let imageKinds: Set<FurnitureKind> = [.rug, .wallArt]

    /// The image drawn on the piece in 3D: wall art's whenever it has one, its model kept but not drawn
    /// (decision 1193); a rug's only when it has no model (decision 821); nil otherwise.
    public var drawnImage: SurfaceImage? {
        guard let surfaceImage else { return nil }
        switch kind {
        case .wallArt: return surfaceImage
        case .rug: return modelFile == nil ? surfaceImage : nil
        default: return nil
        }
    }

    /// Whether the piece's model is drawn: it has one, and it is not wall art with an image (decision 1193).
    public var drawsModel: Bool {
        modelFile != nil && !(kind == .wallArt && surfaceImage != nil)
    }
}

extension Piece {
    /// The MagicPlan furniture a piece was made from, as the plan read at import (decision 572).
    public struct MagicPlanOrigin: Codable, Sendable, Equatable {
        /// The longest `furnitureID` taken.
        public static let maximumIDLength = 200
        /// The longest `floor` or `room` taken, as the importer cuts them (decision 580); a name past it, such as a
        /// pasted paragraph, would grow the catalog toward the most it reads.
        public static let maximumNameLength = 120

        /// The furniture's stable ID in MagicPlan's plan, which a second import matches (decision 575).
        public var furnitureID: String
        /// MagicPlan's type for it, its symbol as written, such as "armchair".
        public var type: String
        /// The floor's name, as the room importer names it.
        public var floor: String
        /// The room's name, as the room importer names it; absent for furniture on the floor outside any room.
        public var room: String?

        public init(furnitureID: String, type: String, floor: String, room: String? = nil) {
            self.furnitureID = furnitureID
            self.type = type
            self.floor = floor
            self.room = room
        }
    }
}

extension Piece {
    /// What is wrong with `outline` as a plan outline of a piece of `size`: too few or too many vertices, a vertex not
    /// finite or outside the footprint box by more than `outlineTolerance`, edges that cross, or a clockwise turn.
    public static func outlineProblems(_ outline: [Vec2], size: ItemSize) -> [String] {
        guard (3...maximumOutlineVertices).contains(outline.count) else {
            return ["has \(outline.count) vertices; it must have 3 to \(maximumOutlineVertices)"]
        }
        guard outline.allSatisfy(\.isFinite) else { return ["has a vertex that is not a finite number"] }
        var problems: [String] = []
        let halfWidth = size.width / 2 + outlineTolerance
        let halfDepth = size.depth / 2 + outlineTolerance
        if outline.contains(where: { abs($0.x) > halfWidth || abs($0.z) > halfDepth }) {
            problems.append("has a vertex outside the piece's footprint, \(size.width) m by \(size.depth) m")
        }
        let polygon = Polygon(vertices: outline)
        if !polygon.isSimple {
            problems.append("is not a simple polygon: its edges cross or fold back")
        } else if !polygon.isCounterclockwiseFromAbove {
            problems.append("runs clockwise as seen from above; it must run counterclockwise")
        }
        return problems
    }
}

/// `<house>/pieces/catalog.json`: the house's catalog of pieces, in the order they were added (decision 305).
///
/// Version 2 adds a rug's `surfaceImage` (decision 821), version 3 a piece of a later kind
/// (`FurnitureKind.laterKinds`, decisions 836 and 837), version 4 a piece's `suggestedFrom` (decision 953), version 5
/// a piece's `style` (decision 1060), version 6 a suggestion origin's entry or size (decision 1142) and version 7 a wall
/// art piece's `surfaceImage` (decision 1193). A catalog is written at the lowest version that holds it
/// (`schemaVersion(for:)`), so a catalog without images, later kinds, suggestion origins or styles stays version 1, a
/// catalog whose only images are rugs' is written as before, and an older build refuses one that has them rather than
/// dropping them.
public struct PieceList: Codable, Sendable, Equatable {
    public static let currentSchemaVersion = 7

    /// The lowest version that holds `pieces`: 7 when any wall art piece has an image (decision 1193), 6 when any
    /// suggestion origin records its entry or size, 5 when any has a style reading, 4 when any records a suggestion's
    /// origin, 3 when any is of a later kind, 2 when any has an image, else 1.
    public static func schemaVersion(for pieces: [Piece]) -> Int {
        if pieces.contains(where: { $0.kind == .wallArt && $0.surfaceImage != nil }) { return 7 }
        if pieces.contains(where: { $0.suggestedFrom?.hasEntryOrSize == true }) { return 6 }
        if pieces.contains(where: { $0.style != nil }) { return 5 }
        if pieces.contains(where: { $0.suggestedFrom != nil }) { return 4 }
        return pieces.contains { $0.kind.isLaterKind } ? 3 : pieces.contains { $0.surfaceImage != nil } ? 2 : 1
    }

    public var schemaVersion: Int
    public var pieces: [Piece]

    public init(schemaVersion: Int? = nil, pieces: [Piece]) {
        self.schemaVersion = schemaVersion ?? PieceList.schemaVersion(for: pieces)
        self.pieces = pieces
    }

    /// Issues for a newer schema version or one below 1, an ID that is not valid or is listed twice, an empty name,
    /// a size that is not finite or not above zero, a `modelFile` other than `<id>.usdz`, a `productURL` that is not
    /// `http` or `https` with a host, a `catalogEntryID` that is not an entry ID, a price not above zero or not in a
    /// three-letter currency, a selection's empty option, a finish with no option value or a lightness outside
    /// 0 to 100, and a MagicPlan origin whose furniture ID is empty, longer than 200 characters or recorded by an
    /// earlier piece, whose type or floor is empty, or whose floor or room is longer than 120 characters, and an image
    /// on a piece that is not a rug or wall art, a tiled one, or an image's own problems (decisions 821 and 1193).
    public func validated() throws(ValidationError) -> PieceList {
        var issues = IssueList()
        issues.checkSchemaVersion(schemaVersion, current: PieceList.currentSchemaVersion)
        var seen: Set<String> = []
        var furniture: Set<String> = []
        for (index, piece) in pieces.enumerated() {
            let path = "/pieces/\(index)"
            if !Piece.isValidID(piece.id) {
                issues.add("\(path)/id", "is '\(piece.id)', not 1 to 80 characters of a to z, 0 to 9 and '-'")
            } else if !seen.insert(piece.id).inserted {
                issues.add("\(path)/id", "is '\(piece.id)', which is listed earlier")
            }
            if piece.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                issues.add("\(path)/name", "is empty")
            }
            issues.checkPositive(piece.size.width, at: "\(path)/size/width")
            issues.checkPositive(piece.size.depth, at: "\(path)/size/depth")
            issues.checkPositive(piece.size.height, at: "\(path)/size/height")
            if let modelFile = piece.modelFile, modelFile != Piece.modelFileName(for: piece.id) {
                issues.add(
                    "\(path)/modelFile", "is '\(modelFile)'; a piece's model must be named '\(piece.id).usdz'")
            }
            if let url = piece.productURL, !Piece.isWebAddress(url) {
                issues.add("\(path)/productURL", "is '\(url)', not an http or https address with a host")
            }
            if let fullModelFile = piece.fullModelFile {
                if fullModelFile != Piece.fullModelFileName(for: piece.id) {
                    issues.add(
                        "\(path)/fullModelFile",
                        "is '\(fullModelFile)'; a piece's full-detail model must be named '\(piece.id).full.usdz'")
                } else if piece.modelFile == nil {
                    issues.add("\(path)/fullModelFile", "is set, but the piece has no model")
                }
            }
            if let entryID = piece.catalogEntryID, !CatalogEntry.isValidID(entryID) {
                issues.add(
                    "\(path)/catalogEntryID", "is '\(entryID)', not 1 to 80 characters of a to z, 0 to 9 and '-'")
            }
            if let price = piece.price {
                if !(price.amount > 0) { issues.add("\(path)/price/amount", "is \(price.amount), not above zero") }
                if !Money.isCurrencyCode(price.currency) {
                    issues.add("\(path)/price/currency", "is '\(price.currency)', not three uppercase letters")
                }
            }
            piece.suggestedFrom?.check(at: "\(path)/suggestedFrom", into: &issues)
            piece.style?.check(at: "\(path)/style", into: &issues)
            if let origin = piece.magicPlan {
                let furnitureID = origin.furnitureID
                if furnitureID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    issues.add("\(path)/magicPlan/furnitureID", "is empty")
                } else if furnitureID.count > Piece.MagicPlanOrigin.maximumIDLength {
                    issues.add(
                        "\(path)/magicPlan/furnitureID",
                        "has \(furnitureID.count) characters; it may have at most \(Piece.MagicPlanOrigin.maximumIDLength)"
                    )
                } else if !furniture.insert(furnitureID).inserted {
                    issues.add("\(path)/magicPlan/furnitureID", "is '\(furnitureID)', which an earlier piece records")
                }
                if origin.type.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    issues.add("\(path)/magicPlan/type", "is empty")
                }
                let maximum = Piece.MagicPlanOrigin.maximumNameLength
                if origin.floor.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    issues.add("\(path)/magicPlan/floor", "is empty")
                }
                for (key, name) in [("floor", origin.floor), ("room", origin.room ?? "")] where name.count > maximum {
                    issues.add(
                        "\(path)/magicPlan/\(key)", "has \(name.count) characters; it may have at most \(maximum)")
                }
            }
            if let outline = piece.planOutline {
                for problem in Piece.outlineProblems(outline, size: piece.size) {
                    issues.add("\(path)/planOutline", problem)
                }
            }
            piece.selection?.check(at: "\(path)/selection", into: &issues)
            for (finishIndex, finish) in (piece.finishes ?? []).enumerated() {
                finish.check(at: "\(path)/finishes/\(finishIndex)", into: &issues)
            }
            if let image = piece.surfaceImage {
                if !Piece.imageKinds.contains(piece.kind) {
                    issues.add("\(path)/surfaceImage", "is set, but only a rug or wall art shows an image")
                }
                image.check(at: "\(path)/surfaceImage", into: &issues)
                if image.tile != nil {
                    issues.add("\(path)/surfaceImage/tile", "is set; a piece's image is stretched, never tiled")
                }
            }
        }
        guard issues.isEmpty else { throw ValidationError(issues: issues.items) }
        return self
    }
}
