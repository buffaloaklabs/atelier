import Foundation

/// How a surface image repeats (decision 1183): the real size of one repeat, how its rows or columns match, and where
/// the repeat came from, so it can be marked again. A tiled image is drawn as many copies of a stored straight unit,
/// each `width` × `height` meters, in place of one image stretched over the whole surface. No rule, solver or plan
/// reads one; the USDZ export, the headset and the studio do, and a prompt only as `AppearanceNotes`, when asked
/// (decision 1266).
public struct SurfaceTile: Codable, Sendable, Hashable {
    /// How neighboring repeats line up, as read from the product's page or chosen by the owner.
    public enum Match: Sendable, Hashable {
        /// Each repeat beside the last, edges aligned: the stored unit is one repeat.
        case straight
        /// Every other column dropped by half a repeat: the stored unit is two repeats wide, its right half dropped.
        case halfDrop
        /// Each row shifted by `1/denominator` of a repeat, as brick and offset tile are, the denominator 2, 3 or 4: the
        /// stored unit is `denominator` repeats tall.
        case offset(denominator: Int)
    }

    /// Where a repeat's size came from. Only `counted` is shown as unconfirmed; accepting it makes it `owner`.
    public enum SizeSource: String, Codable, Sendable, CaseIterable {
        /// Read from the product's page.
        case page
        /// Counted from the swatch: a plank's face width times the planks counted across the repeat.
        case counted
        /// Typed or accepted by the owner.
        case owner
    }

    /// The original swatch the repeat was cut from, kept in the house's `images/` folder by its digest, with its size
    /// in pixels so the crop can be checked against it.
    public struct Original: Codable, Sendable, Hashable {
        /// The SHA-256 digest of the stored file's bytes, 64 lowercase hexadecimal characters.
        public var digest: String
        public var fileExtension: SurfaceImage.FileExtension
        public var pixelWidth: Int
        public var pixelHeight: Int

        public init(digest: String, fileExtension: SurfaceImage.FileExtension, pixelWidth: Int, pixelHeight: Int) {
            self.digest = digest
            self.fileExtension = fileExtension
            self.pixelWidth = pixelWidth
            self.pixelHeight = pixelHeight
        }

        /// The stored file's name in `images/`: `<digest>.<ext>`.
        public var fileName: String { "\(digest).\(fileExtension.rawValue)" }
    }

    /// A rectangle in an image's pixels, from its top-left corner, +y down.
    public struct PixelRect: Codable, Sendable, Hashable {
        public var x: Int
        public var y: Int
        public var width: Int
        public var height: Int

        public init(x: Int, y: Int, width: Int, height: Int) {
            self.x = x
            self.y = y
            self.width = width
            self.height = height
        }
    }

    /// A plank floor's reading of the swatch: the face width the page gives, the planks counted across the repeat, and
    /// the seams found between them.
    public struct Plank: Codable, Sendable, Hashable {
        /// One plank's face width as read from the page, in meters.
        public var faceWidth: Double
        /// The planks counted across the repeat.
        public var count: Int
        /// The seams found, in the original's pixels across the grain.
        public var seams: [Double]
        /// Whether the original's grain runs vertically, so the crop was turned a quarter before the unit was built.
        public var grainVertical: Bool
        /// How far a seam moves across the grain per pixel along it, in the original turned so its grain runs along x
        /// (decision 1188): the unit is built after each column is sheared back by its rounded offset from the middle
        /// column, and `crop` lies in that sheared frame, so rebuilding the unit needs it. Absent, and not encoded,
        /// for a swatch read straight; at most `maximumSlope` either way.
        public var slope: Double?

        /// The steepest slope stored: tan 7°, the plank finder's axis tolerance of 5° and its 2° refinement.
        public static let maximumSlope = tan(7 * Double.pi / 180)

        public init(faceWidth: Double, count: Int, seams: [Double], grainVertical: Bool, slope: Double? = nil) {
            self.faceWidth = faceWidth
            self.count = count
            self.seams = seams
            self.grainVertical = grainVertical
            self.slope = slope
        }
    }

    /// The stored straight unit's real width in meters: what is drawn.
    public var width: Double
    /// The stored straight unit's real height in meters: what is drawn.
    public var height: Double
    public var match: Match
    /// The repeat's width as read or entered, before the unit was built.
    public var repeatWidth: Double
    /// The repeat's height as read or entered, before the unit was built.
    public var repeatHeight: Double
    public var widthSource: SizeSource
    public var heightSource: SizeSource
    public var original: Original
    /// The rectangle in the original's pixels that one repeat came from.
    public var crop: PixelRect
    /// The product page's address, when there is one.
    public var page: String?
    /// A plank floor's reading, when the repeat was counted from planks.
    public var plank: Plank?
    /// On a floor, the direction the planks or the pattern run, counterclockwise from +x as seen from above, in
    /// [0, 180); `nil` means the direction of the room's longest wall (`floorDirection(of:)`). The unit's width axis
    /// lies along it, so 0 lays a plank's grain along room +x and 90 along z. Never set on a wall's tile.
    public var directionDegrees: Double?

    /// The smallest and largest real size of a unit or a repeat, in meters.
    public static let minimumSize = 0.01
    public static let maximumSize = 10.0
    /// The longest `page`, in characters.
    public static let maximumPageLength = 2_048
    /// The relative tolerance between a unit's size and the size its match makes of the repeat.
    static let unitTolerance = 1e-6

    public init(
        width: Double, height: Double, match: Match, repeatWidth: Double, repeatHeight: Double,
        widthSource: SizeSource, heightSource: SizeSource, original: Original, crop: PixelRect, page: String? = nil,
        plank: Plank? = nil, directionDegrees: Double? = nil
    ) {
        self.width = width
        self.height = height
        self.match = match
        self.repeatWidth = repeatWidth
        self.repeatHeight = repeatHeight
        self.widthSource = widthSource
        self.heightSource = heightSource
        self.original = original
        self.crop = crop
        self.page = page
        self.plank = plank
        self.directionDegrees = directionDegrees
    }

    /// Whether either size was counted and not yet accepted by the owner.
    public var isUnconfirmed: Bool { widthSource == .counted || heightSource == .counted }

    /// The angle θ in [0, 180) such that `Vec2(x: 1, z: 0).rotated(byDegrees: θ)` is parallel to `direction`.
    /// Since +z points down the page, a direction toward +z is 90.
    public static func degrees(alongLineOf direction: Vec2) -> Double {
        let degrees = atan2(-direction.z, direction.x) * 180 / .pi
        let wrapped = (degrees.truncatingRemainder(dividingBy: 180) + 180).truncatingRemainder(dividingBy: 180)
        return wrapped >= 180 ? 0 : wrapped
    }

    /// The direction of the room's longest wall, the first in wall order when walls tie within 1e-9 m; 0 for a room
    /// with no walls.
    public static func floorDirection(of room: Room) -> Double {
        var longest: Wall?
        for wall in room.walls where longest.map({ wall.length > $0.length + 1e-9 }) ?? true {
            longest = wall
        }
        guard let longest else { return 0 }
        return degrees(alongLineOf: longest.end - longest.start)
    }

    /// Problems with the tile, each with its JSON Pointer path under `path`.
    func check(at path: String, into issues: inout IssueList) {
        var sizesValid = true
        for (name, value) in [
            ("width", width), ("height", height), ("repeatWidth", repeatWidth), ("repeatHeight", repeatHeight),
        ] where !Self.isValidSize(value) {
            issues.add("\(path)/\(name)", "is \(value), not from \(Self.minimumSize) to \(Self.maximumSize) m")
            sizesValid = false
        }
        var matchValid = true
        if case .offset(let denominator) = match, !(2...4).contains(denominator) {
            issues.add("\(path)/match/denominator", "is \(denominator), not from 2 to 4")
            matchValid = false
        }
        if sizesValid && matchValid {
            let (columns, rows) =
                switch match {
                case .straight: (1.0, 1.0)
                case .halfDrop: (2.0, 1.0)
                case .offset(let denominator): (1.0, Double(denominator))
                }
            if !Self.isClose(width, columns * repeatWidth) {
                issues.add(
                    "\(path)/width",
                    "is \(width), but the match makes the unit \(columns * repeatWidth) m wide from the repeat")
            }
            if !Self.isClose(height, rows * repeatHeight) {
                issues.add(
                    "\(path)/height",
                    "is \(height), but the match makes the unit \(rows * repeatHeight) m tall from the repeat")
            }
        }
        SurfaceImage.checkDigest(original.digest, at: "\(path)/original/digest", into: &issues)
        if original.pixelWidth < 1 {
            issues.add("\(path)/original/pixelWidth", "is \(original.pixelWidth); it must be at least 1")
        }
        if original.pixelHeight < 1 {
            issues.add("\(path)/original/pixelHeight", "is \(original.pixelHeight); it must be at least 1")
        }
        Self.checkSpan(
            start: crop.x, length: crop.width, limit: original.pixelWidth, startName: "x", lengthName: "width",
            at: "\(path)/crop", into: &issues)
        Self.checkSpan(
            start: crop.y, length: crop.height, limit: original.pixelHeight, startName: "y", lengthName: "height",
            at: "\(path)/crop", into: &issues)
        if let page {
            if page.count > Self.maximumPageLength {
                issues.add("\(path)/page", "is \(page.count) characters, more than \(Self.maximumPageLength)")
            } else if !Piece.isWebAddress(page) {
                issues.add("\(path)/page", "is not an http or https address")
            }
        }
        if let plank {
            if !Self.isValidSize(plank.faceWidth) {
                issues.add(
                    "\(path)/plank/faceWidth",
                    "is \(plank.faceWidth), not from \(Self.minimumSize) to \(Self.maximumSize) m")
            }
            if plank.count < 1 { issues.add("\(path)/plank/count", "is \(plank.count); it must be at least 1") }
            for (index, seam) in plank.seams.enumerated() where !seam.isFinite {
                issues.add("\(path)/plank/seams/\(index)", "is not finite")
            }
            if let slope = plank.slope, !(slope.isFinite && abs(slope) <= Plank.maximumSlope) {
                issues.add(
                    "\(path)/plank/slope", "is \(slope), not a finite slope within ±\(Plank.maximumSlope) (tan 7°)")
            }
        }
        if let directionDegrees, !(directionDegrees.isFinite && (0..<180).contains(directionDegrees)) {
            issues.add("\(path)/directionDegrees", "is \(directionDegrees), not in [0, 180)")
        }
    }

    private static func isValidSize(_ value: Double) -> Bool {
        value.isFinite && (minimumSize...maximumSize).contains(value)
    }

    private static func isClose(_ value: Double, _ expected: Double) -> Bool {
        abs(value - expected) <= unitTolerance * max(abs(value), abs(expected))
    }

    private static func checkSpan(
        start: Int, length: Int, limit: Int, startName: String, lengthName: String, at path: String,
        into issues: inout IssueList
    ) {
        if start < 0 { issues.add("\(path)/\(startName)", "is \(start); it must be at least 0") }
        if length <= 0 {
            issues.add("\(path)/\(lengthName)", "is \(length); it must be at least 1")
        } else if start >= 0 && (limit < 1 || length > limit - start) {
            // Compared as a remainder, never as `start + length`, which a decoded `Int.max` would overflow.
            issues.add(
                "\(path)/\(lengthName)",
                "is \(length), past the original's \(limit) pixels from \(startName) \(start)")
        }
    }
}

extension SurfaceTile.Match: Codable {
    private enum CodingKeys: String, CodingKey {
        case type, denominator
    }

    enum Tag: String, Codable, CaseIterable {
        case straight, halfDrop, offset
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        switch try container.decode(Tag.self, forKey: .type) {
        case .straight: self = .straight
        case .halfDrop: self = .halfDrop
        case .offset: self = .offset(denominator: try container.decode(Int.self, forKey: .denominator))
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .straight: try container.encode(Tag.straight, forKey: .type)
        case .halfDrop: try container.encode(Tag.halfDrop, forKey: .type)
        case .offset(let denominator):
            try container.encode(Tag.offset, forKey: .type)
            try container.encode(denominator, forKey: .denominator)
        }
    }
}
