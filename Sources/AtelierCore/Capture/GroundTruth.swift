import Foundation

/// A room measured by hand with a tape measure, to score extracted rooms against.
///
/// Walls are listed in order around the room, counterclockwise as seen from above, starting at the wall that contains
/// the main door. A wall's start is its first end in that order, the corner where you begin walking along it, so an
/// opening's `offsetFromWallStart` is measured from there. Lengths are meters; the runbook's worksheet takes feet and
/// inches and `atelier capture truth` converts it.
public struct GroundTruth: Codable, Sendable, Equatable {
    public static let currentSchemaVersion = 1

    public struct WallTruth: Codable, Sendable, Equatable {
        public var label: String
        public var length: Double

        public init(label: String, length: Double) {
            self.label = label
            self.length = length
        }
    }

    public struct OpeningTruth: Codable, Sendable, Equatable {
        public var label: String
        public var kind: Opening.Kind
        /// The `label` of the wall the opening is in.
        public var wallLabel: String
        /// Meters from the wall's start to the opening's near edge.
        public var offsetFromWallStart: Double
        public var width: Double
        public var sillHeight: Double?
        public var height: Double?

        public init(
            label: String,
            kind: Opening.Kind,
            wallLabel: String,
            offsetFromWallStart: Double,
            width: Double,
            sillHeight: Double? = nil,
            height: Double? = nil
        ) {
            self.label = label
            self.kind = kind
            self.wallLabel = wallLabel
            self.offsetFromWallStart = offsetFromWallStart
            self.width = width
            self.sillHeight = sillHeight
            self.height = height
        }
    }

    public var schemaVersion: Int
    public var roomName: String
    public var ceilingHeight: Double?
    public var walls: [WallTruth]
    public var openings: [OpeningTruth]
    public var notes: String?

    public init(
        schemaVersion: Int = GroundTruth.currentSchemaVersion,
        roomName: String,
        ceilingHeight: Double?,
        walls: [WallTruth],
        openings: [OpeningTruth],
        notes: String?
    ) {
        self.schemaVersion = schemaVersion
        self.roomName = roomName
        self.ceilingHeight = ceilingHeight
        self.walls = walls
        self.openings = openings
        self.notes = notes
    }
}

extension GroundTruth.WallTruth: SchemaDescribed {
    public static let schemaName = "WallTruth"
    public static var jsonSchema: JSONSchema {
        .record(["label": .text, "length": .positiveMeters])
    }
}

extension GroundTruth.OpeningTruth: SchemaDescribed {
    public static let schemaName = "OpeningTruth"
    public static var jsonSchema: JSONSchema {
        .record(
            [
                "label": .text,
                "kind": .cases(of: Opening.Kind.self),
                "wallLabel": .text,
                "offsetFromWallStart": .nonNegativeMeters,
                "width": .positiveMeters,
                "sillHeight": .nonNegativeMeters,
                "height": .positiveMeters,
            ],
            optional: ["sillHeight", "height"])
    }
}

extension GroundTruth: SchemaDescribed {
    public static let schemaName = "GroundTruth"
    public static var jsonSchema: JSONSchema {
        .record(
            [
                "schemaVersion": .schemaVersion,
                "roomName": .text,
                "ceilingHeight": .positiveMeters,
                "walls": .array(items: WallTruth.reference, minItems: 3),
                "openings": .array(items: OpeningTruth.reference, minItems: nil),
                "notes": .text,
            ],
            optional: ["ceilingHeight", "notes"],
            description:
                "A room measured with a tape measure: walls counterclockwise from above, starting at the main door's "
                + "wall.")
    }
}
