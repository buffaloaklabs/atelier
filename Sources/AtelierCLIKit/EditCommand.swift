import ArgumentParser
import AtelierCore
import AtelierDesigner
import AtelierEvals
import AtelierStudio
import Foundation
import Synchronization

/// `atelier edit` (decision 1215): the designer conversation's request, read by `pcc` and then the fallback chain, and
/// resolved into proposals as the studio resolves it. Nothing is applied; `--output` writes one proposal's layout.
public struct EditCommand: AsyncParsableCommand, Sendable {
    public static let configuration = CommandConfiguration(
        commandName: "edit",
        abstract: "Read a request about a layout, such as \"swap this for something smaller\", and propose edits.",
        discussion: """
            Asks --model to read the request, then each --fallback-model in turn until one can (by default \
            claude-code:claude-sonnet-5-6; --no-fallback asks none). Each model is listed once and all are resolved \
            before any call; each call is counted in the ledger under its own model's name. Core turns the edits read \
            into proposals, computing every position and size, and prints the edits, then each proposal with its \
            operations, notes, score before and after and changed findings, or the question or refusal. A swap looks \
            through --pieces and, when there is one, the suggestion index in the data directory; an index that \
            cannot be read is left out with a warning. --output writes the layout of proposal --choose; a proposal \
            to import a product applies nothing, so none is written for it. \
            pcc runs only through the signed CLI (`just edit`).

            Exits 0 with a proposal; 1 with a question, a refusal or no proposal, or when --choose names none; 2 on a \
            usage or load error before any call; 3 when the cap is spent; and 130 when interrupted.
            """
    )

    @Argument(help: "A fixture room, such as living-rect, or a path to a room JSON file.")
    var room: String

    @Argument(help: "A layout: a variant of the fixture room, such as good, or a path to a layout JSON file.")
    var layout: String

    @Option(help: "What to change, in your own words, at most \(Conversation.maximumWords) characters.")
    var request: String

    @Option(help: "The model asked first.")
    var model: String = ModelRoles.provisional.editParser

    @Option(
        help: ArgumentHelp(
            "A model asked when the one before it cannot read the request; repeat it for a chain, asked in order. "
                + "By default \(ModelFallbacks.otherVendor).", valueName: "model"))
    var fallbackModel: [String] = []

    @Flag(help: "Ask --model alone.")
    var noFallback = false

    @Option(help: ArgumentHelp("The selected item, which \"this\" names.", valueName: "item-id"))
    var selected: String?

    @Option(help: "The pieces/ folder of a house, whose pieces a swap, an add or a restyle may use.")
    var pieces: String?

    @Option(help: "Which proposal --output writes, counted from 1.")
    var choose = 1

    @Option(help: "Write the chosen proposal's layout JSON here.")
    var output: String?

    @Option(help: "The subscription call cap; defaults to ATELIER_EVAL_CALL_CAP, else 100.")
    var cap: Int?

    public init() {}

    public func validate() throws {
        if noFallback, !fallbackModel.isEmpty {
            throw ArgumentParser.ValidationError("--fallback-model and --no-fallback contradict.")
        }
        guard choose >= 1 else { throw ArgumentParser.ValidationError("--choose counts from 1.") }
        if let refusal = Conversation.refusalBeforeCall(request) { throw ArgumentParser.ValidationError(refusal) }
    }

    public func run() async throws {
        try await Interrupt.cancelingOnSignal { try await execute(console: .standard) }
    }

    func execute(console: Console) async throws {
        let environment = CommandEnvironment.current
        let (parse, context, registry) = try load(environment, console: console)
        let names = [model] + (noFallback ? [] : ModelFallbacks.chain(after: model, named: fallbackModel))
        let parser = ChainEditParser(
            models: try names.map { try environment.descriptor($0) },
            accounting: .counted(in: try environment.ledger(cap: cap)))

        let turn = await ConversationJob.run(
            words: request, parser: parser, chosen: nil, request: parse, context: context,
            shouldStop: { Task.isCancelled })
        // The request passed `validate`, so only a canceled job asks no model.
        guard !Task.isCancelled, let outcome = parser.outcome else { throw ExitCode(130) }
        for attempt in outcome.attempts where attempt.modelName != outcome.modelName {
            console.error("\(attempt.modelName) \(attempt.outcome).")
        }
        if case .edits(let edits, _) = outcome.parsed {
            console.output("Read by \(outcome.modelName ?? "no model"):")
            for edit in edits { console.output("  \(try Self.json(edit))") }
        }
        switch turn.answer {
        case .proposals(let proposals):
            for (index, proposal) in proposals.enumerated() {
                for line in try Self.lines(proposal, number: index + 1, registry: registry) { console.output(line) }
            }
            try write(proposals, console: console)
        case .question(let question):
            console.output("Question: \(question)")
            if let refusal = outcome.refusal { console.error(refusal) }
            throw ExitCode(outcome.refusal == nil ? 1 : 3)
        case .refusal(let refusal):
            console.output("Refused: \(refusal)")
            throw ExitCode(1)
        case .failed(let failure):
            console.error(failure)
            throw ExitCode(outcome.refusal == nil ? 1 : 3)
        }
    }

    // MARK: - Reading

    /// Everything the request is read and resolved with; exit 2 when any of it does not load.
    private func load(
        _ environment: CommandEnvironment, console: Console
    ) throws -> (EditParseRequest, EditResolverContext, SourceRegistry) {
        let profiles = try SuggestionsCommand.profiles(console: console)
        let store = SuggestionsCommand.store
        let registry = SourceRegistry.loadInstalled(store: store)
        do {
            let loader = InputLoader(fixturesRoot: environment.fixturesRoot)
            let loadedRoom = try loader.room(room)
            let loadedLayout = try loader.layout(layout, roomArgument: room, room: loadedRoom)
            if let selected, loadedLayout.item(selected) == nil {
                throw LoadError(
                    "The layout has no item '\(selected)'; its items are "
                        + "\(loadedLayout.items.map(\.id).joined(separator: ", ")).")
            }
            let prepared = try PreparedRoom(loadedRoom)
            let housePieces = try housePieces()
            let profile = loadedLayout.provenance.profileID.flatMap { id in profiles.first { $0.id == id } }
            if let id = loadedLayout.provenance.profileID, profile == nil {
                console.error("The layout names profile '\(id)', which is not loaded; going on with no profile.")
            }
            let now = SuggestionsCommand.clock()
            var context = EditResolverContext(
                room: prepared, layout: loadedLayout,
                report: RuleCatalog.standard.evaluate(prepared: prepared, layout: loadedLayout, profile: profile),
                roomSlug: Self.name(of: room), variant: Self.name(of: layout), profile: profile, profiles: profiles,
                pieces: housePieces, now: now)
            do {
                context.suggestions = try suggestions(store, registry: registry, profile: profile, now: now)
            } catch {
                // As in the studio, a swap goes on with the house's pieces and says so.
                console.error("The suggestion index could not be read, so it is left out: \(error)")
                context.suggestionsUnreadable = true
            }
            let parse = EditParseRequest(
                room: prepared, layout: loadedLayout, selectedItemID: selected, profiles: profiles,
                housePieces: housePieces, turns: [], words: request)
            return (parse, context, registry)
        } catch {
            console.error("\(error)")
            throw ExitCode(2)
        }
    }

    private func housePieces() throws -> [Piece] {
        guard let pieces else { return [] }
        let url = URL(fileURLWithPath: pieces)
        // A missing folder reads as an empty catalog, which would hide a mistyped path.
        guard FileManager.default.fileExists(atPath: url.path) else { throw LoadError("No folder at \(pieces).") }
        return try PieceCatalog(url: url).pieces()
    }

    /// The index as the studio's conversation reads it, with no budget; `nil` when there is none.
    private func suggestions(
        _ store: SuggestionStore, registry: SourceRegistry, profile: DesignProfile?, now: Date
    ) throws -> SuggestionSnapshot? {
        guard store.hasIndex else { return nil }
        return SuggestionSnapshot(
            products: SuggestionSources.showable(try store.products(), registry: registry, now: now),
            judgments: try store.judgments(), pageSizes: store.pageSizesForMatching().sizes,
            dismissed: try store.dismissed(profileID: profile?.id), budget: nil)
    }

    /// A fixture's name as it is, or a file's without `.json`, `.room` and `.layout`.
    static func name(of argument: String) -> String {
        var name = URL(fileURLWithPath: argument).lastPathComponent
        for suffix in [".json", ".room", ".layout"] where name.hasSuffix(suffix) { name.removeLast(suffix.count) }
        return name
    }

    // MARK: - Writing

    static func lines(
        _ proposal: EditProposal, number: Int, registry: SourceRegistry, now: Date = SuggestionsCommand.clock()
    ) throws -> [String] {
        var lines = ["\(number). \(proposal.title)"]
        switch proposal.action {
        case .apply(let operations):
            for operation in operations { lines.append("   \(try json(operation))") }
            let delta = proposal.delta
            lines.append(
                String(format: "   Score %.2f → %.2f", delta.scoreBefore, delta.scoreAfter)
                    + (proposal.isValid ? "" : ", fails a hard rule")
                    + (ReportFormatter.ignoredSummary(proposal.report).map { " · \($0)" } ?? ""))
            for change in delta.changed {
                guard let finding = change.after ?? change.before else { continue }
                lines.append(
                    "   \(words(change.change)): \(RuleCatalog.displayName(of: finding.ruleID)): \(finding.message)")
            }
        case .importSuggestion(let productID, _):
            let product = proposal.suggestion?.product
            lines.append("   Import \(product?.name ?? productID) in the studio")
            if let product { lines.append("   \(product.pageURL)") }
            // Its sources' required credits stay beside the product, as in the studio (decision 951).
            if let product {
                lines += SuggestionAttribution.credits(
                    for: product, registry: registry, now: now, includeExpired: false
                ).map { "   \($0)" }
            }
        }
        return lines + proposal.notes.map { "   Note: \($0)" }
    }

    private static func words(_ change: ReportDelta.Change) -> String {
        switch change {
        case .newHardFailure: "New hard failure"
        case .newSoftFailure: "New"
        case .worse: "Worse"
        case .better: "Better"
        case .fixed: "Fixed"
        case .unchanged: "Unchanged"
        }
    }

    private func write(_ proposals: [EditProposal], console: Console) throws {
        guard let output else { return }
        guard choose <= proposals.count else {
            console.error("--choose \(choose) names none of the \(proposals.count) proposals; nothing was written.")
            throw ExitCode(1)
        }
        let proposal = proposals[choose - 1]
        guard case .apply = proposal.action else {
            console.error("Proposal \(choose) is an import, which changes no layout; nothing was written.")
            return
        }
        let url = URL(fileURLWithPath: output)
        do {
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try ContractCoding.encoder.encode(proposal.layout).write(to: url, options: .atomic)
        } catch {
            console.error("\(output) could not be written: \(error.localizedDescription)")
            throw ExitCode(1)
        }
        console.output("Wrote \(output)")
    }

    /// `value` as JSON on one line, keys sorted.
    static func json(_ value: some Encodable) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return String(decoding: try encoder.encode(value), as: UTF8.self)
    }
}

/// The seam `ConversationJob` reads a request through, over the command's own chain (`EditParserChain`). It keeps the
/// chain's outcome, which says more than the job's turn: the edits read, each model asked and a spent cap.
private final class ChainEditParser: EditParsing {
    private let models: [ModelDescriptor]
    private let accounting: CallAccounting
    private let last = Mutex<EditParserChain.Outcome?>(nil)

    init(models: [ModelDescriptor], accounting: CallAccounting) {
        self.models = models
        self.accounting = accounting
    }

    /// `nil` until a request has been read.
    var outcome: EditParserChain.Outcome? { last.withLock { $0 } }

    /// The command line names the chain, so there is nothing to choose.
    var choices: [String] { [] }

    func chain(chosen: String?) -> [String] { models.map(\.name) }

    func parse(_ request: EditParseRequest, chosen: String?) async -> EditParseResult {
        let followUp = request.turns.followUp
        let input = EditParserInput(
            room: request.room.room, layout: request.layout, selectedItemID: request.selectedItemID,
            profiles: request.profiles, housePieces: request.housePieces,
            turns: request.turns.map { (words: $0.words, answer: $0.summary) }, words: request.words,
            history: EditRequestHistory(
                askedWords: followUp.askedWords, lastMoveDistance: followUp.lastMoveDistance,
                lastResize: followUp.lastResize))
        let outcome = await EditParserChain.parse(input, models: models, accounting: accounting)
        last.withLock { $0 = outcome }
        return EditParseResult(
            parsed: outcome.parsed, modelName: outcome.modelName,
            attempts: outcome.attempts.map { EditParseAttempt(modelName: $0.modelName, outcome: $0.outcome) },
            failure: outcome.parsed == nil ? outcome.refusal ?? outcome.failureWords : nil)
    }
}
