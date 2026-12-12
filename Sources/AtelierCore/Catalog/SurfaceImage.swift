import Foundation

/// An image stretched over a whole surface (decision 820): a wall, through its finish, or a rug's top, through its
/// piece (decision 821). The image itself is a file in the house's `images/` folder, named by the SHA-256 digest of
/// its bytes, so the same image pasted twice is stored once. No rule, solver, plan or prompt reads one; the USDZ
/// export and the studio's canvas do.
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
    /// The image turned clockwise in 90° steps, 0 to 3, before it is stretched over the surface.
    public var quarterTurns: Int

    public init(digest: String, fileExtension: FileExtension, quarterTurns: Int = 0) {
        self.digest = digest
        self.fileExtension = fileExtension
        self.quarterTurns = quarterTurns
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
        let hex = digest.utf8.allSatisfy {
            (UInt8(ascii: "0")...UInt8(ascii: "9")).contains($0)
                || (UInt8(ascii: "a")...UInt8(ascii: "f")).contains($0)
        }
        if digest.utf8.count != 64 || !hex {
            issues.add("\(path)/digest", "is not 64 lowercase hexadecimal characters")
        }
        if !(0...3).contains(quarterTurns) {
            issues.add("\(path)/quarterTurns", "is \(quarterTurns), not from 0 to 3")
        }
    }
}
