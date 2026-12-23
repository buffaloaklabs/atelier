import Foundation
import Testing

@testable import AtelierCore

/// Cabinets and closets in one room: neither's answers touch the other's (decisions 1312, 1364, 1430 and 1432).
struct CabinetryAndClosetTests {
    private static let white = CabinetryContractTests.white

    /// The dining room with its made-up cabinets.
    private static func dining() throws -> Room { try fixtureCatalog.room("dining-cabinets").validated() }

    private static let finish = RoomAnswer.featureFinishes(
        featureIDs: ["baseCabinet-1", "baseCabinet-2"], body: .set(white), counter: .keep)

    /// A closet 2 m wide behind wall-4, which nothing stands on, through a new door.
    private static func closetAnswer(in room: Room, ceiling: Double = 2.44) throws -> RoomAnswer {
        let wall = try #require(room.wall("wall-4"))
        let rectangle = ClosetRectangle(left: 0.5, width: 2, depth: 0.6, wall: Closet.standardWallThickness)
        let outline = try #require(rectangle.outline(onWall: wall.id, offset: 1.5, doorWidth: 0.8, in: room))
        return .addCloset(
            Closet(id: "ignored", outline: outline, ceilingHeight: ceiling, openingIDs: [], origin: .annotated),
            door: NewClosetDoor(wallID: wall.id, offset: 1.5, width: 0.8, height: 2.03))
    }

    @Test func aFinishThenAClosetIsAClosetThenAFinish() throws {
        let room = try Self.dining()
        let closet = try Self.closetAnswer(in: room)
        let finished = try room.answering(Self.finish)
        let both = try finished.answering(closet)
        #expect(both == (try room.answering(closet).answering(Self.finish)))
        #expect(
            both.fixedFeatures == finished.fixedFeatures && both.fixedFeature("baseCabinet-2")?.bodyFinish == Self.white
        )
        #expect(both.closets?.map(\.id) == ["closet-1"])
        #expect(both.schemaVersion == Room.cabinetrySchemaVersion)
        let data = try ContractCoding.encoder.encode(both)
        #expect(try ContractCoding.decoder.decode(Room.self, from: data).validated() == both)
        // The closet gone again, the cabinets keep the version up.
        let removed = try both.answering(.removeCloset(closetID: "closet-1"))
        #expect(removed.closets == nil && removed.fixedFeatures == finished.fixedFeatures)
        #expect(removed.schemaVersion == Room.cabinetrySchemaVersion)
    }

    /// The new closet's ID is no feature's and no reserved one.
    @Test func aNewClosetSkipsAFeaturesIDAndAReservedOne() throws {
        var room = try Self.dining()
        room.fixedFeatures[0].id = "closet-1"
        room = try room.validated()
        let answered = try room.answering(try Self.closetAnswer(in: room), reservingClosetIDs: ["closet-2"])
        #expect(answered.closets?.map(\.id) == ["closet-3"])
        #expect(answered.fixedFeatures == room.fixedFeatures)
    }

    /// The ceiling is asked of the closet an answer adds or changes, and of no other answer.
    @Test func aLowClosetIsRefusedAndAFinishBesideAStoredOneIsNot() throws {
        let room = try Self.dining().answering(Self.finish)
        let low = try Self.closetAnswer(in: room, ceiling: 1.9)
        #expect(throws: RoomAnswerError.self) { try room.answering(low) }
        let stored = try room.applying(low).validated()
        let finished = try stored.answering(
            .featureFinishes(featureIDs: ["island-1"], body: .set(Self.white), counter: .keep))
        #expect(finished.closets == stored.closets && finished.fixedFeature("island-1")?.bodyFinish == Self.white)
        #expect(throws: RoomAnswerError.self) { try stored.answering(.setCloset(try #require(stored.closets?[0]))) }
    }
}
