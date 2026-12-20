import AtelierCore
import Foundation
import Synchronization
import Testing

@testable import AtelierStudio

/// The judge's chain of fallback models (decision 1180) over stand-in judges: a judge that reaches its usage limit is
/// passed over for the rest of the pass, a refusal asks the next judge about that product alone, and a fallback's
/// judgment is current for a later pass. The records are `SuggestionIndexPassTests.records()`: three pieces of
/// furniture once the stand-in proposer gives the unmapped one a kind.
struct SuggestionJudgeFallbackTests {
    /// A judge named `name` that records each request and answers from `script` in turn, then succeeds.
    final class Judge: Sendable {
        let name: String
        let requests = Mutex<[ProductJudgingRequest]>([])
        let script: Mutex<[ProductJudgingOutcome]>
        let always: ProductJudgingOutcome?

        init(_ name: String, script: [ProductJudgingOutcome] = [], always: ProductJudgingOutcome? = nil) {
            self.name = name
            self.script = Mutex(script)
            self.always = always
        }

        var count: Int { requests.withLock { $0.count } }
        var names: [String] { requests.withLock { $0.map(\.name) } }

        var seam: StandInProductJudge {
            StandInProductJudge(modelName: name, promptHash: "hash-1", profileVersions: ["japandi": 1]) { request in
                self.requests.withLock { $0.append(request) }
                if let next = self.script.withLock({ $0.isEmpty ? nil : $0.removeFirst() }) { return next }
                return self.always
                    ?? ProductJudgingOutcome(judgment: SuggestionIndexPassTests.judgment, errorKind: nil)
            }
        }
    }

    static let quota = ProductJudgingOutcome(
        judgment: nil, errorKind: .quotaLimitReached, errorMessage: "Usage quota reached (userDeviceRateLimit)")
    static let refusal = ProductJudgingOutcome(judgment: nil, errorKind: .answer, refused: true)

    static func pass(
        _ store: SuggestionStore, judge: Judge, fallbacks: [Judge], kindProposer: (any KindProposing)? = nil,
        kindFallbacks: [any KindProposing] = [], transport: (any HTTPTransport)? = nil,
        sleeps: SuggestionIndexPassTests.Sleeps = .init()
    ) -> SuggestionIndexPass {
        SuggestionIndexPass(
            store: store, source: SuggestionIndexPassTests.TermsSource(keepsPhotos: false),
            records: SuggestionIndexPassTests.records(), judge: judge.seam, judgeFallbacks: fallbacks.map(\.seam),
            kindProposer: kindProposer ?? SuggestionIndexPassTests.sofaProposer, kindFallbacks: kindFallbacks,
            transport: transport, limit: nil, sleep: sleeps.sleep)
    }

    @Test func aUsageLimitHandsTheRestOfThePassToTheFallback() async throws {
        let store = SuggestionStore(dataDirectory: try temporaryDirectory())
        let pcc = Judge(
            "pcc",
            script: [ProductJudgingOutcome(judgment: SuggestionIndexPassTests.judgment, errorKind: nil), Self.quota])
        let claude = Judge("claude-code:claude-sonnet-5-5")
        let sleeps = SuggestionIndexPassTests.Sleeps()
        let (summary, log) = try await SuggestionIndexPassTests.run(
            Self.pass(store, judge: pcc, fallbacks: [claude], sleeps: sleeps))
        #expect(summary.status == .finished)
        #expect(summary.judged == 3)
        #expect(summary.remaining == 0)
        #expect(summary.judgedBy == ["pcc": 1, "claude-code:claude-sonnet-5-5": 2])
        #expect(summary.limitReached == ["pcc"])
        // pcc is asked once after its limit and never again; no wait before the fallback.
        #expect(pcc.count == 2)
        #expect(claude.count == 2)
        #expect(sleeps.waits.isEmpty)
        let judgments = try store.judgments()
        #expect(Set(judgments.values.map(\.model)) == ["pcc", "claude-code:claude-sonnet-5-5"])
        let info = try #require(try log.info())
        #expect(info.judgeFallbackModels == ["claude-code:claude-sonnet-5-5"])
        #expect(info.judgedBy == ["pcc": 1, "claude-code:claude-sonnet-5-5": 2])
        #expect(info.limitReached == ["pcc"])
        // Each model's calls under its own name, for one ledger entry each.
        let counts = try log.callCounts().filter { $0.model != "stand-in-kinds" }
        #expect(
            counts == [
                SuggestionCallCount(model: "claude-code:claude-sonnet-5-5", calls: 2, failed: 0),
                SuggestionCallCount(model: "pcc", calls: 2, failed: 1),
            ])
    }

    @Test func aSpentChainEndsThePassThrottled() async throws {
        let store = SuggestionStore(dataDirectory: try temporaryDirectory())
        let pcc = Judge("pcc", always: Self.quota)
        let claude = Judge("claude-code:claude-sonnet-5-5", always: Self.quota)
        let sleeps = SuggestionIndexPassTests.Sleeps()
        let (summary, _) = try await SuggestionIndexPassTests.run(
            Self.pass(store, judge: pcc, fallbacks: [claude], sleeps: sleeps))
        #expect(summary.status == .throttled)
        #expect(summary.judged == 0)
        #expect(summary.remaining == 3)
        #expect(summary.limitReached == ["pcc"])
        #expect(pcc.count == 1)
        // The last judge backs off as any throttle does, then the pass stops.
        #expect(sleeps.waits == [60, 120, 240, 480, 960, 960].map { .seconds($0) })
        #expect(claude.count == 7)
    }

    @Test func withoutAFallbackAUsageLimitBacksOffAsBefore() async throws {
        let store = SuggestionStore(dataDirectory: try temporaryDirectory())
        let pcc = Judge("pcc", always: Self.quota)
        let sleeps = SuggestionIndexPassTests.Sleeps()
        let (summary, _) = try await SuggestionIndexPassTests.run(
            Self.pass(store, judge: pcc, fallbacks: [], sleeps: sleeps))
        #expect(summary.status == .throttled)
        #expect(summary.limitReached.isEmpty)
        #expect(sleeps.waits == [60, 120, 240, 480, 960, 960].map { .seconds($0) })
    }

    @Test func aRefusalAsksTheNextJudgeAboutThatProductAlone() async throws {
        let store = SuggestionStore(dataDirectory: try temporaryDirectory())
        let pcc = Judge("pcc", script: [Self.refusal])
        let claude = Judge("claude-code:claude-sonnet-5-5")
        let (summary, _) = try await SuggestionIndexPassTests.run(Self.pass(store, judge: pcc, fallbacks: [claude]))
        #expect(summary.status == .finished)
        #expect(summary.judged == 3)
        #expect(summary.judgedBy == ["pcc": 2, "claude-code:claude-sonnet-5-5": 1])
        #expect(summary.limitReached.isEmpty)
        #expect(claude.count == 1)
        // The refused product is the one Claude was asked about, and pcc went on with the rest.
        #expect(claude.names == [pcc.names[0]])
        #expect(pcc.count == 3)
    }

    @Test func aRefusalWithNoJudgeLeftIsAnAnswerFailure() async throws {
        let store = SuggestionStore(dataDirectory: try temporaryDirectory())
        let pcc = Judge("pcc", script: [Self.refusal])
        let claude = Judge("claude-code:claude-sonnet-5-5", script: [Self.refusal])
        let (summary, _) = try await SuggestionIndexPassTests.run(Self.pass(store, judge: pcc, fallbacks: [claude]))
        #expect(summary.judged == 2)
        #expect(summary.failed == [.answer: 2])
        #expect(summary.remaining == 1)
    }

    @Test func anotherFailureDoesNotMoveOnToTheFallback() async throws {
        let store = SuggestionStore(dataDirectory: try temporaryDirectory())
        let pcc = Judge("pcc", script: [ProductJudgingOutcome(judgment: nil, errorKind: .network)])
        let claude = Judge("claude-code:claude-sonnet-5-5")
        let (summary, _) = try await SuggestionIndexPassTests.run(Self.pass(store, judge: pcc, fallbacks: [claude]))
        #expect(summary.judged == 2)
        #expect(summary.remaining == 1)
        #expect(claude.count == 0)
    }

    @Test func aFallbacksJudgmentIsNotJudgedAgain() async throws {
        let store = SuggestionStore(dataDirectory: try temporaryDirectory())
        let spent = Judge("pcc", always: Self.quota)
        let claude = Judge("claude-code:claude-sonnet-5-5")
        _ = try await SuggestionIndexPassTests.run(Self.pass(store, judge: spent, fallbacks: [claude]))
        #expect(try store.judgments().values.allSatisfy { $0.model == "claude-code:claude-sonnet-5-5" })
        // The next day pcc has its quota back: nothing is left for it to judge.
        let pcc = Judge("pcc")
        let (summary, _) = try await SuggestionIndexPassTests.run(Self.pass(store, judge: pcc, fallbacks: [claude]))
        #expect(summary.judged == 0)
        #expect(summary.remaining == 0)
        #expect(pcc.count == 0)
    }

    @Test func theFallbackSeesThePhotoTheFirstJudgeSaw() async throws {
        let store = SuggestionStore(dataDirectory: try temporaryDirectory())
        var stubs: [String: StandInTransport.Stub] = [:]
        for id in ["S1", "S2", "U1"] { stubs["https://img.example.com/\(id).jpg"] = .body(Data("photo \(id)".utf8)) }
        let transport = StandInTransport(stubs)
        let pcc = Judge("pcc", script: [Self.refusal, Self.quota])
        let claude = Judge("claude-code:claude-sonnet-5-5")
        let (summary, _) = try await SuggestionIndexPassTests.run(
            Self.pass(store, judge: pcc, fallbacks: [claude], transport: transport))
        #expect(summary.judged == 3)
        // One download per product, however many judges were asked about it.
        #expect(transport.requests.count == 3)
        #expect(claude.requests.withLock { $0.allSatisfy { $0.photoFile != nil } })
        #expect(pcc.requests.withLock { $0[0].photoFile } == claude.requests.withLock { $0[0].photoFile })
        let kept = (try? FileManager.default.contentsOfDirectory(atPath: store.photos.path)) ?? []
        #expect(kept.isEmpty)
    }

    /// A judge that reached its limit while proposing kinds is passed over when judging too.
    @Test func aModelSpentProposingKindsIsPassedOverWhenJudging() async throws {
        let store = SuggestionStore(dataDirectory: try temporaryDirectory())
        let refusing = StandInKindProposer(modelName: "on-device") { _, _ in
            KindProposalOutcome(reading: nil, errorKind: .answer, refused: true)
        }
        let pccKinds = StandInKindProposer(modelName: "pcc") { _, _ in
            KindProposalOutcome(reading: nil, errorKind: .quotaLimitReached)
        }
        let claudeKinds = StandInKindProposer(modelName: "claude-code:claude-sonnet-5-5") { _, _ in
            KindProposalOutcome(reading: .kind(.sofa), errorKind: nil)
        }
        let pcc = Judge("pcc")
        let claude = Judge("claude-code:claude-sonnet-5-5")
        let (summary, _) = try await SuggestionIndexPassTests.run(
            Self.pass(
                store, judge: pcc, fallbacks: [claude], kindProposer: refusing, kindFallbacks: [pccKinds, claudeKinds]))
        #expect(summary.proposedByFallback == ["claude-code:claude-sonnet-5-5": 1])
        #expect(summary.limitReached == ["pcc"])
        #expect(pcc.count == 0)
        #expect(summary.judgedBy == ["claude-code:claude-sonnet-5-5": 3])
    }
}
