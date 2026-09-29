import Foundation
import Testing

@testable import AtelierCore

/// `DoorSwing`'s hinge and direction are required only for a hinged door.
struct DoorSwingTests {
    private let square = [Vec2(x: 0, z: 0), Vec2(x: 0, z: 4), Vec2(x: 4, z: 4), Vec2(x: 4, z: 0)]

    private func room(swing: DoorSwing?) -> Room {
        makeRoom(
            outline: square,
            openings: [
                Opening(
                    id: "door-1", kind: .door, wallID: "wall-1", offset: 0.5, width: 0.9, sillHeight: 0,
                    height: 2.03, swing: swing)
            ])
    }

    private func issues(_ room: Room) -> [ValidationIssue] {
        do {
            _ = try room.validated()
            return []
        } catch {
            return error.issues
        }
    }

    private func schemaIssues(_ room: Room) throws -> [ValidationIssue] {
        JSONSchemaValidator.validate(
            try ContractCoding.encoder.encode(room), against: Room.jsonSchema, definitions: ContractSchemas.definitions)
    }

    @Test(arguments: [DoorSwing.Style.sliding, .pocket, .bifold])
    func styleAloneValidatesAndRoundTrips(_ style: DoorSwing.Style) throws {
        let original = room(swing: DoorSwing(style: style))
        let valid = try original.validated()
        #expect(valid.openings[0].swing == DoorSwing(style: style))

        let data = try ContractCoding.encoder.encode(valid)
        let text = try #require(String(data: data, encoding: .utf8))
        #expect(!text.contains("\"hinge\"") && !text.contains("\"direction\""))
        #expect(try ContractCoding.decoder.decode(Room.self, from: data) == valid)
        #expect(try schemaIssues(valid) == [])
    }

    @Test func hingeAndDirectionOnANonHingedDoorAreAcceptedAndIgnored() throws {
        let valid = try room(swing: DoorSwing(style: .pocket, hinge: .nearEnd, direction: .outward)).validated()
        #expect(valid.openings[0].swingSectors(in: valid) == [])
        #expect(try schemaIssues(valid) == [])
    }

    @Test func hingedDoorWithoutHingeFailsNamingTheOpeningAndTheField() throws {
        let found = issues(room(swing: DoorSwing(style: .hinged, direction: .inward)))
        #expect(found.count == 1)
        let issue = try #require(found.first)
        #expect(issue.path == "/openings/0/swing/hinge")
        #expect(issue.problem.contains("door-1") && issue.problem.contains("hinge"), "\(issue.problem)")
    }

    @Test func hingedDoorWithoutDirectionFailsNamingTheOpeningAndTheField() throws {
        let found = issues(room(swing: DoorSwing(style: .hinged, hinge: .nearStart)))
        #expect(found.count == 1)
        let issue = try #require(found.first)
        #expect(issue.path == "/openings/0/swing/direction")
        #expect(issue.problem.contains("door-1") && issue.problem.contains("direction"), "\(issue.problem)")
    }

    @Test func schemaRequiresHingeAndDirectionOnlyForAHingedDoor() throws {
        let missingHinge = try schemaIssues(room(swing: DoorSwing(style: .hinged, direction: .inward)))
        #expect(missingHinge.map(\.path) == ["/openings/0/swing/hinge"], "\(missingHinge)")
        let missingBoth = try schemaIssues(room(swing: DoorSwing(style: .hinged)))
        #expect(Set(missingBoth.map(\.path)) == ["/openings/0/swing/hinge", "/openings/0/swing/direction"])
        #expect(try schemaIssues(room(swing: DoorSwing(style: .hinged, hinge: .nearEnd, direction: .inward))) == [])
    }

    @Test func aHingedSwingMissingAFieldIsReadAsIfUnannotatedThere() throws {
        // Only an unvalidated room can hold one; geometry still has to answer.
        let base = room(swing: nil)
        var door = base.openings[0]
        door.swing = DoorSwing(style: .hinged, direction: .inward)
        #expect(door.swingSectors(in: base)?.count == 2)
        door.swing = DoorSwing(style: .hinged, hinge: .nearEnd)
        let sectors = try #require(door.swingSectors(in: base))
        #expect(sectors.count == 1)
        #expect(sectors.first?.center == door.segment(in: base)?.b)
    }
}
