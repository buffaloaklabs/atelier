import Foundation

/// An image over a whole surface (decision 820): a wall or the floor, through its finish (decision 1183), or a rug's
/// top or wall art's face, through its piece (decisions 821 and 1193). Without a `tile` it is stretched over the
/// surface; with one it is repeated at the tile's real size (decision 1183), which a piece's image never is. The image
/// itself is a file in the house's `images/` folder, named by the SHA-256 digest of its bytes, so the same image pasted
/// twice is stored once. No rule, solver or plan reads one; the USDZ export and the studio's canvas do. A prompt hears
/// of a wall's or the floor's only as `AppearanceNotes`, when asked (decision 1266), and never of a piece's.
public struct SurfaceImage: Codable, Sendable, Hashable {
    /// The stored file's format: PNG or JPEG, nothing else (decision 823).
    public enum FileExtension: String, Codable, Sendable, CaseIterable {
        case png
        case jpg
    }

    /// The SHA-256 digest of the stored file's bytes, 64 lowercase hexadecimal characters: the file's name without
    /// its extension.
    public var digest: String
    public var fileExtension: FileExtension
    /// The image turned clockwise in 90° steps, 0 to 3, before it is stretched over the surface. A tiled floor image
    /// keeps 0, since its tile's `directionDegrees` turns it (decision 1183).
    public var quarterTurns: Int
    /// How the image repeats, when it is tiled at a real size rather than stretched (decision 1183); written only when
    /// present, so an untiled image encodes as before.
    public var tile: SurfaceTile?

    public init(digest: String, fileExtension: FileExtension, quarterTurns: Int = 0, tile: SurfaceTile? = nil) {
        self.digest = digest
        self.fileExtension = fileExtension
        self.quarterTurns = quarterTurns
        self.tile = tile
    }

    private enum CodingKeys: String, CodingKey {
        case digest, fileExtension, quarterTurns, tile
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        digest = try container.decode(String.self, forKey: .digest)
        fileExtension = try container.decode(FileExtension.self, forKey: .fileExtension)
        quarterTurns = try container.decode(Int.self, forKey: .quarterTurns)
        tile = try container.decodeIfPresent(SurfaceTile.self, forKey: .tile)
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(digest, forKey: .digest)
        try container.encode(fileExtension, forKey: .fileExtension)
        try container.encode(quarterTurns, forKey: .quarterTurns)
        try container.encodeIfPresent(tile, forKey: .tile)
    }

    /// The stored file's name in `images/`: `<digest>.<ext>`.
    public var fileName: String { "\(digest).\(fileExtension.rawValue)" }

    /// The same image turned a quarter turn further clockwise, back to none after three.
    public func turned() -> SurfaceImage {
        var copy = self
        copy.quarterTurns = ((quarterTurns % 4) + 5) % 4
        return copy
    }

    /// The digest's pattern: 64 lowercase hexadecimal characters.
    public static let digestPattern = "^[0-9a-f]{64}$"

    /// Problems with the image, each with its JSON Pointer path under `path`.
    func check(at path: String, into issues: inout IssueList) {
        Self.checkDigest(digest, at: "\(path)/digest", into: &issues)
        if !(0...3).contains(quarterTurns) {
            issues.add("\(path)/quarterTurns", "is \(quarterTurns), not from 0 to 3")
        }
        tile?.check(at: "\(path)/tile", into: &issues)
    }

    /// A problem at `path` when `digest` is not 64 lowercase hexadecimal characters.
    static func checkDigest(_ digest: String, at path: String, into issues: inout IssueList) {
        let hex = digest.utf8.allSatisfy {
            (UInt8(ascii: "0")...UInt8(ascii: "9")).contains($0)
                || (UInt8(ascii: "a")...UInt8(ascii: "f")).contains($0)
        }
        if digest.utf8.count != 64 || !hex {
            issues.add(path, "is not 64 lowercase hexadecimal characters")
        }
    }
}
