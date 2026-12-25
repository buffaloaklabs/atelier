import AtelierCore
import Foundation
import Testing

@testable import AtelierEvals

struct EvalSuiteTests {
    private let casesDirectory = repositoryRoot.appending(path: "Evals/cases")

    @Test func suiteLoadsSixteenCases() throws {
        let cases = try EvalSuite.load(from: casesDirectory, fixtures: fixtures)
        #expect(cases.count == 16)
        #expect(cases.map(\.id) == cases.map(\.id).sorted())
        let byRoom = Dictionary(grouping: cases, by: \.room)
        // `dining-french`, the pair of French doors' room (decision 860), is a rule and plan fixture with no eval case.
        // So are `bedroom-closets`, the room with closets (decision 1319), `bedroom-closet-shelves`, the one with
        // built-ins in them (decision 1812), and `dining-cabinets`, the one with cabinets (decision 1367).
        let withoutCases = ["bedroom-closet-shelves", "bedroom-closets", "dining-cabinets", "dining-french"]
        #expect(byRoom.keys.sorted() == fixtures.rooms().filter { !withoutCases.contains($0) })
        #expect(byRoom.values.allSatisfy { $0.count == 2 })
        #expect(cases.allSatisfy { $0.minimumSoftScore == 0.70 })
        #expect(cases.allSatisfy { !$0.brief.requiredZones.isEmpty && !$0.brief.requiredKinds.isEmpty })
        let keeping = cases.filter { !$0.brief.keptItems.isEmpty }
        #expect(keeping.count == 4)
        #expect(Set(keeping.flatMap { $0.brief.keptItems.map(\.kind) }) == [.sofa, .bed, .desk, .diningTable])
        for evalCase in cases {
            #expect(evalCase.roomType == (try fixtures.room(evalCase.room)).roomType, "\(evalCase.id)")
        }
        #expect(EvalSuite.cases(cases, ofType: .homeOffice).map(\.room) == ["office-small", "office-small"])
    }

    @Test func caseBriefsReadLikeAPerson() throws {
        let cases = try EvalSuite.load(from: casesDirectory, fixtures: fixtures)
        for evalCase in cases {
            let sentences = evalCase.brief.text.split { ".!?".contains($0) }
                .filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
            #expect((2...4).contains(sentences.count), "\(evalCase.id): \(sentences.count) sentences")
            #expect(evalCase.brief.text.firstMatch(of: /\d\s*(?:'|"|ft\b|feet\b|foot\b|inch)/) == nil, "\(evalCase.id)")
        }
    }

    private func write(_ evalCase: EvalCase, to directory: URL) throws {
        try ContractCoding.encoder.encode(evalCase).write(
            to: directory.appending(path: "\(evalCase.id).case.json"))
    }

    @Test func suiteRejectsACaseExpectingAnUnknownOrHardRule() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        var evalCase = livingRectCase("living-rect--rules")
        evalCase.expectedRules = ["tvViewingDistance", "sofaHappiness", "noOverlap"]
        try write(evalCase, to: directory)
        #expect {
            try EvalSuite.load(from: directory, fixtures: fixtures)
        } throws: { error in
            guard case EvalSuiteError.invalidCase(let id, let problems) = error else { return false }
            return id == "living-rect--rules" && problems.count == 2
                && problems.contains { $0.contains("sofaHappiness") } && problems.contains { $0.contains("noOverlap") }
        }
    }

    @Test func suiteRejectsARequiredFocalPointTheRoomLacks() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        var evalCase = livingRectCase("living-rect--focal")
        evalCase.requiredFocalPoints = [RequiredFocalPoint(purpose: .media, focalPoint: .feature(id: "fireplace-9"))]
        try write(evalCase, to: directory)
        #expect {
            try EvalSuite.load(from: directory, fixtures: fixtures)
        } throws: { error in
            guard case EvalSuiteError.invalidCase(_, let problems) = error else { return false }
            return problems.contains { $0.contains("fireplace-9") }
        }
    }

    @Test func caseWrittenWithoutExpectedRulesExpectsNone() throws {
        let evalCase = livingRectCase("living-rect--older")
        var object = try #require(
            try JSONSerialization.jsonObject(with: ContractCoding.encoder.encode(evalCase)) as? [String: Any])
        object["expectedRules"] = nil
        object["requiredFocalPoints"] = nil
        let older = try JSONSerialization.data(withJSONObject: object)
        #expect(try ContractCoding.decoder.decode(EvalCase.self, from: older) == evalCase)
    }

    @Test func suiteRejectsCaseWithUnknownRoom() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        var evalCase = livingRectCase("living-rect--ok")
        try write(evalCase, to: directory)
        #expect(try EvalSuite.load(from: directory, fixtures: fixtures).count == 1)

        evalCase = livingRectCase("attic--nowhere")
        evalCase.room = "attic"
        try write(evalCase, to: directory)
        #expect {
            try EvalSuite.load(from: directory, fixtures: fixtures)
        } throws: { error in
            guard case EvalSuiteError.unknownRoom(let id, let room) = error else { return false }
            return id == "attic--nowhere" && room == "attic" && "\(error)".contains("attic")
        }
    }

    @Test func suiteRejectsKeptItemsThatBreakAHardRule() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        var evalCase = livingRectCase("living-rect--sofa-in-the-doorway")
        // door-1 is in wall-4 (z = 0) between x = 3.06 and 3.97: a sofa there blocks its approach.
        evalCase.brief.keptItems = [
            PlacedItem(
                id: "sofa", kind: .sofa, name: "Sofa", size: ItemSize(width: 2.0, depth: 0.9, height: 0.85),
                position: Vec2(x: 3.2, z: 0.5), yawDegrees: 0, locked: true, placedBy: .user)
        ]
        try write(evalCase, to: directory)
        #expect {
            try EvalSuite.load(from: directory, fixtures: fixtures)
        } throws: { error in
            guard case EvalSuiteError.invalidKeptItems(let id, let problems) = error else { return false }
            return id == evalCase.id && problems.contains { $0.contains("doorApproachClear") }
        }
    }

    @Test func suiteRejectsAFileNamedForAnotherCase() throws {
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        try ContractCoding.encoder.encode(livingRectCase("living-rect--one")).write(
            to: directory.appending(path: "living-rect--two.case.json"))
        #expect(throws: EvalSuiteError.self) { try EvalSuite.load(from: directory, fixtures: fixtures) }
    }
}
