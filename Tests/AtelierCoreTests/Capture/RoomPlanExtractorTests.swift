import Foundation
import Testing

@testable import AtelierCore

/// RoomPlan reports doors (closet doors included), windows, and openings, which become passages.
let roomPlanKinds: KindMapping = { $0 == .closetDoor ? .door : $0 }

struct RoomPlanExtractorTests {
    private func extractor(for room: Room) -> RoomPlanExtractor {
        RoomPlanExtractor(capturedAt: room.provenance.capturedAt)
    }

    private func cleanCapture(_ room: Room) -> RoomPlanCapture {
        SyntheticCapture.roomPlan(from: room, worldFromRoom: awkwardPlacement, noise: .clean, seed: 1)
    }

    @Test(arguments: fixtureRoomNames)
    func extractsRoomFromCleanSyntheticCapture(_ name: String) throws {
        let fixture = try fixtureRoom(name)
        let extracted = try extractor(for: fixture).extract(cleanCapture(fixture), name: fixture.name)
        let difference = difference(extracted.room, from: fixture, kinds: roomPlanKinds)
        #expect(difference.wallCountMatches, "\(difference)")
        #expect(difference.maximumWallError <= 0.001, "\(difference)")
        #expect(difference.maximumOffsetError <= 0.001, "\(difference)")
        #expect(difference.maximumWidthError <= 0.001, "\(difference)")
        #expect(difference.ceilingError <= 0.001, "\(difference)")
        #expect(difference.unmatchedOpenings.isEmpty, "\(difference)")
        #expect(extracted.room.openings.count == fixture.openings.count)
        #expect(extracted.room.openings.allSatisfy { $0.swing == nil })
        #expect(extracted.log.isComplete)
        #expect(extracted.log.warnings.isEmpty, "\(extracted.log.warnings)")
        #expect(extracted.room.provenance.source == .roomPlan)
    }

    @Test(arguments: fixtureRoomNames)
    func marksEverythingInACleanCaptureDetected(_ name: String) throws {
        let fixture = try fixtureRoom(name)
        let room = try extractor(for: fixture).extract(cleanCapture(fixture), name: fixture.name).room
        #expect(room.walls.allSatisfy { $0.origin == .detected }, "\(room.walls)")
        #expect(room.openings.allSatisfy { $0.origin == .detected }, "\(room.openings)")
    }

    @Test func leavesTheRoomTypeUnspecified() throws {
        let fixture = try fixtureRoom("bedroom-rect")
        #expect(try extractor(for: fixture).extract(cleanCapture(fixture), name: "Bed").room.roomType == .unspecified)
    }

    /// As for Vision Pro: over 200 seeds, every capture structurally right, at least `NoisyAccuracy.requiredShare`
    /// within the brief's bounds, and at most `NoisyAccuracy.maximumOutlierShare` beyond `NoisyAccuracy.outlierScale`
    /// times them.
    @Test(arguments: fixtureRoomNames)
    func extractsRoomFromNoisySyntheticCapture(_ name: String) throws {
        let fixture = try fixtureRoom(name)
        let accuracy = try NoisyAccuracy(fixture, kinds: roomPlanKinds) { seed in
            try extractor(for: fixture).extract(
                SyntheticCapture.roomPlan(
                    from: fixture, worldFromRoom: awkwardPlacement, noise: briefNoise, seed: seed),
                name: fixture.name
            ).room
        }
        accuracy.expectBatteryPasses()
    }

    @Test func warnsWhenAWallIsNotUprightOrNotFlat() throws {
        let fixture = try fixtureRoom("living-rect")
        var capture = cleanCapture(fixture)
        // Tip the first wall's local y 11° off vertical (only the y axis; the extractor reads x and z), and give the
        // second a 12 cm third dimension.
        let tip = 11 * Double.pi / 180
        let x = Transform4(capture.walls[0].transform)!.column(0)
        let up = (x.x * sin(tip), cos(tip), x.z * sin(tip))
        capture.walls[0].transform[4] = up.0
        capture.walls[0].transform[5] = up.1
        capture.walls[0].transform[6] = up.2
        capture.walls[1].dimensions[2] = 0.12
        let extracted = try extractor(for: fixture).extract(capture, name: fixture.name)
        let tipped = try #require(
            extracted.log.warnings.first {
                $0.subject == capture.walls[0].identifier && $0.message.contains("vertical")
            })
        #expect(isClose(tipped.value ?? 0, cos(tip), within: 1e-6))
        let thick = try #require(
            extracted.log.warnings.first { $0.subject == capture.walls[1].identifier && $0.message.contains("third") })
        #expect(isClose(thick.value ?? 0, 0.12, within: 1e-9))
        #expect(extracted.log.warnings.count == 2, "\(extracted.log.warnings)")
    }

    @Test func recordsWhatSetTheFloorHeight() throws {
        let fixture = try fixtureRoom("living-rect")
        var capture = cleanCapture(fixture)
        #expect(try extractor(for: fixture).extract(capture, name: "R").log.floorSource == "the largest floor surface")
        capture.floors = []
        let fromWalls = try extractor(for: fixture).extract(capture, name: "R")
        #expect(fromWalls.log.floorSource?.contains("lowest wall") == true)
    }

    /// `surface` moved `distance` meters along `wall`'s normal and turned `degrees` about the vertical through its
    /// center.
    private func displaced(
        _ surface: RoomPlanCapture.Surface, from wall: RoomPlanCapture.Surface, by distance: Double,
        turnedBy degrees: Double
    ) -> RoomPlanCapture.Surface {
        var moved = surface
        let transform = Transform4(surface.transform)!
        let normal = Transform4(wall.transform)!.column(2)
        let turn = { (axis: Point3) -> Point3 in
            let turned = Vec2(x: axis.x, z: axis.z).rotated(byDegrees: degrees)
            return (turned.x, axis.y, turned.z)
        }
        let center = transform.translation
        moved.transform =
            Transform4(
                columns: turn(transform.column(0)), transform.column(1), turn(transform.column(2)),
                translation: (
                    center.x + normal.x * distance, center.y + normal.y * distance, center.z + normal.z * distance
                )
            ).values
        return moved
    }

    @Test func extractionIsTheSameUnderAnyRigidTransform() throws {
        let fixture = try fixtureRoom("living-l-shaped")
        let placements = [
            RoomFrame(yawDegrees: 0, origin: .zero, floorY: 0).worldFromRoom,
            awkwardPlacement,
            RoomFrame(yawDegrees: -147.5, origin: Vec2(x: -63, z: 88), floorY: -0.4).worldFromRoom,
        ]
        let rooms = try placements.map { placement in
            try extractor(for: fixture).extract(
                SyntheticCapture.roomPlan(from: fixture, worldFromRoom: placement, noise: briefNoise, seed: 5),
                name: "L"
            ).room
        }
        for room in rooms.dropFirst() {
            #expect(room.walls.count == rooms[0].walls.count)
            for (a, b) in zip(room.outline, rooms[0].outline) {
                #expect(isClose(a, b, within: 1e-6), "\(a) vs \(b)")
            }
            #expect(room.openings.map(\.id) == rooms[0].openings.map(\.id))
            for (a, b) in zip(room.openings, rooms[0].openings) {
                #expect(a.wallID == b.wallID && isClose(a.offset, b.offset, within: 1e-6))
                #expect(isClose(a.width, b.width, within: 1e-6))
            }
            #expect(isClose(room.ceilingHeight, rooms[0].ceilingHeight, within: 1e-6))
        }
    }

    @Test func attachesOpeningsByParentIdentifier() throws {
        let fixture = try fixtureRoom("living-rect")
        var capture = cleanCapture(fixture)
        // Turn one window 30° and move it 0.1 m off its wall: no wall is parallel enough to project it onto, but its
        // parent says which wall it belongs to, and it lies within 0.30 m of that wall.
        let wall = try #require(capture.walls.first { $0.identifier == capture.windows[0].parentIdentifier })
        var window = displaced(capture.windows[0], from: wall, by: 0.1, turnedBy: 30)
        capture.windows[0] = window

        let extracted = try extractor(for: fixture).extract(capture, name: "Living")
        #expect(extracted.room.openings.count == fixture.openings.count)
        let entry = try #require(extracted.log.entries.first { $0.subject == window.identifier })
        #expect(entry.level == .info)
        #expect(entry.message.contains("its parent wall"))
        #expect(isClose(entry.value ?? 0, 0.1, within: 1e-6))

        window.parentIdentifier = nil
        capture.windows[0] = window
        let projected = try extractor(for: fixture).extract(capture, name: "Living")
        #expect(projected.room.openings.count == fixture.openings.count - 1)
        #expect(projected.log.warnings.contains { $0.subject == window.identifier && $0.message.contains("discarded") })
    }

    @Test func discardsParentAttachedOpeningFarFromItsWall() throws {
        let fixture = try fixtureRoom("living-rect")
        var capture = cleanCapture(fixture)
        let wall = try #require(capture.walls.first { $0.identifier == capture.windows[0].parentIdentifier })
        let window = displaced(capture.windows[0], from: wall, by: 0.4, turnedBy: 0)
        capture.windows[0] = window

        let extracted = try extractor(for: fixture).extract(capture, name: "Living")
        #expect(extracted.room.openings.count == fixture.openings.count - 1)
        let warning = try #require(extracted.log.warnings.first { $0.subject == window.identifier })
        #expect(warning.message.contains("discarded"))
        #expect(warning.message.contains("parent wall"))
        #expect(extracted.room.walls.contains { warning.message.contains($0.id) })
        #expect(isClose(warning.value ?? 0, 0.4, within: 1e-6))
    }

    @Test func fallsBackToProjectionWithoutParent() throws {
        let fixture = try fixtureRoom("living-dining-open")
        var capture = cleanCapture(fixture)
        for index in capture.doors.indices { capture.doors[index].parentIdentifier = nil }
        for index in capture.windows.indices { capture.windows[index].parentIdentifier = nil }
        for index in capture.openings.indices { capture.openings[index].parentIdentifier = nil }
        let extracted = try extractor(for: fixture).extract(capture, name: "Open plan")
        let difference = difference(extracted.room, from: fixture, kinds: roomPlanKinds)
        #expect(difference.unmatchedOpenings.isEmpty, "\(difference)")
        #expect(difference.maximumOffsetError <= 0.001, "\(difference)")
        let snaps = extracted.log.entries.filter { $0.message.contains("snapped") }
        #expect(snaps.count == fixture.openings.count)
        #expect(snaps.allSatisfy { $0.message.contains("nearest wall") })
    }

    @Test func decodesWithUnknownKeysPresent() throws {
        let fixture = try fixtureRoom("office-small")
        let data = try ContractCoding.encoder.encode(cleanCapture(fixture))
        var object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        object["futureTopLevelField"] = ["anything": [1, 2, 3]]
        object.removeValue(forKey: "sections")
        object.removeValue(forKey: "version")
        var walls = try #require(object["walls"] as? [[String: Any]])
        walls[0]["futureSurfaceField"] = "surprise"
        walls[0]["confidence"] = 7  // Wrong type: ignored.
        walls[1].removeValue(forKey: "curve")
        walls[1].removeValue(forKey: "completedEdges")
        walls[2]["category"] = "wall"  // A plain string instead of `{"wall": {}}`.
        object["walls"] = walls
        object["objects"] = [["category": ["table": [:]], "attributes": ["whatever": true], "story": 0]]

        let changed = try JSONSerialization.data(withJSONObject: object)
        let decoded = try ContractCoding.decoder.decode(RoomPlanCapture.self, from: changed)
        #expect(decoded.walls.count == 4)
        #expect(decoded.walls[0].confidence == nil)
        #expect(decoded.walls[2].category == .wall)
        #expect(decoded.objects.first?.category?.name == "table")
        let extracted = try extractor(for: fixture).extract(decoded, name: "Office")
        #expect(difference(extracted.room, from: fixture, kinds: roomPlanKinds).maximumWallError <= 0.001)
    }

    @Test func decodesWhatCapturedRoomsOwnEncoderWrites() throws {
        let fixture = try fixtureRoom("office-small")
        let decoded = try ContractCoding.decoder.decode(
            RoomPlanCapture.self, from: Data(capturedRoomEncoderSample.utf8))
        #expect(decoded.version == 2 && decoded.story == 0)
        #expect(decoded.referenceOriginTransform?.count == 16)
        #expect(decoded.walls.count == 4 && decoded.doors.count == 1 && decoded.windows.count == 1)
        #expect(decoded.doors[0].category == .door(isOpen: false))
        #expect(decoded.walls[0].confidence == "high" && decoded.walls[0].completedEdges == [])
        let extracted = try extractor(for: fixture).extract(decoded, name: fixture.name)
        let difference = difference(extracted.room, from: fixture, kinds: roomPlanKinds)
        #expect(difference.maximumWallError <= 0.001, "\(difference)")
        #expect(difference.maximumOffsetError <= 0.001, "\(difference)")
        #expect(difference.unmatchedOpenings.isEmpty, "\(difference)")
    }

    @Test func rejectsASurfaceWithoutDimensions() throws {
        let data = try ContractCoding.encoder.encode(cleanCapture(try fixtureRoom("office-small")))
        var object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        var walls = try #require(object["walls"] as? [[String: Any]])
        walls[0].removeValue(forKey: "dimensions")
        object["walls"] = walls
        let broken = try JSONSerialization.data(withJSONObject: object)
        #expect(throws: DecodingError.self) { try ContractCoding.decoder.decode(RoomPlanCapture.self, from: broken) }
    }

    @Test func encodesTheShapeCapturedRoomDecodes() throws {
        let data = try ContractCoding.encoder.encode(cleanCapture(try fixtureRoom("office-small")))
        let object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        for key in ["version", "walls", "doors", "windows", "openings", "floors", "objects"] {
            #expect(object[key] != nil, "\(key)")
        }
        let wall = try #require((object["walls"] as? [[String: Any]])?.first)
        #expect(wall["category"] as? [String: [String: Bool]] == ["wall": [:]])
        #expect(wall["confidence"] as? [String: [String: Bool]] == ["high": [:]])
        #expect(wall["curve"] is NSNull && wall["parentIdentifier"] is NSNull)
        #expect((wall["transform"] as? [Double])?.count == 16)
        let door = try #require((object["doors"] as? [[String: Any]])?.first)
        #expect(door["category"] as? [String: [String: Bool]] == ["door": ["isOpen": false]])
        #expect(UUID(uuidString: door["identifier"] as? String ?? "") != nil)
    }

    @Test(arguments: fixtureRoomNames)
    func bothExtractorsAgreeOnTheSameRoom(_ name: String) throws {
        let fixture = try fixtureRoom(name)
        let vision = try VisionCaptureExtractor().extract(
            SyntheticCapture.visionBundle(from: fixture, worldFromRoom: awkwardPlacement, noise: .clean, seed: 1),
            name: fixture.name
        ).room
        let roomPlan = try extractor(for: fixture).extract(cleanCapture(fixture), name: fixture.name).room

        #expect(vision.provenance.source == .visionPro && roomPlan.provenance.source == .roomPlan)
        #expect(vision.id == roomPlan.id && vision.name == roomPlan.name && vision.roomType == roomPlan.roomType)
        #expect(isClose(vision.ceilingHeight, roomPlan.ceilingHeight, within: 0.001))
        #expect(vision.provenance.capturedAt == roomPlan.provenance.capturedAt)
        #expect(vision.provenance.notes == roomPlan.provenance.notes)
        for (a, b) in zip(vision.provenance.worldFromRoom ?? [], roomPlan.provenance.worldFromRoom ?? []) {
            #expect(isClose(a, b, within: 0.001))
        }
        #expect(vision.outline.count == roomPlan.outline.count)
        for (a, b) in zip(vision.outline, roomPlan.outline) {
            #expect(isClose(a, b, within: 0.001), "\(a) vs \(b)")
        }
        #expect(vision.walls.map(\.id) == roomPlan.walls.map(\.id))
        for (a, b) in zip(vision.walls, roomPlan.walls) {
            #expect(isClose(a.start, b.start, within: 0.001) && isClose(a.end, b.end, within: 0.001))
            #expect(isClose(a.height, b.height, within: 0.001))
        }
        #expect(vision.fixedFeatures == roomPlan.fixedFeatures)

        // Vision Pro sees a passage as a door plane; RoomPlan calls it an opening. Only rooms without passages can
        // agree on kinds and on the kind-numbered IDs.
        let sameKinds = !fixture.openings.contains { $0.kind == .passage }
        #expect(vision.openings.count == roomPlan.openings.count)
        for (a, b) in zip(vision.openings, roomPlan.openings) {
            if sameKinds {
                #expect(a.id == b.id && a.kind == b.kind)
            }
            #expect(a.wallID == b.wallID && a.swing == b.swing)
            #expect(isClose(a.offset, b.offset, within: 0.001) && isClose(a.width, b.width, within: 0.001))
            #expect(isClose(a.sillHeight, b.sillHeight, within: 0.001) && isClose(a.height, b.height, within: 0.001))
        }
    }
}
