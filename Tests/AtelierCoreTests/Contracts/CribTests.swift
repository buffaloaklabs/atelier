import Foundation
import Testing

@testable import AtelierCore

/// `FurnitureKind.crib`: sized as a bed is, reached from one long side, judged on that side alone (decision 837).
struct CribTests {
    @Test func itsSizeAndFlags() {
        let kind = FurnitureKind.crib
        let size = kind.typicalSize
        #expect(size.width == 0.6...0.85 && size.depth == 1.0...1.5 && size.height == 0.8...1.15)
        // The bed's convention: width across, depth head to foot, the long side.
        #expect(size.depth.lowerBound > size.width.upperBound)
        #expect(kind.rawValue == "crib")
        #expect(kind.wantsWallAnchoring && kind.hasFront && kind.occupiesFloor && !kind.isSeating)
        #expect(!PendantHeadClearanceRule.exempts(kind))
        #expect(!MountedPlacement.surfaceKinds.contains(kind))
    }

    /// `ShelvingUnitTests.plainRoom` with one piece of `kind`, 0.75 by 1.35 m by default, its head on the wall at x = 0,
    /// facing +x.
    static func layout(_ kind: FurnitureKind, width: Double = 0.75) throws -> (Room, Layout) {
        let room = try ShelvingUnitTests.plainRoom()
        let item = PlacedItem(
            id: "sleeper-1", kind: kind, name: "sleeper-1", size: ItemSize(width: width, depth: 1.35, height: 0.9),
            position: Vec2(x: 0.675, z: 3.5), yawDegrees: 90, elevation: 0, mount: .floor, locked: false,
            placedBy: .designer, zoneID: nil, rationale: nil)
        return (room, try makeLayout(items: [item]).validated(in: room))
    }

    /// A crib validates, stands against its wall as a bed does, and `bedSideAccess` reads its one side exactly as a
    /// narrow bed's, with no foot reading.
    @Test func aCribIsJudgedOnItsOneSide() throws {
        let (room, crib) = try Self.layout(.crib)
        let (_, bed) = try Self.layout(.bed)
        let cribReport = RuleCatalog.standard.evaluate(room: room, layout: crib)
        let bedReport = RuleCatalog.standard.evaluate(room: room, layout: bed)
        #expect(cribReport.isValid && bedReport.isValid)
        let cribSide = try #require(cribReport.findings("bedSideAccess").first)
        let bedSide = try #require(bedReport.findings("bedSideAccess").first)
        #expect(cribSide.itemIDs == ["sleeper-1"])
        #expect(cribSide.measurements.map(\.key) == ["sideClearance"])
        #expect(bedSide.measurements.map(\.key) == ["sideClearance", "footClearance"])
        #expect(cribSide.measurements[0] == bedSide.measurements[0])
        #expect(cribReport.findings("wallAnchoring") == bedReport.findings("wallAnchoring"))
        #expect(try #require(cribReport.findings("wallAnchoring").first).score == 1)
    }

    /// A crib wider than `wideBedWidth` still has one access point, where a bed that wide has two.
    @Test func aCribHasOneAccessPointWhateverItsWidth() throws {
        let width = RuleConstants.standard.wideBedWidth + 0.1
        let (room, crib) = try Self.layout(.crib, width: width)
        let (_, bed) = try Self.layout(.bed, width: width)
        #expect(RuleContext(room: room, layout: crib).accessPoints.filter { $0.itemID == "sleeper-1" }.count == 1)
        #expect(RuleContext(room: room, layout: bed).accessPoints.filter { $0.itemID == "sleeper-1" }.count == 2)
    }
}
