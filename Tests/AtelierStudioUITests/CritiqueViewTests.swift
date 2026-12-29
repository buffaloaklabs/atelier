#if os(macOS)
    import AppKit
    import AtelierCore
    import AtelierStudio
    import Foundation
    import SwiftUI
    import Testing

    @testable import AtelierStudioUI

    /// The Critique sheet and its result, laid out in each state; and the rule that no number outside the critic's
    /// words comes from anywhere but Core (decision 375).
    @MainActor
    struct CritiqueViewTests {
        private let house: House

        init() throws {
            house = try smallFixtureHouse()
        }

        private func layOut<V: View>(_ view: V) {
            let host = NSHostingView(rootView: view.frame(width: 900, height: 700))
            host.frame = NSRect(x: 0, y: 0, width: 900, height: 700)
            host.layoutSubtreeIfNeeded()
            _ = host.fittingSize
        }

        private static let summary = CritiqueSummary(
            rounds: [
                .init(
                    number: 1,
                    reviews: [
                        .init(
                            candidate: "good", keep: true, rationale: "Keep it: the sofa sits 2 m from the TV.",
                            proposed: 0, applied: 0, refused: [], plainScoreBefore: 0.812, plainScoreAfter: nil,
                            revisionKept: false),
                        .init(
                            candidate: "no-lamps", keep: false, rationale: "Move the lamp 30 cm left.", proposed: 2,
                            applied: 1, refused: ["Made-up refusal."], plainScoreBefore: 0.701, plainScoreAfter: 0.733,
                            revisionKept: true, notApplied: ["Made-up reason."]),
                        .init(
                            candidate: "style-japandi", keep: false, rationale: "", proposed: 0, applied: 0,
                            refused: [],
                            plainScoreBefore: 0.701, plainScoreAfter: nil, revisionKept: false,
                            failure: DesignFailure(kind: .answer, message: "The answer listed 42 items.")),
                    ])
            ], chosen: "good", chosenLayout: nil, rationale: "It reads best at 9 feet.", calls: 3)

        @Test func bothSheetsLayOut() async throws {
            let model = StudioModel(
                house: house, playbook: nil, critic: StandInCriticUI(), calls: StandInLedger(remaining: 50))
            model.selectRoom("living-rect")
            await model.waitForVariants()
            model.referenceVariant = "no-lamps"
            model.openCritique()
            await model.refreshTally()
            #expect(model.critiqueSheet?.mostCalls == 7)
            layOut(CritiqueSheet(model: model))
            layOut(
                CritiqueResultSheet(
                    model: model, summary: Self.summary, savedVariant: "good-critic-20261205-1432",
                    roomSlug: "living-rect"))
            layOut(
                CritiqueResultSheet(
                    model: model, summary: CritiqueSummary(calls: 1, stopped: "Made-up stop."), savedVariant: nil,
                    roomSlug: "living-rect"))
        }

        @Test func aRenamedLayoutIsCalledByItsNewName() {
            let names = ["good": "Evening", "good-critic-20261205-1432": "Evening, revised"]
            let lines = CritiqueText.coreLines(
                Self.summary, saved: "good-critic-20261205-1432", name: { names[$0] ?? $0 })
            #expect(lines.first == "Chose Evening, saved as Evening, revised")
            #expect(lines.contains("Evening · Keep · score 0.81"))
            #expect(!lines.contains { $0.contains("good") })
        }

        @Test func noNumberOutsideTheCriticsWordsIsTheModels() {
            let lines = CritiqueText.coreLines(Self.summary, saved: "good-critic-20261205-1432", name: { $0 })
            #expect(lines.contains("good · Keep · score 0.81"))
            #expect(lines.contains("no-lamps · Revise · 1 of 2 applied · score 0.70 → 0.73, kept"))
            // A failed review's line is Core's kind alone; its message, which can quote the critic, is set apart.
            #expect(lines.contains("Failed: unusable answer"))
            #expect(lines.contains("Refused: Made-up refusal.") && lines.contains("Not applied: Made-up reason."))
            // Every number shown outside "The critic's words" is a count or a score from the summary's Core fields,
            // or the saved name's date: none of the rationales' "2", "30" or "9".
            let allowed: Set<String> = ["1", "2", "0.81", "0.70", "0.73", "20261205", "1432"]
            let numbers = lines.flatMap { line in
                line.split(whereSeparator: { !($0.isNumber || $0 == ".") }).map(String.init).filter {
                    $0.contains(where: \.isNumber)
                }
            }
            #expect(Set(numbers).isSubset(of: allowed), "\(numbers)")
            #expect(!lines.joined().contains("30"))
            #expect(!lines.joined().contains("9 feet"))
            #expect(!lines.joined().contains("42"))
        }
    }
#endif
