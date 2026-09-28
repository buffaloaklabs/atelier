import AtelierCore
import AtelierDesigner
import Foundation
import Testing

@testable import AtelierEvals

struct EvalReferenceTests {
    private let casesDirectory = repositoryRoot.appending(path: "Evals/cases")
    private let referenceDirectory = repositoryRoot.appending(path: "Evals/reference")

    @Test func everyCaseHasAReferenceLayoutThatPassesIt() throws {
        let cases = try EvalSuite.load(from: casesDirectory, fixtures: fixtures)
        #expect(cases.count == 16)
        for evalCase in cases {
            let room = try fixtures.room(evalCase.room)
            let layout = try EvalReference.load(for: evalCase, from: referenceDirectory, room: room)
            let problems = EvalReference.problems(with: layout, for: evalCase, in: room)
            #expect(problems.isEmpty, "\(evalCase.id): \(problems.joined(separator: "; "))")
        }
    }

    @Test func aLayoutThatMovesAKeptItemIsRefused() throws {
        let cases = try EvalSuite.load(from: casesDirectory, fixtures: fixtures)
        let evalCase = try #require(cases.first { !$0.brief.keptItems.isEmpty })
        let room = try fixtures.room(evalCase.room)
        var layout = try EvalReference.load(for: evalCase, from: referenceDirectory, room: room)
        let kept = evalCase.brief.keptItems[0]
        let index = try #require(layout.items.firstIndex { $0.id == kept.id })
        layout.items[index].position.x += 0.1
        let problems = EvalReference.problems(with: layout, for: evalCase, in: room)
        #expect(problems.contains { $0.contains("kept item \(kept.id)") }, "\(problems)")
    }

    @Test func aLayoutMissingARequiredKindIsRefused() throws {
        let cases = try EvalSuite.load(from: casesDirectory, fixtures: fixtures)
        let evalCase = try #require(cases.first { $0.id == "living-rect--family-movie-nights" })
        let room = try fixtures.room(evalCase.room)
        var layout = try EvalReference.load(for: evalCase, from: referenceDirectory, room: room)
        layout.items.removeAll { $0.kind == .rug }
        let problems = EvalReference.problems(with: layout, for: evalCase, in: room)
        #expect(problems.contains { $0.contains("rug") }, "\(problems)")
    }
}
