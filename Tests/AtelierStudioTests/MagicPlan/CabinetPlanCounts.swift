import AtelierCore
import Foundation

@testable import AtelierStudio

/// What the owner's check counts of a MagicPlan plan's cabinets (decision 1373), apart from the test that prints it so
/// made-up plans can test the counting. It holds counts, MagicPlan's symbol and attribute names and nothing else of the
/// plan: no position, size, angle, room, uid or catalog name.
///
/// `SignedFrame`'s sign sets two things, which way a position turns and how a yaw is read, and a plan may agree with it
/// on one and not the other. So the two are judged apart, and a sign is named only when both fit it.
struct CabinetPlanCounts {
    /// The readings tried before decision 1840, by sign: 1 or -1 turns both parts by the room's `rotation`, and 0
    /// leaves a position unturned, as `FurnitureFrame` now does.
    enum SignedFrame {
        static func position(_ position: Vec2, rotation: Double, sign: Double) -> Vec2 {
            position.rotated(byDegrees: -sign * rotation * 180 / .pi)
        }

        static func yawDegrees(angle: Double, rotation: Double, sign: Double) -> Double {
            Angle.normalized(-sign * (angle + rotation) * 180 / .pi)
        }
    }

    /// How many times a room's `rotation` turns a position, as `SignedFrame.position(_:rotation:sign:)` does.
    static let turns: [Double] = [0, 1, -1]

    /// A yaw as `direction` × the file's angle + `turn` × the room's `rotation` + `offset` degrees, which is where a
    /// front faces at angle 0.
    struct Yaw: Hashable {
        var direction: Double
        var turn: Double
        var offset = 0.0

        static let all = [0.0, 90, 180, 270].flatMap { offset in
            [-1.0, 1].flatMap { direction in
                [0.0, 1, -1].map { Yaw(direction: direction, turn: $0, offset: offset) }
            }
        }

        /// The yaw `SignedFrame` reads under `sign`, 1 or -1, which has no offset.
        static func frame(sign: Double) -> Yaw { Yaw(direction: -sign, turn: -sign) }

        func degrees(angle: Double, rotation: Double) -> Double {
            Angle.normalized((direction * angle + turn * rotation) * 180 / .pi + offset)
        }

        /// As a room that is not turned shows it.
        var unturned: Yaw { Yaw(direction: direction, turn: 0, offset: offset) }

        var words: String {
            "yaw = " + (direction < 0 ? "-angle" : "angle")
                + (turn == 0 ? "" : turn < 0 ? " - rotation" : " + rotation")
                + (offset == 0 ? "" : " + \(Int(offset))°")
        }
    }

    /// A back this close to a wall, in meters, turned at most `backAngle` degrees from it, is against it.
    static let backDistance = 0.10
    static let backAngle = 10.0
    /// A reading leads only when it fits at least this many cabinets, and more than half of them, and at least
    /// `minimumLead` more than every other reading (interpretations).
    static let minimumCabinets = 3
    static let minimumLead = 2

    /// The cabinets with a position in turned rooms, or in the others, before anything is backed onto a wall or slid.
    struct Tally: Equatable {
        var positioned = 0
        /// Those that back onto a wall: all but the islands.
        var toBack = 0
        /// Those whose center is inside their room, by the turn of the position.
        var inside: [Double: Int] = [:]
        /// Those of `toBack` whose back faces the way some wall of the room does, wherever they stand, by yaw.
        var linedUp: [Yaw: Int] = [:]
        /// Those of `toBack` whose back is against a wall, by the turn of the position and yaw.
        var backed: [Double: [Yaw: Int]] = [:]
    }

    enum Verdict: Equatable {
        /// One turn and one yaw lead, and they are what `SignedFrame` reads under this sign, which backs most
        /// cabinets.
        case sign(Double)
        /// One turn and one yaw lead, and no sign of `FurnitureFrame` reads both so: another pair, or a yaw with an
        /// offset.
        case noSign(turn: Double, yaw: Yaw)
        /// Too little evidence: no reading of a part leads. `turns` and `yaws` are those not ruled out, none when too few
        /// cabinets fit any. `signs` are those both parts still allow and that back most cabinets.
        case unsettled(turns: [Double], yaws: [Yaw], signs: [Double])
        case noCabinetInATurnedRoom
    }

    var rooms = 0
    /// Rooms whose `rotation` is not a multiple of a full turn, and those of them with a cabinet.
    var turnedRooms = 0
    var turnedRoomsWithCabinets = 0
    var turned = Tally()
    /// In a room that is not turned every turn is the same, so only a yaw's direction and offset show.
    var unturned = Tally()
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
    /// Furniture whose `symbolId` is written and empty.
    var emptySymbols = 0
    var attributeNames: [String: Int] = [:]
    /// Wall items that are not openings and are named as cabinets, and the keys of their instances' values.
    var wallItems: [String: Int] = [:]
    var wallItemValueKeys: [String: Int] = [:]

    init(planXML data: Data) throws {
        let file = try MagicPlanPlanFile(data: data)
        let found = try MagicPlanImporter(capturedAt: Date()).importPlan(planXML: data).rooms.map(\.extracted.room)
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
            for name in element.attributeNames { attributeNames[Self.printable(attribute: name), default: 0] += 1 }
            if element.symbolID?.isEmpty == true { emptySymbols += 1 }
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
            for key in item.valueKeys { wallItemValueKeys[Self.printable(key: key), default: 0] += 1 }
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
            let tally = Self.tally(
                proposal.feature, at: position, angle: furniture.angle ?? 0, room: room, found: found)
            if isTurned { turned.add(tally) } else { unturned.add(tally) }
            let own = FurnitureFrame.yawDegrees(angle: furniture.angle ?? 0)
            let turn = abs(remainder(proposal.feature.footprint.yawDegrees - own, 360))
            if turn >= 45 { turnedByBacking += 1 }
            if turn >= 135 { turnedAboutByBacking += 1 }
        }
        if isTurned, hasCabinet { turnedRoomsWithCabinets += 1 }
    }

    /// One cabinet under every turn and yaw, at the size `feature` has and where the file places it.
    private static func tally(
        _ feature: FixedFeature, at position: Vec2, angle: Double, room: MagicPlanPlanFile.Room, found: Room
    ) -> Tally {
        let world = found.provenance.worldFromRoom.map { Vec2(x: $0[12], z: $0[14]) } ?? .zero
        let isIsland = feature.kind == .island
        var tally = Tally(positioned: 1, toBack: isIsland ? 0 : 1)
        var box = feature.footprint
        for turn in turns {
            box.center =
                room.origin + SignedFrame.position(position, rotation: room.rotation, sign: turn) - world
            if found.outlinePolygon.contains(box.center) { tally.inside[turn] = 1 }
            guard !isIsland else { continue }
            for yaw in Yaw.all {
                box.yawDegrees = yaw.degrees(angle: angle, rotation: room.rotation)
                let behind = found.walls.filter { box.forward.dot($0.inwardNormal) >= cos(backAngle * .pi / 180) }
                if !behind.isEmpty { tally.linedUp[yaw] = 1 }
                let back = box.backEdge.midpoint
                if behind.contains(where: { $0.segment.distance(to: back) <= backDistance }) {
                    tally.backed[turn, default: [:]][yaw] = 1
                }
            }
        }
        return tally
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

    /// What may be printed of `symbol`, without its edit (decision 583): the whole of it when the table names it, or when
    /// it is a name of the table's with a size and a region (`basecabinet15.us`); else the table's name alone, since
    /// what follows may be the owner's own; else only that it is a library object or a custom type.
    static func printable(_ symbol: String) -> String {
        let name = unedited(symbol).lowercased()
        if MagicPlanFurnitureKinds.isLibrarySymbol(name) { return "library object" }
        if MagicPlanFurnitureKinds.isExact(name) { return name }
        let stem = MagicPlanFurnitureKinds.stem(of: name)
        guard MagicPlanFurnitureKinds.isExact(stem) else { return "custom type" }
        return name.dropFirst(stem.count).wholeMatch(of: /[0-9]{1,3}\.[a-z]{2}/) != nil ? name : stem
    }

    /// The attributes MagicPlan writes on a `<furniture>`.
    private static let knownAttributes: Set = [
        "symbolId", "symbolInstance", "uid", "x", "y", "angle", "width", "depth", "height", "type",
    ]
    /// The keys MagicPlan gives the values of an instance, and the measures' plain names.
    private static let knownKeys: Set = [
        "distanceUnit", "wallItemHeight", "wallItemDistanceToFloor", "ceilingHeight", "width", "depth", "height",
    ]

    static func printable(attribute: String) -> String {
        knownAttributes.contains(attribute) ? attribute : "custom attribute"
    }

    /// `key` when it is one of MagicPlan's; any other may be a form field the owner named.
    static func printable(key: String) -> String { knownKeys.contains(key) ? key : "custom key" }

    // MARK: Verdict

    /// Whether `count` is more than half of `total`.
    private static func isMost(_ count: Int, of total: Int) -> Bool { 2 * count > total }

    /// Those of `readings` that the best one does not lead by `minimumLead`, itself among them, so one leads when it is
    /// alone; none when the best fits fewer than `minimumCabinets` or not most of `total`.
    private static func leaders<Reading>(
        _ readings: [Reading], of total: Int, by count: (Reading) -> Int
    ) -> [Reading] {
        let highest = readings.map(count).max() ?? 0
        guard highest >= minimumCabinets, isMost(highest, of: total) else { return [] }
        return readings.filter { count($0) > highest - minimumLead }
    }

    /// The turns that put the most cabinets inside, in turned rooms.
    var leadingTurns: [Double] {
        Self.leaders(Self.turns, of: turned.positioned) { turned.inside[$0, default: 0] }
    }

    /// The directions and offsets, as yaws with no turn, that back the most cabinets onto a wall in the rooms that are not
    /// turned. Every offset is compared, since on one pair of opposite walls each yaw has an equal of the other direction.
    var leadingUnturned: [Yaw] {
        Self.leaders(Yaw.all.filter { $0.turn == 0 }, of: unturned.toBack, by: backedUnturned)
    }

    /// A yaw's direction as the rooms that are not turned show it, when no reading of the other one is as good.
    var unturnedDirection: Double? {
        let directions = Set(leadingUnturned.map(\.direction))
        return directions.count == 1 ? directions.first : nil
    }

    private func backedUnturned(_ yaw: Yaw) -> Int { unturned.backed[0]?[yaw.unturned] ?? 0 }

    /// The cabinets in turned rooms `yaw` backs onto a wall at the leading turn, the most when several lead.
    private func backedAtBest(_ yaw: Yaw) -> Int {
        leadingTurns.map { turned.backed[$0]?[yaw] ?? 0 }.max() ?? 0
    }

    /// The yaws that fit best in turned rooms, of those the other rooms leave when they rule any out: those that back the
    /// most cabinets at the leading turn, or, when none backs enough, those that line the most up with a wall wherever
    /// they stand. Lining up alone cannot tell a yaw from its opposite or a quarter turn in a rectangular room.
    var leadingYaws: [Yaw] {
        let shown = leadingUnturned
        let yaws = Yaw.all.filter { shown.isEmpty || shown.contains($0.unturned) }
        let backed = Self.leaders(yaws, of: turned.toBack, by: backedAtBest)
        return backed.isEmpty
            ? Self.leaders(yaws, of: turned.toBack) { turned.linedUp[$0, default: 0] } : backed
    }

    /// Over the turned rooms, with what the others show.
    var verdict: Verdict {
        guard turned.positioned > 0 else { return .noCabinetInATurnedRoom }
        let (turns, yaws) = (leadingTurns, leadingYaws)
        let signs = [1.0, -1].filter { sign in
            let yaw = Yaw.frame(sign: sign)
            return turns.contains(sign) && yaws.contains(yaw)
                && Self.isMost(turned.backed[sign]?[yaw] ?? 0, of: turned.toBack)
        }
        guard turns.count == 1, yaws.count == 1, Self.isMost(backedAtBest(yaws[0]), of: turned.toBack) else {
            return .unsettled(turns: turns, yaws: yaws, signs: signs)
        }
        return signs.first.map(Verdict.sign) ?? .noSign(turn: turns[0], yaw: yaws[0])
    }

    // MARK: Words

    private static func words(turn: Double) -> String {
        turn == 0 ? "unturned" : "turned \(words(sign: turn))"
    }

    private static func words(sign: Double) -> String { sign > 0 ? "+1" : "-1" }

    private func insideWords(_ turn: Double) -> String {
        "\(turned.inside[turn, default: 0]) of \(turned.positioned) inside"
    }

    private func backedWords(_ yaw: Yaw) -> String {
        "\(backedAtBest(yaw)) of \(turned.toBack) backed onto a wall"
    }

    /// Which part of `FurnitureFrame`'s reading under `sign` is not `turn` or `yaw`.
    private static func misfit(_ sign: Double, turn: Double, yaw: Yaw) -> String {
        let frame = Yaw.frame(sign: sign)
        let isAngleTurnedSo = yaw.direction == frame.direction && yaw.turn == frame.turn
        if turn == sign, isAngleTurnedSo {
            return "\(words(sign: sign)) fits apart from the offset of \(Int(yaw.offset))°"
        }
        let parts = [turn == sign ? nil : "the position", isAngleTurnedSo ? nil : "the angle"].compactMap { $0 }
        return "\(words(sign: sign)) does not fit \(parts.joined(separator: " or "))"
    }

    private var verdictWords: String {
        switch verdict {
        case .sign(let sign):
            let yaw = Yaw.frame(sign: sign)
            return "verdict: SignedFrame sign \(Self.words(sign: sign)) fits both parts, in turned rooms: "
                + "positions \(Self.words(turn: sign)), \(insideWords(sign)); \(yaw.words), \(backedWords(yaw))"
        case .noSign(let turn, let yaw):
            return "verdict: no SignedFrame sign fits both parts, in turned rooms: positions "
                + "\(Self.words(turn: turn)), \(insideWords(turn)); \(yaw.words), \(backedWords(yaw)); "
                + [1.0, -1].map { Self.misfit($0, turn: turn, yaw: yaw) }.joined(separator: "; ")
        case .unsettled(let turns, let yaws, let signs):
            let position =
                turns.isEmpty
                ? "no turn puts enough of them inside, at best "
                    + "\(turned.inside.values.max() ?? 0) of \(turned.positioned)"
                : turns.map { "\(Self.words(turn: $0)), \(insideWords($0))" }.joined(separator: ", or ")
            let angle =
                turned.toBack == 0
                ? "no cabinet but islands"
                : yaws.isEmpty
                    ? "no yaw lines enough of them up with a wall, at best "
                        + "\(turned.linedUp.values.max() ?? 0) of \(turned.toBack)"
                    : yaws.map { "\($0.words), \(backedWords($0))" }.joined(separator: ", or ")
            let left =
                signs.isEmpty
                ? "no SignedFrame sign is shown to fit"
                : "SignedFrame sign \(signs.map(Self.words(sign:)).joined(separator: " and ")) is not ruled out, "
                    + "nor is any other reading listed"
            return "verdict: too little evidence, in turned rooms: positions: \(position); angles: \(angle); \(left)"
        case .noCabinetInATurnedRoom:
            let others = leadingUnturned.map {
                "\($0.words), \(backedUnturned($0)) of \(unturned.toBack) backed onto a wall"
            }
            return "verdict: too little evidence, no cabinet with a position is in a turned room"
                + (others.isEmpty
                    ? ""
                    : "; the others show only this of the yaw, the rotation apart: " + others.joined(separator: ", or "))
        }
    }

    /// The report, the verdict last.
    var lines: [String] {
        func list(_ counts: [String: Int]) -> [String] {
            counts.sorted { $0.key < $1.key }.map { "  \($0.key) × \($0.value)" }
        }
        var lines = ["cabinet symbols: \(symbols.values.reduce(0, +))"] + list(symbols)
        lines.append("library objects the table does not name: \(unnamedLibraryObjects)")
        lines.append("furniture with an empty symbolId: \(emptySymbols)")
        lines += ["attributes on <furniture>:"] + list(attributeNames)
        lines += ["wall items named as cabinets: \(wallItems.values.reduce(0, +))"] + list(wallItems)
        lines += ["  their value keys:"] + list(wallItemValueKeys).map { "  " + $0 }
        lines.append("cabinet proposals: \(cabinets); without a position: \(withoutPosition)")
        lines.append("proposals with a uid repeated in their room: \(repeatedUIDs)")
        lines.append(
            "under the current reading: turned 45° or more by backing onto a wall: "
                + "\(turnedByBacking), of them 135° or more: \(turnedAboutByBacking); slid in: \(slidIn); "
                + "outside: \(outside)")
        lines.append("rooms: \(rooms); turned: \(turnedRooms); turned with a cabinet: \(turnedRoomsWithCabinets)")
        lines.append(
            "in rooms that are not turned: \(unturned.inside[0, default: 0]) of \(unturned.positioned) inside")
        for yaw in Yaw.all where yaw.turn == 0 {
            lines.append("  \(yaw.words): \(backedUnturned(yaw)) of \(unturned.toBack) backed onto a wall")
        }
        lines.append("in turned rooms, the position:")
        for turn in Self.turns { lines.append("  \(Self.words(turn: turn)): \(insideWords(turn))") }
        lines.append("in turned rooms, the angle, backed at the position that leads:")
        for yaw in Yaw.all {
            lines.append(
                "  \(yaw.words): \(turned.linedUp[yaw, default: 0]) of \(turned.toBack) line up with a wall; "
                    + backedWords(yaw))
        }
        lines.append(verdictWords)
        return lines
    }
}

extension CabinetPlanCounts.Tally {
    fileprivate mutating func add(_ other: Self) {
        positioned += other.positioned
        toBack += other.toBack
        inside.merge(other.inside, uniquingKeysWith: +)
        linedUp.merge(other.linedUp, uniquingKeysWith: +)
        backed.merge(other.backed) { $0.merging($1, uniquingKeysWith: +) }
    }
}
