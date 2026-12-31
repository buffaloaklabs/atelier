#if os(macOS)
    import AtelierCore
    import AtelierStudio
    import Foundation
    import Synchronization

    /// A designer that answers each style with a fixture layout of `living-rect`, or holds the call until its gate opens
    /// or its task is canceled. No model is called.
    final class StandIn: DesignCalling {
        enum Answer: Sendable {
            case layout(String)
            case made(Layout)
            case gated
            /// Held until the gate opens, a stop or not: a call that outlives a quit's bound.
            case stubborn
        }

        private struct State {
            var calls = 0
            var sawCancel = 0
            var open = false
            var briefs: [DesignBrief] = []
            var receivedCalls: [DesignCall] = []
        }

        private let answers: [String: Answer]
        private let state = Mutex(State())

        init(_ answers: [String: Answer]) {
            self.answers = answers
        }

        var calls: Int { state.withLock { $0.calls } }
        var sawCancel: Int { state.withLock { $0.sawCancel } }
        var briefs: [DesignBrief] { state.withLock { $0.briefs } }
        var receivedCalls: [DesignCall] { state.withLock { $0.receivedCalls } }

        func openGate() {
            state.withLock { $0.open = true }
        }

        func waitForCalls(_ count: Int) async throws {
            for _ in 0..<1000 where calls < count { try await Task.sleep(for: .milliseconds(5)) }
        }

        func concurrency(forModel modelName: String) -> Int { 3 }

        func design(_ call: DesignCall, progress: @escaping @Sendable (DesignStage) -> Void) async -> DesignCallResult {
            state.withLock {
                $0.calls += 1
                $0.briefs.append(call.brief)
                $0.receivedCalls.append(call)
            }
            progress(.waitingForModel)
            var variant = "good"
            var given: Layout?
            switch answers[call.brief.profileID ?? "none"] ?? .layout("good") {
            case .layout(let name):
                variant = name
            case .made(let layout):
                given = layout
            case .gated:
                while !state.withLock({ $0.open }) {
                    if Task.isCancelled {
                        state.withLock { $0.sawCancel += 1 }
                        return DesignCallResult(failure: .stopped, counted: true)
                    }
                    try? await Task.sleep(for: .milliseconds(5))
                }
            case .stubborn:
                while !state.withLock({ $0.open }) { try? await Task.sleep(for: .milliseconds(5)) }
            }
            var layout = given ?? (try! fixtureCatalog.layout(room: "living-rect", variant: variant))
            layout.provenance = LayoutProvenance(
                path: .intent, model: call.modelName, createdAt: Date(), profileID: call.brief.profileID)
            return DesignCallResult(layout: layout, counted: true)
        }
    }

    /// A ledger with `remaining` calls left this launch and one made-up model.
    struct StandInLedger: CallLedgerReading {
        var remaining: Int

        var modelChoices: [ModelChoice] {
            [ModelChoice(name: "made-up:model", billing: "subscription", concurrency: 3)]
        }

        func tally() async throws(CallTallyError) -> CallTally {
            CallTally(subscription: 5, privateCloudCompute: 0, api: 0, sinceLaunch: 100 - remaining, launchCap: 100)
        }
    }

    /// A critic that keeps every candidate and chooses `choosing`, or the first.
    struct StandInCriticUI: CritiqueCalling {
        var choosing: String?

        func critique(_ call: CritiqueCall, progress: @escaping @Sendable (CritiqueProgress) -> Void) async
            -> CritiqueSummary
        {
            progress(.call(number: 1, ofAtMost: CritiqueCall.mostCalls(candidates: call.candidates.count, rounds: 1)))
            let chosen = call.candidates.first { $0.variant == choosing } ?? call.candidates[0]
            var layout = chosen.layout
            layout.provenance.critique = CritiqueNote(
                model: call.modelName, rounds: 1, rationale: "Made up.", revised: false)
            return CritiqueSummary(
                rounds: [
                    .init(
                        number: 1,
                        reviews: call.candidates.map {
                            .init(
                                candidate: $0.variant, keep: true, rationale: "Made up.", proposed: 0, applied: 0,
                                refused: [], plainScoreBefore: 0.5, plainScoreAfter: nil, revisionKept: false)
                        })
                ], chosen: chosen.variant, chosenLayout: layout, rationale: "Made up.",
                calls: call.candidates.count + 1)
        }
    }

    /// A piece extraction that holds until its task is canceled.
    final class GatedExtractor: PieceExtracting {
        private let canceled = Mutex(false)
        var sawCancel: Bool { canceled.withLock { $0 } }
        var modelNames: [String] { ["made-up"] }

        func propose(from description: String, modelName: String) async throws(PieceExtractionError)
            -> PieceFormProposal
        {
            while !Task.isCancelled { try? await Task.sleep(for: .milliseconds(5)) }
            canceled.withLock { $0 = true }
            throw .failed("Stopped.")
        }
    }
#endif
