import AtelierCore
import Foundation
import Testing

@testable import AtelierStudio

/// The made-up before and after plans of a room (decision 1048).
struct SyntheticMagicPlanUpdateTests {
    private let importer = MagicPlanImporter(capturedAt: Date(timeIntervalSince1970: 1_790_000_000))

    private func rooms() throws -> (before: Room, after: Room, afterXML: Data) {
        let pair = try SyntheticMagicPlanUpdate.pair(of: try fixtureCatalog.room("living-rect").validated())
        let before = try importer.importPlan(planXML: Data(pair.before.planXML().utf8)).rooms[0]
        let afterXML = Data(pair.after.planXML().utf8)
        let after = try importer.importPlan(planXML: afterXML).rooms[0]
        #expect(before.issues.isEmpty && after.issues.isEmpty)
        return (before.extracted.room, after.extracted.room, afterXML)
    }

    @Test func bothPlansImportWithTheRoomsUID() throws {
        let (before, after, _) = try rooms()
        #expect(before.sourceUID == SyntheticMagicPlanUpdate.roomUID)
        #expect(after.sourceUID == SyntheticMagicPlanUpdate.roomUID)
        #expect(before.name == "Made-up Living" && after.name == "Made-up Living")
    }

    @Test func theAfterRoomHoldsEachChange() throws {
        let (before, after, xml) = try rooms()
        #expect(before.outline.count == 4 && after.outline.count == 6)
        #expect(abs(after.ceilingHeight - before.ceilingHeight - 0.05) < 1e-9)
        // The frames: the after room's minimum corner is 4 cm further west on the floor.
        let shift =
            try #require(after.provenance.worldFromRoom)[12] - (try #require(before.provenance.worldFromRoom)[12])
        #expect(abs(shift + 0.04) < 1e-9)
        let beforeUIDs = Set(before.openings.compactMap(\.sourceUID))
        let afterUIDs = Set(after.openings.compactMap(\.sourceUID))
        #expect(beforeUIDs.count == 3 && afterUIDs.count == 3)
        #expect(beforeUIDs.subtracting(afterUIDs).count == 1)
        #expect(afterUIDs.subtracting(beforeUIDs) == ["a17e00ff.000000ff"])
        #expect(after.openings.filter { $0.kind == .window }.count == 1)
        #expect(after.openings.filter { $0.kind == .door }.count == 2)
        let reading = FeatureReading.read(planXML: xml, floor: "Made-up Floor", room: "Made-up Living", found: after)
        #expect(reading.proposals.map(\.feature.kind) == [.fireplace, .radiator])
        #expect(reading.proposals.allSatisfy { $0.isRecommended && !$0.isCheckedByDefault })
        #expect(reading.wallMounted == 1)
        let furniture = try MagicPlanFurniture.read(planXML: xml)
        #expect(FurnitureImportPlan(furniture: furniture, catalog: []).additions.map(\.kind) == [.sofa, .armchair])
    }

    /// The floor type changes in the plain pair; the pair with cabinets has none, as before (decision 1390).
    @Test func thePlainPairChangesItsFloorType() throws {
        let (before, after, _) = try rooms()
        #expect(before.surfaces == RoomSurfaces(floor: MagicPlanFloorTypes.finish(for: "Tile")))
        #expect(after.surfaces == RoomSurfaces(floor: MagicPlanFloorTypes.finish(for: "Hardwood")))
        let pair = try SyntheticMagicPlanUpdate.pair(
            of: try fixtureCatalog.room("living-rect").validated(), cabinets: true)
        let suite = SyntheticMagicPlanUpdate.closetPair()
        for export in [pair.before, pair.after, suite.before, suite.after] {
            #expect(!export.planXML().contains("Floor Type"))
        }
    }

    @Test func theOutputIsTheSameEachTime() throws {
        let room = try fixtureCatalog.room("living-rect").validated()
        let first = try SyntheticMagicPlanUpdate.pair(of: room)
        let second = try SyntheticMagicPlanUpdate.pair(of: room)
        #expect(first.before.planXML() == second.before.planXML())
        #expect(first.after.planXML() == second.after.planXML())
    }

    @Test func cabinetsAreAddedOnlyWhenAskedFor() throws {
        typealias UID = SyntheticMagicPlanUpdate.CabinetUID
        let room = try fixtureCatalog.room("living-rect").validated()
        let plain = try SyntheticMagicPlanUpdate.pair(of: room)
        #expect(!(plain.before.planXML() + plain.after.planXML()).contains("basecabinet"))
        let pair = try SyntheticMagicPlanUpdate.pair(of: room, cabinets: true)
        func uids(_ export: SyntheticMagicPlanExport) throws -> [String?] {
            let data = Data(export.planXML().utf8)
            let found = try importer.importPlan(planXML: data).rooms
            #expect(found[0].issues.isEmpty)
            let cabinets = FeatureReading.read(planXML: data, rooms: found)[0].proposals
                .filter { $0.feature.kind == .baseCabinet }
            #expect(cabinets.allSatisfy { $0.placement == .placed && $0.slid == nil })
            return cabinets.map(\.feature.sourceUID)
        }
        #expect(try uids(pair.before) == [UID.kept, UID.moved, UID.gone])
        #expect(try uids(pair.after) == [UID.kept, UID.moved, UID.added])
    }

    @Test func anotherShapeIsRefused() throws {
        #expect(throws: SyntheticMagicPlanUpdate.PairError.notARectangle) {
            _ = try SyntheticMagicPlanUpdate.pair(of: try fixtureCatalog.room("living-l-shaped").validated())
        }
    }

    @Test func theSampleLayoutsValidateInTheBeforeRoom() throws {
        let (before, _, _) = try rooms()
        let layouts = SyntheticMagicPlanUpdate.sampleLayouts(for: before)
        #expect(layouts.map(\.name) == ["good", "reading-corner", "blocked-corner"])
        let prepared = try PreparedRoom(before)
        for (name, layout) in layouts {
            let valid = try layout.validated(in: before)
            let report = RuleCatalog.standard.evaluate(prepared: prepared, layout: valid, mode: .hardOnly)
            #expect(report.isValid, "\(name)")
        }
    }

    // MARK: Closets (decision 1464)

    private func suites() throws -> (before: [MagicPlanImport.Found], after: [MagicPlanImport.Found]) {
        let pair = SyntheticMagicPlanUpdate.closetPair()
        return (
            try importer.importPlan(planXML: Data(pair.before.planXML().utf8)).rooms,
            try importer.importPlan(planXML: Data(pair.after.planXML().utf8)).rooms
        )
    }

    /// The before plan's suite with its three closets, as adding it to a house attaches them.
    private func suiteWithClosets() throws -> Room {
        let suite = try suites().before[0]
        return try suite.adjoining.reduce(suite.extracted.room) { room, proposal in
            try room.answering(.addCloset(proposal.closet, door: nil))
        }
    }

    @Test func theClosetPairImports() throws {
        let (before, after) = try suites()
        #expect((before + after).allSatisfy { $0.issues.isEmpty })
        #expect(before[0].extracted.room.name == "Made-up Suite" && after[0].extracted.room.name == "Made-up Suite")
        #expect(before[0].extracted.room.sourceUID == SyntheticMagicPlanUpdate.closetSuiteUID)
        #expect(after[0].extracted.room.sourceUID == SyntheticMagicPlanUpdate.closetSuiteUID)
        #expect(
            before[0].adjoining.map(\.closet.name) == [
                "Made-up Linen Closet", "Made-up Walk-in", "Made-up Coat Closet",
            ])
        #expect(
            after[0].adjoining.map(\.closet.name) == ["Made-up Linen Closet", "Made-up Walk-in", "Made-up Pantry"])
        let all = before[0].adjoining + after[0].adjoining
        #expect(all.allSatisfy { $0.recognized && !$0.ceilingUnconfirmed && $0.closet.openingIDs.count == 1 })
        #expect(all.allSatisfy { abs($0.gap - 0.12) < 1e-6 })
        func uids(_ rooms: [MagicPlanImport.Found]) -> [String?] { rooms[0].adjoining.map(\.closet.sourceUID) }
        #expect(uids(before).prefix(2) == uids(after).prefix(2) && Set(uids(before) + uids(after)).count == 4)
        // The coat closet's door is still there, and the pantry's is new.
        func doors(_ rooms: [MagicPlanImport.Found]) -> Set<String> {
            Set(rooms[0].extracted.room.openings.compactMap(\.sourceUID))
        }
        #expect(doors(before).count == 4 && doors(after).count == 5 && doors(before).isSubset(of: doors(after)))

        func span(_ closet: Closet) -> (x: [Double], depth: Double) {
            let (xs, zs) = (closet.outline.map(\.x), closet.outline.map(\.z))
            return ([xs.min() ?? 0, xs.max() ?? 0], (zs.max() ?? 0) - (zs.min() ?? 0))
        }
        func near(_ closet: Closet, _ x: [Double], _ depth: Double) -> Bool {
            let span = span(closet)
            return zip(span.x, x).allSatisfy { abs($0 - $1) < 1e-4 } && abs(span.depth - depth) < 1e-4
        }
        #expect(near(before[0].adjoining[0].closet, [0.4, 1.6], 0.61))
        #expect(near(before[0].adjoining[1].closet, [2.0, 4.6], 1.6))
        #expect(near(before[0].adjoining[2].closet, [4.9, 6.1], 0.61))
        #expect(near(after[0].adjoining[0].closet, [0.6, 1.8], 0.61))
        #expect(near(after[0].adjoining[1].closet, [2.0, 4.6], 2.0))
        #expect(near(after[0].adjoining[2].closet, [6.5, 7.7], 0.61))
    }

    @Test func theDrawnClosetGoesBehindTheEastWall() throws {
        let room = try suiteWithClosets().answering(
            SyntheticMagicPlanUpdate.drawnCloset(in: try suiteWithClosets())
        ).validated()
        let drawn = try #require(room.closets?.last)
        #expect(room.closets?.count == 4 && drawn.sourceUID == nil && drawn.origin == .annotated)
        #expect(room.closetCeilingIssue(drawn.id) == nil)
        #expect(room.openings.last?.sourceUID == nil && drawn.openingIDs == [room.openings.last?.id])
    }

    @Test func theClosetLayoutsStandInTheirClosets() throws {
        let room = try suiteWithClosets().validated()
        let layouts = SyntheticMagicPlanUpdate.closetLayouts(for: room)
        #expect(layouts.map(\.name) == ["good", "coats"])
        for (layout, closet) in zip(layouts, ["Made-up Walk-in", "Made-up Coat Closet"]) {
            let valid = try layout.layout.validated(in: room)
            let report = RuleCatalog.standard.evaluate(room: room, layout: valid)
            #expect(report.isValid, "\(layout.name): \(report.hardFailureCount)")
            let holding = ClosetRegions.split(valid, in: room).closets.filter { !$0.items.isEmpty }
            #expect(holding.map { room.closet($0.closetID)?.name } == [closet])
        }
    }
}
