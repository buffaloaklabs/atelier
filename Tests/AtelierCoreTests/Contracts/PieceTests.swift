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
