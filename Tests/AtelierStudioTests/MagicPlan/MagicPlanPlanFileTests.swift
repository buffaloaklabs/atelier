import AtelierCore
import Foundation
import Testing

@testable import AtelierStudio

/// `MagicPlanPlanFile`: MagicPlan's `plan.xml`, read for what the importer needs (decision 353). Every file here is
/// made up in the test.
struct MagicPlanPlanFileTests {
    private func read(_ xml: String) throws -> MagicPlanPlanFile {
        try MagicPlanPlanFile(data: Data(xml.utf8))
    }

    private let square = """
        <point interior_x="0" interior_y="0"/><point interior_x="4" interior_y="0"/>
        <point interior_x="4" interior_y="3"/><point interior_x="0" interior_y="3"/>
        """

    @Test func floorsAndRoomsAreRead() throws {
        let file = try read(
            """
            <plan name="Made-up House" deviceName="Made-up Device" mpVersion="2026.45.0" interiorWallWidth="0.12" \
            exteriorWallWidth="0.25">
            <floor floorType="-1" uid="f1"/>
            <floor floorType="0" uid="f2">
              <symbolInstance id="floor" uid="s1"><values><value key="ceilingHeight">2.5</value>\
            <value key="floorName">Made-up Floor</value></values></symbolInstance>
              <floorRoom uid="r1" x="2" y="1" rotation="1.5708" type="Living Room">\(square)</floorRoom>
            </floor>
            <floor floorType="-52" uid="f3"/>
            </plan>
            """)
        #expect(file.mpVersion == "2026.45.0")
        #expect(file.interiorWallWidth == 0.12 && file.exteriorWallWidth == 0.25)
        #expect(file.floors.map(\.position) == [1, 2, 3])
        #expect(file.floors.map(\.floorType) == [-1, 0, -52])
        #expect(file.floors.map(\.name) == [nil, "Made-up Floor", nil])
        #expect(file.floors[1].ceilingHeight == 2.5)
        let room = try #require(file.floors[1].rooms.first)
        #expect(room.origin == Vec2(x: 2, z: 1))
        #expect(room.rotation == 1.5708)
        #expect(room.type == "Living Room" && room.label == nil)
        #expect(room.points == [Vec2(x: 0, z: 0), Vec2(x: 4, z: 0), Vec2(x: 4, z: 3), Vec2(x: 0, z: 3)])
    }

    @Test func theRepeatedRoomIsNotRead() throws {
        let file = try read(
            """
            <plan mpVersion="1" interiorWallWidth="0.12" exteriorWallWidth="0.25"><floor floorType="0" uid="f">
            <floorRoom uid="r" x="0" y="0" rotation="0" type="Bedroom">\(square)<label>Made-up Den</label>
            <values><value key="ceilingHeight">2.6</value></values>
            <aggregationLastValidRoom uid="r" x="0" y="0" type="Bedroom">
              <point interior_x="9" interior_y="9"/><label>Other</label>
              <values><value key="ceilingHeight">3.3</value></values>
              <door symbolId="doorhinged" point="0" u="0.5" width="0.8"/>
            </aggregationLastValidRoom>
            </floorRoom></floor></plan>
            """)
        let room = try #require(file.floors.first?.rooms.first)
        #expect(room.points.count == 4)
        #expect(room.label == "Made-up Den")
        #expect(room.ceilingHeight == 2.6)
        #expect(room.items.isEmpty)
    }

    @Test func wallItemsAreCollectedWithTheirValues() throws {
        let file = try read(
            """
            <plan mpVersion="1" interiorWallWidth="0.12" exteriorWallWidth="0.25"><floor floorType="0" uid="f">
            <symbolInstance id="W-1-0" uid="a1.b2" symbol="doorhinged"><values>\
            <value key="wallItemHeight">2.1</value></values></symbolInstance>
            <floorRoom uid="r" x="0" y="0" rotation="0" type="Bedroom">\(square)
            <door symbolId="doorhinged" point="2" u="0.25" width="0.81" orientation="3" symbolInstance="W-1-0" \
            autoCreated="1" timestamp="1790000000.25" type="1"/>
            <door symbolId="outlet" point="1" u="0.5" width="0.1" type="0"/>
            <window symbolId="windowhung" point="1" u="0.3" width="1.0"/>
            <wideOpening symbolId="dooropening" point="0" u="0.5" width="4.9"/>
            </floorRoom></floor></plan>
            """)
        let floor = try #require(file.floors.first)
        let items = try #require(floor.rooms.first?.items)
        #expect(items.map(\.element) == [.door, .door, .window, .wideOpening])
        #expect(items.map(\.symbolID) == ["doorhinged", "outlet", "windowhung", "dooropening"])
        let door = items[0]
        #expect(door.wallIndex == 2 && door.u == 0.25 && door.width == 0.81 && door.orientation == 3)
        #expect(door.autoCreated && door.timestamp == 1_790_000_000.25 && door.symbolInstanceID == "W-1-0")
        #expect(!items[1].autoCreated && items[1].orientation == 0)
        #expect(floor.symbolValues["W-1-0"]?["wallItemHeight"] == "2.1")
    }

    @Test func valuesAreKeyedByInstanceIDNotUID() throws {
        let file = try read(
            """
            <plan mpVersion="1" interiorWallWidth="0.12" exteriorWallWidth="0.25"><floor floorType="0" uid="f">
            <symbolInstance id="W-1-0" uid="a1.b2"><values><value key="wallItemDistanceToFloor">1.8</value></values>\
            </symbolInstance>
            <symbolInstance id="W-2-0" uid="W-1-0"><values><value key="wallItemDistanceToFloor">0.3</value></values>\
            </symbolInstance>
            </floor></plan>
            """)
        #expect(file.floors[0].symbolValues["W-1-0"]?["wallItemDistanceToFloor"] == "1.8")
        #expect(file.floors[0].symbolValues["W-2-0"]?["wallItemDistanceToFloor"] == "0.3")
    }

    @Test func valuesStayWithTheirElement() throws {
        let file = try read(
            """
            <plan mpVersion="1" interiorWallWidth="0.12" exteriorWallWidth="0.25">
            <values><value key="ceilingHeight">9.9</value></values>
            <EmbeddedSymbols><form><symbol><values><value key="ceilingHeight">9.9</value></values></symbol>\
            <field/><name>Made-up form</name></form></EmbeddedSymbols>
            <floor floorType="0" uid="f">
            <wires><wire><symbolInstance id="floor" uid="w1"><values><value key="ceilingHeight">9.9</value></values>\
            </symbolInstance></wire></wires>
            <floorRoom uid="r" x="0" y="0" rotation="0" type="Bedroom">
            <point interior_x="0" interior_y="0"><values><value key="ceilingHeight">9.9</value></values></point>
            <point interior_x="4" interior_y="0"/><point interior_x="4" interior_y="3"/>
            </floorRoom></floor></plan>
            """)
        #expect(file.floors[0].ceilingHeight == nil)
        #expect(file.floors[0].rooms[0].ceilingHeight == nil)
        #expect(file.floors[0].symbolValues.isEmpty)
    }

    @Test func aLabelNamesTheRoom() throws {
        let file = try read(
            """
            <plan mpVersion="1" interiorWallWidth="0.12" exteriorWallWidth="0.25"><floor floorType="0" uid="f">
            <floorRoom uid="r" x="0" y="0" rotation="0" type="Bedroom">\(square)<label>Den</label></floorRoom>
            </floor></plan>
            """)
        #expect(file.floors[0].rooms[0].label == "Den")
        #expect(file.floors[0].rooms[0].type == "Bedroom")
    }

    @Test func somethingElseIsNotAPlan() throws {
        #expect(throws: MagicPlanPlanFileError.notAPlan) { try read("<svg/>") }
        #expect(throws: MagicPlanPlanFileError.notAPlan) { try read("<plan/>") }
        #expect(throws: MagicPlanPlanFileError.self) { try read("not xml at all") }
        // A point that cannot be read is the room's problem, not the file's (decision 365).
        let missing = try read(
            """
            <plan><floor floorType="0" uid="f"><floorRoom uid="r" x="0" y="0" type="Hall">\
            <point interior_x="0"/></floorRoom></floor></plan>
            """)
        #expect(missing.floors[0].rooms[0].problems.first == "point 1: no interior_y")
    }

    /// Kept for the owner's check alone, which prints them with counts (decision 1373).
    @Test func attributeNamesAndValueKeysAreKept() throws {
        let export = SyntheticMagicPlanExport(floors: [
            .init(
                floorType: 0,
                rooms: [
                    .init(
                        type: "Kitchen", origin: .zero,
                        points: [Vec2(x: 0, z: 0), Vec2(x: 4, z: 0), Vec2(x: 4, z: 3), Vec2(x: 0, z: 3)],
                        items: [
                            .init(
                                element: .door, symbolID: "wallcabinet", wallIndex: 0, u: 0.5, width: 0.6, height: 0.7,
                                sill: 1.4)
                        ], furniture: [.plain("basecabinet", width: 0.6, depth: 0.6)])
                ])
        ])
        let room = try MagicPlanPlanFile(data: Data(export.planXML().utf8)).floors[0].rooms[0]
        #expect(room.furniture[0].attributeNames == ["angle", "depth", "symbolInstance", "type", "width", "x", "y"])
        #expect(room.items[0].valueKeys == ["distanceUnit", "wallItemDistanceToFloor", "wallItemHeight"])
    }
}
