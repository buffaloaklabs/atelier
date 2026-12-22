import AtelierCore
import Foundation
import Testing

@testable import AtelierDesigner

/// The critique review's prompt, pinned for one case.
struct AppearancePromptTests {
    private let catalog = FixtureCatalog(root: fixturesRoot)

    private struct CaseFile: Decodable {
        var room: String
        var brief: DesignBrief
    }

    /// The case every golden prompt is pinned for.
    private func movieNights() throws -> (room: Room, brief: DesignBrief) {
        let caseURL = repositoryRoot.appending(path: "Evals/cases/living-rect--family-movie-nights.case.json")
        let file = try ContractCoding.decoder.decode(CaseFile.self, from: Data(contentsOf: caseURL))
        return (try catalog.room(file.room), file.brief)
    }

    /// `living-rect/good` as candidate `A`, with its report.
    private func goodCandidate(in room: Room) throws -> CritiquePrompt.Candidate {
        let layout = try catalog.layout(room: "living-rect", variant: "good")
        return CritiquePrompt.Candidate(
            id: "A", layout: layout, report: RuleCatalog.standard.evaluate(room: room, layout: layout))
    }

    private static func text(_ built: (instructions: String, prompt: String)) -> String {
        "=== instructions ===\n\(built.instructions)\n=== prompt ===\n\(built.prompt)\n"
    }

    private static func golden(_ name: String) -> URL {
        repositoryRoot.appending(path: "Tests/AtelierDesignerTests/Golden/living-rect--family-movie-nights\(name).txt")
    }

    @Test func critiqueReviewMatchesGolden() throws {
        let (room, brief) = try movieNights()
        let text = Self.text(
            CritiquePrompt.review(
                room: room, brief: brief, candidate: try goodCandidate(in: room), comparison: "", selection: nil))
        let golden = Self.golden(".critique")
        if ProcessInfo.processInfo.environment["ATELIER_UPDATE_GOLDENS"] == "1" {
            try Data(text.utf8).write(to: golden)
        }
        let expected = try String(contentsOf: golden, encoding: .utf8)
        #expect(
            text == expected, "rewrite with ATELIER_UPDATE_GOLDENS=1 swift test --filter critiqueReviewMatchesGolden")
    }
}
