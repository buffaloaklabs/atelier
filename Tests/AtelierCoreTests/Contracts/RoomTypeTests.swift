import Foundation
import Testing

@testable import AtelierCore

/// `RoomType.unspecified` is what capture writes; everything treats it as `other`.
struct RoomTypeTests {
    @Test func unspecifiedRoundTripsAndMatchesTheSchema() throws {
        var room = try fixtureCatalog.room("living-rect")
        room.roomType = .unspecified
        let data = try ContractCoding.encoder.encode(room)
        #expect(String(decoding: data, as: UTF8.self).contains("\"roomType\" : \"unspecified\""))
        #expect(try ContractCoding.decoder.decode(Room.self, from: data) == room)
        #expect(
            JSONSchemaValidator.validate(data, against: Room.jsonSchema, definitions: ContractSchemas.definitions) == []
        )
    }

    /// Every fixture room's `good` layout and two broken ones evaluate to the same bytes, and draw the same plan, with
    /// the room's type `unspecified` as with `other`.
    @Test func unspecifiedEvaluatesAndDrawsExactlyAsOther() throws {
        let cases =
            fixtureCatalog.rooms().map { ($0, "good") } + [
                ("living-rect", "plant-in-door-approach"), ("living-rect", "walkway-20-inches"),
            ]
        for (roomName, variant) in cases {
            let layout = try fixtureCatalog.layout(room: roomName, variant: variant)
            var outputs: [(report: Data, plan: String)] = []
            for type in [RoomType.other, .unspecified] {
                var room = try fixtureCatalog.room(roomName)
                room.roomType = type
                let report = RuleCatalog.standard.evaluate(room: room, layout: layout)
                let plan = SVGPlanWriter.svg(
                    PlanSceneBuilder.build(room: room, layout: layout, report: report, options: PlanOptions()))
                outputs.append((try ContractCoding.encoder.encode(report), plan))
            }
            #expect(outputs[0].report == outputs[1].report, "\(roomName)/\(variant)")
            #expect(outputs[0].plan == outputs[1].plan, "\(roomName)/\(variant)")
        }
    }
}
