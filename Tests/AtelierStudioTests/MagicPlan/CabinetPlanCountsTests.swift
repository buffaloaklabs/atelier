import AtelierCore
import Foundation
import Testing

@testable import AtelierStudio

/// `CabinetPlanCounts`, the counting behind the owner's check of a plan's cabinets (decision 1373), over made-up plans.
struct CabinetPlanCountsTests {
    private typealias Furniture = SyntheticMagicPlanExport.FurnitureSpec
    private typealias RoomSpec = SyntheticMagicPlanExport.RoomSpec
    private typealias Yaw = CabinetPlanCounts.Yaw

    /// How a made-up plan writes its furniture: `turn` times the room's rotation turns a position, and `yaw` reads an
    /// angle. The inverses are worked out here, apart from `FurnitureFrame`.
    private struct Convention: CustomStringConvertible {
        var turn: Double
        var yaw: Yaw

        var description: String { "position turned \(turn), \(yaw.words)" }

        /// What `FurnitureFrame` reads under each sign, written out.
        static let plus = Convention(turn: 1, yaw: Yaw(direction: -1, turn: -1))
        static let minus = Convention(turn: -1, yaw: Yaw(direction: 1, turn: 1))
        /// The rotation left out of both.
        static let unrotated = Convention(turn: 0, yaw: Yaw(direction: -1, turn: 0))

        static let all = [0.0, 1, -1].flatMap { turn in
            [-1.0, 1].flatMap { direction in
                [0.0, 1, -1].map { Convention(turn: turn, yaw: Yaw(direction: direction, turn: $0)) }
            }
        }

        /// The same convention with angle 0 facing `offset` degrees on from +z.
        func facing(_ offset: Double) -> Convention {
            var convention = self
            convention.yaw.offset = offset
            return convention
        }

        /// The verdict a plan with enough cabinets has: a sign only for the two readings `FurnitureFrame` can make.
        var verdict: CabinetPlanCounts.Verdict {
            switch (turn, yaw.direction, yaw.turn, yaw.offset) {
            case (1, -1, -1, 0): .sign(1)
            case (-1, 1, 1, 0): .sign(-1)
            default: .noSign(turn: turn, yaw: yaw)
            }
        }
    }

    /// Which walls of a made-up kitchen its cabinets stand against.
    private enum Walls: CaseIterable {
        case all, facingZ, facingX, threeOfThem

        /// Where each stands, as parts of the room's size less its distance from the wall, and its yaw.
        func cabinets(_ w: Double, _ d: Double) -> [(center: Vec2, yaw: Double)] {
            let alongZ: [(center: Vec2, yaw: Double)] = [0.2, 0.5, 0.75].flatMap {
                [(Vec2(x: $0 * w, z: 0.32), 0.0), (Vec2(x: $0 * w, z: d - 0.32), 180)]
            }
            let alongX: [(center: Vec2, yaw: Double)] = [0.3, 0.55, 0.8].flatMap {
                [(Vec2(x: 0.32, z: $0 * d), 90.0), (Vec2(x: w - 0.32, z: $0 * d), 270)]
            }
            return switch self {
            case .all: alongZ + alongX
            case .facingZ: alongZ
            case .facingX: alongX
            case .threeOfThem: alongX + alongZ.filter { $0.yaw == 0 }.prefix(1)
            }
        }
    }

    /// `point` turned `radians` clockwise on the page, whose y runs down.
    private func turned(_ point: Vec2, _ radians: Double) -> Vec2 {
        let (c, s) = (cos(radians), sin(radians))
        return Vec2(x: point.x * c - point.z * s, z: point.x * s + point.z * c)
    }

    /// A cabinet that stands at `center` from the room's origin with `yaw` degrees, both in the floor's axes, as a file
    /// of `convention` would write it.
    private func written(
        _ symbol: String, _ center: Vec2, yaw: Double, width: Double = 0.6, depth: Double = 0.6, rotation: Double,
        _ convention: Convention
    ) -> Furniture {
        // yaw = direction × angle + turn × rotation + offset, and direction is its own inverse.
        let angle =
            convention.yaw.direction * ((yaw - convention.yaw.offset) * .pi / 180 - convention.yaw.turn * rotation)
        return .plain(
            symbol, width: width, depth: depth, height: 0.9, at: turned(center, -convention.turn * rotation),
            angle: angle)
    }

    /// A room `size` with a cabinet on each wall, or those of `walls`, and an island. Its outline is turned `outline`
    /// radians clockwise on the page about its origin, a corner unless `isCentered`.
    private func kitchen(
        rotation: Double, _ convention: Convention, size: Vec2 = Vec2(x: 5, z: 4), outline: Double = 0,
        isCentered: Bool = false, x: Double = 0, walls: Walls? = nil
    ) -> RoomSpec {
        let (w, d) = (size.x, size.z)
        let corner = isCentered ? Vec2(x: -w / 2, z: -d / 2) : .zero
        func cabinet(_ symbol: String, _ center: Vec2, yaw: Double, width: Double = 0.6, depth: Double = 0.6)
            -> Furniture
        {
            // A yaw runs counterclockwise from above, against the page's turn.
            written(
                symbol, turned(center + corner, outline), yaw: yaw - outline * 180 / .pi, width: width, depth: depth,
                rotation: rotation, convention)
        }
        let run = walls?.cabinets(w, d).map { cabinet("basecabinet15.us", $0.center, yaw: $0.yaw) }
        return RoomSpec(
            type: "Kitchen", label: "Made-up Kitchen", origin: Vec2(x: 2 + x, z: 3), rotation: rotation,
            points: [Vec2.zero, Vec2(x: w, z: 0), size, Vec2(x: 0, z: d)].map { turned($0 + corner, outline) },
            furniture: (run ?? [
                cabinet("basecabinet15.us", Vec2(x: 0.3 * w, z: 0.32), yaw: 0),
                cabinet("basecabinet18.us", Vec2(x: 0.32, z: d / 2), yaw: 90),
                cabinet("basecabinetdrawers.us", Vec2(x: 0.7 * w, z: d - 0.32), yaw: 180),
                cabinet("basecabinetfiller.us", Vec2(x: w - 0.32, z: 0.625 * d), yaw: 270),
            ]) + [cabinet("islandkitchen", Vec2(x: w / 2, z: d / 2), yaw: 0, width: 1.5, depth: 0.9)])
    }

    private func counts(_ rooms: [RoomSpec]) throws -> CabinetPlanCounts {
        let export = SyntheticMagicPlanExport(floors: [.init(floorType: 0, floorName: "Made-up Floor", rooms: rooms)])
        return try CabinetPlanCounts(planXML: Data(export.planXML().utf8))
    }

    private func lastLine(_ counts: CabinetPlanCounts) -> String { counts.lines.last ?? "" }

    /// Every way to turn a position with every way to read an angle: the two `FurnitureFrame` can read are named, and
    /// each of the others, mixed ones among them, is said to fit no sign.
    @Test(arguments: [0.5, 2.8492, -1.2], [false, true])
    func theConventionAPlanWasWrittenInIsFound(rotation: Double, isOutlineTurned: Bool) throws {
        for convention in Convention.all {
            let counts = try counts([
                kitchen(rotation: rotation, convention, outline: isOutlineTurned ? rotation : 0),
                kitchen(rotation: 0, convention, x: 20),
            ])
            #expect(counts.rooms == 2 && counts.turnedRooms == 1 && counts.turnedRoomsWithCabinets == 1)
            #expect(counts.turned.positioned == 5 && counts.turned.toBack == 4)
            #expect(counts.turned.inside[convention.turn] == 5, "\(convention)")
            #expect(counts.turned.linedUp[convention.yaw] == 4, "\(convention)")
            #expect(counts.turned.backed[convention.turn]?[convention.yaw] == 4, "\(convention)")
            #expect(counts.unturnedDirection == convention.yaw.direction)
            #expect(counts.verdict == convention.verdict, "\(convention)")
            #expect(lastLine(counts).contains("5 of 5 inside") && lastLine(counts).contains("4 of 4 backed"))
        }
    }

    /// Without a room that is not turned, the turned one settles the angle's direction too.
    @Test(arguments: [0.5, 2.8492, -1.2], [false, true])
    func aTurnedRoomAloneIsEnough(rotation: Double, isOutlineTurned: Bool) throws {
        for convention in Convention.all {
            let counts = try counts([kitchen(rotation: rotation, convention, outline: isOutlineTurned ? rotation : 0)])
            #expect(counts.leadingTurns == [convention.turn], "\(convention)")
            #expect(counts.leadingYaws == [convention.yaw], "\(convention)")
        }
    }

    /// Whichever way angle 0 faces, over every convention, with cabinets on four walls, on one pair of opposite walls and
    /// on three, alone or with a room that is not turned: the reading a plan was written in is never ruled out, and no
    /// other is ever named. Four walls are enough to name it, in the turned room or beside it.
    @Test(arguments: [0.5, 2.8492, -1.2], [0.0, 90, 180, 270])
    func noOffsetNamesAWrongReading(rotation: Double, offset: Double) throws {
        for convention in Convention.all.map({ $0.facing(offset) }) {
            for (walls, isOutlineTurned) in Walls.allCases.flatMap({ [($0, false), ($0, true)] }) {
                let room = kitchen(
                    rotation: rotation, convention, outline: isOutlineTurned ? rotation : 0, walls: walls)
                for other in [nil] + Walls.allCases.map(Optional.some) {
                    let beside = other.map { kitchen(rotation: 0, convention, x: 20, walls: $0) }
                    let counts = try counts([room] + (beside.map { [$0] } ?? []))
                    let plan: Comment =
                        "\(convention), \(walls), turned outline \(isOutlineTurned), beside \(other as Any)"
                    #expect(counts.leadingTurns.contains(convention.turn), plan)
                    #expect(counts.leadingYaws.contains(convention.yaw), plan)
                    switch counts.verdict {
                    case .unsettled: #expect(walls != .all && other != .all, plan)
                    case let verdict: #expect(verdict == convention.verdict, plan)
                    }
                }
            }
        }
    }

    /// Cabinets on one pair of opposite walls fit a yaw of each direction, so a room that is not turned settles neither.
    @Test func aGalleyLeavesTheDirectionOpen() throws {
        let half = Convention.plus.facing(180)
        for walls in [Walls.facingZ, .facingX] {
            let counts = try counts([
                kitchen(rotation: 0.5, half, walls: walls), kitchen(rotation: 0, half, x: 20, walls: walls),
            ])
            #expect(counts.unturnedDirection == nil && counts.leadingUnturned.count == 2)
            guard case .unsettled(let turns, let yaws, _) = counts.verdict else {
                Issue.record("\(counts.verdict)")
                continue
            }
            #expect(turns == [1] && yaws.count == 2 && yaws.contains(half.yaw))
        }
    }

    @Test func aPlanFacingTheOtherWayIsGivenItsFormula() throws {
        #expect(
            lastLine(try counts([kitchen(rotation: 0.5, .plus.facing(180))]))
                == "verdict: no FurnitureFrame.sign fits both parts, in turned rooms: positions turned +1, 5 of 5 inside; "
                + "yaw = -angle - rotation + 180°, 4 of 4 backed onto a wall; +1 fits apart from the offset of 180°; "
                + "-1 does not fit the position or the angle")
    }

    /// Two cabinets fit one reading alone, and a third is needed to name it; a lead of one is not enough.
    @Test func aFewCabinetsAreTooLittleEvidence() throws {
        var room = kitchen(rotation: 0.5, .plus)
        room.furniture.removeSubrange(1...2)
        let few = try counts([room])
        #expect(few.verdict == .unsettled(turns: few.leadingTurns, yaws: [], signs: []))
        #expect(lastLine(few).contains("at best 2 of 2"))
        // Two on one wall and one beside it: a yaw of the other direction backs the two.
        let one = kitchen(rotation: 0, .plus, walls: .threeOfThem)
        var narrow = one
        narrow.furniture = Array(one.furniture.filter { $0.angle == one.furniture[0].angle }.prefix(2))
        narrow.furniture.append(one.furniture[6])
        let narrowCounts = try counts([narrow])
        #expect(narrowCounts.unturned.toBack == 3 && narrowCounts.unturnedDirection == nil)
    }

    @Test func aMixedPlanSaysWhichPartFitsNoSign() throws {
        // Positions turned the -1 way, and the yaw -(angle - rotation).
        let mixed = Convention(turn: -1, yaw: Yaw(direction: -1, turn: 1))
        let line = lastLine(try counts([kitchen(rotation: 0.5, mixed)]))
        #expect(
            line == "verdict: no FurnitureFrame.sign fits both parts, in turned rooms: positions turned -1, 5 of 5 "
                + "inside; yaw = -angle + rotation, 4 of 4 backed onto a wall; +1 does not fit the position or the "
                + "angle; -1 does not fit the angle")
        #expect(
            lastLine(try counts([kitchen(rotation: 0.5, .plus)]))
                == "verdict: FurnitureFrame.sign +1 fits both parts, in turned rooms: positions turned +1, 5 of 5 inside; "
                + "yaw = -angle - rotation, 4 of 4 backed onto a wall")
        #expect(
            try counts([kitchen(rotation: 0.5, .unrotated)]).verdict
                == .noSign(turn: 0, yaw: Yaw(direction: -1, turn: 0)))
    }

    /// The readings `FurnitureFrame` really makes are the ones the verdict names.
    @Test(arguments: [1.0, -1]) func aSignIsWhatTheFrameReads(sign: Double) {
        let yaw = Yaw.frame(sign: sign).degrees(angle: 0.3, rotation: 0.5)
        #expect(abs(yaw - FurnitureFrame.yawDegrees(angle: 0.3, rotation: 0.5, sign: sign)) < 1e-9)
    }

    @Test func anUnturnedPlanShowsOnlyTheAnglesDirection() throws {
        let counts = try counts([kitchen(rotation: 0, .plus), kitchen(rotation: 2 * .pi, .plus, x: 20)])
        #expect(counts.turnedRooms == 0 && counts.turned == CabinetPlanCounts.Tally())
        #expect(counts.verdict == .noCabinetInATurnedRoom)
        #expect(counts.unturned.inside[0] == 10 && counts.unturnedDirection == -1)
        #expect(counts.unturned.backed[0]?[Yaw(direction: -1, turn: 0)] == 8)
        #expect(counts.unturned.backed[0]?[Yaw(direction: 1, turn: 0)] == 4)
        #expect(lastLine(counts).contains("too little evidence") && lastLine(counts).contains("8 of 8"))
    }

    /// Turned by half a turn, a position lands in the same place under either sign and a yaw turns to the same angle.
    @Test func aHalfTurnTiesAndOneSignStillFits() throws {
        let half = try counts([kitchen(rotation: .pi, .plus)])
        #expect(
            half.verdict
                == .unsettled(
                    turns: [1, -1],
                    yaws: [
                        Yaw(direction: -1, turn: 1), Yaw(direction: -1, turn: -1),
                        Yaw(direction: -1, turn: 0, offset: 180),
                    ], signs: [1]))
        #expect(lastLine(half).contains("too little evidence"))
        #expect(lastLine(half).hasSuffix("sign +1 is not ruled out, nor is any other reading listed"))
        var island = kitchen(rotation: .pi, .plus)
        island.furniture.removeFirst(4)
        #expect(try counts([island]).verdict == .unsettled(turns: [], yaws: [], signs: []))
        island.furniture += [island.furniture[0], island.furniture[0]]
        #expect(try counts([island]).verdict == .unsettled(turns: [1, -1], yaws: [], signs: []))
    }

    /// In a square room turned a quarter turn every yaw lines up with some wall, and only where a cabinet stands tells
    /// them apart. The turn may still be the rotation's or an offset, which a room that is not turned settles.
    @Test func aSquareRoomIsNotFooledByAQuarterTurn() throws {
        for convention in [Convention.plus, .minus] {
            let square = kitchen(rotation: .pi / 2, convention, size: Vec2(x: 4, z: 4))
            let alone = try counts([square])
            #expect(Yaw.all.allSatisfy { alone.turned.linedUp[$0] == 4 })
            #expect(alone.leadingTurns == [convention.turn])
            #expect(alone.leadingYaws.count == 3 && alone.leadingYaws.contains(convention.yaw))
            #expect(try counts([square, kitchen(rotation: 0, convention, x: 20)]).verdict == .sign(convention.turn))
        }
    }

    /// About its center, a square room turned a quarter turn looks the same: no reading may be named.
    @Test func aSquareRoomTurnedAboutItsCenterTies() throws {
        var room = kitchen(rotation: .pi / 2, .plus, size: Vec2(x: 4, z: 4), isCentered: true)
        room.furniture = [(0.0, Vec2(x: 0, z: -1.68)), (90, Vec2(x: -1.68, z: 0)), (180, Vec2(x: 0, z: 1.68))].map {
            written("basecabinet15.us", $0.1, yaw: $0.0, rotation: .pi / 2, .plus)
        }
        let counts = try counts([room])
        guard case .unsettled(let turns, let yaws, _) = counts.verdict else {
            Issue.record("\(counts.verdict)")
            return
        }
        #expect(turns == [0, 1, -1] && yaws.count > 1)
    }

    /// Angles that fit no reading leave the sign unnamed, though the positions fit one.
    @Test func anglesNoWallHasNameNoSign() throws {
        var room = kitchen(rotation: 0.5, .plus)
        room.furniture = room.furniture.map { spec in
            var spec = spec
            spec.angle = "0.3000"
            return spec
        }
        let counts = try counts([room])
        #expect(counts.verdict == .unsettled(turns: [1], yaws: [], signs: []))
        #expect(lastLine(counts).contains("no yaw lines enough of them up with a wall"))
    }

    @Test func whatTheReadingChangesIsCounted() throws {
        #expect(FurnitureFrame.sign == 1)
        func cabinet(_ center: Vec2, yaw: Double) -> Furniture {
            written("basecabinet15.us", center, yaw: yaw, rotation: 0.5, .plus)
        }
        var room = kitchen(rotation: 0.5, .plus)
        var repeated = cabinet(Vec2(x: 2.5, z: 0.3), yaw: 0)
        repeated.uid = "mu-twice"
        var unplaced = cabinet(Vec2(x: 2.5, z: 0.3), yaw: 0)
        unplaced.x = "nan"
        room.furniture = [
            cabinet(Vec2(x: 1, z: 0.3), yaw: 0), cabinet(Vec2(x: 2, z: 0.3), yaw: 90),
            cabinet(Vec2(x: 3, z: 0.3), yaw: 180), cabinet(Vec2(x: 4, z: 0.27), yaw: 0),
            cabinet(Vec2(x: 2.5, z: -0.5), yaw: 0), repeated, repeated, unplaced,
        ]
        let counts = try counts([room])
        #expect(counts.cabinets == 8 && counts.withoutPosition == 1)
        #expect(counts.turnedByBacking == 2 && counts.turnedAboutByBacking == 1)
        #expect(counts.slidIn == 1 && counts.outside == 1 && counts.repeatedUIDs == 1)
    }

    @Test func onlyNamesMagicPlanGaveArePrinted() throws {
        let uuid = "00000000-0000-4000-8000-00000000000c"
        var room = kitchen(rotation: 0.5, .plus)
        room.furniture += [
            .plain("basecabinet15.us@edit:\(uuid)", width: 0.6, depth: 0.6),
            .plain("furniture-\(uuid)", width: 0.6, depth: 0.6),
            .plain("furniture-5bbc6918-1cd7-43b3-9bce-7023fa57b60d", width: 0.6, depth: 0.3),
            .plain("tallcabinet24.us", width: 0.6, depth: 0.6), .plain("wallcabinet.marie", width: 0.6, depth: 0.3),
            .plain("Someone's cabinet", width: 0.6, depth: 0.6),
            .plain("tvcabinet", width: 1.2, depth: 0.4), .plain("armchair", width: 0.8, depth: 0.8),
        ]
        room.items = [
            .init(element: .door, symbolID: "wallcabinet24.us", wallIndex: 0, u: 0.5, width: 0.6, height: 0.7),
            .init(element: .door, symbolID: "outlet", wallIndex: 0, u: 0.8, width: 0.1),
        ]
        let counts = try counts([room])
        #expect(
            counts.symbols == [
                "basecabinet15.us": 2, "basecabinet18.us": 1, "basecabinetdrawers": 1, "basecabinetfiller": 1,
                "islandkitchen": 1, "wallcabinet": 1, "library object": 1, "custom type": 2,
            ])
        #expect(counts.unnamedLibraryObjects == 1)
        #expect(counts.wallItems == ["wallcabinet24.us": 1])
        #expect(counts.wallItemValueKeys == ["distanceUnit": 1, "wallItemHeight": 1])
        #expect(counts.attributeNames["angle"] == 13 && counts.attributeNames["symbolInstance"] == 13)
        let text = counts.lines.joined(separator: "\n")
        for hidden in ["Made-up", "Kitchen", "Someone", "marie", "@edit", uuid, "5bbc6918", "F-1-", "0.9000", "2.5"] {
            #expect(!text.contains(hidden), "\(hidden) is printed")
        }
    }

    /// The owner's names of attributes are a count, and a symbol left empty is one too, never a blank line.
    @Test func unknownAttributesAndEmptySymbolsAreCounted() throws {
        let export = SyntheticMagicPlanExport(floors: [
            .init(floorType: 0, floorName: "Made-up Floor", rooms: [kitchen(rotation: 0.5, .plus)])
        ])
        let plain = try CabinetPlanCounts(planXML: Data(export.planXML().utf8))
        #expect(plain.emptySymbols == 0 && plain.lines.contains("furniture with an empty symbolId: 0"))
        var left = 2
        let text = export.planXML().replacing("<furniture ", with: "<furniture mariesNote=\"1\" ")
        let pieces = text.components(separatedBy: "<furniture ")
        let odd = pieces.dropFirst().reduce(pieces[0]) { text, piece in
            left -= 1
            return text + (left >= 0 ? "<furniture symbolId=\"\" " : "<furniture ") + piece
        }
        let counts = try CabinetPlanCounts(planXML: Data(odd.utf8))
        #expect(counts.emptySymbols == 2)
        #expect(counts.attributeNames["custom attribute"] == 5 && counts.attributeNames["angle"] == 5)
        #expect(counts.attributeNames["symbolId"] == 2)
        #expect(counts.lines.contains("furniture with an empty symbolId: 2"))
        #expect(!counts.lines.contains { $0.contains("maries") || $0.hasPrefix("   ×") })
    }

    @Test(arguments: [
        ("counterkitchen2", "counterkitchen2"), ("BaseCabinet15.us", "basecabinet15.us"),
        ("basecabinet15.us@edit:1", "basecabinet15.us"), ("wallcabinet.marie", "wallcabinet"),
        ("wallcabinet15.marie", "wallcabinet"), ("wallcabinet20190412.us", "wallcabinet"),
        ("wallcabinet15", "wallcabinet"), ("mariecabinet15.us", "custom type"), ("wallcabinet.marie.us", "custom type"),
        ("cabinetmarie", "custom type"), ("furniture-00000000-0000-4000-8000-00000000000c", "library object"),
    ])
    func aTypeTheOwnerNamedIsNeverPrinted(symbol: String, printed: String) {
        #expect(CabinetPlanCounts.printable(symbol) == printed)
    }

    @Test(arguments: [
        ("wallItemHeight", "wallItemHeight"), ("height", "height"), ("mariesNote", "custom key"),
        ("Marie's cabinet", "custom key"),
        ("marie_note", "custom key"), ("Marie", "custom key"), ("marie.note", "custom key"), ("", "custom key"),
    ])
    func aKeyIsPrintedOnlyWhenItIsMagicPlans(key: String, printed: String) {
        #expect(CabinetPlanCounts.printable(key: key) == printed)
    }
}
