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
}
