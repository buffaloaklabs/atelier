#if os(macOS)
    import AtelierCore
    import AtelierStudio
    import Foundation
    import Testing

    @testable import AtelierStudioUI

    /// Improve on `living-rect/no-lamps` in a fixture house, whose soft findings do not all pass (decision 271). The
    /// tests run the search with a small budget, since a debug build evaluates far slower than the app.
    @MainActor
    struct StudioImproveTests {
        private let house: House

        init() throws {
            house = try smallFixtureHouse()
        }

        private func open() async throws -> StudioModel {
            let model = StudioModel(house: house, playbook: nil)
            model.improveOptions = ImproveOptions(seed: 1, evaluationBudget: 150, workers: 1)
            model.selectRoom("living-rect")
            model.selectVariant("no-lamps")
            await model.waitForVariants()
            return model
        }

        private func history() throws -> [HistoryEntry] {
            try house.store(forRoom: "living-rect").history()
        }

        @Test func anAcceptedImprovementIsOneUndoableStep() async throws {
            let model = try await open()
            let before = try #require(model.session?.layout)
            let scoreBefore = try #require(model.session?.report.softScore)
            let entriesBefore = try history().count
            await model.proposeImprovement()
            #expect(!model.isImproving)
            let proposal = try #require(model.improvementProposal, "\(String(describing: model.notice))")
            #expect(proposal.layout != before)
            await model.acceptImprovement()
            #expect(model.improvementProposal == nil)
            #expect(model.session?.layout == proposal.layout)
            #expect(model.session?.report.isValid == true)
            #expect(try #require(model.session?.report.softScore) > scoreBefore)
            #expect(model.session?.undoName == "Improve")
            let entries = try history().dropFirst(entriesBefore)
            #expect(!entries.isEmpty)
            #expect(entries.allSatisfy { $0.actor == .solver && $0.variant == "no-lamps" })
            await model.undo()
            #expect(model.session?.layout == before)
            #expect(model.session?.canUndo == false)
        }

        @Test func decliningChangesNothing() async throws {
            let model = try await open()
            let before = try #require(model.session?.layout)
            let entriesBefore = try history().count
            await model.proposeImprovement()
            #expect(model.improvementProposal != nil)
            model.dismissImprovement()
            #expect(model.improvementProposal == nil)
            #expect(model.session?.layout == before)
            #expect(try history().count == entriesBefore)
        }

        @Test func lockedItemsStayWhereTheyAre() async throws {
            let model = try await open()
            let locked = ["sofa-1", "coffee-table-1", "armchair-1"]
            for id in locked { await model.apply(.lock(itemID: id)) }
            let before = try #require(model.session?.layout)
            await model.proposeImprovement()
            if let proposal = model.improvementProposal {
                for id in locked { #expect(proposal.layout.item(id) == before.item(id), "\(id)") }
            }
        }

        /// An edit made while the search runs drops its result, and says so.
        @Test func anEditDuringImproveDropsTheResult() async throws {
            let model = try await open()
            let improve = Task { await model.proposeImprovement() }
            await Task.yield()
            await model.apply(.move(itemID: "plant-1", position: Vec2(x: 3.9, z: 4.4)))
            await improve.value
            #expect(model.improvementProposal == nil)
            #expect(model.notice?.message.contains("Improve") == true, "\(String(describing: model.notice))")
        }

        /// Choosing another layout while the search runs cancels it, and nothing is proposed.
        @Test func choosingAnotherLayoutCancelsImprove() async throws {
            let model = try await open()
            let improve = Task { await model.proposeImprovement() }
            await Task.yield()
            model.selectVariant("good")
            await improve.value
            #expect(model.improvementProposal == nil)
            #expect(!model.isImproving)
        }
    }
#endif
