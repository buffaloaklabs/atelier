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
    /// A base cabinet or an island with its counter: 36″.
    public static let baseCabinet = 0.914
    /// A wall cabinet: 30″.
    public static let wallCabinet = 0.762
    /// A tall cabinet: 84″.
    public static let tallCabinet = 2.134
    /// Shelving that stands on the floor: 84″.
    public static let shelving = 2.134
    /// A shelf hung on a wall: 12″.
    public static let wallShelf = 0.305
    /// How high a hung cabinet or shelf's bottom is: 54″, a 36″ counter and an 18″ backsplash (decision 1372).
    public static let wallCabinetElevation = 1.372
    /// A cabinet's footprint this close to a wall is backed onto it, in meters (interpretation).
    public static let wallSnap = 0.10
    /// A footprint leaving the outline by at most this is slid in, in meters (interpretation).
    public static let slideLimit = 0.05

    /// The default height of `kind` in a room whose ceiling is `ceiling`, never above it: a column or closet runs to
    /// the ceiling. `overhead` is for what hangs on a wall.
    public static func height(of kind: FixedFeature.Kind, ceiling: Double, overhead: Bool = false) -> Double {
        let typical =
            switch kind {
            case .fireplace: fireplace
            case .radiator: radiator
            case .builtIn: builtIn
            case .baseCabinet, .island: baseCabinet
            case .wallCabinet: wallCabinet
            case .tallCabinet: tallCabinet
            case .shelving: overhead ? wallShelf : shelving
            case .column, .closet: ceiling
            case .vent, .outlet: small
            case .other: other
            }
        return min(typical, ceiling)
    }
}

/// A fixed object MagicPlan places in a room, proposed as a `FixedFeature` when the room is first added (decision 1374)
/// and on a room update's review (decision 1045).
public struct FeatureProposal: Sendable, Equatable, Identifiable {
    public enum Placement: String, Sendable, Equatable {
        /// Inside the room's outline.
        case placed
        /// Its footprint leaves the outline, so it is listed and never proposed.
        case outsideRoom
        /// The file gives no position for it, or one that is not a number.
        case noPosition
    }

    /// The furniture's stable ID, as the furniture import reads it, else its place in the room's furniture. A second
    /// proposal with the same one is `<ID>#2`, a third `<ID>#3`.
    public var id: String
    /// MagicPlan's symbol, as written.
    public var symbol: String
    public var words: String
    /// The feature in the found room's frame, its `id` empty until `FeatureNumbers` names it.
    public var feature: FixedFeature
    /// Whether the height is the file's; else `FeatureDefaults`', and the feature is `inferred`. A hung feature is
    /// `inferred` either way, since the file gives no height above the floor.
    public var heightFromFile: Bool
    /// Whether the table names the symbol exactly.
    public var isExact: Bool
    public var placement: Placement
    /// How far it was slid back inside the room, in meters, when it was (decision 1372).
    public var slid: Double? = nil
    /// Recognized by its MagicPlan catalog name (`SymbolNames`).
    public var matchedByName: Bool = false

    /// Placed, and named exactly by the table or by its catalog name, or a cabinet however it was matched (decision
    /// 1371): what `--accept-features` brings in, and what would be checked by default once the reading of a feature's
    /// position is confirmed.
    public var isRecommended: Bool {
        (isExact || matchedByName || feature.kind.isCabinetry) && placement == .placed
    }

    /// Checked on the review unless the owner says otherwise: never while `FeatureReading.positionConfirmed` is false
    /// (decision 1056), then the recommended ones.
    public var isCheckedByDefault: Bool {
        FeatureReading.positionConfirmed && isRecommended
    }
}

/// How a `<furniture>`'s position and angle, in its room's own axes, are turned onto the floor's by the room's
/// `rotation` (decision 1372). `sign` is unconfirmed on a real file, and is the one place to flip it.
enum FurnitureFrame {
    /// 1 for the plain formula in the file's axes, x right and y down the page: (x cos − y sin, x sin + y cos). -1 for
    /// the opposite turn. 0 leaves a position unturned.
    static let sign = 1.0

    /// `position` from the room's origin, in the floor's axes, for a room turned by `rotation` radians.
    static func position(_ position: Vec2, rotation: Double, sign: Double = sign) -> Vec2 {
        position.rotated(byDegrees: -sign * rotation * 180 / .pi)
    }

    /// The yaw, in [0, 360), of an object at `angle` radians in a room turned by `rotation`. A yaw turns the other way
    /// from an angle in the file's axes.
    static func yawDegrees(angle: Double, rotation: Double, sign: Double = sign) -> Double {
        Angle.normalized(-sign * (angle + rotation) * 180 / .pi)
    }
}

/// Names features brought into a room `<kind>-<n>`, above every number any feature, reference or earlier room has used
/// (decision 1054).
struct FeatureNumbers {
    private var highest: [FixedFeature.Kind: Int] = [:]

    /// `usedIDs` are the IDs used besides those of the room's features and closets.
    init(room: Room, usedIDs: Set<String> = []) {
        let ids = usedIDs.union(room.fixedFeatures.map(\.id)).union((room.closets ?? []).map(\.id))
        for kind in FixedFeature.Kind.allCases {
            highest[kind] = ids.compactMap { RoomCorrespondence.number(in: $0, kind: kind.rawValue) }.max() ?? 0
        }
    }

    /// `feature` with the next ID of its kind.
    mutating func named(_ feature: FixedFeature) -> FixedFeature {
        let number = highest[feature.kind, default: 0] + 1
        highest[feature.kind] = number
        var feature = feature
        feature.id = "\(feature.kind.rawValue)-\(number)"
        return feature
    }
}

/// The fixed objects of one MagicPlan room, read for a first import (decision 1374) or a room update (decision 1045).
public struct FeatureReading: Sendable, Equatable {
    /// In the room's furniture order.
    public var proposals: [FeatureProposal]
    /// The wall- and ceiling-mounted objects not brought over: wall items that are not openings (outlets, switches,
    /// paintings) and ceiling lights among the furniture.
    public var wallMounted: Int
    /// The placed symbols the table does not name at all, counted and not brought over (decision 1045, as amended).
    public var others: Int = 0
    /// The uid of every furniture element in the room, its instance's and its own alike, whether or not it became a
    /// proposal. A feature whose `sourceUID` is not among them is gone from the plan. Empty when the room was not read.
    public var furnitureUIDs: Set<String> = []

    public static let none = FeatureReading(proposals: [], wallMounted: 0)

    /// Whether the owner's check (`OwnersPlanFurnitureTests`) has confirmed how `<furniture>`'s `x`, `y` and `angle` are
    /// read. Until then every proposal starts unchecked (decision 1056); it flips to true, and the recommended
    /// proposals start checked, once the check confirms the reading on the owner's file.
    public static let positionConfirmed = false

    /// The words of the fixtures among the furniture that hang and are not brought over.
    static let wallMountedWords: Set<String> = ["Ceiling light"]
    /// The words of the features that hang on a wall, clear of the floor (decision 1372).
    static let overheadWords: Set<String> = ["Wall cabinet", "Wall shelf", "Cabinet with hood"]

    /// The features of `room` in the frame of `found`, the room the importer made of it (decisions 1045 and 1372): each
    /// furniture element with a width and a depth that the table names as a feature, exactly or by its stem, or that
    /// `names` names as a cabinet. A symbol neither names is counted in `others`, never proposed.
    ///
    /// A fireplace is turned to face away from its nearest wall whatever its angle, and a cabinet near a wall is backed
    /// onto it (`backed(_:in:)`). A footprint just past the outline is slid in (`slidIn(_:in:)`). What hangs on a wall
    /// does not block the floor, and hangs at `FeatureDefaults.wallCabinetElevation` or as much lower as the ceiling
    /// needs, since the file gives no height above the floor.
    static func read(
        floor: MagicPlanPlanFile.Floor, room: MagicPlanPlanFile.Room, found: Room, names: SymbolNames = .none
    ) -> FeatureReading {
        let translation = found.provenance.worldFromRoom.flatMap { $0.count == 16 ? Vec2(x: $0[12], z: $0[14]) : nil }
        let minimum = translation ?? .zero
        let ceiling = found.ceilingHeight
        var reading = FeatureReading(proposals: [], wallMounted: room.items.filter { !Self.isOpening($0) }.count)
        var usedIDs = Set<String>()
        for (index, furniture) in room.furniture.enumerated() {
            let instance = furniture.instanceID.flatMap { floor.instances[$0] }
            let uids = [instance?.uid, furniture.uid].compactMap(nonEmpty)
            reading.furnitureUIDs.formUnion(uids)
            guard let symbol = nonEmpty(furniture.symbolID) ?? nonEmpty(instance?.symbol) else { continue }
            let known = MagicPlanFurnitureKinds.entry(for: symbol)
            let named =
                known == nil ? names.name(of: symbol).flatMap(MagicPlanFurnitureKinds.entry(forCatalogName:)) : nil
            let kind: FixedFeature.Kind
            let words: String
            switch known ?? named {
            case .feature(let featureKind, let featureWords): (kind, words) = (featureKind, featureWords)
            case nil:
                reading.others += 1
                continue
            case .notAPiece(let fixtureWords):
                if Self.wallMountedWords.contains(fixtureWords) { reading.wallMounted += 1 }
                continue
            case .kind: continue
            }
            guard let width = furniture.width, let depth = furniture.depth, width > 0, depth > 0 else { continue }

            let stableID =
                uids.first ?? nonEmpty(furniture.instanceID).map { "\(floor.uid)/\($0)" } ?? "furniture-\(index + 1)"
            var id = stableID
            var copy = 1
            while !usedIDs.insert(id).inserted {
                copy += 1
                id = "\(stableID)#\(copy)"
            }

            let isOverhead = Self.overheadWords.contains(words)
            let fileHeight = furniture.height.flatMap { $0.isFinite && $0 > 0 && $0 <= ceiling ? $0 : nil }
            let height = fileHeight ?? FeatureDefaults.height(of: kind, ceiling: ceiling, overhead: isOverhead)
            var fit = Fit(box: OrientedBox(center: .zero, width: width, depth: depth, yawDegrees: 0))
            var placement = FeatureProposal.Placement.noPosition
            if let position = furniture.position {
                fit.box.center = room.origin + FurnitureFrame.position(position, rotation: room.rotation) - minimum
                fit.box.yawDegrees = FurnitureFrame.yawDegrees(angle: furniture.angle ?? 0, rotation: room.rotation)
                if kind == .fireplace, let wall = nearestWall(to: fit.box.center, in: found) {
                    fit.box.yawDegrees = yaw(facing: wall.inwardNormal)
                } else if kind.isCabinetry, kind != .island {
                    fit = backed(fit.box, in: found)
                }
                if let inside = slidIn(fit, in: found) {
                    fit = inside
                    placement = .placed
                } else {
                    placement = .outsideRoom
                }
            }
            let feature = FixedFeature(
                id: "", kind: kind, footprint: fit.box, height: height,
                blocksFloor: isOverhead ? false : kind.defaultBlocksFloor,
                origin: fileHeight != nil && !isOverhead ? .detected : .inferred,
                elevation: isOverhead ? max(0, min(FeatureDefaults.wallCabinetElevation, ceiling - height)) : nil,
                sourceUID: id == uids.first ? id : nil)
            reading.proposals.append(
                FeatureProposal(
                    id: id, symbol: symbol, words: words, feature: feature, heightFromFile: fileHeight != nil,
                    isExact: MagicPlanFurnitureKinds.isExact(symbol), placement: placement,
                    slid: placement == .placed && fit.moved != .zero ? fit.moved.length : nil,
                    matchedByName: named != nil))
        }
        return reading
    }

    /// The features of the found room named `name` on the floor named `floorName` of the `plan.xml` in `data`, in the
    /// frame of `found`, with the house's catalog `names`; `none` when the plan has no such room.
    public static func read(
        planXML data: Data, floor floorName: String, room name: String, found: Room, names: SymbolNames = .none
    ) -> FeatureReading {
        guard let file = try? MagicPlanPlanFile(data: data) else { return .none }
        return read(file, floor: floorName, room: name, found: found, names: names)
    }

    /// The features of each of `rooms`, the rooms the importer found in the `plan.xml` in `data`, in their order.
    public static func read(
        planXML data: Data, rooms: [MagicPlanImport.Found], names: SymbolNames = .none
    ) -> [FeatureReading] {
        guard let file = try? MagicPlanPlanFile(data: data) else { return rooms.map { _ in .none } }
        return rooms.map {
            read(file, floor: $0.floor, room: $0.extracted.room.name, found: $0.extracted.room, names: names)
        }
    }

    /// Two floors may have one name, so of the rooms so named the one with `found`'s own uid is read, else the first.
    private static func read(
        _ file: MagicPlanPlanFile, floor floorName: String, room name: String, found: Room, names: SymbolNames
    ) -> FeatureReading {
        let named = file.floors.filter { MagicPlanImporter.floorName($0) == floorName }.flatMap { floor in
            zip(floor.rooms, MagicPlanImporter.roomNames(floor)).filter { $0.1 == name }.map { (floor, $0.0) }
        }
        guard let (floor, room) = named.first(where: { $0.1.uid == found.sourceUID }) ?? named.first else {
            return .none
        }
        return read(floor: floor, room: room, found: found, names: names)
    }

    /// `room`, in the frame of the room the features were read for, with the placed proposals `chosen` names as
    /// features, named above every number the room and `usedIDs` use (`FeatureNumbers`). Unchanged when there are none.
    public func adding(_ chosen: Set<String>, to room: Room, usedIDs: Set<String> = []) -> Room {
        let brought = proposals.filter { $0.placement == .placed && chosen.contains($0.id) }
        guard !brought.isEmpty else { return room }
        var room = room
        var numbers = FeatureNumbers(room: room, usedIDs: usedIDs)
        for proposal in brought { room.fixedFeatures.append(numbers.named(proposal.feature)) }
        room.schemaVersion = room.lowestSchemaVersion
        return room
    }

    /// Whether a wall item is an opening, as the importer reads it (decision 358).
    static func isOpening(_ item: MagicPlanPlanFile.WallItem) -> Bool {
        item.element == .wideOpening || item.symbolID == "dooropening" || item.symbolID.hasPrefix("door")
            || item.symbolID.hasPrefix("window")
    }

    // MARK: - Fitting a footprint to the room

    /// A footprint, and how far it was moved because it left the outline.
    private struct Fit {
        var box: OrientedBox
        var moved = Vec2.zero
    }

    /// How far a footprint may pass the outline and still count as inside, as `Room.validated()` allows.
    private static let outlineTolerance = 0.01
    /// Two walls whose distances from a footprint differ by at most this are as near as each other, in meters
    /// (interpretation): a cabinet in a corner is rarely drawn to the millimeter.
    private static let nearTie = 0.02
    /// Two walls a footprint is parallel to within this of each other are as parallel, in degrees (interpretation).
    private static let parallelTie = 0.1
    /// Far below any real measurement, so a length exactly at a limit is within it.
    private static let roundingSlack = 1e-9

    /// `box` turned so its back is to its wall (`wall(behind:in:)`), and moved so its back lies on it: from up to
    /// `wallSnap` in front of the wall, or from up to `slideLimit` past it. Unchanged when no wall is near.
    private static func backed(_ box: OrientedBox, in room: Room) -> Fit {
        guard let wall = wall(behind: box, in: room) else { return Fit(box: box) }
        let inward = wall.inwardNormal
        var fit = Fit(box: box)
        fit.box.yawDegrees = yaw(facing: inward)
        let gap = (fit.box.backEdge.midpoint - wall.start).dot(inward)
        guard gap <= FeatureDefaults.wallSnap + roundingSlack, -gap <= FeatureDefaults.slideLimit + roundingSlack else {
            return fit
        }
        fit.box.center = fit.box.center - inward * gap
        if -gap > outlineTolerance { fit.moved = inward * -gap }
        return fit
    }

    /// The wall a cabinet stands against: of those within `wallSnap` of its footprint the nearest, a tie going to the
    /// wall its width is closer to parallel with, then to the earlier in room order.
    private static func wall(behind box: OrientedBox, in room: Room) -> Wall? {
        let shape = box.shape
        let near = room.walls.map { (wall: $0, distance: distance(from: shape, to: $0.segment)) }
            .filter { $0.distance <= FeatureDefaults.wallSnap + roundingSlack }
        guard let nearest = near.map(\.distance).min() else { return nil }
        let tied = near.filter { $0.distance <= nearest + nearTie + roundingSlack }
            .map { (wall: $0.wall, turn: asin(min(1, abs(box.right.cross($0.wall.segment.direction)))) * 180 / .pi) }
        guard let straightest = tied.map(\.turn).min() else { return nil }
        return tied.first { $0.turn <= straightest + parallelTie }?.wall
    }

    /// `fit` inside the room: as it is, else slid straight in from the wall it passes by at most `slideLimit`, the one
    /// it passes least when several would do; `nil` when that does not bring it inside.
    private static func slidIn(_ fit: Fit, in room: Room) -> Fit? {
        let outline = room.outlinePolygon
        if outline.contains(fit.box.shape, tolerance: outlineTolerance) { return fit }
        let corners = fit.box.corners
        let slides = room.walls.enumerated().compactMap { index, wall -> (index: Int, distance: Double, by: Vec2)? in
            let inward = wall.inwardNormal
            let past = corners.map { -($0 - wall.start).dot(inward) }.max() ?? 0
            guard past > 0, past <= FeatureDefaults.slideLimit + roundingSlack else { return nil }
            return (index, past, inward * past)
        }
        for slide in slides.sorted(by: { ($0.distance, $0.index) < ($1.distance, $1.index) }) {
            var moved = fit
            moved.box.center = fit.box.center + slide.by
            moved.moved = fit.moved + slide.by
            if outline.contains(moved.box.shape, tolerance: outlineTolerance) { return moved }
        }
        return nil
    }

    private static func distance(from shape: ConvexShape, to segment: Segment) -> Double {
        shape.contains(segment.a) ? 0 : shape.edges.map { $0.distance(to: segment) }.min() ?? .infinity
    }

    private static func yaw(facing direction: Vec2) -> Double {
        Angle.normalized(atan2(direction.x, direction.z) * 180 / .pi)
    }

    private static func nearestWall(to point: Vec2, in room: Room) -> Wall? {
        room.walls.min { $0.segment.distance(to: point) < $1.segment.distance(to: point) }
    }

    private static func nonEmpty(_ text: String?) -> String? {
        guard let trimmed = text?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else { return nil }
        return trimmed
    }
}
