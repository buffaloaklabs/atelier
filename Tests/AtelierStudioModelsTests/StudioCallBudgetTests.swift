#if os(macOS)
    import AtelierCore
    import AtelierDesigner
    import AtelierDesignerTestSupport
    import AtelierEvals
    import AtelierStudio
    import Foundation
    import Testing

    @testable import AtelierStudioModels

    /// `StudioCallBudget`: one per-launch count of the studio's calls, every call in a ledger under a temporary data
    /// directory, never the owner's (decision 371).
    final class StudioCallBudgetTests {
        private struct Boom: Error {}

        private let directory: URL
        private var ledgerURL: URL { directory.appending(path: "evals/ledger.json") }

        init() throws {
            directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        }

        deinit {
            try? FileManager.default.removeItem(at: directory)
        }

        private func budget(cap: Int, model: ScriptedLanguageModel = ScriptedLanguageModel([])) -> StudioCallBudget {
            StudioCallBudget(
                ledgerURL: ledgerURL, launchCap: cap,
                descriptor: { name in
                    guard name == "scripted" else { throw Boom() }
                    return ModelDescriptor(name: name, billing: .subscription, concurrency: 2, make: { model })
                },
                modelNames: ["scripted"])
        }

        private func entries() async throws -> [BudgetLedger.Entry] {
            try await BudgetLedger(url: ledgerURL, cap: nil).entries
        }

        @Test func theCapRefusesPastItsCountAndWritesNothing() async throws {
            let budget = budget(cap: 2)
            let first = try await budget.accounting.begin("scripted", .subscription)
            _ = try await budget.accounting.begin("scripted", .subscription)
            #expect(try await entries().count == 2)
            await #expect {
                _ = try await budget.accounting.begin("scripted", .subscription)
            } throws: { error in
                String(describing: error).contains("ATELIER_EVAL_CALL_CAP")
            }
            #expect(try await entries().count == 2)
            #expect(budget.sinceLaunch == 2)
            await first(nil)
            #expect(budget.sinceLaunch == 1)
            #expect(try await entries().count == 1)
            _ = try await budget.accounting.begin("scripted", .subscription)
            #expect(budget.sinceLaunch == 2)
        }

        @Test func theTallyCountsTheLedgerByBilling() async throws {
            let ledger = BudgetLedger(url: ledgerURL, cap: nil)
            try await ledger.recordManual(model: "a", billing: .subscription, note: "made up")
            try await ledger.recordManual(model: "b", billing: .subscription, note: "made up")
            try await ledger.recordManual(model: "pcc", billing: .privateCloudCompute, note: "made up")
            let budget = budget(cap: 7)
            _ = try await budget.accounting.begin("scripted", .subscription)
            let tally = try await budget.tally()
            #expect(
                tally == CallTally(subscription: 3, privateCloudCompute: 1, api: 0, sinceLaunch: 1, launchCap: 7))
            #expect(tally.remaining == 6)
        }

        @Test func anUnreadableLedgerIsTheTallysError() async throws {
            try FileManager.default.createDirectory(
                at: ledgerURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("not a ledger".utf8).write(to: ledgerURL)
            await #expect {
                _ = try await self.budget(cap: 5).tally()
            } throws: { error in
                (error as? CallTallyError)?.description.isEmpty == false
            }
        }

        @Test func theCountIsSharedAcrossServices() async throws {
            let model = ScriptedLanguageModel(responses: [
                #"{"name": "Harbor Loveseat", "width": {"quote": "64\"W", "value": 64, "unit": "in"}}"#
            ])
            let budget = budget(cap: 1, model: model)
            _ = try await StudioPieceExtractor(budget: budget).propose(
                from: "Harbor Loveseat. 64\"W.", modelName: "scripted")
            await #expect(throws: (any Error).self) {
                _ = try await budget.accounting.begin("scripted", .subscription)
            }
            #expect(try await entries().count == 1)
        }

        @Test func theRealBudgetOffersSubscriptionModelsOnly() throws {
            let budget = StudioCallBudget(environment: ["ATELIER_DATA_DIR": directory.path])
            #expect(!budget.modelChoices.isEmpty)
            #expect(budget.modelChoices.allSatisfy { $0.billing == "subscription" })
            #expect(!budget.modelChoices.contains { $0.name == "pcc" })
            #expect(budget.ledgerURL == ledgerURL)
            #expect(budget.launchCap == 100)
            #expect(StudioCallBudget.cap(environment: ["ATELIER_EVAL_CALL_CAP": "7"]) == 7)
            #expect(StudioCallBudget.cap(environment: ["ATELIER_EVAL_CALL_CAP": "many"]) == 100)
        }
    }
#endif
