import Foundation
import Testing

@testable import AtelierCore

/// A piece's style reading and the catalog version that holds it (decision 1060).
struct PieceStyleTests {
    static let date = Date(timeIntervalSince1970: 1_800_000_000)
    static let digest = String(repeating: "ab", count: 32)

    static func judgment(_ verdicts: [String: StyleVerdict]) -> StyleJudgment {
        StyleJudgment(
            verdicts: verdicts, kind: .sofa, notFurniture: false, materials: ["oak"], visualWeight: .light,
            legs: .exposed, ornament: .none, droppedMaterials: 0)
    }

    static func judged(_ verdicts: [String: StyleVerdict], origin: PieceStyle.Origin = .photo) -> PieceStyle.Judged {
        PieceStyle.Judged(
            origin: origin, judgment: judgment(verdicts), model: "stand-in", promptVersion: 2,
            profileVersions: ["japandi": 1], sourceSHA256: digest, date: date)
    }

    static func styled(_ style: PieceStyle?) -> Piece {
        var piece = PieceTests.harbor
        piece.style = style
        return piece
    }

    @Test func choiceIsCompleteOverEveryProfile() {
        let style = PieceStyle(
            choice: PieceStyle.Choice(typical: ["japandi"], compatible: ["scandinavian"], date: Self.date))
        #expect(style.verdict(for: "japandi") == .typical)
        #expect(style.verdict(for: "scandinavian") == .compatible)
        #expect(style.verdict(for: "art-deco") == .off)
        #expect(style.origin == .owner)
    }

    /// The owner may say a piece is typical of nothing, or compatible only (decision 1074).
    @Test func aChoiceWithNoTypicalProfileIsValid() throws {
        let style = PieceStyle(choice: PieceStyle.Choice(typical: [], compatible: ["modern"], date: Self.date))
        #expect(style.verdict(for: "modern") == .compatible)
        #expect(style.verdict(for: "japandi") == .off)
        _ = try PieceList(pieces: [Self.styled(style)]).validated()
        _ = try PieceList(pieces: [Self.styled(PieceStyle(choice: PieceStyle.Choice(typical: [], date: Self.date)))])
            .validated()
    }

    @Test func judgedLeavesAnUnnamedProfileOut() {
        let style = PieceStyle(judged: Self.judged(["japandi": .typical, "modern": .off]))
        #expect(style.verdict(for: "japandi") == .typical)
        #expect(style.verdict(for: "modern") == .off)
        #expect(style.verdict(for: "art-deco") == nil)
        #expect(style.origin == .photo)
        #expect(style.typicalProfiles(in: ["modern", "japandi", "art-deco"]) == ["japandi"])
    }

    @Test func choiceWinsOverJudged() {
        let style = PieceStyle(
            choice: PieceStyle.Choice(typical: ["modern"], date: Self.date),
            judged: Self.judged(["japandi": .typical, "modern": .off], origin: .modelRender))
        #expect(style.origin == .owner)
        #expect(style.verdict(for: "modern") == .typical)
        #expect(style.verdict(for: "japandi") == .off)
        #expect(style.compatibleProfiles(in: ["modern", "japandi"]) == [])
    }

    @Test func catalogWithAStyleIsVersion5() throws {
        var piece = Self.styled(PieceStyle(judged: Self.judged(["japandi": .typical])))
        piece.id = "styled-sofa"
        let list = PieceList(pieces: [PieceTests.harbor, piece])
        #expect(list.schemaVersion == 5)
        #expect(try list.validated() == list)
        let issues = JSONSchemaValidator.validate(
            try ContractCoding.encoder.encode(list), against: PieceList.jsonSchema,
            definitions: ContractSchemas.definitions)
        #expect(issues == [])
    }

    @Test func catalogGoesBackWhenTheLastStyleIsCleared() {
        var piece = Self.styled(PieceStyle(choice: PieceStyle.Choice(typical: ["japandi"], date: Self.date)))
        #expect(PieceList.schemaVersion(for: [piece]) == 5)
        piece.style = nil
        #expect(PieceList.schemaVersion(for: [piece]) == 1)
        piece.suggestedFrom = SuggestionOrigin(source: "made-up")
        #expect(PieceList.schemaVersion(for: [piece]) == 4)
    }

    @Test func version7IsRefused() {
        #expect(throws: ValidationError.self) { try PieceList(schemaVersion: 7, pieces: []).validated() }
    }

    @Test func styleRoundTripsThroughContractCoding() throws {
        let piece = Self.styled(
            PieceStyle(
                choice: PieceStyle.Choice(typical: ["japandi"], compatible: ["modern"], date: Self.date),
                judged: Self.judged(["japandi": .compatible])))
        let data = try ContractCoding.encoder.encode(PieceList(pieces: [piece]))
        #expect(try ContractCoding.decoder.decode(PieceList.self, from: data).pieces == [piece])
    }

    static let problems: [(String, PieceStyle, String)] = [
        ("neither", PieceStyle(), "/pieces/0/style"),
        (
            "bad ID", PieceStyle(choice: PieceStyle.Choice(typical: ["Japandi"], date: date)),
            "/pieces/0/style/choice/typical/0"
        ),
        (
            "listed twice", PieceStyle(choice: PieceStyle.Choice(typical: ["japandi", "japandi"], date: date)),
            "/pieces/0/style/choice/typical/1"
        ),
        (
            "both", PieceStyle(choice: PieceStyle.Choice(typical: ["japandi"], compatible: ["japandi"], date: date)),
            "/pieces/0/style/choice/compatible"
        ),
        (
            "owner origin", PieceStyle(judged: judged(["japandi": .typical], origin: .owner)),
            "/pieces/0/style/judged/origin"
        ),
        (
            "prompt version",
            PieceStyle(
                judged: {
                    var j = judged(["japandi": .typical])
                    j.promptVersion = 0
                    return j
                }()),
            "/pieces/0/style/judged/promptVersion"
        ),
        (
            "empty model",
            PieceStyle(
                judged: {
                    var j = judged(["japandi": .typical])
                    j.model = " "
                    return j
                }()),
            "/pieces/0/style/judged/model"
        ),
        (
            "digest",
            PieceStyle(
                judged: {
                    var j = judged(["japandi": .typical])
                    j.sourceSHA256 = "AB"
                    return j
                }()),
            "/pieces/0/style/judged/sourceSHA256"
        ),
        ("no verdicts", PieceStyle(judged: judged([:])), "/pieces/0/style/judged/judgment/verdicts"),
    ]

    @Test(arguments: problems.indices)
    func validationReportsEachProblem(_ index: Int) {
        let (_, style, path) = Self.problems[index]
        do {
            _ = try PieceList(pieces: [Self.styled(style)]).validated()
            Issue.record("\(Self.problems[index].0) validated")
        } catch {
            #expect(error.issues.map(\.path) == [path])
        }
    }
}
