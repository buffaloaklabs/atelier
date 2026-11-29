import Foundation
import Testing

@testable import AtelierCore

struct DesignBriefTests {
    private let brief = DesignBrief(
        text: "A calm living room for reading and watching movies with two people.",
        roomType: .livingRoom,
        requiredZones: [.conversation, .media],
        requiredKinds: [.sofa, .tv, .rug],
        keptItems: [
            PlacedItem(
                id: "armchair-kept", kind: .armchair, name: "Grandmother's armchair",
                size: ItemSize(width: 0.8, depth: 0.85, height: 0.95), position: Vec2(x: 1.0, z: 1.2),
                yawDegrees: 90, locked: true, placedBy: .user)
        ])

    @Test func designBriefRoundTripsAndValidatesAgainstSchema() throws {
        let data = try ContractCoding.encoder.encode(brief)
        #expect(try ContractCoding.decoder.decode(DesignBrief.self, from: data) == brief)
        #expect(brief.schemaVersion == DesignBrief.currentSchemaVersion)
        let found = JSONSchemaValidator.validate(
            data, against: DesignBrief.jsonSchema, definitions: ContractSchemas.definitions)
        #expect(found == [])
        #expect(ContractSchemas.all.contains { $0.name == DesignBrief.schemaName })
    }

    @Test func designBriefSchemaRejectsUnknownZonePurpose() throws {
        let data = try ContractCoding.encoder.encode(brief)
        var object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        object["requiredZones"] = ["conversation", "ballroom"]
        let found = JSONSchemaValidator.validate(
            try JSONSerialization.data(withJSONObject: object), against: DesignBrief.jsonSchema,
            definitions: ContractSchemas.definitions)
        #expect(found.map(\.path) == ["/requiredZones/1"])
    }

    /// A brief names no profile unless the user named one: the key is left out, and every case file decodes as before.
    @Test func aBriefsProfileIsOptional() throws {
        let plain = String(decoding: try ContractCoding.encoder.encode(brief), as: UTF8.self)
        #expect(!plain.contains("profileID"))
        var named = brief
        named.profileID = "japandi"
        let data = try ContractCoding.encoder.encode(named)
        #expect(try ContractCoding.decoder.decode(DesignBrief.self, from: data) == named)
        #expect(
            JSONSchemaValidator.validate(
                data, against: DesignBrief.jsonSchema, definitions: ContractSchemas.definitions)
                == [])
        named.profileID = "Not An ID"
        let bad = JSONSchemaValidator.validate(
            try ContractCoding.encoder.encode(named), against: DesignBrief.jsonSchema,
            definitions: ContractSchemas.definitions)
        #expect(bad.map(\.path) == ["/profileID"])
    }
}
