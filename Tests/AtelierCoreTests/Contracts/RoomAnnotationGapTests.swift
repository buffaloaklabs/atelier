import Foundation
import Testing

@testable import AtelierCore

/// `Room.annotationGaps`: what a person still has to supply before a room is ready to design in.
struct RoomAnnotationGapTests {
    private let square = [Vec2(x: 0, z: 0), Vec2(x: 0, z: 4), Vec2(x: 4, z: 4), Vec2(x: 4, z: 0)]
    private let hinged = DoorSwing(style: .hinged, hinge: .nearStart, direction: .inward)

    private func opening(
        _ id: String, _ kind: Opening.Kind, on wallID: String, offset: Double = 1, swing: DoorSwing? = nil,
        origin: ElementOrigin? = nil
    ) -> Opening {
        Opening(
            id: id, kind: kind, wallID: wallID, offset: offset, width: 0.9, sillHeight: kind == .window ? 0.9 : 0,
            height: kind == .window ? 1.2 : 2.03, swing: swing, origin: origin)
    }

    /// A room with one annotated door: nothing left to supply.
    private func readyRoom() -> Room {
        makeRoom(outline: square, openings: [opening("door-1", .door, on: "wall-1", swing: hinged)])
    }

    @Test func aFullyAnnotatedRoomHasNoGaps() {
        #expect(readyRoom().annotationGaps == [])
    }

    @Test func noDoorOrPassage() {
        let room = makeRoom(outline: square, openings: [opening("window-1", .window, on: "wall-2")])
        #expect(room.annotationGaps == [.noDoorOrPassage])
    }

    @Test func aClosetDoorIsNotAWayIn() {
        let room = makeRoom(outline: square, openings: [opening("closet-1", .closetDoor, on: "wall-2", swing: hinged)])
        #expect(room.annotationGaps == [.noDoorOrPassage])
    }

    @Test func eachDoorAndClosetDoorWithoutASwing() {
        let room = makeRoom(
            outline: square,
            openings: [
                opening("door-1", .door, on: "wall-1"),
                opening("passage-1", .passage, on: "wall-2"),
                opening("closet-1", .closetDoor, on: "wall-3"),
                opening("window-1", .window, on: "wall-4"),
            ])
        #expect(
            room.annotationGaps == [
                .mainEntryUnchosen(candidateIDs: ["door-1", "passage-1"]),
                .doorWithoutSwing(openingID: "door-1"),
                .doorWithoutSwing(openingID: "closet-1"),
            ])
    }

    @Test func roomTypeUnspecified() {
        var room = readyRoom()
        room.roomType = .unspecified
        #expect(room.annotationGaps == [.roomTypeUnspecified])
        room.roomType = .other
        #expect(room.annotationGaps == [])
    }

    @Test func mainEntryOnlyWhenThereIsMoreThanOneWayIn() {
        var room = makeRoom(
            outline: square,
            openings: [
                opening("door-1", .door, on: "wall-1", swing: hinged), opening("passage-1", .passage, on: "wall-3"),
            ])
        #expect(room.annotationGaps == [.mainEntryUnchosen(candidateIDs: ["door-1", "passage-1"])])
        room.mainEntryID = "passage-1"
        #expect(room.annotationGaps == [])
    }

    @Test func eachInferredWallOpeningAndFeature() {
        var room = makeRoom(
            outline: square,
            openings: [
                opening("door-1", .door, on: "wall-1", swing: hinged, origin: .inferred),
                opening("window-1", .window, on: "wall-2", origin: .detected),
            ],
            fixedFeatures: [
                FixedFeature(
                    id: "column-1", kind: .column,
                    footprint: OrientedBox(center: Vec2(x: 2, z: 2), width: 0.3, depth: 0.3, yawDegrees: 0),
                    height: 2.44, blocksFloor: true, origin: .inferred)
            ])
        room.walls[2].origin = .inferred
        room.walls[0].origin = .detected
        room.walls[3].origin = .annotated
        #expect(
            room.annotationGaps == [
                .inferredWall(wallID: "wall-3"), .inferredOpening(openingID: "door-1"),
                .inferredFixedFeature(featureID: "column-1"),
            ])
        room.walls[2].origin = .annotated
        room.openings[0].origin = .annotated
        room.fixedFeatures[0].origin = .annotated
        #expect(room.annotationGaps == [])
    }

    /// Room-wide gaps first, then walls, openings and fixed features in file order, an opening's origin before its
    /// swing.
    @Test func gapsComeInAStableOrder() {
        var room = makeRoom(
            outline: square,
            openings: [
                opening("door-2", .door, on: "wall-3", origin: .inferred),
                opening("door-1", .door, on: "wall-1"),
            ])
        room.roomType = .unspecified
        room.walls[1].origin = .inferred
        #expect(
            room.annotationGaps == [
                .roomTypeUnspecified,
                .mainEntryUnchosen(candidateIDs: ["door-2", "door-1"]),
                .inferredWall(wallID: "wall-2"),
                .inferredOpening(openingID: "door-2"),
                .doorWithoutSwing(openingID: "door-2"),
                .doorWithoutSwing(openingID: "door-1"),
            ])
    }

    @Test func everyGapDescribesItselfInPlainLanguage() {
        let gaps: [RoomAnnotationGap] = [
            .roomTypeUnspecified, .noDoorOrPassage, .mainEntryUnchosen(candidateIDs: ["door-1", "passage-1"]),
            .doorWithoutSwing(openingID: "door-1"), .inferredWall(wallID: "wall-3"),
            .inferredOpening(openingID: "door-2"), .inferredFixedFeature(featureID: "column-1"),
        ]
        for gap in gaps {
            #expect(!gap.description.isEmpty && gap.description.hasSuffix("."), "\(gap)")
        }
        #expect(RoomAnnotationGap.doorWithoutSwing(openingID: "door-1").description.contains("closet door"))
        #expect(RoomAnnotationGap.inferredWall(wallID: "wall-3").description.contains("wall-3"))
        #expect(
            RoomAnnotationGap.mainEntryUnchosen(candidateIDs: ["door-1", "passage-1"]).description.contains(
                "door-1 or passage-1"))
    }

    /// A room with gaps is still valid and can still be evaluated; a door without a swing is treated as before.
    @Test func gapsAreNotValidation() throws {
        var room = try fixtureCatalog.room("living-rect")
        let layout = try fixtureCatalog.layout(room: "living-rect", variant: "good")
        let before = RuleCatalog.standard.evaluate(room: room, layout: layout)
        room.roomType = .unspecified
        room.walls[0].origin = .inferred
        #expect(!room.annotationGaps.isEmpty)
        let valid = try room.validated()
        #expect(RuleCatalog.standard.evaluate(room: valid, layout: layout) == before)
    }

    /// Every fixture room is hand-authored with its type, every door's swing and, where it has more than one way in,
    /// its main entry, so none has a gap.
    @Test func fixtureRoomsHaveNoGaps() throws {
        #expect(fixtureCatalog.rooms().count == 11)
        for name in fixtureCatalog.rooms() {
            #expect(try fixtureCatalog.room(name).annotationGaps == [], "\(name)")
        }
    }
}
