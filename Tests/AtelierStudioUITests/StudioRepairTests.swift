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
            house = try smallFixtureHouse()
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

        /// The sheet calls a rule by its name for people, never by its ID.
        @Test func theSheetNamesRules() {
            let move = RepairEntry(
                itemID: "armchair-1", action: .shifted, ruleID: "doorSwingClear", displacement: 0.1, rotation: 0,
                note: "Moved 4″ left to clear doorSwingClear.")
            #expect(RepairSheet.moves([move]) == ["armchair-1: Moved 4″ left to clear “Door swing clear”."])
            let loss = SoftLoss(ruleID: "coffeeTableGap", itemIDs: ["coffee-table-1", "sofa-1"], before: 1, after: 0.4)
            let name = RuleCatalog.displayName(of: "coffeeTableGap")
            #expect(RepairSheet.costs([loss]) == ["“\(name)” (coffee-table-1, sofa-1) 1.00 → 0.40"])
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
            #expect(model.notice?.message == proposal.rejection.map { ProblemText.namingRules($0.message) })
            #expect(model.notice?.message.contains("“Door swing clear”") == true)
            model.dismissRepair()
            #expect(model.repairProposal == nil)
        }

        @Test func repairLeavesLockedItemsWhereTheyAre() async throws {
            let model = try await openBroken()
            let locked = ["sofa-1", "coffee-table-1", "rug-1", "tv-stand-1"]
            for id in locked { await model.apply(.lock(itemID: id)) }
            let before = try #require(model.session?.layout)
            await model.proposeRepair()
            let repaired = try #require(model.repairProposal?.layout)
            for id in locked {
                #expect(repaired.item(id) == before.item(id), "\(id)")
            }
            #expect(model.repairLockedCount == locked.count)
        }

        /// An edit still queued when the repair is accepted lands first and drops the proposal, rather than being
        /// replaced by the repaired layout (decision 266).
        @Test func anEditQueuedBeforeAcceptingIsKept() async throws {
            let model = try await openBroken()
            await model.proposeRepair()
            #expect(model.repairProposal?.layout != nil)
            let moved = Vec2(x: 3.9, z: 4.4)
            // Runs at once to where it waits for its commit, which has not landed when the repair is accepted.
            let edit = Task.immediate { await model.apply(.move(itemID: "plant-1", position: moved)) }
            #expect(model.queuedCommitCount == 1 && model.repairProposal != nil)
            await model.acceptRepair()
            _ = await edit.value
            #expect(model.session?.layout.item("plant-1")?.position == moved)
            #expect(model.session?.undoName != "Repair")
            #expect(model.repairProposal == nil)
            #expect(model.notice?.message.contains("repair") == true, "\(String(describing: model.notice))")
        }

        /// An edit made while repair runs drops the proposal, and says so.
        @Test func anEditDuringRepairDropsTheProposal() async throws {
            let model = try await openBroken()
            // The repair ends only once the edit has landed (decision 1506).
            let landed = StepGate()
            let repairer = model.repairer
            model.repairer = { room, layout, profile, options in
                await landed.wait()
                return await repairer(room, layout, profile, options)
            }
            // Runs at once to where it waits for the repair.
            let repair = Task.immediate { await model.proposeRepair() }
            #expect(model.isRepairing)
            let moved = Vec2(x: 3.9, z: 4.4)
            await model.apply(.move(itemID: "plant-1", position: moved))
            #expect(model.session?.layout.item("plant-1")?.position == moved)
            #expect(model.isRepairing && model.repairProposal == nil)
            landed.open()
            await repair.value
            #expect(!model.isRepairing && model.repairProposal == nil)
            #expect(
                model.notice?.message
                    == "The layout changed while repair ran, so its result was dropped; repair it again.")
        }

        /// `openBroken()` with a repair under way that ends once `gate` opens.
        private func openRepairing(until gate: StepGate) async throws -> (StudioModel, Task<Void, Never>) {
            let model = try await openBroken()
            let repairer = model.repairer
            model.repairer = { room, layout, profile, options in
                await gate.wait()
                return await repairer(room, layout, profile, options)
            }
            let repair = Task.immediate { await model.proposeRepair() }
            #expect(model.isRepairing)
            return (model, repair)
        }

        /// A repair that ends in Compare All proposes nothing: its sheet would open over the table (decision 1968).
        @Test func aRepairThatEndsInCompareAllIsDropped() async throws {
            let gate = StepGate()
            let (model, repair) = try await openRepairing(until: gate)
            await model.enterCompareAll()
            #expect(model.mode == .compareAll)
            gate.open()
            await repair.value
            #expect(!model.isRepairing && model.repairProposal == nil)
            model.leaveCompareAll()
            #expect(model.repairProposal == nil && model.canRepair)
        }

        /// One that ends under another sheet would open once that sheet closes; it is dropped, and says so.
        @Test func aRepairThatEndsUnderASheetIsDroppedAndSaysSo() async throws {
            let gate = StepGate()
            let (model, repair) = try await openRepairing(until: gate)
            model.openNewPiece()
            #expect(model.pieceSheet != nil)
            gate.open()
            await repair.value
            #expect(model.repairProposal == nil)
            #expect(
                model.notice?.message
                    == "A sheet was open when repair finished, so its result was dropped; repair it again.")
            model.pieceSheet = nil
            #expect(model.canRepair)
        }
    }
#endif
