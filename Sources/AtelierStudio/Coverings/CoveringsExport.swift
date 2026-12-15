import AtelierCore
import Foundation

/// A layout's proposed window coverings, by MagicPlan uid, for the house project's session to read (decision 898):
/// `ATELIER_DATA_DIR/exports/coverings/<room>-<variant>.json`, documented in `docs/coverings-export.md`. Drawing Room
/// writes it and never reads it back, and nothing here writes into the house project's folder.
///
/// Meters, as every contract is. Each layer's `extent` is the span it is assumed to take, from `CoveringExtent`'s
/// working figures, unclamped, so a drapery that would run off its wall shows as one; `conflicts` lists where an
/// extent would cross a neighboring opening's frame or a wall's end. No rule reads any of it.
public struct CoveringsExport: Codable, Sendable, Equatable {
    public static let currentSchemaVersion = 1
    public static let format = "drawing-room-window-coverings"

    public struct RoomReference: Codable, Sendable, Equatable {
        public var id: String
        public var name: String
    }

    /// The working figures the extents use, so a reader knows what was assumed.
    public struct Assumptions: Codable, Sendable, Equatable {
        public var outsideSideAllowance: Double
        public var outsideTopAllowance: Double
        public var draperyStackRatio: Double
        public var draperyMinimumStack: Double
        public var apronDrop: Double

        public static let standard = Assumptions(
            outsideSideAllowance: CoveringExtent.outsideSideAllowance,
            outsideTopAllowance: CoveringExtent.outsideTopAllowance,
            draperyStackRatio: CoveringExtent.draperyStackRatio,
            draperyMinimumStack: CoveringExtent.draperyMinimumStack, apronDrop: CoveringExtent.apronDrop)
    }

    public struct Extent: Codable, Sendable, Equatable {
        /// Meters along the wall from its start.
        public var from: Double
        public var to: Double
        /// Meters above the floor.
        public var bottom: Double
        public var top: Double
    }

    public enum ConflictKind: String, Codable, Sendable, Equatable {
        case neighboringOpening
        case wallStart
        case wallEnd
    }

    public struct Conflict: Codable, Sendable, Equatable {
        public var kind: ConflictKind
        /// For `neighboringOpening`, the neighbor's `openingID` and, when it has one, its MagicPlan `uid`.
        public var openingID: String?
        public var uid: String?
        /// How far the extent runs into the neighbor's span, or past the wall's end, in meters.
        public var overlap: Double
    }

    public struct Layer: Codable, Sendable, Equatable {
        public var type: CoveringType
        public var mount: CoveringMount?
        public var opacity: CoveringOpacity?
        public var material: String?
        public var description: String?
        public var length: DraperyLength?
        public var color: LabColor?
        public var product: CoveringProduct?
        /// Absent for `none`.
        public var extent: Extent?
        public var conflicts: [Conflict]
    }

    public struct Entry: Codable, Sendable, Equatable {
        /// MagicPlan's floor-level `symbolInstance` uid: the key a reader joins on.
        public var uid: String
        public var openingID: String
        /// `window`, `door` or `closetDoor`: a covering on a door is on its glass.
        public var kind: Opening.Kind
        public var wall: String
        public var wallLength: Double
        /// The opening's own measurements, meters.
        public var offset: Double
        public var width: Double
        public var sill: Double
        public var height: Double
        public var covering: Layer
        /// A drapery in front of `covering`, on the room side.
        public var over: Layer?
    }

    /// A proposal that cannot be keyed by uid.
    public struct Unplaced: Codable, Sendable, Equatable {
        public var openingID: String
        public var reason: String
    }

    public var schemaVersion: Int
    public var format: String
    public var room: RoomReference
    public var variant: String
    public var units: String
    public var assumptions: Assumptions
    public var openings: [Entry]
    public var unplaced: [Unplaced]

    /// The layout's `proposedCoverings` in `room`, keyed by each opening's `sourceUID`; one with none is listed in
    /// `unplaced`. `nil` when the layout proposes no coverings.
    public static func make(room: Room, layout: Layout, variant: String) -> CoveringsExport? {
        guard let proposals = layout.proposedCoverings, !proposals.isEmpty else { return nil }
        var entries: [Entry] = []
        var unplaced: [Unplaced] = []
        for proposal in proposals {
            guard let opening = room.opening(proposal.openingID), let wall = room.wall(opening.wallID) else {
                unplaced.append(Unplaced(openingID: proposal.openingID, reason: "The room has no such opening."))
                continue
            }
            guard let uid = opening.sourceUID else {
                unplaced.append(
                    Unplaced(
                        openingID: opening.id,
                        reason: "The opening has no MagicPlan uid: match the room to its plan first."))
                continue
            }
            entries.append(
                Entry(
                    uid: uid, openingID: opening.id, kind: opening.kind, wall: wall.id, wallLength: wall.length,
                    offset: opening.offset, width: opening.width, sill: opening.sillHeight, height: opening.height,
                    covering: layer(proposal.covering, on: opening, in: room, wallLength: wall.length),
                    over: proposal.over.map { layer($0, on: opening, in: room, wallLength: wall.length) }))
        }
        return CoveringsExport(
            schemaVersion: currentSchemaVersion, format: format, room: RoomReference(id: room.id, name: room.name),
            variant: variant, units: "meters", assumptions: .standard, openings: entries, unplaced: unplaced)
    }

    private static func layer(_ covering: WindowCovering, on opening: Opening, in room: Room, wallLength: Double)
        -> Layer
    {
        let extent = CoveringExtent.of(covering, on: opening, in: room)
        return Layer(
            type: covering.type, mount: covering.mount, opacity: covering.opacity, material: covering.material,
            description: covering.description, length: covering.length, color: covering.color,
            product: covering.product,
            extent: extent.map { Extent(from: $0.from, to: $0.to, bottom: $0.bottom, top: $0.top) },
            conflicts: extent.map { conflicts(of: $0, for: opening, in: room, wallLength: wallLength) } ?? [])
    }

    /// Where `extent` runs past its wall's ends or into another opening on the wall: the neighbor's frame, by span and
    /// height. A neighbor whose frame only touches the extent is no conflict.
    static func conflicts(of extent: CoveringExtent, for opening: Opening, in room: Room, wallLength: Double)
        -> [Conflict]
    {
        let tolerance = 1e-6
        var found: [Conflict] = []
        if extent.from < -tolerance { found.append(Conflict(kind: .wallStart, overlap: -extent.from)) }
        if extent.to > wallLength + tolerance {
            found.append(Conflict(kind: .wallEnd, overlap: extent.to - wallLength))
        }
        for other in room.openings where other.id != opening.id && other.wallID == opening.wallID {
            let across = min(extent.to, other.offset + other.width) - max(extent.from, other.offset)
            let upright = min(extent.top, other.sillHeight + other.height) - max(extent.bottom, other.sillHeight)
            if across > tolerance, upright > tolerance {
                found.append(
                    Conflict(kind: .neighboringOpening, openingID: other.id, uid: other.sourceUID, overlap: across))
            }
        }
        return found
    }

    /// The file for `variant` of `roomSlug` under `dataDirectory`: `exports/coverings/<room>-<variant>.json`.
    public static func fileURL(dataDirectory: URL, roomSlug: String, variant: String) -> URL {
        dataDirectory.appending(path: "exports").appending(path: "coverings")
            .appending(path: "\(roomSlug)-\(variant).json")
    }

    /// The export's bytes, as every contract is written.
    public func encoded() throws -> Data {
        try ContractCoding.encoder.encode(self)
    }

    /// Writes the export to `url` through an atomic replace, making the folder first.
    public func write(to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try encoded().write(to: url, options: .atomic)
    }
}
