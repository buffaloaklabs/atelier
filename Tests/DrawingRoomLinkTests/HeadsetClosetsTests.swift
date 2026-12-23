import AtelierCore
import Foundation
import Testing

@testable import DrawingRoomLink

/// The headset is sent a room without its closets and every item, those in the closets included (decision 1320).
struct HeadsetClosetsTests {
    @Test func theHeadsetIsSentNoClosetsButEveryItem() async throws {
        let room = try linkFixtures.room("bedroom-closets").validated()
        #expect(room.schemaVersion == 10)
        let layout = try linkFixtures.layout(room: "bedroom-closets", variant: "dresser-in-walk-in")
            .validated(in: room)
        let made = try await SceneMessage.make(
            room: room, layout: layout, layoutName: "bedroom-closets – dresser-in-walk-in", invalidSummary: nil,
            pieceModels: [:], digests: ModelDigests())
        #expect(made.notes.isEmpty)

        // What the headset reads from the wire.
        let data = try ContractCoding.encoder.encode(made.scene)
        let scene = try ContractCoding.decoder.decode(SceneMessage.self, from: data).checked()
        #expect(scene.room.closets == nil)
        #expect(scene.room.schemaVersion < 10)
        #expect(scene.room.openings == room.openings)
        #expect(scene.room.openings.filter { $0.kind == .closetDoor }.count == 2)
        #expect(throws: Never.self) { try scene.layout.validated(in: scene.room.validated()) }
        #expect(scene.layout.items.map(\.id) == layout.items.map(\.id))
        let dresser = try #require(scene.layout.items.first { $0.id == "dresser-2" })
        #expect(dresser.position == Vec2(x: 1.375, z: -1.35))
        #expect(dresser == layout.items.first { $0.id == "dresser-2" })
    }

    /// The headset draws neither a closet nor a cabinet, so a scene has neither and no note (decisions 1320 and 1370).
    @Test func aRoomWithClosetsAndCabinetsIsSentWithoutEither() async throws {
        var room = try linkFixtures.room("bedroom-closets").validated()
        let plain = HeadsetClosets.stripped(room)
        room.fixedFeatures += try linkFixtures.room("dining-cabinets").fixedFeatures.filter {
            ["baseCabinet-1", "wallCabinet-1"].contains($0.id)
        }
        room = try room.validated()
        #expect(room.closets?.count == 2 && room.schemaVersion == Room.cabinetrySchemaVersion)
        let layout = try linkFixtures.layout(room: "bedroom-closets", variant: "dresser-in-walk-in")
            .validated(in: room)
        let made = try await SceneMessage.make(
            room: room, layout: layout, layoutName: "bedroom-closets – dresser-in-walk-in", invalidSummary: nil,
            pieceModels: [:], digests: ModelDigests())
        #expect(made.notes.isEmpty)
        let data = try ContractCoding.encoder.encode(made.scene)
        let scene = try ContractCoding.decoder.decode(SceneMessage.self, from: data).checked()
        #expect(scene.room.closets == nil && scene.room.schemaVersion == plain.schemaVersion)
        #expect(scene.room.fixedFeatures.map(\.id) == ["baseCabinet-1"])
        #expect(scene.room.fixedFeatures.allSatisfy { $0.kind == .builtIn && !$0.needsCabinetryVersion })
        #expect(scene.layout.items.map(\.id) == layout.items.map(\.id))
        #expect(throws: Never.self) { try scene.layout.validated(in: scene.room.validated()) }
    }

    @Test func strippingClosetsAloneIsNotAChange() throws {
        let room = try linkFixtures.room("bedroom-closets").validated()
        let layout = try linkFixtures.layout(room: "bedroom-closets", variant: "good").validated(in: room)
        let stripped = try HeadsetSurfaces.stripped(room: room, layout: layout)
        #expect(!stripped.changed)
        #expect(stripped.room == HeadsetClosets.stripped(room))
        #expect(stripped.room.closets == nil)
        #expect(stripped.layout == layout)
    }

    @Test func aRoomWithClosetsAndAFloorImageLosesBoth() throws {
        var room = try linkFixtures.room("bedroom-closets")
        room.surfaces = RoomSurfaces(
            floor: SurfaceFinish(
                kind: .wood, color: HeadsetSurfacesTests.oak, source: .photo, image: HeadsetSurfacesTests.image("a")))
        room = try room.validated()
        let layout = try linkFixtures.layout(room: "bedroom-closets", variant: "good").validated(in: room)
        let stripped = try HeadsetSurfaces.stripped(room: room, layout: layout)
        #expect(stripped.changed)
        #expect(stripped.room.closets == nil)
        #expect(stripped.room.surfaces?.floor?.image == nil)
        #expect(stripped.room.schemaVersion < 9)
    }

    @Test func aRoomWithoutClosetsIsSentAsBefore() throws {
        let room = try linkFixtures.room("living-rect").validated()
        let layout = try linkFixtures.layout(room: "living-rect", variant: "good").validated(in: room)
        #expect(HeadsetClosets.stripped(room) == room)
        let stripped = try HeadsetSurfaces.stripped(room: room, layout: layout)
        #expect(stripped.room == room)
        #expect(!stripped.changed)
    }
}
