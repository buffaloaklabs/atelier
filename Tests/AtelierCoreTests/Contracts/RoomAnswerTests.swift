import Foundation
import Testing

@testable import AtelierCore

/// `RoomAnswer` and `Room.answering(_:)`: a person's answer to an annotation gap (decision 351).
struct RoomAnswerTests {
    private let hinged = DoorSwing(style: .hinged, hinge: .nearStart, direction: .inward)

    private func livingRect() throws -> Room {
        try FixtureCatalog().room("living-rect").validated()
    }

    /// `living-rect` with `door-1`'s swing cleared and its type unspecified.
    private func gappedLivingRect() throws -> Room {
        var room = try livingRect()
        room.openings[0].swing = nil
        room.roomType = .unspecified
        return room
    }

    @Test func answeringADoorFillsItsGap() throws {
        let room = try gappedLivingRect()
        #expect(room.annotationGaps.contains(.doorWithoutSwing(openingID: "door-1")))
        let answered = try room.answering(.door(openingID: "door-1", kind: .door, swing: hinged))
        #expect(!answered.annotationGaps.contains(.doorWithoutSwing(openingID: "door-1")))
        #expect(answered.opening("door-1")?.origin == .annotated)
        #expect(answered.opening("door-1")?.swing == hinged)
        #expect(answered.outline == room.outline && answered.walls == room.walls)
    }

    @Test func aClosetDoorIsADoorAnswer() throws {
        var room = try gappedLivingRect()
        room.openings.append(
            Opening(id: "door-2", kind: .door, wallID: "wall-2", offset: 1, width: 0.8, sillHeight: 0, height: 2.03))
        let answered = try room.answering(
            .door(openingID: "door-2", kind: .closetDoor, swing: DoorSwing(style: .sliding)))
        #expect(answered.opening("door-2")?.kind == .closetDoor)
        #expect(answered.opening("door-2")?.origin == .annotated)
    }

    @Test func aHingedSwingNeedsBothParts() throws {
        let room = try gappedLivingRect()
        #expect(throws: RoomAnswerError.hingedNeedsHingeAndDirection(openingID: "door-1")) {
            try room.answering(
                .door(openingID: "door-1", kind: .door, swing: DoorSwing(style: .hinged, direction: .inward)))
        }
    }

    @Test func aWindowIsNotADoor() throws {
        let room = try gappedLivingRect()
        #expect(throws: RoomAnswerError.wrongKind(id: "window-1", kind: "window")) {
            try room.answering(.door(openingID: "window-1", kind: .door, swing: hinged))
        }
        #expect(throws: RoomAnswerError.wrongKind(id: "door-1", kind: "window")) {
            try room.answering(.door(openingID: "door-1", kind: .window, swing: hinged))
        }
    }

    @Test func theMainEntryMustBeAWayIn() throws {
        var room = try gappedLivingRect()
        #expect(throws: RoomAnswerError.wrongKind(id: "window-1", kind: "window")) {
            try room.answering(.mainEntry(openingID: "window-1"))
        }
        room.openings.append(
            Opening(id: "door-2", kind: .door, wallID: "wall-2", offset: 1, width: 0.8, sillHeight: 0, height: 2.03))
        #expect(room.annotationGaps.contains(.mainEntryUnchosen(candidateIDs: ["door-1", "door-2"])))
        let answered = try room.answering(.mainEntry(openingID: "door-2"))
        #expect(answered.mainEntryID == "door-2")
        #expect(!answered.annotationGaps.contains { if case .mainEntryUnchosen = $0 { true } else { false } })
        #expect(throws: RoomAnswerError.unknownElement("door-9")) {
            try room.answering(.mainEntry(openingID: "door-9"))
        }
    }

    @Test func addingAWayInNamesTheNextDoor() throws {
        var room = try livingRect()
        room.openings.removeAll { $0.id == "door-1" }
        #expect(room.annotationGaps.contains(.noDoorOrPassage))
        let answered = try room.answering(
            .addWayIn(kind: .door, wallID: "wall-2", offset: 1.0, width: 0.81, height: RoomAnswer.standardDoorHeight))
        let door = try #require(answered.opening("door-1"))
        #expect(door.sillHeight == 0 && door.origin == .annotated && door.height == 2.032 && door.wallID == "wall-2")
        #expect(!answered.annotationGaps.contains(.noDoorOrPassage))
        let passage = try answered.answering(
            .addWayIn(kind: .passage, wallID: "wall-1", offset: 0.2, width: 1.0, height: 2.0))
        #expect(passage.opening("passage-1") != nil)
        #expect(throws: RoomAnswerError.wrongKind(id: "wayIn", kind: "window")) {
            try room.answering(.addWayIn(kind: .window, wallID: "wall-2", offset: 1, width: 0.8, height: 2))
        }
    }

    @Test func aWayInThatRunsPastItsWallIsInvalid() throws {
        var room = try livingRect()
        room.openings.removeAll { $0.id == "door-1" }
        #expect {
            try room.answering(.addWayIn(kind: .door, wallID: "wall-2", offset: 4.0, width: 0.9, height: 2.032))
        } throws: { error in
            if case RoomAnswerError.invalid(let issues) = error { !issues.isEmpty } else { false }
        }
    }

    @Test func confirmingAnInferredOpeningMayCorrectIt() throws {
        var room = try livingRect()
        room.openings[1].origin = .inferred
        #expect(room.annotationGaps.contains(.inferredOpening(openingID: "window-1")))
        let answered = try room.answering(.confirmOpening(openingID: "window-1", offset: 1.55, width: 1.18))
        let window = try #require(answered.opening("window-1"))
        #expect(window.origin == .annotated && window.offset == 1.55 && window.width == 1.18)
        #expect(!answered.annotationGaps.contains(.inferredOpening(openingID: "window-1")))
        let unchanged = try room.answering(.confirmOpening(openingID: "window-1", offset: nil, width: nil))
        #expect(unchanged.opening("window-1")?.offset == 1.5)
    }

    @Test func confirmingAWallChangesOnlyItsOrigin() throws {
        var room = try livingRect()
        room.walls[2].origin = .inferred
        let answered = try room.answering(.confirmWall(wallID: "wall-3"))
        var expected = room
        expected.walls[2].origin = .annotated
        #expect(answered == expected)
        #expect(throws: RoomAnswerError.unknownElement("wall-9")) { try room.answering(.confirmWall(wallID: "wall-9")) }
    }

    @Test func confirmingAFixedFeature() throws {
        var room = try FixtureCatalog().room("living-l-shaped").validated()
        let id = try #require(room.fixedFeatures.first?.id)
        room.fixedFeatures[0].origin = .inferred
        let answered = try room.answering(.confirmFixedFeature(featureID: id))
        #expect(answered.fixedFeatures[0].origin == .annotated)
        #expect(answered.fixedFeatures[0].footprint == room.fixedFeatures[0].footprint)
    }

    @Test func correctingTheCeilingSetsEveryWall() throws {
        let room = try gappedLivingRect()
        let answered = try room.answering(.ceilingHeight(2.7432))
        #expect(answered.ceilingHeight == 2.7432)
        #expect(answered.walls.allSatisfy { $0.height == 2.7432 })
        #expect(answered.outline == room.outline)
        #expect(answered.walls.map(\.start) == room.walls.map(\.start))
        #expect(answered.walls.map(\.end) == room.walls.map(\.end))
        #expect(answered.walls.map(\.origin) == room.walls.map(\.origin))
        #expect(answered.openings == room.openings)
        #expect(answered.annotationGaps == room.annotationGaps)
    }

    @Test func aCeilingBelowAnOpeningIsRefused() throws {
        let room = try livingRect()
        let top = 0.76 + 1.37
        #expect(isClose(room.lowestCeiling, top))
        for height in [2.0, 11, .nan] {
            #expect {
                try room.answering(.ceilingHeight(height))
            } throws: { error in
                guard case RoomAnswerError.ceilingOutOfRange(_, let lowest, let highest) = error else { return false }
                return isClose(lowest, top) && highest == 10
            }
        }
        #expect(try room.answering(.ceilingHeight(top)).ceilingHeight == top)
    }

    @Test func measuringAnOpening() throws {
        let room = try livingRect()
        let answered = try room.answering(.measurement(openingID: "window-1", sillHeight: 0.80, height: nil))
        let window = try #require(answered.opening("window-1"))
        #expect(window.sillHeight == 0.80 && window.height == 1.37 && window.origin == .annotated)
        #expect {
            try room.answering(.measurement(openingID: "window-1", sillHeight: 1.2, height: 1.37))
        } throws: { error in
            if case RoomAnswerError.invalid = error { true } else { false }
        }
    }

    @Test func normalizedReportsWhatValidatedThrows() throws {
        var room = try livingRect()
        room.openings[1].height = 2.0  // 0.76 + 2.0 = 2.76, above the 2.44 m walls
        room.outline.reverse()  // clockwise, as an import writes it
        let (normalized, issues) = room.normalized()
        #expect(issues.count == 1)
        #expect(issues.first?.path == "/openings/1/height")
        #expect(normalized.outlinePolygon.signedArea < 0)
        #expect(throws: ValidationError(issues: issues)) { try room.validated() }
        let fixed = try room.applying(.ceilingHeight(3.0)).validated()
        #expect(fixed.ceilingHeight == 3.0)
    }

    @Test func everyAnswerRoundTrips() throws {
        let answers: [RoomAnswer] = [
            .mainEntry(openingID: "door-1"),
            .door(openingID: "door-1", kind: .closetDoor, swing: DoorSwing(style: .bifold, direction: .outward)),
            .addWayIn(kind: .passage, wallID: "wall-2", offset: 1, width: 0.9, height: 2.032),
            .confirmWall(wallID: "wall-3"),
            .confirmOpening(openingID: "window-1", offset: 1.5, width: nil),
            .confirmOpening(openingID: "window-1", offset: nil, width: nil),
            .confirmFixedFeature(featureID: "fireplace-1"),
            .measurement(openingID: "window-1", sillHeight: 0.8, height: nil),
            .ceilingHeight(2.7432),
        ]
        for answer in answers {
            let data = try ContractCoding.encoder.encode(answer)
            let text = String(decoding: data, as: UTF8.self)
            #expect(text.contains("\"type\""))
            #expect(try ContractCoding.decoder.decode(RoomAnswer.self, from: data) == answer)
            let issues = JSONSchemaValidator.validate(
                data, against: RoomAnswer.jsonSchema, definitions: ContractSchemas.definitions)
            #expect(issues.isEmpty, "\(text): \(issues)")
        }
    }

    @Test func answersNeverMoveGeometry() throws {
        var room = try gappedLivingRect()
        room.walls[0].origin = .inferred
        room.openings[1].origin = .inferred
        let answers: [RoomAnswer] = [
            .door(openingID: "door-1", kind: .door, swing: hinged),
            .confirmWall(wallID: "wall-1"),
            .confirmOpening(openingID: "window-1", offset: 1.4, width: 1.1),
            .measurement(openingID: "window-2", sillHeight: 0.7, height: 1.3),
            .ceilingHeight(2.6),
            .addWayIn(kind: .passage, wallID: "wall-2", offset: 0.5, width: 1, height: 2),
        ]
        for answer in answers {
            let answered = try room.answering(answer)
            #expect(answered.outline == room.outline, "\(answer)")
            #expect(answered.walls.map(\.start) == room.walls.map(\.start), "\(answer)")
            #expect(answered.walls.map(\.end) == room.walls.map(\.end), "\(answer)")
            let named: Set<String> =
                switch answer {
                case .door(let id, _, _), .confirmOpening(let id, _, _), .measurement(let id, _, _): [id]
                default: []
                }
            for opening in room.openings where !named.contains(opening.id) {
                #expect(answered.opening(opening.id) == opening, "\(answer) \(opening.id)")
            }
        }
    }
}

/// `RoomAnswer.surfaces`: the room's finishes set and cleared as an answer (decision 763).
struct RoomSurfacesAnswerTests {
    static let oak = SurfaceFinish(kind: .wood, source: .lab)
    static let green = SurfaceFinish(kind: .paint, color: LabColor(l: 55, a: -20, b: 15), source: .hex)

    @Test func surfacesAnswerSetsAndClears() throws {
        let room = try Samples.room.validated()
        let before = try ContractCoding.encoder.encode(room)
        let set = try room.answering(.surfaces(RoomSurfaces(floor: Self.oak)))
        #expect(set.surfaces == RoomSurfaces(floor: Self.oak))
        #expect(set.schemaVersion == 3)
        for clear in [RoomSurfaces?.none, RoomSurfaces()] {
            let cleared = try set.answering(.surfaces(clear))
            #expect(cleared.surfaces == nil)
            #expect(cleared.schemaVersion == 1)
            #expect(try ContractCoding.encoder.encode(cleared) == before)
        }
        var peaked = room
        peaked.ceilingPeakHeight = 3.2
        #expect(
            try peaked.answering(.surfaces(RoomSurfaces(floor: Self.oak))).answering(.surfaces(nil)).schemaVersion == 2)
    }

    @Test func surfacesAnswerNamingAnUnknownWallIsInvalid() throws {
        let room = try Samples.room.validated()
        #expect(
            throws: RoomAnswerError.invalid([
                ValidationIssue(path: "/surfaces/wallFinishes/0/wallID", problem: "names unknown wall 'wall-9'")
            ])
        ) {
            try room.answering(
                .surfaces(RoomSurfaces(wallFinishes: [WallFinish(wallID: "wall-9", finish: Self.green)])))
        }
    }

    @Test func surfacesAnswerRoundTripsAndMatchesItsSchema() throws {
        for answer in [RoomAnswer.surfaces(RoomSurfaces(walls: Self.green)), .surfaces(nil)] {
            let data = try ContractCoding.encoder.encode(answer)
            #expect(try ContractCoding.decoder.decode(RoomAnswer.self, from: data) == answer)
            #expect(
                JSONSchemaValidator.validate(
                    data, against: RoomAnswer.jsonSchema, definitions: ContractSchemas.definitions
                )
                .isEmpty)
        }
    }

    @Test func historyLinesWithImagesAreVersionSix() {
        let date = Date(timeIntervalSince1970: 1_790_000_000)
        let imaged = RoomSurfaces(walls: SurfaceFinish(kind: .paint, source: .image, image: Samples.wallImage))
        #expect(HistoryEntry.currentSchemaVersion == HistoryEntry.fixedFeatureEditsSchemaVersion)
        #expect(HistoryEntry.surfaceImageSchemaVersion <= HistoryEntry.currentSchemaVersion)
        #expect(HistoryEntry.surfaceImageSchemaVersion == 6)
        #expect(
            HistoryEntry(timestamp: date, variant: "main", roomAnswer: .surfaces(imaged), actor: .user).schemaVersion
                == 6)
        #expect(
            HistoryEntry(timestamp: date, variant: "main", operation: .setSurfaces(imaged), actor: .user)
                .schemaVersion == 6)
        #expect(
            HistoryEntry(
                timestamp: date, variant: "main", roomAnswer: .surfaces(RoomSurfaces(walls: Self.green)),
                actor: .user
            ).schemaVersion == 5)
        #expect(
            HistoryEntry(timestamp: date, variant: "main", operation: .setSurfaces(nil), actor: .user).schemaVersion
                == 5)
    }

    @Test func anImageAnswerSetsVersionFourAndClearsBack() throws {
        let room = try Samples.room.validated()
        let imaged = RoomSurfaces(walls: SurfaceFinish(kind: .paint, source: .image, image: Samples.wallImage))
        let set = try room.answering(.surfaces(imaged))
        #expect(set.schemaVersion == 4)
        #expect(try set.answering(.surfaces(nil)) == room)
    }
}
