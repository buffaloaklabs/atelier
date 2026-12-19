import Foundation
import Testing

@testable import AtelierCore

/// `Piece.suggestedFrom`: the source and terms of the suggestion a piece was imported from (decision 953).
struct SuggestionOriginTests {
    static let origin = SuggestionOrigin(
        source: "example-furniture", termsVersion: "2026-12-01",
        fetchedAt: Date(timeIntervalSince1970: 1_797_315_300), expiresAt: Date(timeIntervalSince1970: 1_797_920_100))

    private func piece(_ origin: SuggestionOrigin?, id: String = "harbor-sofa") -> Piece {
        var piece = PieceTests.harbor
        piece.id = id
        piece.suggestedFrom = origin
        return piece
    }

    @Test func anOriginRoundTripsAndMatchesTheSchema() throws {
        let list = PieceList(pieces: [piece(Self.origin), piece(nil, id: "plain-sofa")])
        let data = try ContractCoding.encoder.encode(list)
        #expect(try ContractCoding.decoder.decode(PieceList.self, from: data) == list)
        #expect(try list.validated() == list)
        #expect(
            JSONSchemaValidator.validate(data, against: PieceList.jsonSchema, definitions: ContractSchemas.definitions)
                == [])
        #expect(list.schemaVersion == 4)
        #expect(PieceList(pieces: [piece(nil, id: "plain-sofa")]).schemaVersion == 1)
    }

    @Test func anOlderCatalogStillDecodesAndHoldsNoOrigin() throws {
        let data = try Data(contentsOf: fixturesRoot.appending(path: "pieces/catalog.json"))
        let list = try ContractCoding.decoder.decode(PieceList.self, from: data)
        #expect(list.pieces.allSatisfy { $0.suggestedFrom == nil })
        #expect(!String(decoding: try ContractCoding.encoder.encode(list), as: UTF8.self).contains("suggestedFrom"))
        _ = try list.validated()
    }

    @Test func aBadOriginIsReportedWithItsPath() {
        let list = PieceList(pieces: [
            piece(SuggestionOrigin(source: ""), id: "a-sofa"),
            piece(SuggestionOrigin(source: "Bad Source"), id: "b-sofa"),
            piece(SuggestionOrigin(source: "ok", termsVersion: String(repeating: "x", count: 81)), id: "c-sofa"),
            piece(SuggestionOrigin(source: "ok", termsVersion: ""), id: "d-sofa"),
        ])
        let paths: [String]
        do {
            _ = try list.validated()
            paths = []
        } catch {
            paths = error.issues.map(\.path).filter { $0.contains("suggestedFrom") }
        }
        #expect(
            paths == [
                "/pieces/0/suggestedFrom/source", "/pieces/1/suggestedFrom/source",
                "/pieces/2/suggestedFrom/termsVersion", "/pieces/3/suggestedFrom/termsVersion",
            ])
    }

    @Test func aVersionOneCatalogStillReadsAndANewerOneIsRefused() throws {
        let data = try Data(contentsOf: fixturesRoot.appending(path: "pieces/catalog.json"))
        let old = try ContractCoding.decoder.decode(PieceList.self, from: data)
        #expect(old.schemaVersion == 1)
        _ = try old.validated()
        #expect(throws: ValidationError.self) { try PieceList(schemaVersion: 7, pieces: []).validated() }
        // An older build, whose newest version is 3, refuses what holds an origin.
        let withOrigin = PieceList(pieces: [piece(Self.origin)])
        #expect(withOrigin.schemaVersion > 3)
    }
}

/// The entry and size a suggestion origin records, version 6 of the piece catalog (decision 1142).
struct SuggestionOriginEntryTests {
    private func piece(_ origin: SuggestionOrigin) -> Piece {
        var piece = PieceTests.harbor
        piece.suggestedFrom = origin
        return piece
    }

    @Test func anEntryAndSizeMakeVersion6AndMatchTheSchema() throws {
        let origin = SuggestionOrigin(source: "example-rugs", itemID: "RUG-93-13", width: 3.96, depth: 2.82)
        let list = PieceList(pieces: [piece(origin)])
        #expect(list.schemaVersion == 6)
        let data = try ContractCoding.encoder.encode(list)
        #expect(try ContractCoding.decoder.decode(PieceList.self, from: data) == list)
        #expect(try list.validated() == list)
        #expect(
            JSONSchemaValidator.validate(data, against: PieceList.jsonSchema, definitions: ContractSchemas.definitions)
                == [])
        #expect(PieceList(pieces: [piece(SuggestionOrigin(source: "example-rugs"))]).schemaVersion == 4)
    }

    @Test func anEmptyEntryOrABadSizeIsRefused() {
        let bad = SuggestionOrigin(source: "example-rugs", itemID: "", width: -1, height: .nan)
        #expect(throws: ValidationError.self) { try PieceList(pieces: [piece(bad)]).validated() }
    }
}
