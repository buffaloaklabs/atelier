import Foundation

/// Something built into the room that a layout must work around, such as a fireplace or a column. Capture never supplies
/// one; a person adds it, or an import proposes it. Cabinetry is one too, so nothing in a design may move it (decision
/// 1360).
public struct FixedFeature: Codable, Sendable, Equatable {
    public enum Kind: String, Codable, Sendable, CaseIterable {
        case fireplace
        case radiator
        case builtIn
        case column
        case closet
        case vent
        case outlet
        case other
        /// Floor-standing at counter height; a bathroom vanity is one.
        case baseCabinet
        /// Hung on a wall, clear of the floor.
        case wallCabinet
        /// Floor-standing at pantry or wardrobe height.
        case tallCabinet
        /// Floor-standing, free of the walls.
        case island
        /// Built-in shelves or a built-in bookcase.
        case shelving

        /// Whether this is one of the cabinet kinds (decision 1360). A `builtIn` is not, though it may be a cabinet.
        public var isCabinetry: Bool {
            switch self {
            case .baseCabinet, .wallCabinet, .tallCabinet, .island, .shelving: true
            case .fireplace, .radiator, .builtIn, .column, .closet, .vent, .outlet, .other: false
            }
        }

        /// What a new feature's `blocksFloor` starts as: false for a wall cabinet only.
        public var defaultBlocksFloor: Bool { self != .wallCabinet }

        /// Whether a feature of this kind has a top that may take a `counterFinish`.
        public var takesCounter: Bool {
            switch self {
            case .wallCabinet, .column, .vent, .outlet, .radiator: false
            case .fireplace, .builtIn, .closet, .other, .baseCabinet, .tallCabinet, .island, .shelving: true
            }
        }

        /// Whether a build before `Room.cabinetrySchemaVersion` does not know this kind (decision 1361).
        public var isLaterKind: Bool { isCabinetry }
    }

    public var id: String
    public var kind: Kind
    /// The feature's footprint. Its front (local +z) matters only for a fireplace, where it is the face that opens into
    /// the room, and for cabinetry, where it is the face its doors are on. A closet's doors are not its front: they
    /// are a `closetDoor` opening in the wall they are in (decision 51 in `docs/decisions.md`).
    public var footprint: OrientedBox
    /// The feature's own height, from its bottom to its top.
    public var height: Double
    /// Whether floor items must stay off the footprint.
    public var blocksFloor: Bool
    /// Whether a person entered or confirmed this feature, or where else it came from; `nil` when unknown. Nothing that
    /// measures reads it.
    public var origin: ElementOrigin?
    /// The height of its bottom above the floor (decision 1360); `nil` means 0, on the floor.
    public var elevation: Double?
    /// What its doors, sides and frame are finished in; `nil` when nobody has said. No rule, solver or plan reads
    /// a feature's finishes, and a prompt only as `AppearanceNotes`, when asked (decision 1379).
    public var bodyFinish: SurfaceFinish?
    /// What its top is finished in, only on a kind that `takesCounter`; `nil` when nobody has said.
    public var counterFinish: SurfaceFinish?
    /// The source's own ID for this object: for a MagicPlan object, its `uid`. Nothing that measures reads it.
    public var sourceUID: String?

    public init(
        id: String, kind: Kind, footprint: OrientedBox, height: Double, blocksFloor: Bool,
        origin: ElementOrigin? = nil, elevation: Double? = nil, bodyFinish: SurfaceFinish? = nil,
        counterFinish: SurfaceFinish? = nil, sourceUID: String? = nil
    ) {
        self.id = id
        self.kind = kind
        self.footprint = footprint
        self.height = height
        self.blocksFloor = blocksFloor
        self.origin = origin
        self.elevation = elevation
        self.bodyFinish = bodyFinish
        self.counterFinish = counterFinish
        self.sourceUID = sourceUID
    }

    /// The height of its bottom above the floor, in meters.
    public var bottom: Double { elevation ?? 0 }

    /// The height of its top above the floor, in meters.
    public var top: Double { bottom + height }

    /// Whether it hangs clear of the floor, so floor space under it is free.
    public var isOverhead: Bool { !blocksFloor && bottom > 0 }

    /// Whether it hangs on its wall: overhead, or a wall cabinet off the floor whose elevation nobody has said yet.
    public var hangs: Bool { isOverhead || (kind == .wallCabinet && !blocksFloor) }

    /// Whether only `Room.cabinetrySchemaVersion` holds it: a later kind, or any of the fields added with them
    /// (decision 1361).
    public var needsCabinetryVersion: Bool {
        kind.isLaterKind || elevation != nil || bodyFinish != nil || counterFinish != nil || sourceUID != nil
    }
}
