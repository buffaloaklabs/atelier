import AtelierCore
import Foundation

/// The height a proposed fixed feature takes when MagicPlan gives none (decision 1045): made-up, typical values, not
/// rule thresholds, and the feature is then `inferred` so the room's checklist asks the owner to confirm it.
public enum FeatureDefaults {
    /// A fireplace's surround: 42″.
    public static let fireplace = 1.067
    /// A radiator under a window: 24″.
    public static let radiator = 0.61
    /// A kitchen base cabinet with its counter: 36″.
    public static let builtIn = 0.914
    /// A vent or an outlet box: 12″.
    public static let small = 0.305
    /// Anything else MagicPlan places: 1 m.
    public static let other = 1.0

    /// The default height of `kind` in a room whose ceiling is `ceiling`: a column or closet runs to the ceiling.
    public static func height(of kind: FixedFeature.Kind, ceiling: Double) -> Double {
        switch kind {
        case .fireplace: fireplace
        case .radiator: radiator
        case .builtIn, .baseCabinet, .island: builtIn
        case .column, .closet, .tallCabinet: ceiling
        case .vent, .outlet: small
        case .other, .wallCabinet, .shelving: other
        }
    }
}

/// A fixed object MagicPlan places in a room, proposed as a `FixedFeature` on a room update's review (decision 1045).
public struct FeatureProposal: Sendable, Equatable, Identifiable {
    public enum Placement: String, Sendable, Equatable {
        /// Inside the room's outline.
        case placed
        /// Its footprint leaves the outline, so it is listed and never proposed.
        case outsideRoom
        /// The file gives no position for it, or one that is not a number.
        case noPosition
    }

    /// The furniture's stable ID, as the furniture import reads it, else its place in the room's furniture.
    public var id: String
    /// MagicPlan's symbol, as written.
    public var symbol: String
    public var words: String
    /// The feature in the found room's frame, its `id` empty until the update names it.
    public var feature: FixedFeature
    /// Whether the height is the file's; else `FeatureDefaults`', and the feature is `inferred`.
    public var heightFromFile: Bool
    /// Whether the table names the symbol exactly; only such a feature is checked by default.
    public var isExact: Bool
    public var placement: Placement

    /// Named exactly by the table and placed: what `--accept-features` brings in, and what would be checked by default
    /// once the reading of a feature's position is confirmed.
    public var isRecommended: Bool {
        isExact && placement == .placed
    }

    /// Checked on the review unless the owner says otherwise: never while `FeatureReading.positionConfirmed` is false
    /// (decision 1056), then the recommended ones.
    public var isCheckedByDefault: Bool {
        FeatureReading.positionConfirmed && isRecommended
    }
}

/// The fixed objects of one MagicPlan room, read for a room update (decision 1045).
public struct FeatureReading: Sendable, Equatable {
    /// In the room's furniture order.
    public var proposals: [FeatureProposal]
    /// The wall- and ceiling-mounted objects not brought over: wall items that are not openings (outlets, switches,
    /// paintings) and wall cabinets, wall shelves and ceiling lights among the furniture.
    public var wallMounted: Int
    /// The placed symbols the table does not name at all, counted and not brought over (decision 1045, as amended).
    public var others: Int = 0

    public static let none = FeatureReading(proposals: [], wallMounted: 0)

    /// Whether the owner's check (`OwnersPlanFurnitureTests`) has confirmed how `<furniture>`'s `x`, `y` and `angle` are
    /// read. Until then every proposal starts unchecked (decision 1056); it flips to true, and the recommended
    /// proposals start checked, once the check confirms the reading on the owner's file.
    public static let positionConfirmed = false

    /// The words of the wall-mounted fixtures among the furniture, which a floor footprint cannot hold.
    static let wallMountedWords: Set<String> = ["Wall cabinet", "Ceiling light", "Wall shelf", "Cabinet with hood"]

    /// The features of `room`, the `index`th room of `floor`, in the frame of `found`, the room the importer made of
    /// it: each furniture element the table names as a feature, exactly or by its stem (then unchecked), with a width
    /// and a depth; a symbol the table does not name at all is counted in `others`, never proposed. `x` and `y` are read room-relative, as a point is, and `angle` as radians; a
    /// fireplace is turned to face away from its nearest wall whatever its angle.
    static func read(floor: MagicPlanPlanFile.Floor, room: MagicPlanPlanFile.Room, found: Room) -> FeatureReading {
        let translation = found.provenance.worldFromRoom.flatMap { $0.count == 16 ? Vec2(x: $0[12], z: $0[14]) : nil }
        let minimum = translation ?? .zero
        let polygon = found.outlinePolygon
        var proposals: [FeatureProposal] = []
        var wallMounted = room.items.filter { !Self.isOpening($0) }.count
        var others = 0
        for (index, furniture) in room.furniture.enumerated() {
            let instance = furniture.instanceID.flatMap { floor.instances[$0] }
            guard let symbol = nonEmpty(furniture.symbolID) ?? nonEmpty(instance?.symbol) else { continue }
            let entry = MagicPlanFurnitureKinds.entry(for: symbol)
            let kind: FixedFeature.Kind
            let words: String
            switch entry {
            case .feature(let featureKind, let featureWords): (kind, words) = (featureKind, featureWords)
            case nil:
                others += 1
                continue
            case .notAPiece(let fixtureWords):
                if Self.wallMountedWords.contains(fixtureWords) { wallMounted += 1 }
                continue
            case .kind: continue
            }
            guard let width = furniture.width, let depth = furniture.depth, width > 0, depth > 0 else { continue }
            let id =
                nonEmpty(instance?.uid) ?? nonEmpty(furniture.uid)
                ?? nonEmpty(furniture.instanceID).map { "\(floor.uid)/\($0)" } ?? "furniture-\(index + 1)"
            let fromFile = furniture.height.map { $0.isFinite && $0 > 0 && $0 <= RoomAnswer.highestCeiling } ?? false
            let height = fromFile ? furniture.height! : FeatureDefaults.height(of: kind, ceiling: found.ceilingHeight)
            var placement = FeatureProposal.Placement.noPosition
            var center = Vec2.zero
            var yaw = 0.0
            if let position = furniture.position {
                center = room.origin + position - minimum
                yaw = Angle.normalized((furniture.angle ?? 0) * 180 / .pi)
                if kind == .fireplace, let wall = nearestWall(to: center, in: found) {
                    let inward = wall.inwardNormal
                    yaw = Angle.normalized(atan2(inward.x, inward.z) * 180 / .pi)
                }
                let box = OrientedBox(center: center, width: width, depth: depth, yawDegrees: yaw)
                placement = polygon.contains(box.shape, tolerance: 0.01) ? .placed : .outsideRoom
            }
            let feature = FixedFeature(
                id: "", kind: kind,
                footprint: OrientedBox(center: center, width: width, depth: depth, yawDegrees: yaw),
                height: height, blocksFloor: true, origin: fromFile ? .detected : .inferred)
            proposals.append(
                FeatureProposal(
                    id: id, symbol: symbol, words: words, feature: feature, heightFromFile: fromFile,
                    isExact: MagicPlanFurnitureKinds.isExact(symbol), placement: placement))
        }
        return FeatureReading(proposals: proposals, wallMounted: wallMounted, others: others)
    }

    /// The features of the found room named `name` on the floor named `floorName` of the `plan.xml` in `data`, in the
    /// frame of `found`; `none` when the plan has no such room.
    public static func read(planXML data: Data, floor floorName: String, room name: String, found: Room)
        -> FeatureReading
    {
        guard let file = try? MagicPlanPlanFile(data: data) else { return .none }
        for floor in file.floors where MagicPlanImporter.floorName(floor) == floorName {
            for (room, roomName) in zip(floor.rooms, MagicPlanImporter.roomNames(floor)) where roomName == name {
                return read(floor: floor, room: room, found: found)
            }
        }
        return .none
    }

    /// Whether a wall item is an opening, as the importer reads it (decision 358).
    static func isOpening(_ item: MagicPlanPlanFile.WallItem) -> Bool {
        item.element == .wideOpening || item.symbolID == "dooropening" || item.symbolID.hasPrefix("door")
            || item.symbolID.hasPrefix("window")
    }

    private static func nearestWall(to point: Vec2, in room: Room) -> Wall? {
        room.walls.min { $0.segment.distance(to: point) < $1.segment.distance(to: point) }
    }

    private static func nonEmpty(_ text: String?) -> String? {
        guard let trimmed = text?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else { return nil }
        return trimmed
    }
}
