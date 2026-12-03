#if os(macOS)
    import AtelierCore
    import AtelierStudio
    import Foundation
    import Testing

    @testable import AtelierStudioUI

    /// Repair from the inspector, on `living-rect/chair-in-door-swing` in a fixture house. The model posts a notice
    /// rather than throwing (decision 255).
    @MainActor
    struct StudioRepairTests {
        private let house: House

        init() throws {
            house = try fixtureHouse()
        }

        private func openBroken() async throws -> StudioModel {
            let model = StudioModel(house: house, playbook: nil)
            model.selectRoom("living-rect")
            model.selectVariant("chair-in-door-swing")
            await model.waitForVariants()
            return model
        }

        private func history() throws -> [HistoryEntry] {
            try house.store(forRoom: "living-rect").history()
        }

        @Test func anAcceptedRepairIsOneUndoableStep() async throws {
            let model = try await openBroken()
            let broken = try #require(model.session?.layout)
            #expect(model.session?.report.isValid == false)
            await model.proposeRepair()
            #expect(!model.isRepairing)
            let proposal = try #require(model.repairProposal)
            #expect(proposal.rejection == nil)
            let repaired = try #require(proposal.layout)
            let room = try #require(model.session?.room)
            #expect(RuleCatalog.standard.evaluate(prepared: room, layout: repaired, mode: .hardOnly).isValid)
            await model.acceptRepair()
            #expect(model.repairProposal == nil)
            #expect(model.session?.report.isValid == true)
            #expect(model.session?.undoName == "Repair")
            let entries = try history()
            #expect(!entries.isEmpty)
            #expect(entries.allSatisfy { $0.actor == .solver && $0.variant == "chair-in-door-swing" })
            await model.undo()
            #expect(model.session?.layout == broken)
        }

        @Test func repairNeverMovesALockedItem() async throws {
            let model = try await openBroken()
            for item in try #require(model.session?.layout.items) {
                await model.apply(.lock(itemID: item.id))
            }
            let locked = try #require(model.session?.layout)
            #expect(locked.items.allSatisfy { $0.locked })
            let before = try history().count
            await model.proposeRepair()
            let proposal = try #require(model.repairProposal)
            #expect(proposal.layout == nil)
            #expect(proposal.rejection?.reason == .lockedItem)
            #expect(model.repairLockedCount == locked.items.count)
            await model.acceptRepair()
            #expect(model.session?.layout == locked)
            #expect(try history().count == before)
            #expect(model.notice?.message == proposal.rejection?.message)
            model.dismissRepair()
            #expect(model.repairProposal == nil)
        }
    }
#endif
