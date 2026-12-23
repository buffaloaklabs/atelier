import AtelierCore
import Foundation
import Testing

@testable import AtelierStudio

/// `SyntheticMagicPlanExport`: made-up `plan.xml` files with the real file's structure and traps.
struct SyntheticMagicPlanExportTests {
    private func fixture(_ name: String) throws -> Room {
        try fixtureCatalog.room(name).validated()
    }

    @Test func aRowReadsBack() throws {
        let living = try fixture("living-rect")
        let bedroom = try fixture("bedroom-rect")
        let file = try MagicPlanPlanFile(
            data: Data(SyntheticMagicPlanExport.row(of: [living, bedroom]).planXML().utf8))
        #expect(file.floors.count == 1)
        let rooms = file.floors[0].rooms
        #expect(rooms.map(\.type) == ["Living Room", "Bedroom"])
        for (room, fixture) in zip(rooms, [living, bedroom]) {
            let vertices = room.points.map { room.origin + $0 - Vec2(x: room.origin.x, z: 0) }
            // Clockwise on the page: a positive shoelace sum over (x, z).
            #expect(Polygon(vertices: vertices).signedArea > 0)
            #expect(Set(vertices.map { "\($0.x),\($0.z)" }) == Set(fixture.outline.map { "\($0.x),\($0.z)" }))
            #expect(room.items.map(\.width).sorted() == fixture.openings.map(\.width).sorted())
            #expect(room.ceilingHeight == fixture.ceilingHeight)
        }
        #expect(rooms[1].origin.x > 4.27)
    }

    @Test func theTrapsAreWritten() throws {
        let export = SyntheticMagicPlanExport.withTraps([try fixture("living-rect"), try fixture("bedroom-rect")])
        let xml = export.planXML()
        let file = try MagicPlanPlanFile(data: Data(xml.utf8))
        #expect(
            xml.components(separatedBy: "<aggregationLastValidRoom").count - 1 == file.floors.flatMap(\.rooms).count)
        #expect(file.floors.flatMap(\.rooms).contains { $0.rotation == 2.8492 })
        let items = file.floors.flatMap(\.rooms).flatMap(\.items)
        #expect(Set(["outlet", "switch", "painting"]).isSubset(of: Set(items.map(\.symbolID))))
        #expect(xml.contains("symbolId=\"doorglass\"") && xml.contains("refType=\"0\""))
        #expect(items.contains { $0.autoCreated })
        #expect(xml.contains(".auto\""))
        #expect(items.contains { $0.element == .wideOpening })
        #expect(file.floors[0].symbolValues.values.contains { $0["wallItemHeight"] == "0.0000" })
        #expect(file.floors.map(\.floorType) == [0, -52, 1])
        // Instance ids never equal a uid, except the decoy's.
        let uids = xml.matches(of: /uid="([^"]+)"/).map { String($0.output.1) }
        let ids = xml.matches(of: /symbolInstance id="([^"]+)"/).map { String($0.output.1) }
        #expect(Set(uids).intersection(ids) == ["W-3-0"])
        #expect(!xml.contains("Made-up Device") || xml.contains("deviceName=\"Made-up Device\""))
    }

    @Test func theOutputIsTheSameEachTime() throws {
        let rooms = [try fixture("living-rect"), try fixture("living-l-shaped")]
        #expect(
            SyntheticMagicPlanExport.withTraps(rooms).planXML() == SyntheticMagicPlanExport.withTraps(rooms).planXML())
    }

    /// A plan made without floor types is the one made before they existed (decision 1386): the digest is of the text the
    /// writer gave then.
    @Test func aPlanWithoutFloorTypesIsUnchanged() {
        let points = [Vec2(x: 0, z: 0), Vec2(x: 4, z: 0), Vec2(x: 4, z: 3), Vec2(x: 0, z: 3)]
        let export = SyntheticMagicPlanExport(floors: [
            .init(
                floorType: 0, floorName: "Made-up Floor", ceilingHeight: 2.5,
                rooms: [
                    .init(
                        type: "Kitchen", label: "Made-up Kitchen", origin: .zero, points: points, ceilingHeight: 2.4,
                        items: [.init(element: .door, symbolID: "doorhinged", wallIndex: 0, u: 0.5, width: 0.8)],
                        furniture: [.plain("sofa", width: 2, depth: 0.9)]),
                    .init(type: "Hall", origin: Vec2(x: 5, z: 0), points: points),
                ])
        ])
        let digest = SHA256Digest.hex(of: Data(export.planXML().utf8))
        #expect(digest == "3438106e83d34b5dbb2714a7ea29b0b7f48e463b953b86315fd0287cab8e1719")
    }

    /// The forms a floor type comes from and another floor type in every repeated room (decision 1386).
    @Test func theTrapsFloorTypesAreWritten() throws {
        let export = SyntheticMagicPlanExport.withTraps([try fixture("living-rect"), try fixture("bedroom-rect")])
        let xml = export.planXML()
        let file = try MagicPlanPlanFile(data: Data(xml.utf8))
        #expect(
            file.floors.flatMap(\.rooms).map(\.floorTypeWord) == [
                "Hardwood", "Carpet", "Tile", "Concrete", "Made-up Cork", nil, "Decking",
            ])
        let field = try #require(file.floorTypeField)
        #expect(field.isNamedFloorType && field.options.map(\.name) == SyntheticMagicPlanExport.floorTypes.map(\.name))
        // One value more than the rooms that have one, for each repeated room.
        let values = xml.components(separatedBy: "<value key=\"\(field.id)\">").count - 1
        #expect(values == 6 + 7)
        #expect(xml.contains("<symbol id=\"room\"/><symbol id=\"made-up-other\"/>"))
        #expect(xml.contains("<category id=\"made-up-category\"/>") && xml.contains("type=\"titleLabel\""))
    }

    @Test func theReachInIsWrittenBehindItsDoor() throws {
        let rooms = [try fixture("living-rect"), try fixture("bedroom-rect")]
        let file = try MagicPlanPlanFile(data: Data(SyntheticMagicPlanExport.withClosets(rooms).planXML().utf8))
        #expect(file.interiorWallWidth == 0.12)
        #expect(file.floors[0].rooms.map(\.type) == ["Living Room", "Bedroom", "Closet"])
        let closet = file.floors[0].rooms[2]
        #expect(closet.label == "Made-up Reach-in")
        #expect(closet.ceilingHeight == rooms[1].ceilingHeight)
        // Clockwise on the page, as MagicPlan writes a room.
        #expect(Polygon(vertices: closet.points).signedArea > 0)
        #expect(closet.items.map(\.autoCreated) == [true])
        #expect(closet.items.map(\.width) == rooms[1].openings.filter { $0.kind == .closetDoor }.map(\.width))
    }

    @Test func withoutABedroomsClosetDoorTheRowIsUnchanged() throws {
        let rooms = [try fixture("living-rect")]
        #expect(
            SyntheticMagicPlanExport.withClosets(rooms).planXML() == SyntheticMagicPlanExport.row(of: rooms).planXML())
    }

    // MARK: Cabinets (decision 1373)

    @Test(arguments: ["living-rect", "dining-rect", "living-l-shaped"])
    func theMadeUpCabinetsReadAsOneRunAnIslandAndAnUnmappedObject(name: String) throws {
        var export = SyntheticMagicPlanExport.row(of: [try fixture(name)])
        try export.addCabinets()
        let data = Data(export.planXML().utf8)
        let floor = try MagicPlanPlanFile(data: data).floors[0]
        let found = try MagicPlanImporter(capturedAt: Date()).importPlan(planXML: data).rooms[0].extracted.room
        let reading = FeatureReading.read(floor: floor, room: floor.rooms[0], found: found)

        #expect(reading.proposals.map(\.id) == (1...9).map { "mu-cab-\($0)" })
        #expect(reading.others == 1 && reading.furnitureUIDs.contains("mu-cab-10"))
        #expect(reading.proposals.allSatisfy { $0.isRecommended })
        let slid = reading.proposals.compactMap(\.slid)
        #expect(slid.count == 1 && abs((slid.first ?? 0) - 0.02) < 1e-3)
        #expect(reading.proposals.filter { !$0.heightFromFile }.map(\.feature.kind) == [.baseCabinet])

        let features = reading.proposals.map { proposal in
            var feature = proposal.feature
            feature.id = proposal.id
            return feature
        }
        let runs = CabinetRuns.find(among: features, walls: found.walls)
        #expect(runs.map { Set($0.memberIDs) } == [Set((1...8).map { "mu-cab-\($0)" }), ["mu-cab-9"]])
        #expect(runs[0].wallIDs.count == 1 && abs(runs[0].length - 2.286) < 1e-3)

        var room = found
        room.fixedFeatures = features
        room.schemaVersion = room.lowestSchemaVersion
        #expect(room.normalized().issues.isEmpty)
    }

    @Test(arguments: [
        // Every wall too short; a wall long enough with no depth for the island; the one long pair with openings.
        (Vec2(x: 2, z: 2), false), (Vec2(x: 4, z: 1.5), false), (Vec2(x: 4, z: 2.8), true),
    ])
    func aRoomTooSmallForARunIsRefused(size: Vec2, hasOpenings: Bool) {
        let points = [Vec2(x: 0, z: 0), Vec2(x: size.x, z: 0), size, Vec2(x: 0, z: size.z)]
        let items = [0, 2].map {
            SyntheticMagicPlanExport.ItemSpec(
                element: .window, symbolID: "windowhung", wallIndex: $0, u: 0.5, width: 1)
        }
        var export = SyntheticMagicPlanExport(floors: [
            .init(
                floorType: 0,
                rooms: [
                    .init(
                        type: "Kitchen", label: "Made-up Galley", origin: .zero, points: points,
                        items: hasOpenings ? items : [])
                ])
        ])
        let before = export.planXML()
        let error = #expect(throws: SyntheticMagicPlanExport.CabinetsError.self) { try export.addCabinets() }
        #expect(error?.description.contains("Made-up Galley") == true)
        #expect(export.planXML() == before)
    }
}
