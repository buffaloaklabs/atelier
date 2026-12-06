import Foundation
import Testing

@testable import AtelierCore

struct ContractCodingTests {
    private func roundTrip<Value: Codable & Equatable>(_ value: Value) throws -> Value {
        let data = try ContractCoding.encoder.encode(value)
        return try ContractCoding.decoder.decode(Value.self, from: data)
    }

    private func jsonObject(_ value: some Encodable) throws -> [String: Any] {
        let data = try ContractCoding.encoder.encode(value)
        return try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    @Test func roomRoundTrips() throws {
        #expect(try roundTrip(Samples.room) == Samples.room)
    }

    @Test func layoutRoundTrips() throws {
        #expect(try roundTrip(Samples.layout) == Samples.layout)
    }

    @Test func designIntentRoundTrips() throws {
        #expect(try roundTrip(Samples.intent) == Samples.intent)
    }

    @Test func everyEditOperationRoundTrips() throws {
        for operation in Samples.editOperations {
            #expect(try roundTrip(operation) == operation)
        }
    }

    @Test func projectManifestRoundTrips() throws {
        #expect(try roundTrip(Samples.manifest) == Samples.manifest)
    }

    @Test func moveEncodesWithATypeTag() throws {
        let object = try jsonObject(EditOperation.move(itemID: "sofa-1", position: Vec2(x: 1, z: 2)))
        #expect(object["type"] as? String == "move")
        #expect(object["itemID"] as? String == "sofa-1")
        #expect((object["position"] as? [String: Double]) == ["x": 1, "z": 2])
    }

    @Test func resizeAndPlaceEncodeTheirFields() throws {
        let resize = try jsonObject(
            EditOperation.resize(itemID: "sofa-1", size: ItemSize(width: 2, depth: 1, height: 0.8)))
        #expect(resize["type"] as? String == "resize")
        #expect((resize["size"] as? [String: Any])?["width"] as? Double == 2)
        let place = try jsonObject(EditOperation.place(item: Samples.layout.items[0]))
        #expect(place["type"] as? String == "place")
        #expect((place["item"] as? [String: Any])?["id"] as? String == Samples.layout.items[0].id)
    }

    @Test func relationshipAndFocalPointEncodeWithTypeTags() throws {
        let object = try jsonObject(Samples.relationships[0])
        #expect(object["type"] as? String == "faces")
        let target = try #require(object["target"] as? [String: Any])
        #expect(target["type"] as? String == "feature")
        #expect(target["id"] as? String == "fireplace-1")

        let wallPoint = try jsonObject(FocalPoint.wallPoint(wallID: "wall-2", offset: 1.5))
        #expect(wallPoint["type"] as? String == "wallPoint")
        #expect(wallPoint["wallID"] as? String == "wall-2")
    }

    @Test func nilOptionalsAreOmitted() throws {
        let object = try jsonObject(Relationship.againstWall(item: "bookshelf-1", wallID: nil))
        #expect(object.keys.sorted() == ["item", "type"])
    }

    @Test func unknownTypeTagFailsToDecode() {
        let json = Data(#"{"type": "teleport", "itemID": "sofa-1"}"#.utf8)
        #expect(throws: DecodingError.self) { try ContractCoding.decoder.decode(EditOperation.self, from: json) }
    }

    @Test func encoderSortsKeysAndWritesISO8601Dates() throws {
        let text = String(decoding: try ContractCoding.encoder.encode(Samples.provenance), as: UTF8.self)
        #expect(text.contains(#""capturedAt" : "2026-09-21T14:13:20.000Z""#))
        let keys = ["capturedAt", "notes", "source"].map { text.range(of: "\"\($0)\"")!.lowerBound }
        #expect(keys == keys.sorted())
    }

    @Test func datesRoundTripToTheMillisecond() throws {
        let provenance = CaptureProvenance(
            source: .handAuthored, capturedAt: Date(timeIntervalSince1970: 1_790_000_000.123), notes: nil)
        let text = String(decoding: try ContractCoding.encoder.encode(provenance), as: UTF8.self)
        #expect(text.contains(#""capturedAt" : "2026-09-21T14:13:20.123Z""#))
        let decoded = try roundTrip(provenance)
        #expect(abs(decoded.capturedAt.timeIntervalSince(provenance.capturedAt)) < 0.0005)
        #expect(try roundTrip(decoded) == decoded)
    }

    @Test func decoderAcceptsDatesWithAndWithoutFractionalSeconds() throws {
        for (text, expected) in [
            ("2026-09-21T14:13:20Z", 1_790_000_000.0), ("2026-09-21T14:13:20.5Z", 1_790_000_000.5),
            ("2026-09-21T16:13:20.250+02:00", 1_790_000_000.25),
        ] {
            let json = Data(#"{"source": "handAuthored", "capturedAt": "\#(text)"}"#.utf8)
            let decoded = try ContractCoding.decoder.decode(CaptureProvenance.self, from: json)
            #expect(abs(decoded.capturedAt.timeIntervalSince1970 - expected) < 0.0005, "\(text)")
        }
        let bad = Data(#"{"source": "handAuthored", "capturedAt": "yesterday"}"#.utf8)
        #expect(throws: DecodingError.self) { try ContractCoding.decoder.decode(CaptureProvenance.self, from: bad) }
    }

    @Test func topLevelFilesCarrySchemaVersion() throws {
        #expect(try jsonObject(Samples.room)["schemaVersion"] as? Int == Room.currentSchemaVersion)
        #expect(try jsonObject(Samples.layout)["schemaVersion"] as? Int == 1)
        #expect(try jsonObject(Samples.intent)["schemaVersion"] as? Int == 1)
        #expect(try jsonObject(Samples.manifest)["schemaVersion"] as? Int == 1)
    }

    @Test func furnitureKindsHaveSensibleTypicalSizes() {
        for kind in FurnitureKind.allCases {
            let size = kind.typicalSize
            #expect(size.width.lowerBound > 0 && size.depth.lowerBound > 0 && size.height.lowerBound > 0)
        }
        #expect(!FurnitureKind.rug.occupiesFloor)
        #expect(FurnitureKind.sofa.isSeating && !FurnitureKind.coffeeTable.isSeating)
        #expect(FurnitureKind.bookshelf.wantsWallAnchoring && !FurnitureKind.armchair.wantsWallAnchoring)
    }

    @Test func placedItemFootprintMatchesItsPose() {
        let item = Samples.layout.items[0]
        #expect(
            item.footprint
                == OrientedBox(
                    center: item.position, width: item.size.width, depth: item.size.depth, yawDegrees: item.yawDegrees))
        #expect(item.occupiesFloor)
        #expect(!Samples.layout.items[1].occupiesFloor)
    }
}
