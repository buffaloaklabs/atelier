import AtelierCore
import AtelierDesigner
import AtelierDesignerTestSupport
import Foundation
import FoundationModels
import Synchronization
import Testing

@testable import AtelierEvals

/// The bake-off's judging pass (decision 786), against `ScriptedLanguageModel` responders, an in-memory sleep and a
/// ledger in a temporary folder.
struct BakeoffPassTests {
    /// A value behind a lock that closures and the test share.
    final class Shared<Value: Sendable>: Sendable {
        private let mutex: Mutex<Value>

        init(_ value: Value) { mutex = Mutex(value) }

        func withLock<Result: Sendable>(_ body: (inout sending Value) -> sending Result) -> Result {
            mutex.withLock(body)
        }
    }

    /// A folder holding the made-up sample, and a ledger beside it.
    struct Setup {
        var folder: BakeoffFolder
        var ledger: BudgetLedger
        let sleeps = Shared<[Duration]>([])
        let clock: Shared<Date>

        init() throws {
            folder = try BakeoffTestSupport.folder()
            ledger = BudgetLedger(url: folder.dataDirectory.appending(path: "evals/ledger.json"), cap: 1)
            clock = Shared(Date(timeIntervalSince1970: 1_796_000_000))
            try folder.write(BakeoffTestSupport.sample, to: folder.sample)
            try folder.write(Array(BakeoffTestSupport.sample.products.prefix(5).map(\.listing)), to: folder.throughput)
            try BakeoffTestSupport.drawPhotos(in: folder)
        }

        func pass(
            _ model: ScriptedLanguageModel, name: String = "run", set: BakeoffSet = .sample, concurrency: Int = 1,
            profiles: [DesignProfile] = BakeoffTestSupport.profiles, promptVersion: Int = 1,
            limit: Int? = nil, maximumDuration: Duration? = nil, advance: TimeInterval = 0
        ) -> BakeoffPass {
            BakeoffPass(
                folder: folder, name: name, arm: .photoAndText, set: set, model: model, modelName: "pcc",
                billing: .privateCloudCompute, concurrency: concurrency, profiles: profiles,
                promptVersion: promptVersion, ledger: ledger, limit: limit, maximumDuration: maximumDuration,
                sleep: { [sleeps] duration in sleeps.withLock { $0.append(duration) } },
                now: { [clock] in
                    clock.withLock {
                        $0 = $0.addingTimeInterval(advance)
                        return $0
                    }
                })
        }

        func remove() { try? FileManager.default.removeItem(at: folder.dataDirectory) }
    }

    /// A judgment of every profile, as the model would answer it.
    static let answer: String = {
        let verdicts = BakeoffTestSupport.profiles.map { #"{"profileID": "\#($0.id)", "verdict": "compatible"}"# }
        return #"{"verdicts": [\#(verdicts.joined(separator: ", "))], "kind": "sofa", "materials": ["oak"], "#
            + #""visualWeight": "light", "legs": "exposed", "ornament": "none"}"#
    }()

    static let rateLimit = LanguageModelError.rateLimited(.init(resetDate: nil, debugDescription: "slow down"))

    static func always(_ reply: @escaping @Sendable (ScriptedRequest) -> ScriptedLanguageModel.Reply)
        -> ScriptedLanguageModel
    {
        ScriptedLanguageModel { request in reply(request) }
    }

    @Test func passJudgesEveryProductOnce() async throws {
        let setup = try Setup()
        defer { setup.remove() }
        let summary = try await setup.pass(Self.always { _ in .text(Self.answer) }).run()
        #expect(summary.status == .finished)
        #expect(summary.calls == 240)
        #expect(summary.succeeded == 240)
        let log = setup.pass(Self.always { _ in .text(Self.answer) }).log
        let judgments = try log.judgments()
        #expect(Set(judgments.map(\.itemID)).count == 240)
        #expect(judgments.count == 240)
        #expect(judgments.allSatisfy { $0.photoSHA256?.count == 64 && $0.promptHash.count == 64 })
        #expect(try log.calls().count == 480)
        #expect(try log.info()?.finishedAt != nil)
        // Run again: nothing left to judge.
        let again = try await setup.pass(Self.always { _ in .text(Self.answer) }).run()
        #expect(again.calls == 0)
        #expect(again.status == .finished)
    }

    @Test func aRunRecordsItsPromptVersionAndKeepsIt() async throws {
        let setup = try Setup()
        defer { setup.remove() }
        let model = Self.always { _ in .text(Self.answer) }
        let summary = try await setup.pass(model, name: "strict", set: .labeling, promptVersion: 2, limit: 3).run()
        #expect(summary.calls == 3)
        let log = setup.pass(model, name: "strict").log
        let info = try #require(try log.info())
        #expect(info.promptVersion == 2)
        #expect(info.judgedPromptVersion == 2)
        #expect(info.promptHash == StyleJudgePrompt.hash(profiles: BakeoffTestSupport.profiles, version: 2))
        let judgments = try log.judgments()
        #expect(judgments.count == 3)
        #expect(judgments.allSatisfy { $0.promptVersion == 2 && $0.promptHash == info.promptHash })
        let instructions = try #require(model.requests.first?.instructions)
        #expect(instructions == StyleJudgePrompt.instructions(version: 2))
        // Resuming under another version is refused, and the run's own version resumes it.
        await #expect(throws: BakeoffPassError.changedPromptVersion(name: "strict", existing: 2, asked: 1)) {
            try await setup.pass(model, name: "strict", set: .labeling).run()
        }
        let resumed = try await setup.pass(model, name: "strict", set: .labeling, promptVersion: 2, limit: 2).run()
        #expect(resumed.calls == 2)
        // A version 2 run matches the playbook it was judged under.
        #expect(
            try BakeoffProfiles.differences(run: "strict", in: setup.folder, profiles: BakeoffTestSupport.profiles)
                .isEmpty)
    }

    @Test func theReportReadsTheRunsOfTheVersionAsked() async throws {
        let setup = try Setup()
        defer { setup.remove() }
        let model = Self.always { _ in .text(Self.answer) }
        _ = try await setup.pass(model, name: "first", set: .labeling, limit: 5).run()
        _ = try await setup.pass(model, name: "strict", set: .labeling, promptVersion: 2, limit: 3).run()
        let profiles = BakeoffTestSupport.profiles
        let all = try BakeoffResults.compute(folder: setup.folder, profiles: profiles)
        #expect(all.arms[1]?.run == "first")
        #expect(all.arms[1]?.promptVersion == 1)
        #expect(BakeoffReport.markdown(all).contains("(run first, prompt version 1)"))
        let strict = try BakeoffResults.compute(folder: setup.folder, profiles: profiles, promptVersion: 2)
        #expect(strict.arms[1]?.run == "strict")
        #expect(strict.arms[1]?.judged == 3)
        #expect(BakeoffReport.markdown(strict).contains("(run strict, prompt version 2)"))
        #expect(try BakeoffResults.compute(folder: setup.folder, profiles: profiles, promptVersion: 3).arms[1] == nil)
    }

    @Test func aRunWithoutAVersionReadsAsVersionOne() throws {
        let info = BakeoffRunInfo(arm: .photoAndText, model: "pcc", set: .sample, concurrency: 1, promptHash: "x")
        let data = try ContractCoding.encoder.encode(info)
        #expect(!String(decoding: data, as: UTF8.self).contains("promptVersion"))
        let read = try ContractCoding.decoder.decode(BakeoffRunInfo.self, from: data)
        #expect(read.promptVersion == nil)
        #expect(read.judgedPromptVersion == 1)
    }

    @Test func labelingSetJudgesTheLabelingPagesProducts() async throws {
        let setup = try Setup()
        defer { setup.remove() }
        let pass = setup.pass(Self.always { _ in .text(Self.answer) }, name: "labeling", set: .labeling)
        let products = try pass.products()
        let page = BakeoffTestSupport.sample.products.filter { LabelingSet.labeling.orders.contains($0.labelOrder) }
            .sorted { $0.labelOrder < $1.labelOrder }.map(\.listing.itemID)
        #expect(products.map(\.itemID) == page)
        #expect(products.count == 120)
        let summary = try await pass.run()
        #expect(summary.calls == 120)
        // Its best fits reach the style pages.
        let url = try LabelingPage.write(
            sample: BakeoffTestSupport.sample, set: .labeling, profiles: BakeoffTestSupport.profiles,
            folder: setup.folder, run: "labeling")
        let html = try String(contentsOf: url, encoding: .utf8)
        #expect(html.components(separatedBy: "class=\"suggestion\"").count - 1 == 120)
        // A run that judged nothing is refused.
        #expect(throws: LabelingPageError.runNotJudged(name: "made-up-empty")) {
            _ = try LabelingPage.write(
                sample: BakeoffTestSupport.sample, set: .labeling, profiles: BakeoffTestSupport.profiles,
                folder: setup.folder, run: "made-up-empty")
        }
    }

    @Test func resumeSkipsFinishedProducts() async throws {
        let setup = try Setup()
        defer { setup.remove() }
        let first = try await setup.pass(Self.always { _ in .text(Self.answer) }, limit: 100).run()
        #expect(first.status == .stoppedAtLimit)
        #expect(first.calls == 100)
        let model = Self.always { _ in .text(Self.answer) }
        let second = try await setup.pass(model).run()
        #expect(second.calls == 140)
        #expect(model.requests.count == 140)
        #expect(try setup.pass(model).log.judgments().count == 240)
    }

    @Test func answerFailureIsNotRetried() async throws {
        let setup = try Setup()
        defer { setup.remove() }
        let first = try await setup.pass(Self.always { _ in .text(#"{"verdicts": []}"#) }, set: .throughput).run()
        #expect(first.failed[.answer] == 5)
        #expect(first.status == .finished)
        let model = Self.always { _ in .text(Self.answer) }
        let second = try await setup.pass(model, set: .throughput).run()
        #expect(second.calls == 0)
        #expect(model.requests.isEmpty)
    }

    @Test func networkFailureIsRetriedOnResume() async throws {
        let setup = try Setup()
        defer { setup.remove() }
        let failing = Self.always { _ in
            .failure(PrivateCloudComputeLanguageModel.Error.networkFailure(.init(debugDescription: "")))
        }
        let first = try await setup.pass(failing, set: .throughput).run()
        #expect(first.failed[.network] == 5)
        #expect(first.status == .incomplete)
        #expect(first.remaining == 5)
        let second = try await setup.pass(Self.always { _ in .text(Self.answer) }, set: .throughput).run()
        #expect(second.calls == 5)
        #expect(second.status == .finished)
    }

    @Test func throttleBacksOffDoubling() async throws {
        let setup = try Setup()
        defer { setup.remove() }
        let count = Mutex(0)
        let model = Self.always { _ in
            let index = count.withLock { value in
                value += 1
                return value
            }
            return index <= 3 ? .failure(Self.rateLimit) : .text(Self.answer)
        }
        let summary = try await setup.pass(model, set: .throughput).run()
        #expect(setup.sleeps.withLock { $0 } == [.seconds(60), .seconds(120), .seconds(240)])
        #expect(summary.failed[.rateLimited] == 3)
        #expect(summary.succeeded == 5)
        #expect(summary.calls == 8)
        #expect(summary.status == .finished)
    }

    @Test func threeThrottlesAtTheCapStopThePass() async throws {
        let setup = try Setup()
        defer { setup.remove() }
        let summary = try await setup.pass(Self.always { _ in .failure(Self.rateLimit) }, set: .throughput).run()
        #expect(summary.status == .throttled)
        #expect(
            setup.sleeps.withLock { $0 }
                == [60, 120, 240, 480, 960, 960].map { Duration.seconds($0) })
        #expect(summary.calls == 7)
        // A later run with the same name resumes.
        let resumed = try await setup.pass(Self.always { _ in .text(Self.answer) }, set: .throughput).run()
        #expect(resumed.status == .finished)
        #expect(resumed.calls == 5)
    }

    @Test func aPassAddsOneLedgerSummary() async throws {
        let setup = try Setup()
        defer { setup.remove() }
        _ = try await setup.pass(Self.always { _ in .text(Self.answer) }).run()
        #expect(try await setup.ledger.privateCloudComputeCallsUsed == 240)
        #expect(try await setup.ledger.entries.count == 1)
    }

    @Test func aCrashedInvocationsCallsAreCountedOnResume() async throws {
        let setup = try Setup()
        defer { setup.remove() }
        let log = setup.pass(Self.always { _ in .text(Self.answer) }).log
        let crashed = UUID()
        let products = BakeoffTestSupport.sample.products.prefix(2)
        for product in products {
            try await log.append(
                BakeoffCall(
                    id: UUID(), invocation: crashed, phase: .started, itemID: product.listing.itemID,
                    arm: .photoAndText, model: "pcc", concurrency: 1, startedAt: Date()))
        }
        _ = try await setup.pass(Self.always { _ in .text(Self.answer) }, limit: 3).run()
        // The two crashed calls (in flight, so failed) and this invocation's three.
        #expect(try await setup.ledger.privateCloudComputeCallsUsed == 5)
        let entries = try await setup.ledger.entries
        #expect(entries.filter { $0.outcome == .failed }.map(\.calls) == [2])
        #expect(try log.info()?.summarizedInvocations.contains(crashed) == true)
        // Never again.
        _ = try await setup.pass(Self.always { _ in .text(Self.answer) }, limit: 1).run()
        #expect(try await setup.ledger.privateCloudComputeCallsUsed == 6)
    }

    @Test func missingPhotoIsSkippedWithoutACall() async throws {
        let setup = try Setup()
        defer { setup.remove() }
        let first = BakeoffTestSupport.sample.products.min { $0.labelOrder < $1.labelOrder }!.listing
        try FileManager.default.removeItem(at: setup.folder.photo(of: first))
        let model = Self.always { _ in .text(Self.answer) }
        let summary = try await setup.pass(model).run()
        #expect(summary.missingPhotos == 1)
        #expect(summary.calls == 239)
        #expect(summary.status == .incomplete)
        #expect(model.requests.allSatisfy { $0.imageCount == 1 })
        #expect(try setup.pass(model).log.calls().allSatisfy { $0.itemID != first.itemID })
    }

    @Test func aTornLastLineIsCutBeforeTheNextAppend() async throws {
        let setup = try Setup()
        defer { setup.remove() }
        let log = setup.pass(Self.always { _ in .text(Self.answer) }).log
        _ = try await setup.pass(Self.always { _ in .text(Self.answer) }, limit: 2).run()
        let handle = try FileHandle(forWritingTo: log.callsURL)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data(#"{"id": "cut sho"#.utf8))
        try handle.close()
        _ = try await setup.pass(Self.always { _ in .text(Self.answer) }, limit: 2).run()
        #expect(try log.calls().count == 8)
        #expect(try await setup.ledger.privateCloudComputeCallsUsed == 4)
        _ = try await setup.pass(Self.always { _ in .text(Self.answer) }, limit: 1).run()
        #expect(try log.calls().count == 10)
    }

    @Test func aSecondInvocationOfARunIsRefused() async throws {
        let setup = try Setup()
        defer { setup.remove() }
        let log = setup.pass(Self.always { _ in .text(Self.answer) }).log
        let held = try #require(try log.lock())
        defer { close(held) }
        await #expect(throws: BakeoffPassError.runInUse(name: "run")) {
            _ = try await setup.pass(Self.always { _ in .text(Self.answer) }).run()
        }
    }

    @Test func aChangedPromptIsRefusedOnResume() async throws {
        let setup = try Setup()
        defer { setup.remove() }
        _ = try await setup.pass(Self.always { _ in .text(Self.answer) }, limit: 1).run()
        var changed = BakeoffTestSupport.profiles
        changed[0].version += 1
        await #expect(throws: BakeoffPassError.changedPrompt(name: "run")) {
            _ = try await setup.pass(Self.always { _ in .text(Self.answer) }, profiles: changed).run()
        }
    }

    @Test func limitAndHoursStopThePass() async throws {
        let setup = try Setup()
        defer { setup.remove() }
        let limited = try await setup.pass(Self.always { _ in .text(Self.answer) }, name: "limited", limit: 7).run()
        #expect(limited.status == .stoppedAtLimit)
        #expect(limited.calls == 7)
        // Each reading of the clock moves it 10 minutes; an hour allows a few calls.
        let timed = try await setup.pass(
            Self.always { _ in .text(Self.answer) }, name: "timed", maximumDuration: .seconds(3600), advance: 600
        ).run()
        #expect(timed.status == .stoppedAtTime)
        #expect(timed.calls > 0)
        #expect(timed.calls < 10)
    }

    @Test func repeatAcceptsALabelingRunAsTheArmsSampleRun() async throws {
        let setup = try Setup()
        defer { setup.remove() }
        _ = try await setup.pass(Self.always { _ in .text(Self.answer) }, name: "labeling", set: .labeling).run()
        setup.clock.withLock { $0 = $0.addingTimeInterval(20 * 3600 + 1) }
        let again = try await setup.pass(Self.always { _ in .text(Self.answer) }, name: "again", set: .repeat).run()
        #expect(again.calls == BakeoffSet.repeatCount)
    }

    @Test func aRunJudgedUnderAnotherVocabularyIsRefused() async throws {
        let setup = try Setup()
        defer { setup.remove() }
        _ = try await setup.pass(Self.always { _ in .text(Self.answer) }, name: "labeling", set: .labeling).run()
        let sample = BakeoffTestSupport.sample
        var changed = BakeoffTestSupport.profiles
        changed.removeFirst()
        var renamed = BakeoffTestSupport.profiles[1]
        renamed.id = "made-up-new"
        changed.append(renamed)
        // The same vocabulary passes.
        #expect(
            try BakeoffProfiles.differences(run: "labeling", in: setup.folder, profiles: BakeoffTestSupport.profiles)
                .isEmpty)
        let found = try BakeoffProfiles.differences(run: "labeling", in: setup.folder, profiles: changed)
        #expect(found.contains("the playbook adds made-up-new"))
        #expect(found.contains("the playbook lacks \(BakeoffTestSupport.profiles[0].id)"))
        // The page refuses it, naming the difference, unless told to go on.
        #expect {
            _ = try LabelingPage.write(
                sample: sample, set: .labeling, profiles: changed, folder: setup.folder, run: "labeling")
        } throws: { error in
            guard case .vocabularyChanged(let change) = error as? LabelingPageError else { return false }
            return change.description.contains("made-up-new") && change.description.contains("labeling")
        }
        _ = try LabelingPage.write(
            sample: sample, set: .labeling, profiles: changed, folder: setup.folder, run: "labeling",
            allowVocabularyChange: true)
        // The report too.
        #expect(throws: BakeoffVocabularyChange.self) {
            _ = try BakeoffResults.compute(folder: setup.folder, profiles: changed)
        }
        _ = try BakeoffResults.compute(folder: setup.folder, profiles: changed, allowVocabularyChange: true)
        _ = try BakeoffResults.compute(folder: setup.folder, profiles: BakeoffTestSupport.profiles)
        // The same profiles in another order change the prompt.
        let reordered = Array(BakeoffTestSupport.profiles.reversed())
        let order = try BakeoffProfiles.differences(run: "labeling", in: setup.folder, profiles: reordered)
        #expect(order == ["the prompt differs: the profiles' order or the prompt's text changed"])
        // A changed version is named.
        var bumped = BakeoffTestSupport.profiles
        bumped[0].version += 1
        let version = try BakeoffProfiles.differences(run: "labeling", in: setup.folder, profiles: bumped)
        #expect(version.first?.hasPrefix("\(bumped[0].id) was version") == true)
    }

    @Test func repeatWaitsTwentyHours() async throws {
        let setup = try Setup()
        defer { setup.remove() }
        await #expect(throws: BakeoffPassError.noSampleRun(arm: .photoAndText)) {
            _ = try await setup.pass(Self.always { _ in .text(Self.answer) }, name: "again", set: .repeat).run()
        }
        _ = try await setup.pass(Self.always { _ in .text(Self.answer) }, name: "first").run()
        await #expect {
            _ = try await setup.pass(Self.always { _ in .text(Self.answer) }, name: "again", set: .repeat).run()
        } throws: { error in
            if case .repeatTooSoon = error as? BakeoffPassError { return true }
            return false
        }
        setup.clock.withLock { $0 = $0.addingTimeInterval(20 * 3600 + 1) }
        let again = try await setup.pass(Self.always { _ in .text(Self.answer) }, name: "again", set: .repeat).run()
        #expect(again.calls == 40)
    }

    /// Running a finished pass again, with nothing left to judge, does not start the wait over (decision 1674).
    @Test func aFinishedPassRunAgainKeepsItsDate() async throws {
        let setup = try Setup()
        defer { setup.remove() }
        let model = Self.always { _ in .text(Self.answer) }
        #expect(try await setup.pass(model, name: "first", limit: 3).run().status == .stoppedAtLimit)
        let log = setup.pass(model, name: "first").log
        #expect(try log.info()?.finishedAt == nil)
        // The invocation that finishes the run dates it.
        setup.clock.withLock { $0 = $0.addingTimeInterval(3600) }
        let ended = setup.clock.withLock { $0 }
        #expect(try await setup.pass(model, name: "first").run().status == .finished)
        #expect(try log.info()?.finishedAt == ended)

        setup.clock.withLock { $0 = $0.addingTimeInterval(21 * 3600) }
        let again = try await setup.pass(model, name: "first").run()
        #expect(again.calls == 0 && again.status == .finished)
        #expect(try log.info()?.finishedAt == ended)
        let repeated = try await setup.pass(model, name: "again", set: .repeat).run()
        #expect(repeated.calls == BakeoffSet.repeatCount)
    }

    @Test func concurrencyIsHonored() async throws {
        let setup = try Setup()
        defer { setup.remove() }
        let inFlight = Mutex(0)
        let most = Mutex(0)
        let model = ScriptedLanguageModel { _ in
            let now = inFlight.withLock { value in
                value += 1
                return value
            }
            most.withLock { $0 = max($0, now) }
            try? await Task.sleep(for: .milliseconds(5))
            inFlight.withLock { $0 -= 1 }
            return .text(Self.answer)
        }
        let summary = try await setup.pass(model, concurrency: 3, limit: 40).run()
        #expect(summary.calls == 40)
        #expect(most.withLock { $0 } <= 3)
        #expect(most.withLock { $0 } >= 2)
    }
}

/// The attribute check's page (decision 786).
struct AttributesPageTests {
    @Test func attributesPageShowsTheRunsAttributes() async throws {
        let setup = try BakeoffPassTests.Setup()
        defer { setup.remove() }
        _ = try await setup.pass(
            BakeoffPassTests.always { _ in .text(BakeoffPassTests.answer) }, name: "arm1", limit: 50
        ).run()
        let url = try LabelingPage.write(
            sample: BakeoffTestSupport.sample, set: .attributes, profiles: BakeoffTestSupport.profiles,
            folder: setup.folder, run: "arm1")
        let html = try String(contentsOf: url, encoding: .utf8)
        #expect(html.components(separatedBy: "<article class=\"product\"").count - 1 == 40)
        #expect(html.contains("Materials: oak · light visual weight · exposed legs · no ornament"))
        #expect(html.contains("Right"))
        #expect(html.contains("Wrong"))
        #expect(url.lastPathComponent == "label-attributes.html")
    }

    @Test func attributesPageWaitsForTheRun() throws {
        let folder = try BakeoffTestSupport.folder()
        defer { try? FileManager.default.removeItem(at: folder.dataDirectory) }
        #expect(throws: LabelingPageError.runNotJudged(name: "arm1")) {
            _ = try LabelingPage.write(
                sample: BakeoffTestSupport.sample, set: .attributes, profiles: BakeoffTestSupport.profiles,
                folder: folder, run: "arm1")
        }
    }
}
