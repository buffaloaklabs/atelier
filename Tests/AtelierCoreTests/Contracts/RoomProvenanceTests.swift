import Foundation
import Testing

@testable import AtelierCore

/// `CaptureProvenance`: where a room came from, including a room imported from MagicPlan (decision 350).
struct RoomProvenanceTests {
    @Test func aMagicPlanRoomRoundTrips() throws {
        var room = try FixtureCatalog().room("living-rect")
        room.provenance = CaptureProvenance(
            source: .magicPlan, capturedAt: Date(timeIntervalSince1970: 1_790_000_000), notes: "made up",
            worldFromRoom: [1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 2.5, 0, 1.25, 1])
        let data = try ContractCoding.encoder.encode(room)
        #expect(String(decoding: data, as: UTF8.self).contains("\"source\" : \"magicPlan\""))
        #expect(try ContractCoding.decoder.decode(Room.self, from: data) == room)
        #expect(try room.validated().provenance.source == .magicPlan)
    }
}
