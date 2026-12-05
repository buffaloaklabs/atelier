import Foundation
import Testing

@testable import AtelierCore

/// `PlacedItem.pieceID`: absent when `nil`, so every existing file and golden is unchanged (decision 305).
struct PlacedItemPieceTests {
    @Test func anItemWithoutAPieceEncodesAsBefore() throws {
        let catalog = fixtureCatalog
        let layout = try catalog.layout(room: "living-rect", variant: "good")
        let encoded = String(decoding: try ContractCoding.encoder.encode(layout), as: UTF8.self)
        #expect(!encoded.contains("pieceID"))
        let stored = try Data(contentsOf: catalog.layoutURL(room: "living-rect", variant: "good"))
        #expect(try ContractCoding.decoder.decode(Layout.self, from: stored) == layout)
    }

    @Test func anItemNamesAPiece() throws {
        let catalog = fixtureCatalog
        let room = try catalog.room("living-rect")
        var layout = try catalog.layout(room: "living-rect", variant: "good")
        layout.items[2].pieceID = "harbor-sofa"
        let encoded = String(decoding: try ContractCoding.encoder.encode(layout), as: UTF8.self)
        #expect(encoded.contains("\"pieceID\" : \"harbor-sofa\""))
        #expect(try layout.validated(in: room) == layout)
        let issues = JSONSchemaValidator.validate(
            try ContractCoding.encoder.encode(layout), against: Layout.jsonSchema,
            definitions: ContractSchemas.definitions)
        #expect(issues == [])

        layout.items[2].pieceID = "Harbor Sofa"
        #expect(throws: ValidationError.self) { try layout.validated(in: room) }
        do {
            _ = try layout.validated(in: room)
        } catch {
            #expect(error.issues.map(\.path) == ["/items/2/pieceID"])
        }
    }
}
