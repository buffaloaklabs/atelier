import AtelierCore
import Foundation
import Testing

@testable import AtelierStudio

/// Fixed objects MagicPlan places, proposed as fixed features on a room update (decision 1045).
struct FeatureProposalsTests {
    private typealias Furniture = SyntheticMagicPlanExport.FurnitureSpec

    /// A 5 × 4 m room at (2, 3) on its floor, with `furniture` and an outlet and a painting among its wall items.
    private func reading(_ furniture: [Furniture], height: Double = 2.5) throws -> (FeatureReading, Room) {
        let export = SyntheticMagicPlanExport(floors: [
            .init(
                floorType: 0, floorName: "Made-up Floor",
                rooms: [
                    .init(
                        type: "Living Room", label: "Made-up Room", origin: Vec2(x: 2, z: 3),
                        points: [Vec2(x: 0, z: 0), Vec2(x: 5, z: 0), Vec2(x: 5, z: 4), Vec2(x: 0, z: 4)],
                        ceilingHeight: height,
                        items: [
                            .init(element: .door, symbolID: "doorhinged", wallIndex: 0, u: 0.5, width: 0.8),
                            .init(element: .door, symbolID: "outlet", wallIndex: 1, u: 0.5, width: 0.1, typeCode: 0),
                            .init(element: .door, symbolID: "painting", wallIndex: 2, u: 0.5, width: 0.6, typeCode: 0),
                        ],
                        furniture: furniture)
                ])
        ])
        let data = Data(export.planXML().utf8)
        let found = try MagicPlanImporter(capturedAt: Date()).importPlan(planXML: data).rooms[0].extracted.room
        return (FeatureReading.read(planXML: data, floor: "Made-up Floor", room: "Made-up Room", found: found), found)
    }

    @Test(arguments: [
        ("fireplace", FixedFeature.Kind.fireplace), ("radiator", .radiator), ("column", .column), ("pillar", .column),
        ("furnace", .other), ("basecabinet", .builtIn), ("kitchenisland", .builtIn), ("counterkitchen", .builtIn),
    ])
    func floorFixturesAreFeatures(symbol: String, kind: FixedFeature.Kind) {
        guard case .feature(let found, _) = MagicPlanFurnitureKinds.entry(for: symbol) else {
            Issue.record("\(symbol) is not a feature")
            return
        }
        #expect(found == kind)
        #expect(MagicPlanFurnitureKinds.isExact(symbol))
    }

    @Test func wallMountedFixturesStayNotPieces() {
        for symbol in ["wallcabinet", "ceilinglight", "toilet", "stove"] {
            guard case .notAPiece = MagicPlanFurnitureKinds.entry(for: symbol) else {
                Issue.record("\(symbol) is not a fixture")
                continue
            }
        }
        #expect(!MagicPlanFurnitureKinds.isExact("basecabinet15.us"))
    }

    @Test func theFurniturePlanListsFeaturesWithFixturesAndAddsNoPiece() throws {
        let rooms = [try fixtureCatalog.room("living-rect").validated()]
        var export = SyntheticMagicPlanExport.row(of: rooms)
        export.floors[0].rooms[0].furniture = [
            .plain("fireplace", width: 1.5, depth: 0.4), .plain("radiator", width: 1.0, depth: 0.2),
            .plain("sofa", width: 2, depth: 0.9),
        ]
        let furniture = try MagicPlanFurniture.read(planXML: Data(export.planXML().utf8))
        let plan = FurnitureImportPlan(furniture: furniture, catalog: [])
        #expect(plan.additions.map(\.kind) == [.sofa])
        #expect(Set(plan.notFurniture.map(\.type)) == ["fireplace", "radiator"])
    }

    @Test func aFeatureIsPlacedRoomRelativeInTheFoundRoomsFrame() throws {
        let (reading, room) = try reading([
            .plain("radiator", width: 1.0, depth: 0.2, height: 0.6, at: Vec2(x: 2.5, z: 3.85), uid: "rad-1")
        ])
        let proposal = try #require(reading.proposals.first)
        #expect(proposal.id == "rad-1")
        #expect(proposal.placement == .placed && proposal.isRecommended && !proposal.isCheckedByDefault)
        #expect(proposal.feature.kind == .radiator && proposal.heightFromFile)
        #expect(abs(proposal.feature.height - 0.6) < 1e-9)
        #expect(proposal.feature.footprint.center.distance(to: Vec2(x: 2.5, z: 3.85)) < 1e-6)
        #expect(proposal.feature.origin == .detected)
        #expect(room.outlinePolygon.contains(proposal.feature.footprint.shape, tolerance: 0.01))
    }

    @Test(arguments: [0.0, 1.0, 3.14159])
    func aFireplaceFacesIntoTheRoomWhateverItsAngle(angle: Double) throws {
        let (reading, room) = try reading([
            .plain("fireplace", width: 1.5, depth: 0.5, at: Vec2(x: 2.5, z: 0.25), angle: angle)
        ])
        let fireplace = try #require(reading.proposals.first).feature
        var probe = room
        probe.fixedFeatures = [
            FixedFeature(
                id: "fireplace-1", kind: .fireplace, footprint: fireplace.footprint, height: fireplace.height,
                blocksFloor: true)
        ]
        #expect(probe.normalized().issues.isEmpty)
    }

    @Test func noHeightTakesTheDefaultAndIsInferred() throws {
        let (reading, _) = try reading([
            Furniture(symbol: "fireplace", width: "1.5000", depth: "0.5000", height: nil, x: "2.5", y: "0.25"),
            Furniture(symbol: "column", width: "0.3000", depth: "0.3000", height: nil, x: "2.5", y: "2"),
        ])
        #expect(reading.proposals.map(\.heightFromFile) == [false, false])
        #expect(abs(reading.proposals[0].feature.height - FeatureDefaults.fireplace) < 1e-9)
        #expect(abs(reading.proposals[1].feature.height - 2.5) < 1e-9)
        #expect(reading.proposals.allSatisfy { $0.feature.origin == .inferred })
    }

    @Test func aMissingOrBadPositionLeavesItUnplaced() throws {
        let (reading, _) = try reading([
            Furniture(symbol: "radiator", width: "1.0", depth: "0.2", x: "nan", y: "1"),
            Furniture(symbol: "radiator", width: "1.0", depth: "0.2", x: "", y: ""),
        ])
        #expect(reading.proposals.map(\.placement) == [.noPosition, .noPosition])
        #expect(reading.proposals.allSatisfy { !$0.isRecommended })
    }

    @Test func aFootprintOutsideTheRoomIsListedUnchecked() throws {
        let (reading, _) = try reading([.plain("radiator", width: 1.0, depth: 0.2, at: Vec2(x: 7, z: 2))])
        #expect(reading.proposals.map(\.placement) == [.outsideRoom])
        #expect(!reading.proposals[0].isRecommended)
    }

    @Test func aStemMatchIsListedUncheckedAndAnUnmappedSymbolIsOnlyCounted() throws {
        let (reading, _) = try reading([
            .plain("basecabinet15.us", width: 0.6, depth: 0.6, at: Vec2(x: 1, z: 2)),
            .plain("madeupplinth", width: 0.5, depth: 0.5, at: Vec2(x: 3, z: 2)),
            .plain("sofa", width: 2, depth: 0.9, at: Vec2(x: 2.5, z: 2)),
            .plain("toilet", width: 0.4, depth: 0.7, at: Vec2(x: 4, z: 2)),
        ])
        #expect(reading.proposals.map(\.symbol) == ["basecabinet15.us"])
        #expect(reading.proposals.map(\.feature.kind) == [.builtIn])
        #expect(reading.proposals.allSatisfy { $0.placement == .placed && !$0.isRecommended && !$0.isExact })
        #expect(reading.others == 1)
    }

    @Test func wallMountedObjectsAreCounted() throws {
        let (reading, _) = try reading([.plain("ceilinglight", width: 0.4, depth: 0.4, at: Vec2(x: 2.5, z: 2))])
        #expect(reading.wallMounted == 3)
        #expect(reading.proposals.isEmpty)
    }
}
