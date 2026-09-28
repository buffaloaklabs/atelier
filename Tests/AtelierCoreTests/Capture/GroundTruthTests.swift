import Foundation
import Testing

@testable import AtelierCore

struct GroundTruthTests {
    static let sample = GroundTruth(
        roomName: "Living room",
        ceilingHeight: 2.44,
        walls: [
            .init(label: "A", length: 5.0),
            .init(label: "B", length: 4.2),
            .init(label: "C", length: 5.0),
            .init(label: "D", length: 4.2),
        ],
        openings: [
            .init(
                label: "front door", kind: .door, wallLabel: "A", offsetFromWallStart: 0.3, width: 0.91,
                sillHeight: 0, height: 2.03),
            .init(
                label: "window", kind: .window, wallLabel: "B", offsetFromWallStart: 1.5, width: 1.2, sillHeight: nil,
                height: nil),
        ],
        notes: "Made up.")

    @Test func groundTruthRoundTripsAndValidates() throws {
        let data = try ContractCoding.encoder.encode(Self.sample)
        let decoded = try ContractCoding.decoder.decode(GroundTruth.self, from: data)
        #expect(decoded == Self.sample)
        #expect(
            JSONSchemaValidator.validate(
                data, against: GroundTruth.jsonSchema, definitions: ContractSchemas.definitions)
                == [])
        #expect(ContractSchemas.all.contains { $0.name == "GroundTruth" })

        // Optional values may be left out entirely.
        var minimal = Self.sample
        minimal.ceilingHeight = nil
        minimal.notes = nil
        let minimalData = try ContractCoding.encoder.encode(minimal)
        #expect(!String(decoding: minimalData, as: UTF8.self).contains("ceilingHeight"))
        #expect(
            JSONSchemaValidator.validate(
                minimalData, against: GroundTruth.jsonSchema, definitions: ContractSchemas.definitions) == [])
    }

    @Test func schemaRejectsAMisspelledField() throws {
        let data = try ContractCoding.encoder.encode(Self.sample)
        var object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        object["wallz"] = object.removeValue(forKey: "walls")
        let broken = try JSONSerialization.data(withJSONObject: object)
        #expect(
            !JSONSchemaValidator.validate(
                broken, against: GroundTruth.jsonSchema, definitions: ContractSchemas.definitions
            ).isEmpty)
    }
}
