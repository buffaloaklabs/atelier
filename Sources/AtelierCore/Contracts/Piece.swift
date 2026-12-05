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
    /// `modelFileName(for: id)` when a model is attached, else absent.
    public var modelFile: String?
    public var notes: String?
    public var status: Status

    public init(
        id: String,
        name: String,
        maker: String? = nil,
        productURL: String? = nil,
        kind: FurnitureKind,
        size: ItemSize,
        modelFile: String? = nil,
        notes: String? = nil,
        status: Status
    ) {
        self.id = id
        self.name = name
        self.maker = maker
        self.productURL = productURL
        self.kind = kind
        self.size = size
        self.modelFile = modelFile
        self.notes = notes
        self.status = status
    }
}

/// `<house>/pieces/catalog.json`: the house's catalog of pieces, in the order they were added (decision 305).
public struct PieceList: Codable, Sendable, Equatable {
    public static let currentSchemaVersion = 1

    public var schemaVersion: Int
    public var pieces: [Piece]

    public init(schemaVersion: Int = PieceList.currentSchemaVersion, pieces: [Piece]) {
        self.schemaVersion = schemaVersion
        self.pieces = pieces
    }

    /// Issues for a newer schema version or one below 1, an ID that is not valid or is listed twice, an empty name,
    /// a size that is not finite or not above zero, a `modelFile` other than `<id>.usdz`, and a `productURL` that is
    /// not `http` or `https` with a host.
    public func validated() throws(ValidationError) -> PieceList {
        var issues = IssueList()
        issues.checkSchemaVersion(schemaVersion, current: PieceList.currentSchemaVersion)
        var seen: Set<String> = []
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
        }
        guard issues.isEmpty else { throw ValidationError(issues: issues.items) }
        return self
    }
}
