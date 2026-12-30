#if os(macOS)
    import AppKit
    import AtelierCore
    import AtelierTestSupport
    import Foundation
    import Testing

    @testable import AtelierStudio
    @testable import AtelierStudioUI

    /// Budgets, dismissals and pins chosen while a catalog is being indexed, which holds `suggestions/.lock` (decision
    /// 1761): over the made-up suggestion script in a temporary folder, with a stand-in fit checker.
    @MainActor
    struct StudioProductChoicesTests {
        private let house: House

        init() throws {
            house = try smallFixtureHouse()
        }

        /// The index's lock held as an indexing pass holds it, until `release()`, or for a minute at most, so a wait for
        /// it on the main actor fails the test rather than hanging it.
        private final class HeldLock: @unchecked Sendable {
            private let lock = NSLock()
            private var descriptor: Int32?

            init(_ store: SuggestionStore) throws {
                let descriptor = open(store.lockFile.path, O_CREAT | O_RDWR | O_CLOEXEC, 0o644)
                try #require(descriptor >= 0)
                try #require(flock(descriptor, LOCK_EX | LOCK_NB) == 0)
                self.descriptor = descriptor
                DispatchQueue.global().asyncAfter(deadline: .now() + 60) { [self] in release() }
            }

            var isHeld: Bool { lock.withLock { descriptor != nil } }

            func release() {
                lock.withLock {
                    guard let held = descriptor else { return }
                    close(held)
                    descriptor = nil
                }
            }
        }

        private func openGood() async throws -> (StudioModel, SuggestionStore) {
            let model = StudioModel(house: house, playbook: nil)
            let store = SuggestionStore(dataDirectory: try temporaryDirectory())
            try SuggestionScript.read(repoRoot.appending(path: "Fixtures/studio/suggestion-script.json"))
                .install(into: store, fixturesRoot: repoRoot.appending(path: "Fixtures"), profiles: [])
            model.suggestionStore = store
            model.pieceFitChecker = StudioProductsTests.fits
            model.selectRoom("living-rect")
            await model.waitForVariants()
            model.selectVariant("good")
            model.selectedItemID = "sofa-1"
            return (model, store)
        }

        private var layoutKey: SuggestionLayoutKey {
            SuggestionLayoutKey(house: house.url.lastPathComponent, room: "living-rect", variant: "good")
        }

        private func dollars(_ amount: Decimal) -> Money { Money(amount: amount, currency: "USD") }

        /// The window goes on while the lock is held: the list follows the last budget and the dismissal at once, a
        /// sheet opened again shows both, and the last budget asked for is the one kept.
        @Test func suggestGoesOnWhileACatalogIsIndexed() async throws {
            let (model, store) = try await openGood()
            model.openSuggestions()
            await model.waitForSuggestions()
            let held = try HeldLock(store)
            defer { held.release() }
            model.setSuggestionBudget("900")
            model.setSuggestionBudget("2,000")
            await model.waitForSuggestions()
            #expect(model.suggestionSheet?.budget == dollars(2000))
            #expect(model.suggestionSheet?.candidates.allSatisfy { ($0.product.usdPrice?.amount ?? 0) <= 2000 } == true)
            let dismissed = try #require(model.suggestionSheet?.candidates.first?.product.id)
            model.dismissSuggestion(dismissed)
            model.closeSuggestions()
            model.openSuggestions()
            await model.waitForSuggestions()
            #expect(model.suggestionSheet?.budgetText == "2,000")
            #expect(model.suggestionSheet?.candidates.contains { $0.product.id == dismissed } == false)
            #expect(held.isHeld)
            #expect(try store.budget(for: layoutKey.item("sofa-1")) == nil)

            held.release()
            await model.waitForChoices()
            #expect(try store.budget(for: layoutKey.item("sofa-1")) == dollars(2000))
            #expect(try store.dismissed(profileID: nil).contains(dismissed))
            #expect(model.pendingChoices.isEmpty)
        }

        /// Show Again puts the product back in its place at once, before it is written, and under the style alone
        /// (decision 2100).
        @Test func showAgainPutsTheProductBackAtOnce() async throws {
            let (model, store) = try await openGood()
            model.openSuggestions()
            await model.waitForSuggestions()
            let before = try #require(model.suggestionSheet).candidates.map(\.product.id)
            try store.dismiss(productID: before[1], profileID: "japandi")
            model.dismissSuggestion(before[1])
            #expect(model.suggestionSheet?.dismissed.map(\.product.id) == [before[1]])
            await model.waitForChoices()
            model.refreshSuggestions()
            await model.waitForSuggestions()
            #expect(model.suggestionSheet?.candidates.contains { $0.product.id == before[1] } == false)
            #expect(model.suggestionSheet?.dismissed.map(\.product.id) == [before[1]])

            let held = try HeldLock(store)
            defer { held.release() }
            model.setDismissedShown(true)
            model.showSuggestionAgain(before[1])
            #expect(model.suggestionSheet?.dismissed.isEmpty == true && model.suggestionSheet?.showsDismissed == false)
            await model.waitForSuggestions()
            #expect(held.isHeld)
            #expect(model.suggestionSheet?.candidates.map(\.product.id) == before)
            #expect(model.suggestionSheet?.hidden.dismissed == 0)
            held.release()
            await model.waitForChoices()
            #expect(try store.dismissed(profileID: nil).isEmpty)
            #expect(try store.dismissed(profileID: "japandi") == [before[1]])
        }

        /// A product marked while the fits are still being checked is not listed again by those checks (decision 2100).
        @Test func aProductMarkedDuringTheChecksStaysHidden() async throws {
            let (model, _) = try await openGood()
            model.openSuggestions()
            try await Wait.until("the list to be shown") { model.suggestionSheet?.candidates.isEmpty == false }
            model.suggestionSheet?.isChecking = true
            let first = try #require(model.suggestionSheet?.candidates.first).product.id
            model.dismissSuggestion(first)
            await model.waitForSuggestions()
            #expect(model.suggestionSheet?.candidates.contains { $0.product.id == first } == false)
            #expect(model.suggestionSheet?.dismissed.map(\.product.id) == [first])
        }

        /// A Show Again that cannot be written is taken back and said.
        @Test func aShowAgainNotWrittenIsTakenBack() async throws {
            let (model, store) = try await openGood()
            model.openSuggestions()
            await model.waitForSuggestions()
            let first = try #require(model.suggestionSheet?.candidates.first).product.id
            model.dismissSuggestion(first)
            await model.waitForChoices()
            try FileManager.default.setAttributes([.posixPermissions: 0o400], ofItemAtPath: store.feedbackFile.path)
            model.showSuggestionAgain(first)
            await model.waitForChoices()
            await model.waitForSuggestions()
            #expect(model.suggestionSheet?.choiceProblem != nil)
            #expect(model.suggestionSheet?.dismissed.map(\.product.id) == [first])
        }

        /// In Products the product comes back to its row, and one that was only the nearest does too.
        @Test func productsShowsAProductAgain() async throws {
            let (model, store) = try await openGood()
            model.enterProducts()
            await model.waitForProductPlan()
            func chosen() -> String? {
                guard
                    case .proposal(let sofa)? = model.products?.plan?.rows.first(where: { $0.id == "sofa-1" })?.content
                else { return nil }
                return sofa.chosen.product.id
            }
            let first = try #require(chosen())
            #expect(model.products?.plan?.dismissed.isEmpty == true)
            model.dismissProduct(first)
            await model.waitForProductPlan()
            #expect(chosen() != first)
            #expect(model.products?.plan?.dismissed.map(\.product.id) == [first])
            model.setDismissedProductsShown(true)
            model.showProductAgain(first)
            await model.waitForProductPlan()
            #expect(chosen() == first)
            #expect(model.products?.plan?.dismissed.isEmpty == true && model.products?.showsDismissed == false)
            #expect(try store.dismissed(profileID: nil).isEmpty)
        }

        /// So with Products: the plan lands once the pins and the budget it is built with are written, in the order
        /// chosen.
        @Test func productsWaitForTheLockOffTheMainActor() async throws {
            let (model, store) = try await openGood()
            model.enterProducts()
            await model.waitForProductPlan()
            guard case .proposal(let sofa)? = model.products?.plan?.rows.first(where: { $0.id == "sofa-1" })?.content
            else {
                Issue.record("sofa-1 has no proposal")
                return
            }
            let alternate = try #require(sofa.alternates.first).product.id
            let held = try HeldLock(store)
            defer { held.release() }
            model.setProductsRoomBudget("100")
            model.setProductsRoomBudget("6,000")
            #expect(held.isHeld && model.products?.awaitsPlan == true)
            model.leaveProducts()
            model.enterProducts()
            #expect(model.products?.roomBudgetText == "6,000")
            held.release()
            await model.waitForProductPlan()
            #expect(try store.roomBudget(for: layoutKey) == dollars(6000))
            #expect(model.products?.plan?.total.budget == dollars(6000))

            let again = try HeldLock(store)
            defer { again.release() }
            model.pinProduct(alternate, row: "sofa-1")
            #expect(again.isHeld)
            #expect(try store.pins(for: layoutKey).isEmpty)
            again.release()
            await model.waitForProductPlan()
            #expect(try store.pins(for: layoutKey) == ["sofa-1": alternate])
        }

        /// A quit waits for a choice not written yet, and it is written before the app goes (decision 1565).
        @Test func aQuitWaitsForTheLastChoice() async throws {
            let (model, store) = try await openGood()
            model.openSuggestions()
            await model.waitForSuggestions()
            let held = try HeldLock(store)
            defer { held.release() }
            model.setSuggestionBudget("2,000")
            model.closeSuggestions()
            #expect(model.houseWriteUnderWay == "your last choice of products")
            var reply: Bool?
            let answer = StudioQuit.shouldTerminate(
                model: model, services: StudioServices(), confirm: { _ in false }, reply: { reply = $0 })
            #expect(answer == .terminateLater)
            try await Task.sleep(for: .milliseconds(100))
            #expect(reply == nil)
            held.release()
            for _ in 0..<1000 where reply == nil { try await Task.sleep(for: .milliseconds(10)) }
            #expect(reply == true)
            #expect(try store.budget(for: layoutKey.item("sofa-1")) == dollars(2000))
        }

        /// A choice that cannot be written is taken back and said: the budget goes, the product is listed again.
        @Test func aChoiceThatCannotBeWrittenIsTakenBack() async throws {
            let (model, store) = try await openGood()
            model.openSuggestions()
            await model.waitForSuggestions()
            try Data(#"{"budgets": {}, "schemaVersion": 99}"#.utf8).write(to: store.budgetsFile)
            let first = try #require(model.suggestionSheet?.candidates.first?.product.id)
            model.setSuggestionBudget("1")
            await model.waitForChoices()
            await model.waitForSuggestions()
            #expect(model.suggestionSheet?.budget == nil)
            #expect(model.suggestionSheet?.budgetProblem?.contains("newer Drawing Room") == true)
            #expect(model.suggestionSheet?.candidates.first?.product.id == first)

            try? FileManager.default.removeItem(at: store.feedbackFile)
            try Data().write(to: store.feedbackFile)
            try FileManager.default.setAttributes([.posixPermissions: 0o444], ofItemAtPath: store.feedbackFile.path)
            model.dismissSuggestion(first)
            #expect(model.suggestionSheet?.candidates.contains { $0.product.id == first } == false)
            await model.waitForChoices()
            await model.waitForSuggestions()
            #expect(model.suggestionSheet?.candidates.contains { $0.product.id == first } == true)
            #expect(model.suggestionSheet?.choiceProblem != nil)
        }
    }
#endif
