import Foundation
import Testing

@testable import AtelierCore

/// `Piece` and `PieceList`: the house's catalog of real pieces, `pieces/catalog.json` (decision 305).
struct PieceTests {
    static let harbor = Piece(
        id: "harbor-sofa", name: "Harbor Sofa", maker: "Made-up Maker",
        productURL: "https://example.com/pieces/harbor-sofa", kind: .sofa,
        size: ItemSize(width: 2.134, depth: 0.94, height: 0.838), modelFile: nil, notes: nil, status: .considering)

    @Test func aPieceListRoundTrips() throws {
        let list = PieceList(pieces: [PieceTests.harbor])
        let data = try ContractCoding.encoder.encode(list)
        #expect(try ContractCoding.decoder.decode(PieceList.self, from: data) == list)
        #expect(!String(decoding: data, as: UTF8.self).contains("modelFile"))
        #expect(try list.validated() == list)
    }

    @Test func aPieceListMatchesItsSchema() throws {
        var withModel = PieceTests.harbor
        withModel.modelFile = "harbor-sofa.usdz"
        withModel.notes = "A made-up fixture."
        let issues = JSONSchemaValidator.validate(
            try ContractCoding.encoder.encode(PieceList(pieces: [PieceTests.harbor, withModel])),
            against: PieceList.jsonSchema, definitions: ContractSchemas.definitions)
        #expect(issues == [])
    }

    @Test func aPieceListReportsEveryProblem() {
        func piece(_ change: (inout Piece) -> Void) -> Piece {
            var piece = PieceTests.harbor
            change(&piece)
            return piece
        }
        let pieces = [
            piece { $0.id = "Harbor Sofa" },
            piece { $0.id = "twice" },
            piece { $0.id = "twice" },
            piece {
                $0.id = "no-name"
                $0.name = ""
            },
            piece {
                $0.id = "flat"
                $0.size.width = 0
            },
            piece {
                $0.id = "nan"
                $0.size.depth = .nan
            },
            piece {
                $0.id = "other-model"
                $0.modelFile = "other.usdz"
            },
            piece {
                $0.id = "up-model"
                $0.modelFile = "../x.usdz"
            },
            piece {
                $0.id = "ftp"
                $0.productURL = "ftp://example.com/x"
            },
            piece {
                $0.id = "no-host"
                $0.productURL = "https://"
            },
        ]
        #expect(
            issues(PieceList(pieces: pieces)).map(\.path) == [
                "/pieces/0/id", "/pieces/2/id", "/pieces/3/name", "/pieces/4/size/width", "/pieces/5/size/depth",
                "/pieces/6/modelFile", "/pieces/7/modelFile", "/pieces/8/productURL", "/pieces/9/productURL",
            ])
        #expect(issues(PieceList(schemaVersion: 8, pieces: [])).map(\.path) == ["/schemaVersion"])
        #expect(issues(PieceList(schemaVersion: 0, pieces: [])).map(\.path) == ["/schemaVersion"])
    }

    /// A piece imported from MagicPlan furniture (decisions 572 and 576).
    static let imported = Piece(
        id: "armchair-made-up-hall", name: "Armchair · Made-up Hall", kind: .armchair,
        size: ItemSize(width: 0.85, depth: 0.8, height: 0.9), status: .owned,
        magicPlan: Piece.MagicPlanOrigin(
            furnitureID: "0000abcd.00000001", type: "armchair", floor: "Made-up Floor", room: "Made-up Hall"),
        heightUnconfirmed: true)

    @Test func aMagicPlanOriginRoundTripsAndMatchesTheSchema() throws {
        var floorLevel = PieceTests.imported
        floorLevel.id = "bench-made-up-floor"
        floorLevel.magicPlan = Piece.MagicPlanOrigin(
            furnitureID: "floor-1/F-1-2", type: "bench", floor: "Made-up Floor")
        let list = PieceList(pieces: [PieceTests.harbor, PieceTests.imported, floorLevel])
        let data = try ContractCoding.encoder.encode(list)
        #expect(try ContractCoding.decoder.decode(PieceList.self, from: data) == list)
        #expect(try list.validated() == list)
        #expect(
            JSONSchemaValidator.validate(data, against: PieceList.jsonSchema, definitions: ContractSchemas.definitions)
                == [])
        // A piece made by hand writes neither field, so its JSON is as it was before them.
        let plain = String(decoding: try ContractCoding.encoder.encode(PieceTests.harbor), as: UTF8.self)
        #expect(!plain.contains("magicPlan") && !plain.contains("heightUnconfirmed"))
    }

    @Test func aMagicPlanOriginReportsEveryProblem() {
        func piece(_ id: String, _ origin: Piece.MagicPlanOrigin) -> Piece {
            var piece = PieceTests.imported
            piece.id = id
            piece.magicPlan = origin
            return piece
        }
        let pieces = [
            piece("a", Piece.MagicPlanOrigin(furnitureID: "same", type: "armchair", floor: "F")),
            piece("b", Piece.MagicPlanOrigin(furnitureID: "same", type: "armchair", floor: "F")),
            piece("c", Piece.MagicPlanOrigin(furnitureID: " ", type: "", floor: "F")),
            piece(
                "d", Piece.MagicPlanOrigin(furnitureID: String(repeating: "x", count: 201), type: "sofa", floor: "F")),
            piece(
                "e",
                Piece.MagicPlanOrigin(
                    furnitureID: "e", type: "sofa", floor: String(repeating: "f", count: 121),
                    room: String(repeating: "r", count: 121))),
            piece("f", Piece.MagicPlanOrigin(furnitureID: "f", type: "sofa", floor: " ")),
            piece(
                "g",
                Piece.MagicPlanOrigin(
                    furnitureID: "g", type: "sofa", floor: String(repeating: "f", count: 120),
                    room: String(repeating: "r", count: 120))),
        ]
        #expect(
            issues(PieceList(pieces: pieces)).map(\.path) == [
                "/pieces/1/magicPlan/furnitureID", "/pieces/2/magicPlan/furnitureID", "/pieces/2/magicPlan/type",
                "/pieces/3/magicPlan/furnitureID", "/pieces/4/magicPlan/floor", "/pieces/4/magicPlan/room",
                "/pieces/5/magicPlan/floor",
            ])
    }

    @Test func modelFileNames() {
        #expect(Piece.modelFileName(for: "harbor-sofa") == "harbor-sofa.usdz")
        #expect(Piece.isValidID("harbor-sofa"))
        for id in ["", "Harbor", "../x", "a b", String(repeating: "a", count: 81)] {
            #expect(!Piece.isValidID(id), "\(id)")
        }
    }

    // MARK: A rug's image (decision 821)

    static let rug = Piece(
        id: "made-up-rug", name: "Made-up Rug", kind: .rug, size: ItemSize(width: 2.4, depth: 1.7, height: 0.01),
        status: .considering,
        surfaceImage: SurfaceImage(digest: String(repeating: "5e", count: 32), fileExtension: .jpg, quarterTurns: 2))

    @Test func aRugsImageRoundTrips() throws {
        let list = PieceList(pieces: [PieceTests.harbor, PieceTests.rug])
        #expect(list.schemaVersion == 2)
        let data = try ContractCoding.encoder.encode(list)
        #expect(try ContractCoding.decoder.decode(PieceList.self, from: data) == list)
        #expect(try list.validated() == list)
        #expect(
            JSONSchemaValidator.validate(data, against: PieceList.jsonSchema, definitions: ContractSchemas.definitions)
                == [])
    }

    @Test func anImageOnASofaIsRefused() {
        var sofa = PieceTests.harbor
        sofa.surfaceImage = PieceTests.rug.surfaceImage
        #expect(issues(PieceList(pieces: [sofa])).map(\.path) == ["/pieces/0/surfaceImage"])
        var bad = PieceTests.rug
        bad.surfaceImage?.quarterTurns = 5
        #expect(issues(PieceList(pieces: [bad])).map(\.path) == ["/pieces/0/surfaceImage/quarterTurns"])
    }

    @Test func aRugImageWithATileIsRefused() {
        var rug = PieceTests.rug
        rug.surfaceImage = Samples.tiledImage
        #expect(
            issues(PieceList(pieces: [rug])) == [
                ValidationIssue(
                    path: "/pieces/0/surfaceImage/tile", problem: "is set; a piece's image is stretched, never tiled")
            ])
    }

    @Test func aCatalogWithAnImageIsVersionTwo() throws {
        #expect(PieceList.currentSchemaVersion == 7)
        #expect(PieceList.schemaVersion(for: [PieceTests.harbor]) == 1)
        #expect(PieceList.schemaVersion(for: [PieceTests.harbor, PieceTests.rug]) == 2)
        var cleared = PieceTests.rug
        cleared.surfaceImage = nil
        let plain = PieceList(pieces: [cleared])
        #expect(plain.schemaVersion == 1)
        #expect(!String(decoding: try ContractCoding.encoder.encode(plain), as: UTF8.self).contains("surfaceImage"))
        #expect(!issues(PieceList(schemaVersion: 8, pieces: [])).isEmpty)
    }

    @Test func theFixtureCatalogEncodesAsBefore() throws {
        let url = fixturesRoot.appending(path: "pieces/catalog.json")
        let data = try Data(contentsOf: url)
        let list = try ContractCoding.decoder.decode(PieceList.self, from: data)
        #expect(list.schemaVersion == 1)
        #expect(list.pieces.allSatisfy { $0.surfaceImage == nil })
        #expect(PieceList(pieces: list.pieces) == list)
        let encoded = try ContractCoding.encoder.encode(list)
        #expect(!String(decoding: encoded, as: UTF8.self).contains("surfaceImage"))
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
