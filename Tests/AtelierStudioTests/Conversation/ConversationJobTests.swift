import AtelierCore
import AtelierTestSupport
import Foundation
import Synchronization
import Testing

@testable import AtelierStudio

/// An `EditParsing` that answers what it is given and records each request; no model.
final class StandInParser: EditParsing {
    private let result: EditParseResult
    private let models: [String]
    /// Waits until its task is canceled before answering.
    private let holds: Bool
    private let asked = Mutex<[EditParseRequest]>([])

    init(result: EditParseResult, models: [String] = ["made-up-model"], holds: Bool = false) {
        self.result = result
        self.models = models
        self.holds = holds
    }

    convenience init(_ parsed: ParsedRequest, models: [String] = ["made-up-model"], holds: Bool = false) {
        self.init(
            result: EditParseResult(parsed: parsed, modelName: "made-up-model", attempts: [], failure: nil),
            models: models, holds: holds)
    }

    var requests: [EditParseRequest] { asked.withLock { $0 } }
    var choices: [String] { models }
    func chain(chosen: String?) -> [String] { models }

    func parse(_ request: EditParseRequest, chosen: String?) async -> EditParseResult {
        asked.withLock { $0.append(request) }
        if holds { try? await Task.sleep(for: .seconds(600)) }
        return result
    }

    /// One request's job over `living-rect/good`.
    func run(
        _ words: String, seed: (@Sendable (AlternativeScope) async -> UInt64)? = nil,
        shouldStop: @Sendable () -> Bool = { false }
    ) async throws -> ConversationTurn {
        let room = try PreparedRoom(fixtureCatalog.room("living-rect"))
        let layout = try fixtureCatalog.layout(room: "living-rect", variant: "good")
        return await ConversationJob.run(
            words: words, parser: self, chosen: nil,
            request: EditParseRequest(
                room: room, layout: layout, selectedItemID: "sofa-1", profiles: [], housePieces: [], turns: [],
                words: words),
            context: EditResolverContext(
                room: room, layout: layout, report: RuleCatalog.standard.evaluate(prepared: room, layout: layout),
                roomSlug: "living-rect", variant: "good", profile: nil, profiles: [], pieces: [],
                now: Date(timeIntervalSince1970: 1_800_000_000)),
            seed: seed, shouldStop: shouldStop)
    }
}

/// One request's job (decision 1212): refused before a call, parsed once, resolved into a turn. Every request here is
/// made up.
struct ConversationJobTests {
    @Test func aQuestionIsAnsweredAsAQuestion() async throws {
        let parser = StandInParser(.question("Which made-up chair?"))
        let turn = try await parser.run("  Move the\nchair ")
        #expect(turn.answer == .question("Which made-up chair?"))
        #expect(turn.words == "Move the chair")
        #expect(turn.modelName == "made-up-model")
        #expect(parser.requests.map(\.words) == ["Move the chair"])
    }

    /// The offer to choose a model reaches the turn with the answer it came with (decision 1214).
    @Test func theOfferToChooseAModelReachesTheTurn() async throws {
        for offers in [true, false] {
            let parser = StandInParser(
                result: EditParseResult(
                    parsed: .question("Which made-up chair?"), modelName: "on-device", attempts: [], failure: nil,
                    offersModelChoice: offers))
            let turn = try await parser.run("Move the chair")
            #expect(turn.answer == .question("Which made-up chair?"))
            #expect(turn.offersModelChoice == offers)
        }
    }

    @Test func editsAreResolvedIntoProposals() async throws {
        let parser = StandInParser(
            .edits(
                [.move(itemID: "coffee-table-1", direction: .left, distance: 0.1)],
                dropped: [ValidationIssue(path: "/edits/1/direction", problem: "is 'up', which is not a direction")]))
        let turn = try await parser.run("Move the table left and up")
        guard case .proposals(let proposals) = turn.answer, let proposal = proposals.first else {
            Issue.record("Expected proposals, got \(turn.answer)")
            return
        }
        #expect(proposals.count == 1)
        #expect(proposal.stepName == "Move coffee-table-1")
        #expect(proposal.notes.last == "Left out part of the request: the direction is 'up', which is not a direction.")
        #expect(turn.summary == "Proposed: \(proposal.title).")
    }

    @Test func aRefusedEditIsARefusal() async throws {
        let turn = try await StandInParser(.edits([.unlock(itemID: "made-up-9")], dropped: [])).run("Unlock it")
        guard case .refusal(let words) = turn.answer else {
            Issue.record("Expected a refusal, got \(turn.answer)")
            return
        }
        #expect(!words.isEmpty)
    }

    @Test func anEmptyChainMakesNoCall() async throws {
        let parser = StandInParser(.question("Never asked"), models: [])
        let turn = try await parser.run("Move the sofa")
        #expect(turn.answer == .failed("Choose a model for the designer in Settings to read this request."))
        #expect(turn.offersModelChoice)
        #expect(parser.requests.isEmpty)
    }

    @Test func aFailedParseIsAFailedTurn() async throws {
        let parser = StandInParser(
            result: EditParseResult(parsed: nil, modelName: nil, attempts: [], failure: "Made-up failure."))
        #expect(try await parser.run("Move the sofa").answer == .failed("Made-up failure."))
    }

    /// Canceling the task ends a call in flight; what it answers afterward is not used.
    @Test func aCanceledJobSaysOnlyThat() async throws {
        let parser = StandInParser(.edits([.lock(itemID: "sofa-1")], dropped: []), holds: true)
        let job = Task { try await parser.run("Lock the sofa") }
        try await Wait.until("the parser to be asked") { !parser.requests.isEmpty }
        job.cancel()
        let turn = try await Wait.value(of: job, "the canceled request to end")
        #expect(turn.answer == .failed(ConversationText.canceled))
        #expect(ConversationText.canceled == "Canceled.")
    }

    @Test func aStoppedJobProposesNothing() async throws {
        let parser = StandInParser(.edits([.lock(itemID: "sofa-1")], dropped: []))
        #expect(try await parser.run("Lock the sofa", shouldStop: { true }).answer == .failed("Canceled."))
        #expect(parser.requests.isEmpty)
    }

    /// The scope is known only once the request is read, so the job asks for the seed then, for the search it runs.
    @Test func theSeedIsAskedForTheScopeSearched() async throws {
        let scopes = Mutex<[AlternativeScope]>([])
        let seed: @Sendable (AlternativeScope) async -> UInt64 = { scope in
            scopes.withLock { $0.append(scope) }
            return 7
        }
        let unknown = AlternativeScope.zone(id: "made-up")
        _ = try await StandInParser(.edits([.tryAlternative(scope: unknown)], dropped: [])).run("Again", seed: seed)
        _ = try await StandInParser(.edits([.changeZoneIntent(zoneID: "made-up", purpose: .work)], dropped: []))
            .run("Work there", seed: seed)
        _ = try await StandInParser(.edits([.lock(itemID: "sofa-1")], dropped: [])).run("Lock it", seed: seed)
        // Only the first search is run (decision 1206), so a second one draws no seed.
        _ = try await StandInParser(
            .edits([.changeZoneIntent(zoneID: "made-up", purpose: .work), .tryAlternative(scope: .room)], dropped: [])
        ).run("Both", seed: seed)
        #expect(scopes.withLock { $0 } == [unknown, unknown, unknown])
    }

    /// The seed the window gives is the one the resolver searches with; with no closure the context's own is.
    @Test func theSeedReachesTheResolver() async throws {
        let room = try PreparedRoom(fixtureCatalog.room("living-rect"))
        let layout = try fixtureCatalog.layout(room: "living-rect", variant: "good")
        let seeds = Mutex<[UInt64]>([])
        let given: @Sendable (AlternativeScope) async -> UInt64 = { _ in 7 }
        for seed in [given, nil] {
            let turn = await ConversationJob.turn(
                words: "Try the room another way",
                parser: StandInParser(.edits([.tryAlternative(scope: .room)], dropped: [])), chosen: nil,
                request: EditParseRequest(
                    room: room, layout: layout, selectedItemID: nil, profiles: [], housePieces: [], turns: [],
                    words: ""),
                context: EditResolverContext(
                    room: room, layout: layout, report: RuleCatalog.standard.evaluate(prepared: room, layout: layout),
                    roomSlug: "living-rect", variant: "good", profile: nil, profiles: [], pieces: [],
                    alternativeSeed: 3, now: Date(timeIntervalSince1970: 1_800_000_000)),
                seed: seed, shouldStop: { false },
                resolve: { _, context, _ in
                    seeds.withLock { $0.append(context.alternativeSeed) }
                    return .refusal("Made-up refusal.")
                })
            #expect(turn.answer == .refusal("Made-up refusal."))
        }
        #expect(seeds.withLock { $0 } == [7, 3])
    }

    @Test func theScriptAnswersItsWordsAlone() async throws {
        let script = ConversationScript(entries: [
            .init(words: "Lock the made-up sofa", parsed: .edits([.lock(itemID: "sofa-1")], dropped: []))
        ])
        let url = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        try ContractCoding.encoder.encode(script).write(to: url)
        let parser = ScriptedEditParser(script: try ConversationScript.load(from: url))
        #expect(!parser.chain(chosen: nil).isEmpty)
        let room = try PreparedRoom(fixtureCatalog.room("living-rect"))
        var request = EditParseRequest(
            room: room, layout: try fixtureCatalog.layout(room: "living-rect", variant: "good"), selectedItemID: nil,
            profiles: [], housePieces: [], turns: [], words: " lock the MADE-UP sofa\n")
        #expect(await parser.parse(request, chosen: nil).parsed == .edits([.lock(itemID: "sofa-1")], dropped: []))
        request.words = "Something else"
        #expect(await parser.parse(request, chosen: nil).parsed == .question("(No scripted answer.)"))
    }
}
