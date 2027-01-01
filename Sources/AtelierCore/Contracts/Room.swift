import Foundation

/// A room as captured or hand-authored: the geometric truth that nothing in a design may move.
public struct Room: Codable, Sendable, Equatable {
    /// Version 2 adds `ceilingPeakHeight` (decision 364), version 3 `surfaces` (decision 761), version 4 a wall's image
    /// in them (decision 820), version 5 a door's `leaves` (decision 860) and version 6 window coverings, a door's
    /// `glazed` and an opening's `sourceUID` (decision 881), version 7 a drapery over a covering (decision 902),
    /// version 8 the room's `sourceUID` (decision 1040), version 9 a floor image or a tiled image (decisions 1183
    /// and 1184), version 10 its `closets` (decision 1310), `cabinetrySchemaVersion` cabinetry and a fixed
    /// feature's elevation, finishes and `sourceUID` (decision 1361) and `closetFeaturesSchemaVersion` what is built
    /// into a closet (decision 1810) and `coveringMakeSchemaVersion` a covering's texture and construction (decision
    /// 2130) and `zebraSchemaVersion` a covering of a later type (decisions 2135 and 2138); a build refuses a room newer than it reads. A room is written at the lowest
    /// version that holds it (`schemaVersion(forPeak:surfaces:openings:coverings:sourceUID:closets:fixedFeatures:about:)`), so
    /// a flat room without finishes, coverings, closets, cabinetry or pairs of doors stays version 1.
    public static let currentSchemaVersion = aboutSchemaVersion

    /// The version of a room with a fixed feature that `needsCabinetryVersion` (decision 1361).
    public static let cabinetrySchemaVersion = 11
    /// The version of a room with something built into one of its closets (decision 1810).
    public static let closetFeaturesSchemaVersion = 12
    /// The version of a room with a covering that has a texture or a construction (decision 2130).
    public static let coveringMakeSchemaVersion = 13
    /// The version of a room with a zebra shade or another later covering type (decisions 2135 and 2138).
    public static let zebraSchemaVersion = 14
    /// The version that holds what the owner wrote about the room (decision 2152).
    public static let aboutSchemaVersion = 15

    /// The lowest version that holds a room with this peak, these finishes, these openings, these coverings, this
    /// source ID, these closets, these fixed features and this text about it: `aboutSchemaVersion` with a text, `zebraSchemaVersion` with a covering of a later type, `coveringMakeSchemaVersion` with a covering
    /// that has a texture or a construction, `closetFeaturesSchemaVersion` with a closet that has built-ins,
    /// `cabinetrySchemaVersion` with a feature that `needsCabinetryVersion`, 10 with at least one closet, 9 with a floor
    /// image or a tiled image among the finishes, 8 with a `sourceUID`, 7 with a drapery over a covering, 6 with
    /// coverings or an opening that says `glazed` or a `sourceUID`, 5 with a door that says its `leaves` (a pair of
    /// doors), 4 with an image among the finishes, 3 with finishes, else 2 with a peak, else 1.
    public static func schemaVersion(
        forPeak peak: Double?, surfaces: RoomSurfaces?, openings: [Opening], coverings: [OpeningCovering]? = nil,
        sourceUID: String? = nil, closets: [Closet]? = nil, fixedFeatures: [FixedFeature] = [], about: String? = nil
    ) -> Int {
        if about != nil { return aboutSchemaVersion }
        if OpeningCovering.anyLaterType(coverings) { return zebraSchemaVersion }
        if OpeningCovering.anyMade(coverings) { return coveringMakeSchemaVersion }
        if closets?.contains(where: { $0.fixedFeatures?.isEmpty == false }) == true {
            return closetFeaturesSchemaVersion
        }
        if fixedFeatures.contains(where: \.needsCabinetryVersion) { return cabinetrySchemaVersion }
        if closets?.isEmpty == false { return 10 }
        if surfaces?.hasFloorImageOrTile == true { return 9 }
        if sourceUID != nil { return 8 }
        if OpeningCovering.anyLayered(coverings) { return 7 }
        if coverings != nil || openings.contains(where: { $0.glazed != nil || $0.sourceUID != nil }) { return 6 }
        if openings.contains(where: { $0.swing?.leaves != nil }) { return 5 }
        return surfaces?.hasImage == true ? 4 : surfaces != nil ? 3 : peak != nil ? 2 : 1
    }

    public var schemaVersion: Int
    public var id: String
    public var name: String
    public var roomType: RoomType
    /// A simple polygon, stored counterclockwise as seen from above once validated.
    public var outline: [Vec2]
    /// The height at the walls: what every rule, the plan and the USDZ export read as the room's ceiling.
    public var ceilingHeight: Double
    /// The room's highest point, under a vault or a sloped ceiling, when it rises above `ceilingHeight`; `nil` for a
    /// flat ceiling. At least `ceilingHeight`. Validation lets an opening's top reach it; nothing else reads it
    /// (decision 364).
    public var ceilingPeakHeight: Double?
    /// One wall per outline edge, in outline order.
    public var walls: [Wall]
    public var openings: [Opening]
    public var fixedFeatures: [FixedFeature]
    public var provenance: CaptureProvenance
    /// The door or passage people mostly come in by. When absent, the first door is the main entry, or the first
    /// passage when there is no door.
    public var mainEntryID: String?
    /// What the floor and walls are finished in, as they are (decision 761); `nil` when nobody has said. Changed only
    /// by an answer (`RoomAnswer.surfaces`). No rule or plan reads it; the USDZ export and the studio do, and a prompt
    /// only as `AppearanceNotes`, when asked (decision 1266).
    public var surfaces: RoomSurfaces?
    /// What covers each window and glazed door, as it is (decision 881), in opening order; `nil` when nobody has said.
    /// Changed only by an answer (`RoomAnswer.coverings`). No rule or plan reads it. The designer's prompt does when
    /// asked to propose coverings (decision 892), and the designer's and critic's as `AppearanceNotes`, when asked
    /// (decision 1266).
    public var coverings: [OpeningCovering]?
    /// The source's own ID for this room: for a MagicPlan room, its `floorRoom`'s `uid` (decision 1040), which an
    /// update from a newer plan matches it by. `nil` for a capture, a hand-authored room and a room imported before
    /// it existed. Nothing that measures reads it.
    public var sourceUID: String?
    /// The closets behind the room's walls, each reached through openings of the room (decision 1310); `nil` when the
    /// room has none, and then not written, so a room without closets reads and writes as before.
    public var closets: [Closet]?
    /// What the owner wrote about the room, at most `RoomAbout.maximumLength` characters (decision 2152). Changed only
    /// by an answer (`RoomAnswer.about`). Every prompt about the room quotes it; nothing that measures reads it.
    public var about: String?

    public init(
        schemaVersion: Int? = nil,
        id: String,
        name: String,
        roomType: RoomType,
        outline: [Vec2],
        ceilingHeight: Double,
        walls: [Wall],
        openings: [Opening],
        fixedFeatures: [FixedFeature],
        provenance: CaptureProvenance,
        mainEntryID: String? = nil,
        ceilingPeakHeight: Double? = nil,
        surfaces: RoomSurfaces? = nil,
        coverings: [OpeningCovering]? = nil,
        sourceUID: String? = nil,
        closets: [Closet]? = nil,
        about: String? = nil
    ) {
        self.schemaVersion =
            schemaVersion
            ?? Room.schemaVersion(
                forPeak: ceilingPeakHeight, surfaces: surfaces, openings: openings, coverings: coverings,
                sourceUID: sourceUID, closets: closets, fixedFeatures: fixedFeatures, about: about)
        self.id = id
        self.name = name
        self.roomType = roomType
        self.outline = outline
        self.ceilingHeight = ceilingHeight
        self.walls = walls
        self.openings = openings
        self.fixedFeatures = fixedFeatures
        self.provenance = provenance
        self.mainEntryID = mainEntryID
        self.ceilingPeakHeight = ceilingPeakHeight
        self.surfaces = surfaces
        self.coverings = coverings
        self.sourceUID = sourceUID
        self.closets = closets
        self.about = about
    }

    /// The lowest version that holds this room as it stands.
    public var lowestSchemaVersion: Int {
        Room.schemaVersion(
            forPeak: ceilingPeakHeight, surfaces: surfaces, openings: openings, coverings: coverings,
            sourceUID: sourceUID, closets: closets, fixedFeatures: fixedFeatures, about: about)
    }

    /// The highest an opening's top may reach: the peak when there is one, else the ceiling.
    public var openingLimit: Double {
        ceilingPeakHeight ?? ceilingHeight
    }

    public var outlinePolygon: Polygon {
        Polygon(vertices: outline)
    }

    public func wall(_ id: String) -> Wall? {
        walls.first { $0.id == id }
    }

    public func opening(_ id: String) -> Opening? {
        openings.first { $0.id == id }
    }

    public func fixedFeature(_ id: String) -> FixedFeature? {
        fixedFeatures.first { $0.id == id }
    }
}

/// What a room is used for. A person chooses it; capture cannot tell, and writes `unspecified`.
public enum RoomType: String, Codable, Sendable, CaseIterable {
    case livingRoom
    case bedroom
    case homeOffice
    case diningRoom
    /// A room that is none of the above, as a person chose.
    case other
    /// Nobody has chosen yet, as in a room fresh from capture. Everything that reads a room's type treats it exactly
    /// as `other`; `Room.annotationGaps` lists it until a person chooses.
    case unspecified
}

/// One straight wall of the room, running from `start` to `end` along an outline edge.
public struct Wall: Codable, Sendable, Equatable {
    public var id: String
    public var start: Vec2
    public var end: Vec2
    public var height: Double
    /// Whether the capture observed this wall, the extractor inferred it, or a person entered or confirmed it; `nil`
    /// when unknown. Nothing that measures reads it.
    public var origin: ElementOrigin?

    public init(id: String, start: Vec2, end: Vec2, height: Double, origin: ElementOrigin? = nil) {
        self.id = id
        self.start = start
        self.end = end
        self.height = height
        self.origin = origin
    }

    public var segment: Segment {
        Segment(a: start, b: end)
    }

    public var length: Double {
        start.distance(to: end)
    }

    /// The unit normal pointing into the room, for a wall of an outline that runs counterclockwise as seen from above.
    public var inwardNormal: Vec2 {
        let direction = segment.direction
        return Vec2(x: direction.z, z: -direction.x)
    }
}

/// Where a room came from. Nothing downstream of capture branches on `source`.
public struct CaptureProvenance: Codable, Sendable, Equatable {
    public enum Source: String, Codable, Sendable, CaseIterable {
        case handAuthored
        case visionPro
        case roomPlan
        /// Imported from MagicPlan's `plan.xml`: outlines, openings and ceilings as MagicPlan holds them (decision 350).
        case magicPlan
    }

    public var source: Source
    public var capturedAt: Date
    public var notes: String?
    /// For a captured room, the sixteen values of the 4 × 4 matrix, column-major, that maps room coordinates to the
    /// capture's world frame; for a MagicPlan room, the translation to its floor's frame in `plan.xml`. `nil` for a
    /// hand-authored room.
    public var worldFromRoom: [Double]?

    public init(source: Source, capturedAt: Date, notes: String? = nil, worldFromRoom: [Double]? = nil) {
        self.source = source
        self.capturedAt = capturedAt
        self.notes = notes
        self.worldFromRoom = worldFromRoom
    }
}
