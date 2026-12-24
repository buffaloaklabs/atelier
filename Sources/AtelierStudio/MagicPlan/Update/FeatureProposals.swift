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
    /// How far it was slid back inside the room, in meters, when it was, from both walls of a corner together (decision
    /// 1372).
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

    /// `usedIDs` are the IDs used besides those of the room's features, closets and openings: a door may be called
    /// `closet-1`, and a feature's kind can be `closet`.
    init(room: Room, usedIDs: Set<String> = []) {
        let ids = usedIDs.union(room.fixedFeatures.map(\.id)).union((room.closets ?? []).map(\.id))
            .union(room.openings.map(\.id))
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
    /// Whether the plan has the room and furniture in it, in any room: only then is an object the room's own lacks gone
    /// from it (decision 1471). A plan without any may have been exported so.
    public var isRead = false
    /// The uids more than one furniture element of the whole plan has, which say nothing of which object it is.
    var repeatedUIDs: Set<String> = []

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
        /// The proposals that carry each uid, by their place in `reading.proposals`.
        var carriers: [String: [Int]] = [:]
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
                elevation: isOverhead ? max(0, min(FeatureDefaults.wallCabinetElevation, ceiling - height)) : nil)
            if let uid = uids.first { carriers[uid, default: []].append(reading.proposals.count) }
            reading.proposals.append(
                FeatureProposal(
                    id: id, symbol: symbol, words: words, feature: feature, heightFromFile: fileHeight != nil,
                    isExact: MagicPlanFurnitureKinds.isExact(symbol), placement: placement,
                    slid: placement == .placed && fit.moved != .zero ? fit.moved.length : nil,
                    matchedByName: named != nil))
        }
        // One feature of a room holds a uid: the first that can be brought in, else the first.
        for (uid, indices) in carriers {
            let index = indices.first { reading.proposals[$0].placement == .placed } ?? indices[0]
            reading.proposals[index].feature.sourceUID = uid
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
        var reading = read(floor: floor, room: room, found: found, names: names)
        reading.isRead = file.floors.contains { floor in
            !floor.furniture.isEmpty || floor.rooms.contains { !$0.furniture.isEmpty }
        }
        var seen = Set<String>()
        for floor in file.floors {
            for furniture in floor.furniture + floor.rooms.flatMap(\.furniture) {
                let instance = furniture.instanceID.flatMap { floor.instances[$0] }
                for uid in Set([instance?.uid, furniture.uid].compactMap(nonEmpty)) where !seen.insert(uid).inserted {
                    reading.repeatedUIDs.insert(uid)
                }
            }
        }
        return reading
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

    /// `box` turned so its back is to a wall near it, and moved so its back lies on it: the first of
    /// `walls(behind:in:)` that the turned back reaches, from up to `wallSnap` in front of the wall or up to `slideLimit`
    /// past it, with the footprint then fitting the room (`slidIn(_:in:)`). Unchanged when there is none, as for a
    /// peninsula, or when it runs along a wall and is farther than that through it. One whose back reaches the wall it
    /// runs along is never turned to a side wall it passes by more than `slideLimit`, so it is outside.
    private static func backed(_ box: OrientedBox, in room: Room) -> Fit {
        let near = walls(behind: box, in: room).map { (wall: $0.wall, turn: $0.turn, turned: turned(box, to: $0.wall)) }
        let own = near.first {
            $0.turn < 45 && -$0.turned.behind <= FeatureDefaults.slideLimit + roundingSlack
                && $0.turned.behind <= FeatureDefaults.wallSnap + roundingSlack
        }
        for (wall, turn, (turnedBox, gap)) in near {
            guard -gap <= FeatureDefaults.slideLimit + roundingSlack else {
                if turn < 45 { break }
                continue
            }
            guard gap <= FeatureDefaults.wallSnap + roundingSlack else { continue }
            if turn >= 45, let own, distance(own.turned.box, past: wall) > FeatureDefaults.slideLimit + roundingSlack {
                continue
            }
            let inward = wall.inwardNormal
            var fit = Fit(box: turnedBox)
            fit.box.center = fit.box.center - inward * gap
            if -gap > outlineTolerance { fit.moved = inward * -gap }
            if slidIn(fit, in: room) != nil { return fit }
        }
        return Fit(box: box)
    }

    /// `box` turned about its center to face away from `wall`, and how far its back is then in front of it.
    private static func turned(_ box: OrientedBox, to wall: Wall) -> (box: OrientedBox, behind: Double) {
        var box = box
        box.yawDegrees = yaw(facing: wall.inwardNormal)
        return (box, (box.backEdge.midpoint - wall.start).dot(wall.inwardNormal))
    }

    /// How far the corner of `box` farthest through `wall` is behind it; negative when they are all in front.
    private static func distance(_ box: OrientedBox, past wall: Wall) -> Double {
        box.corners.map { -($0 - wall.start).dot(wall.inwardNormal) }.max() ?? 0
    }

    /// The walls within `wallSnap` of a cabinet's footprint, in the order it is tried against them, each with how far
    /// the cabinet's width is from parallel with it, in degrees: the nearest first, a tie going to the wall its width is
    /// closer to parallel with, then to the earlier in room order.
    private static func walls(behind box: OrientedBox, in room: Room) -> [(wall: Wall, turn: Double)] {
        let shape = box.shape
        var near = room.walls.enumerated().map { index, wall in
            (
                index: index, wall: wall, distance: distance(from: shape, to: wall.segment),
                turn: asin(min(1, abs(box.right.cross(wall.segment.direction)))) * 180 / .pi
            )
        }.filter { $0.distance <= FeatureDefaults.wallSnap + roundingSlack }
        var ordered: [(wall: Wall, turn: Double)] = []
        while let nearest = near.map(\.distance).min() {
            let tied = near.filter { $0.distance <= nearest + nearTie + roundingSlack }
            let straightest = tied.map(\.turn).min() ?? 0
            guard let next = tied.first(where: { $0.turn <= straightest + parallelTie }) else { break }
            ordered.append((next.wall, next.turn))
            near.removeAll { $0.index == next.index }
        }
        return ordered
    }

    /// `fit` inside the room: as it is, else slid straight in from the wall it passes by at most `slideLimit`, the one
    /// it passes least when several would do, else from both walls of a corner, each passed by at most that; `nil` when
    /// neither brings it inside.
    private static func slidIn(_ fit: Fit, in room: Room) -> Fit? {
        guard let by = slide(fit.box, into: room, upTo: FeatureDefaults.slideLimit) else { return nil }
        var fit = fit
        fit.box.center = fit.box.center + by
        fit.moved = fit.moved + by
        return fit
    }

    /// The move that brings `box` inside `room` as `slidIn(_:in:)` does, past each wall by at most `limit`: zero when it
    /// is inside already, to the 1 cm `Room.validated()` allows; `nil` when none does.
    static func slide(_ box: OrientedBox, into room: Room, upTo limit: Double) -> Vec2? {
        let outline = room.outlinePolygon
        if outline.contains(box.shape, tolerance: outlineTolerance) { return .zero }
        /// How far the footprint passes each wall it passes by at most `limit`, by the wall's index.
        var past: [Int: Double] = [:]
        for (index, wall) in room.walls.enumerated() {
            let distance = Self.distance(box, past: wall)
            if distance > 0, distance <= limit + roundingSlack { past[index] = distance }
        }
        let single = past.map { (index: $0.key, by: room.walls[$0.key].inwardNormal * $0.value) }
        let double = past.compactMap { index, distance -> (index: Int, by: Vec2)? in
            let next = (index + 1) % room.walls.count
            guard let nextDistance = past[next] else { return nil }
            // The move that brings it `distance` in from one wall and `nextDistance` in from the other.
            let (a, b) = (room.walls[index].inwardNormal, room.walls[next].inwardNormal)
            let determinant = a.x * b.z - a.z * b.x
            guard abs(determinant) > roundingSlack else { return nil }
            let by = Vec2(
                x: (distance * b.z - nextDistance * a.z) / determinant,
                z: (nextDistance * a.x - distance * b.x) / determinant)
            // No farther than in a square corner, however flat or sharp this one is.
            guard by.length <= limit * 2.0.squareRoot() + roundingSlack else { return nil }
            return (index, by)
        }
        for slides in [single, double] {
            for slide in slides.sorted(by: { ($0.by.length, $0.index) < ($1.by.length, $1.index) }) {
                var moved = box
                moved.center = box.center + slide.by
                if outline.contains(moved.shape, tolerance: outlineTolerance) { return slide.by }
            }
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
