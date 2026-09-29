import Foundation
import Testing

@testable import AtelierCore

struct VisionCaptureExtractorTests {
    private let extractor = VisionCaptureExtractor()

    private func cleanBundle(_ room: Room, placement: [Double] = awkwardPlacement) -> VisionCaptureBundle {
        SyntheticCapture.visionBundle(from: room, worldFromRoom: placement, noise: .clean, seed: 1)
    }

    /// Adds `plane` to the bundle and to its current room anchor.
    private func adding(_ plane: VisionCaptureBundle.PlaneRecord, to bundle: VisionCaptureBundle)
        -> VisionCaptureBundle
    {
        var bundle = bundle
        bundle.planes.append(plane)
        bundle.roomAnchors[0].planeAnchorIDs.append(plane.id)
        return bundle
    }

    /// A vertical plane in room coordinates, placed with `awkwardPlacement`.
    private func verticalPlane(
        id: String, classification: String, from start: Vec2, to end: Vec2, bottom: Double, top: Double
    ) -> VisionCaptureBundle.PlaneRecord {
        let world = Transform4(awkwardPlacement)!
        let along = (end - start).normalized
        let anchor = Transform4(
            xAxis: (along.x, 0, along.z), yAxis: (0, 1, 0),
            origin: ((start.x + end.x) / 2, (bottom + top) / 2, (start.z + end.z) / 2))
        return VisionCaptureBundle.PlaneRecord(
            id: id, worldFromAnchor: world.concatenating(anchor).values, classification: classification,
            alignment: "vertical", extentWidth: start.distance(to: end), extentHeight: top - bottom,
            anchorFromExtent: Transform4.identity.values)
    }

    @Test(arguments: fixtureRoomNames)
    func extractsRoomFromCleanSyntheticCapture(_ name: String) throws {
        let fixture = try fixtureRoom(name)
        let extracted = try extractor.extract(cleanBundle(fixture), name: fixture.name)
        let difference = difference(extracted.room, from: fixture, kinds: visionKinds)
        #expect(difference.wallCountMatches, "\(difference)")
        #expect(difference.maximumWallError <= 0.001, "\(difference)")
        #expect(difference.maximumOffsetError <= 0.001, "\(difference)")
        #expect(difference.maximumWidthError <= 0.001, "\(difference)")
        #expect(difference.ceilingError <= 0.001, "\(difference)")
        #expect(difference.unmatchedOpenings.isEmpty, "\(difference)")
        #expect(extracted.room.openings.count == fixture.openings.count)
        #expect(extracted.log.isComplete)
        #expect(extracted.log.warnings.isEmpty, "\(extracted.log.warnings)")
        #expect(extracted.room.provenance.source == .visionPro)
        #expect(extracted.room.provenance.worldFromRoom != nil)
    }

    /// The brief's bounds hold for a capture, not for every capture: a common turn of all the wall planes cannot be
    /// seen from the walls alone and slides openings along their walls, so some noisy captures miss the 5 cm opening
    /// bound. Over 200 seeds, every capture must be structurally right, at least `NoisyAccuracy.requiredShare` must
    /// meet the bounds, and at most `NoisyAccuracy.maximumOutlierShare` may be beyond `NoisyAccuracy.outlierScale`
    /// times them (see `NoisyAccuracy`).
    @Test(arguments: fixtureRoomNames)
    func extractsRoomFromNoisySyntheticCapture(_ name: String) throws {
        let fixture = try fixtureRoom(name)
        let accuracy = try NoisyAccuracy(fixture, kinds: visionKinds) { seed in
            try extractor.extract(
                SyntheticCapture.visionBundle(
                    from: fixture, worldFromRoom: awkwardPlacement, noise: briefNoise, seed: seed),
                name: fixture.name
            ).room
        }
        accuracy.expectBatteryPasses()
    }

    @Test func extractionIsTheSameUnderAnyRigidTransform() throws {
        let fixture = try fixtureRoom("living-l-shaped")
        let placements = [
            RoomFrame(yawDegrees: 0, origin: .zero, floorY: 0).worldFromRoom,
            awkwardPlacement,
            RoomFrame(yawDegrees: -147.5, origin: Vec2(x: -63, z: 88), floorY: -0.4).worldFromRoom,
        ]
        let rooms = try placements.map { placement in
            try extractor.extract(
                SyntheticCapture.visionBundle(from: fixture, worldFromRoom: placement, noise: briefNoise, seed: 5),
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
            }
            #expect(isClose(room.ceilingHeight, rooms[0].ceilingHeight, within: 1e-6))
        }
    }

    /// A 5 × 4 room whose east wall leans 1.5° out of square: its far end sits 4 tan 1.5° m further east.
    private func leaningRoom() throws -> Room {
        let lean = 4 * tan(1.5 * Double.pi / 180)
        return try makeRoom(outline: [
            Vec2(x: 0, z: 0), Vec2(x: 0, z: 4), Vec2(x: 5, z: 4), Vec2(x: 5 + lean, z: 0),
        ]).validated()
    }

    /// The angles, in degrees, between each extracted wall and the next.
    private func cornerAngles(_ room: Room) -> [Double] {
        room.walls.indices.map { index in
            let a = room.walls[index].segment.direction
            let b = room.walls[(index + 1) % room.walls.count].segment.direction
            return acos(max(-1, min(1, a.dot(b)))) * 180 / .pi
        }
    }

    @Test func warnsWhenSquaringTurnsAWallMoreThanOneDegree() throws {
        let extracted = try extractor.extract(cleanBundle(try leaningRoom()), name: "Leaning")
        let squaring = try #require(extracted.log.squaring)
        #expect(squaring.toleranceDegrees == 2)
        #expect(squaring.turnedWalls == 1)
        #expect(isClose(squaring.largestTurnDegrees, 1.5, within: 0.1))
        let turn = try #require(extracted.log.warnings.first { $0.message.contains("to square it") })
        #expect(isClose(turn.value ?? 0, 1.5, within: 0.1))
        let summary = try #require(extracted.log.warnings.first { $0.subject == "squaring" })
        #expect(isClose(summary.value ?? 0, 1.5, within: 0.1))
        #expect(cornerAngles(extracted.room).allSatisfy { isClose($0, 90, within: 1e-6) })
    }

    @Test func keepsAWallOutOfSquareAsMeasuredWithSquaringOff() throws {
        var tolerances = WallLoopBuilder.Tolerances.standard
        tolerances.squaringAngleDegrees = 0
        let extracted = try VisionCaptureExtractor(tolerances: tolerances).extract(
            cleanBundle(try leaningRoom()), name: "Leaning")
        #expect(
            extracted.log.squaring == ExtractionLog.Squaring(toleranceDegrees: 0, turnedWalls: 0, largestTurnDegrees: 0)
        )
        #expect(!extracted.log.entries.contains { $0.message.contains("to square it") })
        let angles = cornerAngles(extracted.room).sorted()
        #expect(isClose(angles[0], 88.5, within: 0.1) && isClose(angles[3], 91.5, within: 0.1), "\(angles)")
    }

    @Test func derivesCeilingFromWallsWhenThereIsNoCeilingPlane() throws {
        let fixture = try fixtureRoom("living-rect")
        var noise = SyntheticCapture.Noise.clean
        noise.dropCeiling = true
        let bundle = SyntheticCapture.visionBundle(
            from: fixture, worldFromRoom: awkwardPlacement, noise: noise, seed: 1)
        #expect(!bundle.planes.contains { $0.classification == "ceiling" })
        let extracted = try extractor.extract(bundle, name: "Living")
        #expect(isClose(extracted.room.ceilingHeight, fixture.ceilingHeight, within: 1e-6))
        #expect(!extracted.log.isComplete)
        let warning = try #require(extracted.log.warnings.first { $0.subject == "ceiling" })
        #expect(warning.message.contains("no ceiling plane"))
    }

    /// Beyond 5 cm, two floor planes mean the capture saw two floors (a step, a threshold, a misplaced plane), so the
    /// room is incomplete; between 2 and 5 cm it is only a warning.
    @Test(arguments: [(0.12, false), (0.03, true)])
    func warnsWhenFloorPlanesDisagree(rise: Double, complete: Bool) throws {
        let fixture = try fixtureRoom("office-small")
        var bundle = cleanBundle(fixture)
        let floor = try #require(bundle.planes.first { $0.classification == "floor" })
        var step = floor
        step.id = "floor-step"
        step.extentWidth = 1
        step.extentHeight = 1
        step.boundaryVertices = nil
        var raised = Transform4(step.worldFromAnchor)!
        raised.values[13] += rise
        step.worldFromAnchor = raised.values
        bundle = adding(step, to: bundle)
        let extracted = try extractor.extract(bundle, name: "Office")
        let warning = try #require(extracted.log.warnings.first { $0.subject == "floor" })
        #expect(isClose(warning.value ?? 0, rise, within: 1e-6))
        let floorY = raised.values[13] - rise
        #expect(warning.message.contains(String(format: "%.3f m", floorY)))
        #expect(warning.message.contains(String(format: "%.3f m", floorY + rise)))
        #expect(extracted.log.isComplete == complete)
        // The larger floor plane wins, so the ceiling height is unchanged.
        #expect(isClose(extracted.room.ceilingHeight, fixture.ceilingHeight, within: 1e-6))
    }

    /// A clean capture of living-l-shaped without the plane of its wall-4, and without the room anchor's wall
    /// geometry unless `keepAnchorGeometry`.
    private func missingWall4(keepAnchorGeometry: Bool) throws -> (fixture: Room, bundle: VisionCaptureBundle) {
        let fixture = try fixtureRoom("living-l-shaped")
        var bundle = cleanBundle(fixture)
        let removed = try #require(bundle.planes.first { $0.id == "wall-4" })
        bundle.planes.removeAll { $0.id == removed.id }
        bundle.roomAnchors[0].planeAnchorIDs.removeAll { $0 == removed.id }
        if !keepAnchorGeometry {
            bundle.roomAnchors[0].classifiedGeometries = []
        }
        return (fixture, bundle)
    }

    /// A wall plane the room anchor does not list: the upper part of `wall`, from `from` to `to` meters along it.
    private func unlistedWallPlane(on wall: Wall, from: Double, to: Double, inward: Double = 0, bottom: Double = 0.9)
        -> VisionCaptureBundle.PlaneRecord
    {
        let shift = wall.inwardNormal * inward
        return verticalPlane(
            id: "unlisted-wall", classification: "wall", from: wall.segment.point(at: from) + shift,
            to: wall.segment.point(at: to) + shift, bottom: bottom, top: 2.44)
    }

    @Test func closesAMissingWallAndMarksTheRoomIncomplete() throws {
        let (fixture, bundle) = try missingWall4(keepAnchorGeometry: false)
        let extracted = try extractor.extract(bundle, name: "L")
        #expect(!extracted.log.isComplete)
        #expect(extracted.room.walls.count == fixture.walls.count)
        #expect(extracted.log.warnings.contains { $0.subject == "outline" && $0.message.contains("inferred") })
        let difference = difference(extracted.room, from: fixture, kinds: visionKinds)
        #expect(difference.maximumWallError <= 0.001, "\(difference)")
    }

    /// ARKit's room anchor can leave out a partial plane of its own room. One that lies along the gap where a wall is
    /// missing is used, with a warning, instead of inferring the wall.
    @Test func usesAnUnlistedWallPlaneThatLiesAlongAGap() throws {
        let (fixture, capture) = try missingWall4(keepAnchorGeometry: false)
        let wall = try #require(fixture.wall("wall-4"))
        var bundle = capture
        bundle.planes.append(unlistedWallPlane(on: wall, from: 0.3, to: wall.length - 0.4))
        let extracted = try extractor.extract(bundle, name: "L")
        #expect(extracted.log.isComplete)
        #expect(
            !extracted.log.warnings.contains { $0.subject == "outline" || $0.message.hasPrefix("inferred") },
            "\(extracted.log.warnings)")
        let used = try #require(extracted.log.warnings.first { $0.subject == "unlisted-wall" })
        #expect(used.message.contains("used a wall plane the room anchor does not list"))
        let built = try #require(extracted.log.entries.first { $0.message == "built from unlisted-wall" })
        #expect(isClose(built.value ?? 0, wall.length, within: 1e-6))
        let difference = difference(extracted.room, from: fixture, kinds: visionKinds)
        #expect(difference.maximumWallError <= 0.001, "\(difference)")
    }

    /// An unlisted wall plane that does not lie along a gap (here half a meter inside the missing wall) is left out
    /// with a warning, and the wall is inferred.
    @Test func discardsAnUnlistedWallPlaneThatDoesNotLieAlongAGap() throws {
        let (fixture, capture) = try missingWall4(keepAnchorGeometry: false)
        let wall = try #require(fixture.wall("wall-4"))
        var bundle = capture
        bundle.planes.append(unlistedWallPlane(on: wall, from: 0.3, to: wall.length - 0.4, inward: 0.5))
        let extracted = try extractor.extract(bundle, name: "L")
        #expect(!extracted.log.isComplete)
        let discarded = try #require(extracted.log.warnings.first { $0.subject == "unlisted-wall" })
        #expect(discarded.message.contains("not in the current room"))
        #expect(discarded.message.contains("discarded"))
        #expect(extracted.log.warnings.contains { $0.subject == "outline" && $0.message.contains("inferred") })
    }

    /// Without a plane, the room anchor's classified wall geometry along the gap closes it.
    @Test func usesRoomAnchorWallGeometryAlongAGap() throws {
        let (fixture, bundle) = try missingWall4(keepAnchorGeometry: true)
        let extracted = try extractor.extract(bundle, name: "L")
        #expect(extracted.log.isComplete)
        #expect(
            !extracted.log.warnings.contains { $0.subject == "outline" || $0.message.hasPrefix("inferred") },
            "\(extracted.log.warnings)")
        let used = try #require(
            extracted.log.warnings.first { $0.message.contains("used the room anchor's classified wall geometry") })
        #expect(used.subject.hasPrefix(bundle.roomAnchors[0].id))
        let difference = difference(extracted.room, from: fixture, kinds: visionKinds)
        #expect(difference.maximumWallError <= 0.001, "\(difference)")
    }

    /// An unlisted plane comes before the room anchor's geometry.
    @Test func prefersAnUnlistedWallPlaneToRoomAnchorGeometry() throws {
        let (fixture, capture) = try missingWall4(keepAnchorGeometry: true)
        let wall = try #require(fixture.wall("wall-4"))
        var bundle = capture
        bundle.planes.append(unlistedWallPlane(on: wall, from: 0.3, to: wall.length - 0.4))
        let extracted = try extractor.extract(bundle, name: "L")
        #expect(extracted.log.warnings.contains { $0.subject == "unlisted-wall" && $0.message.hasPrefix("used") })
        #expect(!extracted.log.warnings.contains { $0.message.contains("classified wall geometry") })
    }

    /// A clean capture has no gap, so the room anchor's geometry is not used and nothing about it is logged.
    @Test func leavesRoomAnchorGeometryAloneWithoutAGap() throws {
        let fixture = try fixtureRoom("living-l-shaped")
        let extracted = try extractor.extract(cleanBundle(fixture), name: "L")
        #expect(!extracted.log.entries.contains { $0.message.contains("classified wall geometry") })
    }

    @Test func failsListingWhatWasFoundWhenNoOutlineCanBeFormed() throws {
        let fixture = try fixtureRoom("living-rect")
        var bundle = cleanBundle(fixture)
        bundle.planes.removeAll { $0.id == "wall-1" || $0.id == "wall-2" }
        bundle.roomAnchors[0].classifiedGeometries = []
        #expect {
            try extractor.extract(bundle, name: "Living")
        } throws: { error in
            guard case CaptureError.noClosedOutline(let found) = error else { return false }
            return found.contains("wall-3") && found.contains("wall-4")
        }
    }

    @Test func keepsOneWallWhenAPlaneSpansADoorway() throws {
        // The clean capture's wall planes run straight across every door; each door lands on its wall.
        let fixture = try fixtureRoom("living-dining-open")
        let extracted = try extractor.extract(cleanBundle(fixture), name: "Open plan")
        #expect(extracted.room.walls.count == 4)
        let wideDoor = try #require(extracted.room.openings.first { abs($0.width - 1.8) < 1e-6 })
        #expect(wideDoor.kind == .door)
        #expect(extracted.log.entries.contains { $0.message.contains("snapped door") })
    }

    @Test func closesAnOpenArchwayAsWallAndLogsTheGap() throws {
        // dining-rect's passage-1 is an open archway in wall-1: no plane of its own, only a 1.0 m gap between two wall
        // planes.
        let fixture = try fixtureRoom("dining-rect")
        let passage = try #require(fixture.opening("passage-1"))
        let wall = try #require(fixture.wall(passage.wallID))
        var bundle = cleanBundle(fixture)
        bundle.planes.removeAll { $0.id == "passage-1" || $0.id == wall.id }
        bundle.roomAnchors[0].planeAnchorIDs.removeAll { $0 == "passage-1" || $0 == wall.id }
        for (id, from, to) in [
            ("\(wall.id)-left", 0.0, passage.offset), ("\(wall.id)-right", passage.offset + passage.width, wall.length),
        ] {
            bundle = adding(
                verticalPlane(
                    id: id, classification: "wall", from: wall.segment.point(at: from), to: wall.segment.point(at: to),
                    bottom: 0, top: fixture.ceilingHeight), to: bundle)
        }

        let extracted = try extractor.extract(bundle, name: fixture.name)
        #expect(extracted.room.walls.count == fixture.walls.count)
        // Only passage-2 (a door plane, as ARKit would see a doorway with a door) and the window remain.
        #expect(extracted.room.openings.map(\.kind.rawValue).sorted() == ["door", "window"])
        #expect(extracted.room.openings.count == fixture.openings.count - 1)
        let join = try #require(extracted.log.entries.first { $0.message.contains("joined two pieces") })
        #expect(join.level == .info)
        #expect(join.subject.contains("\(wall.id)-left") && join.subject.contains("\(wall.id)-right"))
        #expect(isClose(join.value ?? 0, passage.width, within: 1e-6))
        #expect(difference(extracted.room, from: fixture, kinds: visionKinds).maximumWallError <= 0.001)

        // The gap is also a warning, with where it is, so the user can add the passage by hand.
        let possible = extracted.log.possiblePassages ?? []
        try #require(possible.count == 1)
        #expect(isClose(possible[0].width, passage.width, within: 1e-6))
        let warning = try #require(extracted.log.warnings.first { $0.message.contains("possible passage") })
        #expect(warning.subject == possible[0].wallID)
        #expect(isClose(warning.value ?? 0, passage.width, within: 1e-6))

        let annotated = try extracted.addingPassages(possible)
        #expect(annotated.room.openings.filter { $0.kind == .passage }.count == 1)
        // `visionKinds` expects every fixture passage as a door, as ARKit reports passage-2; relabel the one added by
        // hand so the comparison checks its position and width.
        var compared = annotated.room
        compared.openings = compared.openings.map { opening in
            var opening = opening
            if opening.kind == .passage { opening.kind = .door }
            return opening
        }
        let annotatedDifference = difference(compared, from: fixture, kinds: visionKinds)
        #expect(annotatedDifference.unmatchedOpenings.isEmpty, "\(annotatedDifference)")
        #expect(annotatedDifference.maximumOffsetError <= 0.001, "\(annotatedDifference)")
        #expect(annotatedDifference.maximumWidthError <= 0.001, "\(annotatedDifference)")
        #expect(annotated.log.entries.contains { $0.message.contains("added by hand") })
        // Adding it resolves the possible passage: it is no longer listed or warned about.
        #expect((annotated.log.possiblePassages ?? []).isEmpty)
        #expect(!annotated.log.warnings.contains { $0.message.contains("possible passage") })
        #expect(annotated.log.entries.contains { $0.message.contains("possible passage") && $0.level == .info })

        // The warning ends with the value to copy, alone on its line.
        #expect(warning.message.split(separator: "\n").last.map(String.init) == "  --passage \(possible[0].argument)")

        // Typed with two decimals instead of the three printed, it still adds the passage and clears the warning.
        let typed = try #require(
            PassageSpan(
                argument: String(format: "%@:%.2f:%.2f", possible[0].wallID, possible[0].offset, possible[0].width)))
        #expect(typed != possible[0])
        let near = try extracted.addingPassages([typed])
        #expect(near.room.openings.filter { $0.kind == .passage }.count == 1)
        #expect((near.log.possiblePassages ?? []).isEmpty)
        #expect(!near.log.warnings.contains { $0.message.contains("possible passage") })
    }

    /// `wall`'s plane replaced by two planes that leave `gap` meters open starting `offset` meters along it.
    private func splitting(
        _ wall: Wall, at offset: Double, gap: Double, in bundle: VisionCaptureBundle, height: Double
    ) -> VisionCaptureBundle {
        var bundle = bundle
        bundle.planes.removeAll { $0.id == wall.id }
        bundle.roomAnchors[0].planeAnchorIDs.removeAll { $0 == wall.id }
        for (id, from, to) in [("\(wall.id)-left", 0.0, offset), ("\(wall.id)-right", offset + gap, wall.length)] {
            bundle = adding(
                verticalPlane(
                    id: id, classification: "wall", from: wall.segment.point(at: from), to: wall.segment.point(at: to),
                    bottom: 0, top: height), to: bundle)
        }
        return bundle
    }

    @Test func doesNotCallAGapWithADoorPlaneInItAPassage() throws {
        let fixture = try fixtureRoom("living-rect")
        let door = try #require(fixture.opening("door-1"))
        let wall = try #require(fixture.wall(door.wallID))
        let bundle = splitting(
            wall, at: door.offset, gap: door.width, in: cleanBundle(fixture), height: fixture.ceilingHeight)
        let extracted = try extractor.extract(bundle, name: fixture.name)
        #expect(extracted.log.entries.contains { $0.message.contains("joined two pieces") })
        #expect((extracted.log.possiblePassages ?? []).isEmpty)
        #expect(!extracted.log.warnings.contains { $0.message.contains("possible passage") })
    }

    @Test func doesNotCallANarrowGapAPassage() throws {
        let fixture = try fixtureRoom("living-rect")
        let wall = fixture.walls[1]
        let bundle = splitting(wall, at: 1.0, gap: 0.5, in: cleanBundle(fixture), height: fixture.ceilingHeight)
        let extracted = try extractor.extract(bundle, name: fixture.name)
        #expect(extracted.log.entries.contains { $0.message.contains("joined two pieces") })
        #expect((extracted.log.possiblePassages ?? []).isEmpty)
    }

    @Test func refusesAPassageThatDoesNotFitItsWall() throws {
        let fixture = try fixtureRoom("living-rect")
        let extracted = try extractor.extract(cleanBundle(fixture), name: fixture.name)
        let wall = extracted.room.walls[0]
        let bad = [
            PassageSpan(wallID: "wall-99", offset: 0.5, width: 0.9),
            PassageSpan(wallID: wall.id, offset: -0.1, width: 0.9),
            PassageSpan(wallID: wall.id, offset: 0.5, width: 0),
            PassageSpan(wallID: wall.id, offset: wall.length - 0.5, width: 0.9),
        ]
        for passage in bad {
            #expect(throws: PassageSpan.Invalid.self, "\(passage)") {
                try extracted.addingPassages([passage])
            }
        }
        let good = try extracted.addingPassages([PassageSpan(wallID: wall.id, offset: wall.length - 1.0, width: 0.9)])
        #expect(good.room.openings.count == extracted.room.openings.count + 1)
    }

    @Test func passageSpanParsesTheCommandLineForm() throws {
        #expect(PassageSpan(argument: "wall-2:1.25:0.9") == PassageSpan(wallID: "wall-2", offset: 1.25, width: 0.9))
        // Copied with a sentence's trailing period or comma.
        #expect(PassageSpan(argument: "wall-2:1.25:0.9.") == PassageSpan(wallID: "wall-2", offset: 1.25, width: 0.9))
        #expect(PassageSpan(argument: "wall-2:1.25:0.9,") == PassageSpan(wallID: "wall-2", offset: 1.25, width: 0.9))
        for text in ["wall-2:1.25", "wall-2:x:0.9", ":1:1", "wall-2:1:0.9:2", "wall-2:1.25:0.9.."] {
            #expect(PassageSpan(argument: text) == nil, "\(text)")
        }
    }

    @Test func discardsAnOpeningFarFromEveryWall() throws {
        let fixture = try fixtureRoom("living-rect")
        let wall = fixture.walls[0]
        let inward = wall.inwardNormal * 0.5
        let floating = verticalPlane(
            id: "floating-window", classification: "window", from: wall.segment.point(at: 1) + inward,
            to: wall.segment.point(at: 2) + inward, bottom: 0.8, top: 2)
        let extracted = try extractor.extract(adding(floating, to: cleanBundle(fixture)), name: "Living")
        #expect(extracted.room.openings.count == fixture.openings.count)
        let warning = try #require(extracted.log.warnings.first { $0.subject == "floating-window" })
        #expect(warning.message.contains("discarded"))
        #expect(isClose(warning.value ?? 0, 0.5, within: 1e-6))
    }

    /// An open door arrives as its leaf, standing out from the wall it hangs on; the extractor puts a door there.
    @Test func placesADoorFromAnOpenLeaf() throws {
        let fixture = try fixtureRoom("living-rect")
        let wall = fixture.walls[1]
        #expect(!fixture.openings.contains { $0.wallID == wall.id })
        let hinge = wall.segment.point(at: 1.5) + wall.inwardNormal * 0.02
        let radians = 40 * Double.pi / 180
        let free = hinge + (wall.segment.direction * cos(radians) + wall.inwardNormal * sin(radians)) * 0.8
        let extracted = try extractor.extract(
            adding(
                verticalPlane(id: "open-leaf", classification: "door", from: hinge, to: free, bottom: 0.01, top: 2),
                to: cleanBundle(fixture)), name: "Living")
        #expect(extracted.room.openings.count == fixture.openings.count + 1, "\(extracted.log.entries)")
        let door = try #require(
            extracted.room.openings.first { $0.kind == .door && isClose($0.width, 0.8, within: 1e-6) })
        #expect(door.swing == nil)
        let placedWall = try #require(extracted.room.wall(door.wallID))
        #expect(isClose(placedWall.length, wall.length, within: 1e-6))
        #expect(extracted.log.warnings.contains { $0.subject == "open-leaf" && $0.message.contains("open leaf") })
    }

    /// A door open about square, hinged near a corner, lies parallel to the neighboring wall and snaps onto it as a
    /// closed door. It stays there, with a warning naming the wall it may hang from, at either end of that wall.
    @Test(arguments: [(false, 80.0), (false, 90), (false, 95), (true, 85), (true, 90), (true, 100)])
    func warnsThatADoorSnappedNearACornerMayBeAnOpenLeaf(nearEnd: Bool, degrees: Double) throws {
        let fixture = try fixtureRoom("living-rect")
        let wall = fixture.walls[1]
        #expect(!fixture.openings.contains { $0.wallID == wall.id })
        let hinge = wall.segment.point(at: nearEnd ? wall.length - 0.1 : 0.1) + wall.inwardNormal * 0.02
        let radians = degrees * Double.pi / 180
        let free = hinge + (wall.segment.direction * cos(radians) + wall.inwardNormal * sin(radians)) * 0.8
        let extracted = try extractor.extract(
            adding(
                verticalPlane(id: "corner-leaf", classification: "door", from: hinge, to: free, bottom: 0.01, top: 2),
                to: cleanBundle(fixture)), name: "Living")
        let warning = try #require(
            extracted.log.warnings.first { $0.subject == "corner-leaf" && $0.message.contains("open leaf") },
            "\(extracted.log.entries)")
        #expect(warning.message.contains("0.800 m wide"), "\(warning)")
        // The warning names the wall the door was snapped onto and the wall the leaf may hang from, which is the
        // captured wall: its length and a neighbor of the other.
        let walls = extracted.room.walls
        let snapped = try #require(
            walls.firstIndex { warning.message.contains("snapped onto \($0.id) as") }, "\(warning)")
        let hinged = try #require(walls.firstIndex { warning.message.contains("hinged on \($0.id),") })
        #expect(isClose(walls[hinged].length, wall.length, within: 1e-6))
        #expect(abs(snapped - hinged) == 1 || abs(snapped - hinged) == walls.count - 1)
        #expect(
            extracted.room.openings.contains {
                $0.kind == .door && $0.wallID == walls[snapped].id && isClose($0.width, 0.8, within: 1e-6)
            })
    }

    @Test func clipsAnOpeningThatOverhangsItsWallEnd() throws {
        let fixture = try fixtureRoom("living-rect")
        let wall = fixture.walls[1]
        let overhanging = verticalPlane(
            id: "corner-window", classification: "window", from: wall.segment.point(at: wall.length - 0.8),
            to: wall.segment.point(at: wall.length + 0.2), bottom: 0.8, top: 2)
        let extracted = try extractor.extract(adding(overhanging, to: cleanBundle(fixture)), name: "Living")
        let warning = try #require(extracted.log.warnings.first { $0.subject == "corner-window" })
        #expect(warning.message.contains("clipped"))
        #expect(isClose(warning.value ?? 0, 0.2, within: 1e-6))
        #expect(extracted.room.openings.contains { isClose($0.width, 0.8, within: 1e-6) && $0.kind == .window })
    }

    @Test func usesOnlyPlanesOfTheCurrentRoom() throws {
        let fixture = try fixtureRoom("office-small")
        var bundle = cleanBundle(fixture)
        let neighbor = verticalPlane(
            id: "next-door-wall", classification: "wall", from: Vec2(x: 10, z: 0), to: Vec2(x: 10, z: 4), bottom: 0,
            top: 2.4)
        bundle.planes.append(neighbor)
        bundle.roomAnchors.append(
            VisionCaptureBundle.RoomAnchorRecord(
                id: "room-next-door", worldFromAnchor: Transform4.identity.values, isCurrentRoom: false,
                planeAnchorIDs: [neighbor.id], meshAnchorIDs: [], classifiedGeometries: []))
        let extracted = try extractor.extract(bundle, name: "Office")
        #expect(extracted.log.isComplete)
        let entry = try #require(extracted.log.entries.first { $0.subject == "next-door-wall" })
        #expect(entry.message.contains("not in the current room"))
        #expect(difference(extracted.room, from: fixture, kinds: visionKinds).maximumWallError <= 0.001)
    }

    @Test(arguments: ["living-rect", "bedroom-bay", "living-l-shaped"])
    func fitsWallsToRoomAnchorGeometryWhenWallPlanesAreMissing(_ name: String) throws {
        let fixture = try fixtureRoom(name)
        var bundle = cleanBundle(fixture)
        bundle.planes.removeAll { $0.classification == "wall" }
        let extracted = try extractor.extract(bundle, name: fixture.name)
        let warning = try #require(extracted.log.warnings.first { $0.message.contains("room anchor's wall geometry") })
        #expect(warning.subject == bundle.roomAnchors[0].id)
        let difference = difference(extracted.room, from: fixture, kinds: visionKinds)
        #expect(difference.maximumWallError <= 0.001, "\(difference)")
        #expect(difference.unmatchedOpenings.isEmpty, "\(difference)")
    }

    @Test func readsPlaneExtentsWithoutBoundaryVerticesWhicheverAxisIsTheNormal() throws {
        let fixture = try fixtureRoom("bedroom-bay")
        var bundle = cleanBundle(fixture)
        // Put each vertical plane's normal on the extent's local y and its height on local z, and drop the vertices.
        let normalOnY = Transform4(columns: (1, 0, 0), (0, 0, 1), (0, -1, 0), translation: (0, 0, 0))
        for index in bundle.planes.indices {
            bundle.planes[index].boundaryVertices = nil
            guard bundle.planes[index].alignment == "vertical" else { continue }
            let extent = Transform4(bundle.planes[index].anchorFromExtent)!
            bundle.planes[index].anchorFromExtent = extent.concatenating(normalOnY).values
        }
        let extracted = try extractor.extract(bundle, name: fixture.name)
        let difference = difference(extracted.room, from: fixture, kinds: visionKinds)
        #expect(difference.maximumWallError <= 0.001, "\(difference)")
        #expect(difference.maximumOffsetError <= 0.001, "\(difference)")
        #expect(difference.ceilingError <= 0.001, "\(difference)")
    }

    @Test func prefersPlaneVerticesOverAWrongExtent() throws {
        let fixture = try fixtureRoom("bedroom-bay")
        var bundle = cleanBundle(fixture)
        // Swap the extent's in-plane axes, move it off the plane's footprint and give it the wrong size; the vertices
        // stay right.
        let wrong = Transform4(columns: (0, 1, 0), (-1, 0, 0), (0, 0, 1), translation: (0.7, -0.4, 0))
        for index in bundle.planes.indices {
            let extent = Transform4(bundle.planes[index].anchorFromExtent)!
            bundle.planes[index].anchorFromExtent = extent.concatenating(wrong).values
            bundle.planes[index].extentWidth *= 1.7
            bundle.planes[index].extentHeight *= 0.4
        }
        let extracted = try extractor.extract(bundle, name: fixture.name)
        let difference = difference(extracted.room, from: fixture, kinds: visionKinds)
        #expect(difference.wallCountMatches, "\(difference)")
        #expect(difference.maximumWallError <= 0.001, "\(difference)")
        #expect(difference.maximumOffsetError <= 0.001, "\(difference)")
        #expect(difference.maximumWidthError <= 0.001, "\(difference)")
        #expect(difference.ceilingError <= 0.001, "\(difference)")
    }

    /// Without a usable extent, a plane with vertices is still read; its alignment label may be missing too.
    @Test(arguments: ["keep", "slanted"])
    func readsPlanesFromVerticesWhenTheExtentIsMalformed(_ alignment: String) throws {
        let fixture = try fixtureRoom("living-l-shaped")
        var bundle = cleanBundle(fixture)
        for index in bundle.planes.indices {
            bundle.planes[index].anchorFromExtent = []
            bundle.planes[index].extentWidth = .nan
            bundle.planes[index].extentHeight = .nan
            if alignment != "keep" {
                bundle.planes[index].alignment = alignment
            }
        }
        let extracted = try extractor.extract(bundle, name: fixture.name)
        let difference = difference(extracted.room, from: fixture, kinds: visionKinds)
        #expect(difference.wallCountMatches, "\(difference)")
        #expect(difference.maximumWallError <= 0.001, "\(difference)")
        #expect(difference.maximumOffsetError <= 0.001, "\(difference)")
        #expect(difference.maximumWidthError <= 0.001, "\(difference)")
        #expect(difference.ceilingError <= 0.001, "\(difference)")
        #expect(extracted.log.warnings.isEmpty, "\(extracted.log.warnings)")
    }

    /// The app records vertices for every plane; when a plane's list is empty or unusable, the extent is used and each
    /// such shell plane gets a warning, because the extent's axis layout is unverified.
    @Test func warnsForEachShellPlaneWhoseRecordedVerticesAreUnusable() throws {
        let fixture = try fixtureRoom("living-rect")
        var bundle = cleanBundle(fixture)
        var emptied: [String] = []
        for index in bundle.planes.indices where bundle.planes[index].classification == "wall" {
            bundle.planes[index].boundaryVertices = emptied.isEmpty ? [] : [[0, 0, 0], [1, 0]]
            emptied.append(bundle.planes[index].id)
        }
        let extracted = try extractor.extract(bundle, name: fixture.name)
        let flagged = extracted.log.warnings.filter { $0.subject != "planes" && $0.message.contains("vertices") }
            .map(\.subject)
        #expect(flagged.sorted() == emptied.sorted())
        #expect(difference(extracted.room, from: fixture, kinds: visionKinds).maximumWallError <= 0.001)
    }

    // MARK: Consistency warnings

    /// The indices of the bundle's wall planes. A synthetic wall plane's anchor sits at its start with the wall along
    /// local x and up along local y, and its extent is centered at `(extentWidth / 2, 0, 0)`.
    private func wallPlaneIndices(_ bundle: VisionCaptureBundle) -> [Int] {
        bundle.planes.indices.filter { bundle.planes[$0].classification == "wall" }
    }

    private func boundsWarning(_ extracted: ExtractedRoom) -> ExtractionLog.Entry? {
        extracted.log.warnings.first { $0.subject == "planes" && $0.message.contains("do not match their extent") }
    }

    @Test func doesNotWarnForAnIrregularWallOutlineWhoseBoundsMatchItsExtent() throws {
        let fixture = try fixtureRoom("living-rect")
        var bundle = cleanBundle(fixture)
        for index in wallPlaneIndices(bundle) {
            let length = bundle.planes[index].extentWidth
            let half = bundle.planes[index].extentHeight / 2
            // An L: full width along the floor, only the first 30% reaching the ceiling, and the densely sampled
            // left edge that an irregular ARKit boundary has. The bounds are exactly the extent's.
            let notch = 0.3 * length
            var outline: [[Double]] = [
                [0, -half, 0], [length, -half, 0], [length, 0, 0], [notch, 0, 0], [notch, half, 0],
            ]
            outline += stride(from: half, through: -half, by: -0.1).map { [0, $0, 0] }
            bundle.planes[index].boundaryVertices = outline
            let count = Double(outline.count)
            let mean = (0..<3).map { axis in outline.map { $0[axis] }.reduce(0, +) / count }
            let offset = ((mean[0] - length / 2) * (mean[0] - length / 2) + mean[1] * mean[1]).squareRoot()
            try #require(offset >= 0.2, "the vertex mean is only \(offset) m off the extent's center")
        }
        let extracted = try extractor.extract(bundle, name: fixture.name)
        #expect(extracted.log.warnings.isEmpty, "\(extracted.log.warnings)")
        #expect(difference(extracted.room, from: fixture, kinds: visionKinds).maximumWallError <= 0.001)
    }

    @Test func warnsWhenWallPlaneVerticesAreShiftedAlongTheWall() throws {
        let fixture = try fixtureRoom("living-rect")
        var bundle = cleanBundle(fixture)
        let walls = wallPlaneIndices(bundle)
        for index in walls {
            bundle.planes[index].boundaryVertices = bundle.planes[index].boundaryVertices?.map {
                [$0[0] + 0.10, $0[1], $0[2]]
            }
        }
        let extracted = try extractor.extract(bundle, name: fixture.name)
        let warning = try #require(boundsWarning(extracted), "\(extracted.log.warnings)")
        #expect(warning.value == Double(walls.count), "\(warning)")
        #expect(difference(extracted.room, from: fixture, kinds: visionKinds).maximumWallError <= 0.001)
    }

    @Test func warnsWhenWallPlaneVerticesSpanTooLittleOfTheirExtent() throws {
        let fixture = try fixtureRoom("living-rect")
        var bundle = cleanBundle(fixture)
        let walls = wallPlaneIndices(bundle)
        // The vertices, which the extractor reads, stay put; each extent grows around the same center so that they
        // span 60% of it.
        for index in walls {
            let length = bundle.planes[index].extentWidth
            bundle.planes[index].extentWidth = length / 0.6
        }
        let extracted = try extractor.extract(bundle, name: fixture.name)
        let warning = try #require(boundsWarning(extracted), "\(extracted.log.warnings)")
        #expect(warning.value == Double(walls.count), "\(warning)")
        #expect(!extracted.log.warnings.contains { $0.message.contains("do not fit") })
        #expect(difference(extracted.room, from: fixture, kinds: visionKinds).maximumWallError <= 0.001)
    }

    @Test func warnsWhenVerticesDoNotFitTheExtent() throws {
        let fixture = try fixtureRoom("living-rect")
        var bundle = cleanBundle(fixture)
        let index = try #require(bundle.planes.firstIndex { $0.classification == "wall" })
        bundle.planes[index].extentWidth /= 2
        let extracted = try extractor.extract(bundle, name: fixture.name)
        let warning = try #require(
            extracted.log.warnings.first { $0.subject == "planes" && $0.message.contains("do not fit") })
        #expect(warning.value == 1)
        #expect(boundsWarning(extracted) == nil, "one plane of four is not most of them")
    }

    @Test func countsPlanesReadFromTheirExtents() throws {
        let fixture = try fixtureRoom("living-rect")
        var bundle = cleanBundle(fixture)
        let shell = bundle.planes.indices.filter {
            ["wall", "door", "window", "floor", "ceiling"].contains(bundle.planes[$0].classification)
        }
        for index in shell.prefix(3) {
            bundle.planes[index].boundaryVertices = nil
        }
        let extracted = try extractor.extract(bundle, name: fixture.name)
        let warning = try #require(
            extracted.log.warnings.first { $0.subject == "planes" && $0.message.contains("read from their extents") })
        #expect(warning.value == 3)
        #expect(warning.message.hasPrefix("3 of \(shell.count) "), "\(warning)")
    }

    @Test func warnsWhenMostPlanesAreOutsideTheCurrentRoom() throws {
        let fixture = try fixtureRoom("living-rect")
        let clean = cleanBundle(fixture)
        #expect(!clean.roomAnchors.isEmpty)
        #expect(!(try extractor.extract(clean, name: "Clean")).log.warnings.contains { $0.subject == "room-anchor" })
        var bundle = clean
        // Another room's planes, one more than the current room's own.
        for (number, plane) in (clean.planes + [clean.planes[0]]).enumerated() {
            var other = plane
            other.id = "elsewhere-\(number)"
            bundle.planes.append(other)
        }
        let extracted = try extractor.extract(bundle, name: fixture.name)
        let warning = try #require(extracted.log.warnings.first { $0.subject == "room-anchor" })
        #expect(warning.value == Double(clean.planes.count + 1))
        #expect(warning.message.contains("not in the current room"))
    }

    @Test func recordsWhatSetTheFloorHeight() throws {
        let fixture = try fixtureRoom("living-rect")
        let bundle = cleanBundle(fixture)
        let extracted = try extractor.extract(bundle, name: fixture.name)
        #expect(extracted.log.floorSource == "the largest floor plane, floor")
        #expect(extracted.log.entries.contains { $0.subject == "floor" && $0.message.contains("the largest floor") })
        var noFloor = bundle
        noFloor.planes.removeAll { $0.classification == "floor" }
        let fromWalls = try extractor.extract(noFloor, name: fixture.name)
        #expect(fromWalls.log.floorSource?.contains("lowest wall plane") == true)
    }

    @Test func choosesTheLargestFloorByItsVerticesNotItsExtent() throws {
        let fixture = try fixtureRoom("living-rect")
        var bundle = cleanBundle(fixture)
        // A small floor patch 10 cm down whose extent claims 100 m × 100 m.
        let floor = try #require(bundle.planes.first { $0.classification == "floor" })
        var patch = floor
        patch.id = "step-down"
        patch.extentWidth = 100
        patch.extentHeight = 100
        patch.boundaryVertices = [[0, 0, -0.1], [0.5, 0, -0.1], [0.5, 0.5, -0.1], [0, 0.5, -0.1]]
        bundle = adding(patch, to: bundle)
        let extracted = try extractor.extract(bundle, name: fixture.name)
        #expect(abs(extracted.room.ceilingHeight - fixture.ceilingHeight) <= 0.001)
        #expect(extracted.log.warnings.contains { $0.message.contains("used the largest, \(floor.id)") })
    }

    // MARK: Origins

    @Test(arguments: fixtureRoomNames)
    func marksEverythingInACleanCaptureDetected(_ name: String) throws {
        let fixture = try fixtureRoom(name)
        let room = try extractor.extract(cleanBundle(fixture), name: fixture.name).room
        #expect(room.walls.allSatisfy { $0.origin == .detected }, "\(room.walls)")
        #expect(room.openings.allSatisfy { $0.origin == .detected }, "\(room.openings)")
    }

    @Test func leavesTheRoomTypeUnspecified() throws {
        let fixture = try fixtureRoom("bedroom-rect")
        #expect(try extractor.extract(cleanBundle(fixture), name: "Bed").room.roomType == .unspecified)
    }

    @Test func marksAWallThatClosesTheOutlineInferred() throws {
        let (_, bundle) = try missingWall4(keepAnchorGeometry: false)
        let extracted = try extractor.extract(bundle, name: "L")
        let logged = Set(
            extracted.log.warnings.filter { $0.message.hasPrefix("inferred: no plane") }.map(\.subject))
        try #require(logged.count == 1)
        for wall in extracted.room.walls {
            #expect(wall.origin == (logged.contains(wall.id) ? .inferred : .detected), "\(wall.id)")
        }
    }

    /// A wall fitted to a plane the room anchor does not list, or to the anchor's classified geometry, was observed.
    @Test(arguments: [false, true])
    func marksAWallFromAnUnlistedPlaneOrAnchorGeometryDetected(fromAnchorGeometry: Bool) throws {
        let (fixture, capture) = try missingWall4(keepAnchorGeometry: fromAnchorGeometry)
        var bundle = capture
        if !fromAnchorGeometry {
            let wall = try #require(fixture.wall("wall-4"))
            bundle.planes.append(unlistedWallPlane(on: wall, from: 0.3, to: wall.length - 0.4))
        }
        let room = try extractor.extract(bundle, name: "L").room
        #expect(room.walls.allSatisfy { $0.origin == .detected }, "\(room.walls)")
    }

    @Test func marksADoorReadFromAnOpenLeafInferred() throws {
        let fixture = try fixtureRoom("living-rect")
        let wall = fixture.walls[1]
        let hinge = wall.segment.point(at: 1.5) + wall.inwardNormal * 0.02
        let radians = 40 * Double.pi / 180
        let free = hinge + (wall.segment.direction * cos(radians) + wall.inwardNormal * sin(radians)) * 0.8
        let room = try extractor.extract(
            adding(
                verticalPlane(id: "open-leaf", classification: "door", from: hinge, to: free, bottom: 0.01, top: 2),
                to: cleanBundle(fixture)), name: "Living"
        ).room
        let leaf = try #require(room.openings.first { $0.kind == .door && isClose($0.width, 0.8, within: 1e-6) })
        #expect(leaf.origin == .inferred)
        #expect(room.openings.filter { $0.id != leaf.id }.allSatisfy { $0.origin == .detected })
    }

    @Test func marksAPassageAddedByHandAnnotated() throws {
        let fixture = try fixtureRoom("living-rect")
        let extracted = try extractor.extract(cleanBundle(fixture), name: "Living")
        let wall = try #require(
            extracted.room.walls.first { wall in !extracted.room.openings.contains { $0.wallID == wall.id } })
        let added = try extracted.addingPassages([PassageSpan(wallID: wall.id, offset: 1.0, width: 0.9)])
        let passage = try #require(added.room.openings.first { $0.kind == .passage })
        #expect(passage.origin == .annotated)
    }

    @Test func bundleRoundTripsThroughContractCoding() throws {
        let bundle = SyntheticCapture.visionBundle(
            from: try fixtureRoom("living-rect"), worldFromRoom: awkwardPlacement, noise: briefNoise, seed: 3)
        let data = try ContractCoding.encoder.encode(bundle)
        #expect(try ContractCoding.decoder.decode(VisionCaptureBundle.self, from: data) == bundle)
    }

    @Test func syntheticCaptureIsDeterministicForASeed() throws {
        let room = try fixtureRoom("living-narrow")
        let first = SyntheticCapture.visionBundle(
            from: room, worldFromRoom: awkwardPlacement, noise: briefNoise, seed: 9)
        let again = SyntheticCapture.visionBundle(
            from: room, worldFromRoom: awkwardPlacement, noise: briefNoise, seed: 9)
        let other = SyntheticCapture.visionBundle(
            from: room, worldFromRoom: awkwardPlacement, noise: briefNoise, seed: 10)
        #expect(first == again)
        #expect(first != other)
    }
}
