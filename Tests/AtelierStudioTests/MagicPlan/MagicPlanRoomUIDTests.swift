import AtelierCore
import Foundation
import Testing

@testable import AtelierStudio

/// The importer records each room's `floorRoom` uid as `Room.sourceUID` (decision 1040).
struct MagicPlanRoomUIDTests {
    private let importer = MagicPlanImporter(capturedAt: Date(timeIntervalSince1970: 1_790_000_000))

    @Test func eachRoomCarriesItsFloorRoomsUID() throws {
        let rooms = [
            try fixtureCatalog.room("living-rect").validated(), try fixtureCatalog.room("bedroom-rect").validated(),
        ]
        let xml = SyntheticMagicPlanExport.row(of: rooms).planXML()
        let file = try MagicPlanPlanFile(data: Data(xml.utf8))
        let result = try importer.importPlan(planXML: Data(xml.utf8))
        let uids = result.rooms.map(\.extracted.room.sourceUID)
        #expect(uids == file.floors[0].rooms.map { Optional($0.uid) })
        #expect(Set(uids.compactMap { $0 }).count == 2)
        for found in result.rooms {
            let room = try found.extracted.room.validated()
            #expect(room.schemaVersion == 8)
        }
    }

    @Test(arguments: ["", " uid=\"\""])
    func aRoomWithoutAUIDHasNone(attribute: String) throws {
        let xml = """
            <?xml version="1.0" encoding="UTF-8"?>
            <plan mpVersion="1">
              <floor floorType="0" uid="f">
                <floorRoom\(attribute) x="0" y="0" type="Living Room">
                  <point interior_x="0" interior_y="0"/><point interior_x="4" interior_y="0"/>
                  <point interior_x="4" interior_y="3"/><point interior_x="0" interior_y="3"/>
                  <door symbolId="doorhinged" point="0" u="0.5" width="0.8"/>
                </floorRoom>
              </floor>
            </plan>
            """
        let result = try importer.importPlan(planXML: Data(xml.utf8))
        #expect(result.rooms.count == 1)
        #expect(result.rooms[0].extracted.room.sourceUID == nil)
    }
}
