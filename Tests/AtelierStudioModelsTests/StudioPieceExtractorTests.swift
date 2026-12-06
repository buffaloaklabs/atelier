#if os(macOS)
    import AtelierCore
    import AtelierDesigner
    import AtelierDesignerTestSupport
    import AtelierEvals
    import AtelierStudio
    import Foundation
    import Synchronization
    import Testing

    @testable import AtelierStudioModels

    /// `StudioPieceExtractor`: the piece extraction through a registry name, counted in a ledger under a temporary
    /// data directory, capped per launch (decision 310). No test calls a real model or reads the owner's ledger.
    final class StudioPieceExtractorTests {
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

        private static let description = "Harbor Loveseat. 64\"W x 36\"D x 33\"H."
        private static let answer =
            #"{"name": "Harbor Loveseat", "width": {"quote": "64\"W", "value": 64, "unit": "in"}}"#

        private func extractor(
            _ model: ScriptedLanguageModel, cap: Int = StudioPieceExtractor.defaultLaunchCap,
            count: LaunchCount = LaunchCount(),
            classify: (@Sendable (any Error) -> GenerationRecord.Failure.Kind?)? = nil
        ) -> StudioPieceExtractor {
            StudioPieceExtractor(
                modelNames: ["scripted"],
                descriptor: { name in
                    guard name == "scripted" else { throw Boom() }
                    return ModelDescriptor(
                        name: name, billing: .subscription, concurrency: 1, make: { model }, classifyFailure: classify)
                },
                ledgerURL: ledgerURL, cap: cap, count: count)
        }

        private func entries() async throws -> [BudgetLedger.Entry] {
            try await BudgetLedger(url: ledgerURL, cap: nil).entries
        }

        @Test func oneProposalIsOneLedgerEntry() async throws {
            let model = ScriptedLanguageModel([.text(Self.answer)])
            let proposal = try await extractor(model).propose(from: Self.description, modelName: "scripted")
            #expect(abs((proposal.width?.meters ?? 0) - 1.6256) < 1e-9)
            #expect(proposal.name == "Harbor Loveseat")
            let ledger = try await entries()
            #expect(ledger.count == 1 && ledger.first?.outcome == .succeeded)
            #expect(model.requests.count == 1)
        }

        @Test func anUnknownNameWritesNothing() async throws {
            let model = ScriptedLanguageModel([.text(Self.answer)])
            await #expect(throws: PieceExtractionError.unknownModel("other")) {
                _ = try await self.extractor(model).propose(from: Self.description, modelName: "other")
            }
            #expect(try await entries().isEmpty)
            #expect(model.requests.isEmpty)
        }

        @Test func aTransportFailureIsSettledFailed() async throws {
            let model = ScriptedLanguageModel([.failure(Boom())])
            await #expect {
                _ = try await self.extractor(model).propose(from: Self.description, modelName: "scripted")
            } throws: { error in
                guard case PieceExtractionError.failed = error else { return false }
                return true
            }
            #expect(try await entries().map(\.outcome) == [.failed])
        }

        @Test func theRealInitializerOffersSubscriptionNamesOnly() throws {
            let extractor = StudioPieceExtractor(environment: ["ATELIER_DATA_DIR": directory.path])
            #expect(!extractor.modelNames.isEmpty)
            #expect(!extractor.modelNames.contains("pcc"))
            #expect(extractor.modelNames.allSatisfy { $0.hasPrefix("claude-code:") || $0.hasPrefix("codex:") })
            #expect(
                StudioPieceExtractor.ledgerURL(environment: ["ATELIER_DATA_DIR": directory.path]) == ledgerURL)
            #expect(StudioPieceExtractor.cap(environment: [:]) == 100)
            #expect(StudioPieceExtractor.cap(environment: ["ATELIER_EVAL_CALL_CAP": "7"]) == 7)
            #expect(StudioPieceExtractor.cap(environment: ["ATELIER_EVAL_CALL_CAP": "many"]) == 100)
        }

        /// The ledger's past does not refuse a call: the cap is per launch.
        @Test func aFullLedgerStillAllowsACall() async throws {
            let ledger = BudgetLedger(url: ledgerURL, cap: nil)
            for _ in 0..<150 {
                try await ledger.recordManual(model: "earlier", billing: .subscription, note: "made-up history")
            }
            let model = ScriptedLanguageModel([.text(Self.answer)])
            _ = try await extractor(model).propose(from: Self.description, modelName: "scripted")
            #expect(model.requests.count == 1)
            #expect(try await entries().count == 151)
        }

        @Test func theLaunchCapRefusesWithoutACall() async throws {
            let model = ScriptedLanguageModel([.text(Self.answer), .text(Self.answer)])
            let extractor = extractor(model, cap: 1)
            _ = try await extractor.propose(from: Self.description, modelName: "scripted")
            await #expect {
                _ = try await extractor.propose(from: Self.description, modelName: "scripted")
            } throws: { error in
                guard case PieceExtractionError.refused(let reason) = error else { return false }
                return reason.contains("ATELIER_EVAL_CALL_CAP")
            }
            #expect(model.requests.count == 1)
            #expect(try await entries().count == 1)
        }

        /// A call the accounting releases (a vendor's usage limit, which did no work) gives its count back.
        @Test func aReleasedCallDoesNotUseTheLaunchCount() async throws {
            let count = LaunchCount()
            let model = ScriptedLanguageModel([.failure(Boom())])
            _ = try? await extractor(model, cap: 1, count: count, classify: { _ in .limit }).propose(
                from: Self.description, modelName: "scripted")
            #expect(count.value == 0)
            #expect(try await entries().isEmpty)
        }

        /// Cancelling the task that asked stops the call: the model's reply is never waited out (the review's I3).
        @Test func cancellingStopsTheCall() async throws {
            let sawCancel = Locked(false)
            let model = ScriptedLanguageModel { _ in
                for _ in 0..<500 {
                    if Task.isCancelled {
                        sawCancel.set(true)
                        return .failure(CancellationError())
                    }
                    try? await Task.sleep(for: .milliseconds(10))
                }
                return .text(Self.answer)
            }
            let extractor = extractor(model)
            let call = Task { try await extractor.propose(from: Self.description, modelName: "scripted") }
            for _ in 0..<200 where model.requests.isEmpty { try await Task.sleep(for: .milliseconds(10)) }
            call.cancel()
            await #expect(throws: (any Error).self) { _ = try await call.value }
            #expect(sawCancel.value)
        }
    }

    /// A value behind a lock that a responder may set.
    final class Locked<Value: Sendable>: Sendable {
        private let mutex: Mutex<Value>
        init(_ value: Value) { mutex = Mutex(value) }
        var value: Value { mutex.withLock { $0 } }
        func set(_ value: Value) { mutex.withLock { $0 = value } }
    }
#endif
