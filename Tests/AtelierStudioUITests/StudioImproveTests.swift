#if os(macOS)
    import AtelierCore
    import AtelierStudio
    import AtelierTestSupport
    import Foundation
    import Synchronization
    import Testing

    @testable import AtelierStudioUI

    /// Improve's plumbing on `living-rect/no-lamps` in a fixture house (decision 271). The model's improver is a
    /// stand-in, so these tests run no search; `LayoutImproverTests` tests the search itself.
    @MainActor
    struct StudioImproveTests {
        private let house: House

        init() throws {
            house = try smallFixtureHouse()
        }

        /// A stand-in improver: it moves `plant-1` 5 cm along +x and reports both layouts, once `gate` opens or its
        /// task is canceled; it records the layout it was given and whether it saw the cancellation.
        final class StandIn: Sendable {
            let gate = Mutex(true)
            let received = Mutex<Layout?>(nil)
            let sawCancellation = Mutex(false)

            func improve(_ room: PreparedRoom, _ layout: Layout, _ profile: DesignProfile?) -> Improvement? {
                received.withLock { $0 = layout }
                while !gate.withLock({ $0 }) {
                    if Task.isCancelled {
                        sawCancellation.withLock { $0 = true }
                        return nil
                    }
                    Thread.sleep(forTimeInterval: 0.005)
                }
                guard let index = layout.items.firstIndex(where: { $0.id == "plant-1" }) else { return nil }
                var moved = layout
                moved.items[index].position = moved.items[index].position + Vec2(x: 0.05, z: 0)
                let before = RuleCatalog.standard.evaluate(prepared: room, layout: layout, profile: profile)
                let after = RuleCatalog.standard.evaluate(prepared: room, layout: moved, profile: profile)
                return Improvement(
                    layout: moved, report: after, reportBefore: before,
                    moves: [
                        Improvement.Move(
                            itemID: "plant-1", from: layout.items[index].position, to: moved.items[index].position,
                            yawFrom: layout.items[index].yawDegrees, yawTo: moved.items[index].yawDegrees)
                    ], repaired: false, evaluations: 2)
            }
        }

        private func open(_ standIn: StandIn, variant: String = "no-lamps") async throws -> StudioModel {
            let model = StudioModel(house: house, playbook: nil)
            model.improver = { room, layout, profile in standIn.improve(room, layout, profile) }
            model.selectRoom("living-rect")
            model.selectVariant(variant)
            await model.waitForVariants()
            return model
        }

        private func history() throws -> [HistoryEntry] {
            try house.store(forRoom: "living-rect").history()
        }

        /// Waits until the stand-in has been called.
        private func waitUntilCalled(_ standIn: StandIn) async throws {
            try await Wait.until("Improve to start its search") { standIn.received.withLock { $0 } != nil }
        }

        @Test func anAcceptedImprovementIsOneUndoableStep() async throws {
            let standIn = StandIn()
            let model = try await open(standIn)
            let before = try #require(model.session?.layout)
            let entriesBefore = try history().count
            await model.proposeImprovement()
            #expect(!model.isImproving)
            let proposal = try #require(model.improvementProposal, "\(String(describing: model.notice))")
            #expect(proposal.layout != before)
            await model.acceptImprovement()
            #expect(model.improvementProposal == nil)
            #expect(model.session?.layout == proposal.layout)
            #expect(model.session?.undoName == "Improve")
            let entries = try history().dropFirst(entriesBefore)
            #expect(entries.count == 1)
            #expect(entries.allSatisfy { $0.actor == .solver && $0.variant == "no-lamps" })
            await model.undo()
            #expect(model.session?.layout == before)
            #expect(model.session?.canUndo == false)
        }

        @Test func decliningChangesNothing() async throws {
            let model = try await open(StandIn())
            let before = try #require(model.session?.layout)
            let entriesBefore = try history().count
            await model.proposeImprovement()
            #expect(model.improvementProposal != nil)
            model.dismissImprovement()
            #expect(model.improvementProposal == nil)
            #expect(model.session?.layout == before)
            #expect(try history().count == entriesBefore)
        }

        /// The search is given the layout with its locks, and the sheet counts them.
        @Test func lockedItemsStayWhereTheyAre() async throws {
            let standIn = StandIn()
            let model = try await open(standIn)
            let locked = ["sofa-1", "coffee-table-1", "armchair-1"]
            for id in locked { await model.apply(.lock(itemID: id)) }
            let before = try #require(model.session?.layout)
            await model.proposeImprovement()
            let proposal = try #require(model.improvementProposal)
            #expect(standIn.received.withLock { $0 } == before)
            for id in locked { #expect(proposal.layout.item(id) == before.item(id), "\(id)") }
            #expect(model.improvementLockedCount == locked.count)
        }

        /// An edit made while the search runs drops its result, and says so.
        @Test(.timeLimit(.minutes(1))) func anEditDuringImproveDropsTheResult() async throws {
            let standIn = StandIn()
            standIn.gate.withLock { $0 = false }
            let model = try await open(standIn)
            let improve = Task { await model.proposeImprovement() }
            try await waitUntilCalled(standIn)
            await model.apply(.move(itemID: "plant-1", position: Vec2(x: 3.9, z: 4.4)))
            standIn.gate.withLock { $0 = true }
            await improve.value
            #expect(model.improvementProposal == nil)
            #expect(model.notice?.message.contains("Improve") == true, "\(String(describing: model.notice))")
        }

        /// A search that ends under another sheet proposes nothing, and says so (decision 1968).
        @Test(.timeLimit(.minutes(1))) func anImproveThatEndsUnderASheetIsDropped() async throws {
            let standIn = StandIn()
            standIn.gate.withLock { $0 = false }
            let model = try await open(standIn)
            let improve = Task { await model.proposeImprovement() }
            try await waitUntilCalled(standIn)
            model.openNewPiece()
            standIn.gate.withLock { $0 = true }
            await improve.value
            #expect(model.improvementProposal == nil)
            #expect(model.notice?.message.contains("A sheet was open when Improve finished") == true)
        }

        /// Choosing another layout while the search runs cancels it, and the search stops.
        @Test(.timeLimit(.minutes(1))) func choosingAnotherLayoutCancelsImprove() async throws {
            let standIn = StandIn()
            standIn.gate.withLock { $0 = false }
            let model = try await open(standIn)
            let improve = Task { await model.proposeImprovement() }
            try await waitUntilCalled(standIn)
            #expect(model.isImproving)
            model.selectVariant("good")
            #expect(!model.isImproving)
            await improve.value
            #expect(standIn.sawCancellation.withLock { $0 })
            #expect(model.improvementProposal == nil)
        }

        /// Repair and Improve never run together: neither starts while the other runs or is proposed.
        @Test(.timeLimit(.minutes(1))) func repairAndImproveExcludeEachOther() async throws {
            let standIn = StandIn()
            standIn.gate.withLock { $0 = false }
            let model = try await open(standIn)
            #expect(model.canRepair && model.canImprove)
            let improve = Task { await model.proposeImprovement() }
            try await waitUntilCalled(standIn)
            #expect(!model.canRepair)
            await model.proposeRepair()
            #expect(model.repairProposal == nil && !model.isRepairing)
            standIn.gate.withLock { $0 = true }
            await improve.value
            #expect(model.improvementProposal != nil)
            #expect(!model.canRepair)
            await model.proposeRepair()
            #expect(model.repairProposal == nil)
            model.dismissImprovement()
            #expect(model.canRepair)
            await model.proposeRepair()
            #expect(model.repairProposal != nil)
            #expect(!model.canImprove)
            standIn.received.withLock { $0 = nil }
            await model.proposeImprovement()
            #expect(standIn.received.withLock { $0 } == nil)
            #expect(model.improvementProposal == nil)
        }
    }
#endif
