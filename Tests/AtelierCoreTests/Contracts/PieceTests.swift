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
        #expect(issues(PieceList(schemaVersion: 2, pieces: [])).map(\.path) == ["/schemaVersion"])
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

    private func issues(_ list: PieceList) -> [ValidationIssue] {
        do {
            _ = try list.validated()
            return []
        } catch {
            return error.issues
        }
    }
}
