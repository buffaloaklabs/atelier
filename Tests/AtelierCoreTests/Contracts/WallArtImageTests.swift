import Foundation
import Testing

@testable import AtelierCore

/// A wall art piece carries an image, drawn over its model, and raises the catalog to version 7 (decision 1193).
struct WallArtImageTests {
    static let art = Piece(
        id: "made-up-print", name: "Made-up Print", kind: .wallArt,
        size: ItemSize(width: 0.9, depth: 0.04, height: 0.6), status: .considering, surfaceImage: Samples.wallImage)

    @Test func aWallArtImageValidatesAndRaisesTheCatalogToSeven() throws {
        let list = PieceList(pieces: [WallArtImageTests.art])
        #expect(list.schemaVersion == 7)
        #expect(try list.validated() == list)
        let data = try ContractCoding.encoder.encode(list)
        #expect(try ContractCoding.decoder.decode(PieceList.self, from: data) == list)
    }

    @Test func aRugImageStaysAtTwo() {
        #expect(PieceList(pieces: [PieceTests.rug]).schemaVersion == 2)
    }

    @Test func aCatalogWithoutWallArtImagesIsUnchanged() throws {
        var art = WallArtImageTests.art
        art.surfaceImage = nil
        #expect(PieceList(pieces: [art]).schemaVersion == 1)
        let list = PieceList(pieces: [PieceTests.harbor])
        #expect(list.schemaVersion == 1)
        let text = String(decoding: try ContractCoding.encoder.encode(list), as: UTF8.self)
        let expected = """
            {
              "pieces" : [
                {
                  "id" : "harbor-sofa",
                  "kind" : "sofa",
                  "maker" : "Made-up Maker",
                  "name" : "Harbor Sofa",
                  "productURL" : "https://example.com/pieces/harbor-sofa",
                  "size" : {
                    "depth" : 0.94,
                    "height" : 0.838,
                    "width" : 2.134
                  },
                  "status" : "considering"
                }
              ],
              "schemaVersion" : 1
            }
            """
        #expect(text == expected)
    }

    @Test func aMirrorWithAnImageIsRefused() {
        var mirror = WallArtImageTests.art
        mirror.kind = .mirror
        #expect(
            issues(PieceList(pieces: [mirror])) == [
                ValidationIssue(
                    path: "/pieces/0/surfaceImage", problem: "is set, but only a rug or wall art shows an image")
            ])
    }

    @Test func aTiledWallArtImageIsRefused() {
        var art = WallArtImageTests.art
        art.surfaceImage = Samples.tiledImage
        #expect(
            issues(PieceList(pieces: [art])) == [
                ValidationIssue(
                    path: "/pieces/0/surfaceImage/tile", problem: "is set; a piece's image is stretched, never tiled")
            ])
    }

    @Test func aCatalogNewerThanSevenIsRefused() {
        #expect(
            issues(PieceList(schemaVersion: 8, pieces: [])) == [
                ValidationIssue(
                    path: "/schemaVersion", problem: "is 8, newer than version 7, the newest this build reads")
            ])
        #expect(issues(PieceList(schemaVersion: 7, pieces: [])) == [])
    }

    @Test func wallArtDrawsItsImageOverItsModel() {
        var art = WallArtImageTests.art
        art.modelFile = Piece.modelFileName(for: art.id)
        #expect(art.drawnImage == Samples.wallImage)
        #expect(!art.drawsModel)
        #expect(Piece.imageKinds == [.rug, .wallArt])
    }

    @Test func aRugDrawsItsModelOverItsImage() {
        var rug = PieceTests.rug
        #expect(rug.drawnImage == rug.surfaceImage)
        #expect(!rug.drawsModel)
        rug.modelFile = Piece.modelFileName(for: rug.id)
        #expect(rug.drawnImage == nil)
        #expect(rug.drawsModel)
    }

    @Test func wallArtWithoutAnImageDrawsItsModel() {
        var art = WallArtImageTests.art
        art.surfaceImage = nil
        art.modelFile = Piece.modelFileName(for: art.id)
        #expect(art.drawnImage == nil)
        #expect(art.drawsModel)
        art.modelFile = nil
        #expect(!art.drawsModel)
    }

    @Test func aWallArtCatalogMatchesItsSchema() throws {
        let data = try ContractCoding.encoder.encode(PieceList(pieces: [PieceTests.harbor, WallArtImageTests.art]))
        #expect(
            JSONSchemaValidator.validate(data, against: PieceList.jsonSchema, definitions: ContractSchemas.definitions)
                == [])
    }

    private func issues(_ list: PieceList) -> [ValidationIssue] {
        do {
            _ = try list.validated()
            return []
        } catch {
            return error.issues
        }
    }
}
