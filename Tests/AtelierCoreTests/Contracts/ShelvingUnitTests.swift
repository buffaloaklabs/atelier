import Foundation
import Testing

@testable import AtelierCore

/// `FurnitureKind.shelvingUnit`: open shelving that is not a bookcase, used as a bookshelf is (decision 836).
struct ShelvingUnitTests {
    /// A plain 4 × 5 room with `Samples.room`'s hinged door on `wall-4` and nothing else, validated.
    static func plainRoom() throws -> Room {
        let door = try #require(Samples.room.openings.first { $0.id == "door-1" })
        return try makeRoom(
            outline: [Vec2(x: 0, z: 0), Vec2(x: 0, z: 5), Vec2(x: 4, z: 5), Vec2(x: 4, z: 0)], openings: [door]
        ).validated()
    }

    @Test func itsSizeAndFlags() {
        let kind = FurnitureKind.shelvingUnit
        let size = kind.typicalSize
        #expect(size.width == 0.4...2.0 && size.depth == 0.25...0.5 && size.height == 0.4...2.2)
        #expect(kind.rawValue == "shelvingUnit")
        #expect(kind.wantsWallAnchoring && kind.hasFront && kind.occupiesFloor && !kind.isSeating)
        #expect(MountedPlacement.surfaceKinds.contains(kind))
        #expect(StorageTendencies.caseKinds.contains(kind))
        #expect(SofaBackToEntryRule.screenKinds.contains(kind))
        #expect(FrontIsOpenRule.key(for: kind) == FrontIsOpenRule.key(for: .bookshelf))
        #expect(FrontIsOpenRule.useDepth(of: kind, .standard) == FrontIsOpenRule.useDepth(of: .bookshelf, .standard))
        #expect(FrontIsOpenRule.knee(of: kind, .standard) == FrontIsOpenRule.knee(of: .bookshelf, .standard))
    }

    /// `plainRoom` with one piece of shelving backed onto the wall at x = 0, then standing free in the middle: in both
    /// places the layout is valid, and every rule finds of a shelving unit what it finds of a bookshelf of the same
    /// size.
    @Test(arguments: [(Vec2(x: 0.175, z: 3.5), 90.0), (Vec2(x: 2, z: 2.5), 90.0)])
    func aShelvingUnitIsEvaluatedAsABookshelfIs(position: Vec2, yawDegrees: Double) throws {
        let room = try Self.plainRoom()
        func report(_ kind: FurnitureKind) throws -> RuleReport {
            let item = PlacedItem(
                id: "shelf-1", kind: kind, name: "shelf-1", size: ItemSize(width: 1.0, depth: 0.35, height: 1.8),
                position: position, yawDegrees: yawDegrees, elevation: 0, mount: .floor, locked: false,
                placedBy: .designer, zoneID: nil, rationale: nil)
            let layout = try makeLayout(items: [item]).validated(in: room)
            return RuleCatalog.standard.evaluate(room: room, layout: layout)
        }
        let shelving = try report(.shelvingUnit)
        let bookshelf = try report(.bookshelf)
        #expect(shelving.isValid && bookshelf.isValid)
        #expect(shelving.softScore == bookshelf.softScore)
        #expect(shelving.findings == bookshelf.findings)
        let front = try #require(shelving.findings("frontIsOpen").first { $0.itemIDs == ["shelf-1"] })
        #expect(front.measurements.first?.key == "clearAheadOfShelf")
        let anchoring = try #require(shelving.findings("wallAnchoring").first { $0.itemIDs == ["shelf-1"] })
        #expect(anchoring.score == (position.x < 1 ? 1 : 0))
    }

    /// A shelving unit counts among the tall pieces only when its top passes `tallPieceHeight`.
    @Test(arguments: [0.6, 1.8])
    func onlyATallShelvingUnitIsTall(height: Double) throws {
        let room = try PreparedRoom(Self.plainRoom())
        let item = PlacedItem(
            id: "shelf-1", kind: .shelvingUnit, name: "shelf-1",
            size: ItemSize(width: 1.0, depth: 0.35, height: height),
            position: Vec2(x: 0.175, z: 3.5), yawDegrees: 90, elevation: 0, mount: .floor, locked: false,
            placedBy: .designer, zoneID: nil, rationale: nil)
        let readings = TendencyReadings.measure(makeLayout(items: [item]), in: room)
        #expect(readings[.tallPieces] == (height > RuleConstants.standard.tallPieceHeight ? 1 : 0))
    }
}
