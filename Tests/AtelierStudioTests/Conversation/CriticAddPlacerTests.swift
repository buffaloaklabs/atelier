import AtelierCore
import Foundation
import Testing

@testable import AtelierStudio

/// The critic's `add` placed as the conversation's is (decisions 1209 and 1217), in `living-rect/no-lamps`.
struct CriticAddPlacerTests {
    private let room: PreparedRoom
    private let layout: Layout

    init() throws {
        room = try PreparedRoom(fixtureCatalog.room("living-rect"))
        layout = try fixtureCatalog.layout(room: "living-rect", variant: "no-lamps").validated(in: room.room)
    }

    /// The same item, at the same place and size, as the owner's own "add a … to the … zone".
    @Test(arguments: [(FurnitureKind.tableLamp, "media"), (.floorLamp, "reading")])
    func anAddLandsWhereTheOwnersWould(_ kind: FurnitureKind, _ zoneID: String) async throws {
        let item = try #require(
            CriticAddPlacer().place(kind: kind, zoneID: zoneID, in: layout, room: room, profile: nil))
        let context = EditResolverContext(
            room: room, layout: layout, report: RuleCatalog.standard.evaluate(prepared: room, layout: layout),
            roomSlug: "living-rect", variant: "no-lamps", profile: nil, profiles: [], pieces: [],
            now: Date(timeIntervalSince1970: 1_800_000_000))
        let resolution = await EditResolver.resolve(
            [.add(AddRequest(kind: kind, zoneID: zoneID, besideItemID: nil, pieceID: nil))], in: context)
        guard case .proposals(let proposals) = resolution, case .apply(let operations)? = proposals.first?.action else {
            Issue.record("Expected a proposal, got \(resolution)")
            return
        }
        #expect(operations == [.place(item: item)])
        #expect(item.zoneID == zoneID && item.kind == kind && item.placedBy == .user)
    }

    @Test func aKindWithNoRoomIsNotPlaced() {
        #expect(CriticAddPlacer().place(kind: .bed, zoneID: "media", in: layout, room: room, profile: nil) == nil)
    }
}
