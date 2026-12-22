import AtelierCore
import Foundation

@testable import AtelierStudio

/// What the owner's check counts of a MagicPlan plan's cabinets (decision 1373), apart from the test that prints it so
/// made-up plans can test the counting. It holds counts, MagicPlan's symbol and attribute names and nothing else of the
/// plan: no position, size, angle, room, uid or catalog name.
struct CabinetPlanCounts {
    /// The readings compared, by `FurnitureFrame`'s sign.
    static let readings: [Double] = [0, 1, -1]
    /// A back this close to a wall, in meters, turned at most `backAngle` degrees from it, is against it.
    static let backDistance = 0.10
    static let backAngle = 10.0

    /// How one reading places the cabinets, before anything is backed onto a wall or slid.
    struct Tally: Equatable {
        /// The cabinets with a position.
        var positioned = 0
        /// Those whose center is inside their room.
        var inside = 0
        /// Those with a position that back onto a wall: all but the islands.
        var toBack = 0
        /// Those of `toBack` whose back is against a wall at the file's own angle.
        var backed = 0
    }

    enum Verdict: Equatable {
        /// The readings with the most cabinets inside and the most against a wall; several when they tie.
        case best([Double])
        /// No reading leads in both counts.
        case disagree(inside: [Double], backed: [Double])
        case noCabinetInATurnedRoom
    }

    var rooms = 0
    /// Rooms whose `rotation` is not a multiple of a full turn, and those of them with a cabinet.
    var turnedRooms = 0
    var turnedRoomsWithCabinets = 0
    /// By reading, over every cabinet, and over those in turned rooms.
    var all: [Double: Tally] = [:]
    var turned: [Double: Tally] = [:]
    /// Cabinet proposals, as `FeatureReading` makes them.
    var cabinets = 0
    var withoutPosition = 0
    /// Cabinets that backing onto a wall turned by 45° or more, and those of them turned by 135° or more.
    var turnedByBacking = 0
    var turnedAboutByBacking = 0
    var slidIn = 0
    var outside = 0
    /// Proposals whose uid an earlier one in their room has.
    var repeatedUIDs = 0
    /// Cabinet symbols among the furniture, as `printable(_:)` names them.
    var symbols: [String: Int] = [:]
    /// Library objects the table does not name, which may be cabinets.
    var unnamedLibraryObjects = 0
    var attributeNames: [String: Int] = [:]
    /// Wall items that are not openings and are named as cabinets, and the keys of their instances' values.
    var wallItems: [String: Int] = [:]
    var wallItemValueKeys: [String: Int] = [:]

    init(planXML data: Data) throws {
        let file = try MagicPlanPlanFile(data: data)
        let found = try MagicPlanImporter(capturedAt: Date()).importPlan(planXML: data).rooms.map(\.extracted.room)
        for reading in Self.readings {
            all[reading] = Tally()
            turned[reading] = Tally()
        }
        var index = 0
        for floor in file.floors {
            count(floor.furniture, on: floor)
            for room in floor.rooms {
                count(room.furniture, on: floor)
                countWallItems(room)
                countProposals(room, on: floor, found: found[index])
                index += 1
            }
        }
    }

    // MARK: Counting

    private mutating func count(_ furniture: [MagicPlanPlanFile.Furniture], on floor: MagicPlanPlanFile.Floor) {
        for element in furniture {
            for name in element.attributeNames { attributeNames[name, default: 0] += 1 }
            guard let symbol = element.symbolID ?? element.instanceID.flatMap({ floor.instances[$0]?.symbol }) else {
                continue
            }
            if Self.isCabinet(symbol) {
                symbols[Self.printable(symbol), default: 0] += 1
            } else if MagicPlanFurnitureKinds.isLibrarySymbol(symbol),
                MagicPlanFurnitureKinds.entry(for: Self.unedited(symbol)) == nil
            {
                unnamedLibraryObjects += 1
            }
        }
    }

    private mutating func countWallItems(_ room: MagicPlanPlanFile.Room) {
        for item in room.items where !FeatureReading.isOpening(item) {
            let stem = MagicPlanFurnitureKinds.stem(of: Self.unedited(item.symbolID).lowercased())
            guard stem.contains("cabinet") else { continue }
            wallItems[Self.printable(item.symbolID), default: 0] += 1
            for key in item.valueKeys { wallItemValueKeys[key, default: 0] += 1 }
        }
    }

    private mutating func countProposals(
        _ room: MagicPlanPlanFile.Room, on floor: MagicPlanPlanFile.Floor, found: Room
    ) {
        rooms += 1
        let isTurned = abs(remainder(room.rotation, 2 * .pi)) > 1e-3
        if isTurned { turnedRooms += 1 }
        var hasCabinet = false
        var uids = Set<String>()
        for furniture in room.furniture {
            // Read one at a time, so each proposal is known by its element.
            var alone = room
            alone.furniture = [furniture]
            guard let proposal = FeatureReading.read(floor: floor, room: alone, found: found).proposals.first else {
                continue
            }
            if let uid = proposal.feature.sourceUID, !uids.insert(uid).inserted { repeatedUIDs += 1 }
            guard proposal.feature.kind.isCabinetry else { continue }
            hasCabinet = true
            cabinets += 1
            if proposal.slid != nil { slidIn += 1 }
            if proposal.placement == .outsideRoom { outside += 1 }
            guard let position = furniture.position else {
                withoutPosition += 1
                continue
            }
            let isIsland = proposal.feature.kind == .island
            for reading in Self.readings {
                let box = Self.box(
                    proposal.feature.footprint, at: position, angle: furniture.angle ?? 0, room: room, found: found,
                    sign: reading)
                var tally = Tally(positioned: 1)
                if found.outlinePolygon.contains(box.center) { tally.inside = 1 }
                if !isIsland {
                    tally.toBack = 1
                    if Self.isAgainstAWall(box, in: found) { tally.backed = 1 }
                }
                all[reading, default: Tally()].add(tally)
                if isTurned { turned[reading, default: Tally()].add(tally) }
            }
            let own = FurnitureFrame.yawDegrees(angle: furniture.angle ?? 0, rotation: room.rotation)
            let turn = abs(remainder(proposal.feature.footprint.yawDegrees - own, 360))
            if turn >= 45 { turnedByBacking += 1 }
            if turn >= 135 { turnedAboutByBacking += 1 }
        }
        if isTurned, hasCabinet { turnedRoomsWithCabinets += 1 }
    }

    /// `footprint`'s size where the file places it, in the frame of `found`, under one reading. With no turn (0) the
    /// room's `rotation` is left out of the angle too, and the angle runs as it does for 1.
    private static func box(
        _ footprint: OrientedBox, at position: Vec2, angle: Double, room: MagicPlanPlanFile.Room, found: Room,
        sign: Double
    ) -> OrientedBox {
        let world = found.provenance.worldFromRoom.map { Vec2(x: $0[12], z: $0[14]) } ?? .zero
        return OrientedBox(
            center: room.origin + FurnitureFrame.position(position, rotation: room.rotation, sign: sign) - world,
            width: footprint.width, depth: footprint.depth,
            yawDegrees: sign == 0
                ? FurnitureFrame.yawDegrees(angle: angle, rotation: 0, sign: 1)
                : FurnitureFrame.yawDegrees(angle: angle, rotation: room.rotation, sign: sign))
    }

    private static func isAgainstAWall(_ box: OrientedBox, in room: Room) -> Bool {
        let back = box.backEdge.midpoint
        return room.walls.contains { wall in
            wall.segment.distance(to: back) <= backDistance
                && box.forward.dot(wall.inwardNormal) >= cos(backAngle * .pi / 180)
        }
    }

    // MARK: Names

    private static func unedited(_ symbol: String) -> String {
        symbol.range(of: "@edit:", options: .caseInsensitive).map { String(symbol[..<$0.lowerBound]) } ?? symbol
    }

    /// Whether the table makes `symbol` a cabinet, or, when it does not name it, the name says so.
    private static func isCabinet(_ symbol: String) -> Bool {
        let symbol = unedited(symbol)
        switch MagicPlanFurnitureKinds.entry(for: symbol) {
        case .feature(let kind, _): return kind.isCabinetry
        case .kind, .notAPiece: return false
        case nil: return symbol.lowercased().contains("cabinet")
        }
    }

    /// `symbol` without its edit, when MagicPlan named it: the table has it, or it ends in a region as `.us` does. A
    /// library object is only called one, and any other name may be the owner's own (decision 583).
    private static func printable(_ symbol: String) -> String {
        let name = unedited(symbol).lowercased()
        if MagicPlanFurnitureKinds.isLibrarySymbol(name) { return "library object" }
        let isNamed =
            MagicPlanFurnitureKinds.entry(for: name) != nil || name.wholeMatch(of: /[a-z0-9]+\.[a-z]{2}/) != nil
        return isNamed ? name : "custom type"
    }

    // MARK: Words

    /// Over the turned rooms alone.
    var verdict: Verdict {
        guard turned.values.contains(where: { $0.positioned > 0 }) else { return .noCabinetInATurnedRoom }
        func leaders(_ count: KeyPath<Tally, Int>) -> [Double] {
            let most = Self.readings.map { turned[$0, default: Tally()][keyPath: count] }.max() ?? 0
            return Self.readings.filter { turned[$0, default: Tally()][keyPath: count] == most }
        }
        let (inside, backed) = (leaders(\.inside), leaders(\.backed))
        let both = inside.filter(backed.contains)
        return both.isEmpty ? .disagree(inside: inside, backed: backed) : .best(both)
    }

    private static func words(_ reading: Double) -> String {
        reading == 0 ? "unrotated" : reading > 0 ? "+1" : "-1"
    }

    private static func words(_ readings: [Double]) -> String {
        readings.map(words).joined(separator: " and ")
    }

    private var verdictWords: String {
        switch verdict {
        case .best(let readings) where readings.count == 1:
            "verdict: \(Self.words(readings)) fits best, in turned rooms"
        case .best(let readings): "verdict: \(Self.words(readings)) tie, in turned rooms"
        case .disagree(let inside, let backed):
            "verdict: undecided, in turned rooms: \(Self.words(inside)) puts the most inside, "
                + "\(Self.words(backed)) the most against a wall"
        case .noCabinetInATurnedRoom: "verdict: the readings tie, since no cabinet with a position is in a turned room"
        }
    }

    /// The report, the verdict last.
    var lines: [String] {
        func list(_ counts: [String: Int]) -> [String] {
            counts.sorted { $0.key < $1.key }.map { "  \($0.key) × \($0.value)" }
        }
        func table(_ tallies: [Double: Tally]) -> [String] {
            Self.readings.map { reading in
                let tally = tallies[reading, default: Tally()]
                return "  \(Self.words(reading)): \(tally.inside) of \(tally.positioned) inside their room; "
                    + "\(tally.backed) of \(tally.toBack) with their back against a wall at the file's angle"
            }
        }
        var lines = ["cabinet symbols: \(symbols.values.reduce(0, +))"] + list(symbols)
        lines.append("library objects the table does not name: \(unnamedLibraryObjects)")
        lines += ["attributes on <furniture>:"] + list(attributeNames)
        lines += ["wall items named as cabinets: \(wallItems.values.reduce(0, +))"] + list(wallItems)
        lines += ["  their value keys:"] + list(wallItemValueKeys).map { "  " + $0 }
        lines.append("cabinet proposals: \(cabinets); without a position: \(withoutPosition)")
        lines.append("proposals with a uid repeated in their room: \(repeatedUIDs)")
        lines.append(
            "under the current reading, \(Self.words(FurnitureFrame.sign)): turned 45° or more by backing onto a wall: "
                + "\(turnedByBacking), of them 135° or more: \(turnedAboutByBacking); slid in: \(slidIn); "
                + "outside: \(outside)")
        lines += ["every cabinet, by reading:"] + table(all)
        lines.append("rooms: \(rooms); turned: \(turnedRooms); turned with a cabinet: \(turnedRoomsWithCabinets)")
        lines += ["cabinets in turned rooms, by reading:"] + table(turned)
        lines.append(verdictWords)
        return lines
    }
}

extension CabinetPlanCounts.Tally {
    fileprivate mutating func add(_ other: Self) {
        positioned += other.positioned
        inside += other.inside
        toBack += other.toBack
        backed += other.backed
    }
}
