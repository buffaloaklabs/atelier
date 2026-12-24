import AtelierCore
import Foundation
import FoundationModels

/// Asks a model for a design intent in the relation vocabulary and converts it, trusting nothing it returned (the
/// intent path). Core's solver then places the intent: `GeneratedIntent.solved(room:options:seed:)`.
public struct IntentGenerator: Sendable {
    public var modelName: String
    public var model: any LanguageModel
    public var reasoning: ContextOptions.ReasoningLevel?
    /// Whether to attach the plan image when the model can see images and `planImages` is set.
    public var attachPlanImage: Bool
    /// Draws the plan image; nil attaches none.
    public var planImages: (any PlanImageProviding)?
    /// The provider's own failure classifier, consulted before the general rules.
    public var classifyFailure: (@Sendable (any Error) -> GenerationRecord.Failure.Kind?)?
    /// The design playbook whose selection and profile go into the prompt (`PlaybookSection`); `nil` sends the prompt
    /// as it was before the playbook existed.
    public var playbook: Playbook?
    /// Whether to ask the model for window coverings (`CoveringsPromptSection`).
    public var coverings: Bool
    /// Whether to ask the model for wall and floor finishes, in `AppearancePromptSection.proposalSection` (decision
    /// 1267). The prompt then carries the room's appearance too, from `appearance` or, without it, made from the room
    /// (decision 1268).
    public var finishes: Bool
    /// By kept item ID, its piece's style in words, which the prompt lists (decision 1065); empty by default.
    public var keptPieces: [String: KeptPieceStyle] = [:]
    /// The room's appearance in words, which the prompt carries (decision 1265); `nil`, the default, adds nothing
    /// unless `finishes` is asked for.
    public var appearance: AppearanceNotes?

    public init(
        modelName: String,
        model: any LanguageModel,
        reasoning: ContextOptions.ReasoningLevel? = nil,
        attachPlanImage: Bool = true,
        planImages: (any PlanImageProviding)? = nil,
        playbook: Playbook? = nil,
        coverings askForCoverings: Bool = false,
        finishes askForFinishes: Bool = false
    ) {
        self.modelName = modelName
        self.model = model
        self.reasoning = reasoning
        self.attachPlanImage = attachPlanImage
        self.planImages = planImages
        self.playbook = playbook
        coverings = askForCoverings
        finishes = askForFinishes
    }

    /// A generator for the model `descriptor` makes, named by the descriptor. Throws what making the model throws.
    public init(
        descriptor: ModelDescriptor,
        reasoning: ContextOptions.ReasoningLevel? = nil,
        attachPlanImage: Bool = true,
        planImages: (any PlanImageProviding)? = nil,
        playbook: Playbook? = nil,
        coverings: Bool = false,
        finishes askForFinishes: Bool = false
    ) throws {
        self.init(
            modelName: descriptor.name, model: try descriptor.make(), reasoning: reasoning,
            attachPlanImage: attachPlanImage, planImages: planImages, playbook: playbook, coverings: coverings,
            finishes: askForFinishes)
        classifyFailure = descriptor.classifyFailure
    }

    /// One intent for `brief` in `room`, which must already be validated. Never throws: a call that fails, an answer
    /// that does not decode, and an intent that keeps no items of its own after conversion each yield `intent == nil`
    /// with `record.failure` set, classified exactly as `DirectLayoutGenerator.generate` classifies them
    /// (`DirectLayoutGenerator.failure(for:)`, then the descriptor's `classifyFailure`). `record.path` is `intent`,
    /// `record.rawJSON` keeps the answer's text even when it does not decode, and `record.latencySeconds` covers the
    /// model call only. The plan image is attached as on the direct path, and the playbook and profile go into the
    /// prompt as on the direct path, a `profileID` the playbook does not hold being a `setup` failure before any call;
    /// the result carries the profile, which `GeneratedIntent.solved(room:options:seed:)` solves under.
    public func generate(room: Room, brief: DesignBrief) async -> GeneratedIntent {
        let startedAt = Date()
        var record = GenerationRecord(model: modelName, path: "intent", startedAt: startedAt, latencySeconds: 0)
        let (profile, refusal) = DirectLayoutGenerator.profile(for: brief, playbook: playbook)
        if let refusal {
            record.failure = refusal
            return GeneratedIntent(intent: nil, keptItems: brief.keptItems, record: record)
        }
        let (instructions, text) = IntentPrompt.build(
            room: room, brief: brief, playbook: playbook, coverings: coverings, finishes: finishes,
            keptPieces: keptPieces, appearance: appearance)
        let image = DirectLayoutGenerator.planImage(
            room: room, brief: brief, attach: attachPlanImage, planImages: planImages,
            canSee: model.capabilities.contains(.vision))
        let prompt = Prompt {
            if let image {
                text + "\n\n" + IntentPrompt.imageNote
                Attachment(image)
            } else {
                text
            }
        }
        let session = LanguageModelSession(model: model, instructions: instructions)
        func converted<Answer: IntentAnswer>(_ type: Answer.Type) async -> GeneratedIntent? {
            guard let response = await respond(type, to: prompt, in: session, record: &record) else { return nil }
            return GeneratedIntent.converting(response.content, room: room, brief: brief, record: record)
        }
        guard
            var generated = await converted(IntentPrompt.answerType(coverings: coverings, finishes: finishes))
        else {
            return GeneratedIntent(intent: nil, keptItems: brief.keptItems, record: record, profile: profile)
        }
        generated.profile = profile
        return generated
    }

    private func respond<Answer: Generable>(
        _ type: Answer.Type, to prompt: Prompt, in session: LanguageModelSession, record: inout GenerationRecord
    ) async -> LanguageModelSession.Response<Answer>? {
        let clock = ContinuousClock()
        let start = clock.now
        let response: LanguageModelSession.Response<Answer>
        do {
            response = try await session.respond(
                to: prompt, generating: Answer.self,
                contextOptions: ContextOptions(includeSchemaInPrompt: true, reasoningLevel: reasoning))
        } catch {
            record.latencySeconds = durationSeconds(clock.now - start)
            var (failure, raw) = DirectLayoutGenerator.failure(for: error)
            if let kind = classifyFailure?(error) { failure.kind = kind }
            record.failure = failure
            record.rawJSON = raw ?? DirectLayoutGenerator.lastResponse(in: session) ?? ""
            return nil
        }
        record.latencySeconds = durationSeconds(clock.now - start)
        record.inputTokens = response.usage.input.totalTokenCount
        record.cachedInputTokens = response.usage.input.cachedTokenCount
        record.outputTokens = response.usage.output.totalTokenCount
        record.reasoningTokens = response.usage.output.reasoningTokenCount
        record.rawJSON = response.rawContent.jsonString
        return response
    }
}

extension GeneratedIntent {
    /// `proposal` converted for `brief` in `room` (validated), trusting nothing in it, with `record` the call's: an intent
    /// that keeps no items of its own, or that does not validate, is an `answer` failure. The coverings and finishes it
    /// proposes are converted beside it, for `solved(room:options:seed:)` to apply. What `IntentGenerator` does with a
    /// model's answer, and what `recorded(_:room:brief:coverings:finishes:)` does with one read back from a run.
    static func converting(
        _ proposal: some IntentAnswer, room: Room, brief: DesignBrief, record: GenerationRecord
    ) -> GeneratedIntent {
        var result = converting(
            proposal.intentProposal.converted(for: room, brief: brief), room: room, brief: brief, record: record)
        let issues: [ValidationIssue]
        (result.convertedCoverings, result.convertedFinishes, issues) = proposal.convertedProposals(for: room)
        result.record.issues += issues
        return result
    }

    private static func converting(
        _ converted: ConvertedIntent, room: Room, brief: DesignBrief, record: GenerationRecord
    ) -> GeneratedIntent {
        var record = record
        record.issues = converted.issues
        guard !converted.intent.items.isEmpty else {
            let first = converted.issues.first.map { ", the first at \($0.path): \($0.problem)" } ?? ""
            record.failure = GenerationRecord.Failure(
                kind: .answer,
                message: "The answer states no items of its own that could be used: \(converted.issues.count) "
                    + "issue\(converted.issues.count == 1 ? "" : "s")\(first).")
            return GeneratedIntent(
                intent: nil, keptItems: converted.keptItems, record: record, droppedItemIDs: converted.droppedItemIDs,
                droppedRelations: converted.droppedRelations)
        }
        do {
            // Against the kept items the solver places around: it refuses an intent naming another (decision 1317).
            _ = try converted.intent.validated(
                in: room, keptItems: ClosetItemsNote.shown(converted.keptItems, in: room).items)
        } catch {
            record.failure = GenerationRecord.Failure(
                kind: .answer, message: "The converted intent is invalid: \(error)")
            return GeneratedIntent(
                intent: nil, keptItems: converted.keptItems, record: record, droppedItemIDs: converted.droppedItemIDs,
                droppedRelations: converted.droppedRelations)
        }
        return GeneratedIntent(
            intent: converted.intent, keptItems: converted.keptItems, record: record,
            droppedItemIDs: converted.droppedItemIDs, droppedRelations: converted.droppedRelations)
    }

    /// The intent a recorded call's answer states, converted again for `brief` in `room` (validated) by this build: the
    /// model's answer (`record.rawJSON`) decoded as the type the call asked for, which `coverings` and `finishes` say
    /// (`IntentPrompt.answerType(coverings:finishes:)`), and converted as `IntentGenerator` converts a fresh one,
    /// keeping the call's model, start, latency and tokens. What the earlier conversion and solve added to the record
    /// (issues, failure, `solverSeconds`) is dropped and made again. A record whose answer does not decode (a call that
    /// failed, or an answer the model got wrong) is returned as recorded with no intent, without `solverSeconds`, so
    /// nothing is solved.
    public static func recorded(
        _ record: GenerationRecord, room: Room, brief: DesignBrief, coverings: Bool = false,
        finishes: Bool = false
    ) -> GeneratedIntent {
        var call = record
        call.issues = []
        call.failure = nil
        call.solverSeconds = nil
        guard !record.rawJSON.isEmpty, record.failure.map({ $0.kind == .answer }) ?? true else {
            var kept = record
            kept.solverSeconds = nil
            return GeneratedIntent(intent: nil, keptItems: brief.keptItems, record: kept)
        }
        func converted<Answer: IntentAnswer>(_ type: Answer.Type) -> GeneratedIntent? {
            guard let proposal = try? Answer(GeneratedContent(json: record.rawJSON)) else { return nil }
            return converting(proposal, room: room, brief: brief, record: call)
        }
        if let again = converted(IntentPrompt.answerType(coverings: coverings, finishes: finishes)) { return again }
        var kept = record
        kept.solverSeconds = nil
        return GeneratedIntent(intent: nil, keptItems: brief.keptItems, record: kept)
    }
}

/// An intent generator's result: the converted intent when the call succeeded, and the record either way.
public struct GeneratedIntent: Sendable {
    /// The intent, valid against the room and `keptItems`; nil when the call failed or nothing usable came back.
    public var intent: DesignIntent?
    /// The brief's kept items as the intent was converted with them: locked, placed by `user`, each zone resolved to
    /// one of the intent's zones or cleared. When the call itself failed, nothing was converted, and these are the
    /// brief's kept items as given.
    public var keptItems: [PlacedItem]
    public var record: GenerationRecord
    /// The IDs, as the model wrote them, of proposed items the conversion left out.
    public var droppedItemIDs: [String]
    /// The indices, in the proposal's `relations`, of the relations the conversion left out.
    public var droppedRelations: [Int]
    /// The design profile the brief named, which the solver works within and the report is evaluated under; `nil` for
    /// none.
    public var profile: DesignProfile?
    /// Validated window coverings converted from the model's answer, applied to the solver's layout.
    public var convertedCoverings: ConvertedCoverings?
    /// Wall and floor finishes converted from the model's answer, applied to the solver's layout; `nil` when the call
    /// asked for none.
    public var convertedFinishes: ConvertedFinishes?

    public init(
        intent: DesignIntent?,
        keptItems: [PlacedItem],
        record: GenerationRecord,
        droppedItemIDs: [String] = [],
        droppedRelations: [Int] = [],
        profile: DesignProfile? = nil,
        convertedCoverings: ConvertedCoverings? = nil,
        convertedFinishes: ConvertedFinishes? = nil
    ) {
        self.intent = intent
        self.keptItems = keptItems
        self.record = record
        self.droppedItemIDs = droppedItemIDs
        self.droppedRelations = droppedRelations
        self.profile = profile
        self.convertedCoverings = convertedCoverings
        self.convertedFinishes = convertedFinishes
    }
}

/// An intent placed by the solver: the layout as a generator's result, and what the solver returned.
public struct SolvedIntent: Sendable {
    /// The solver's best layout with its rule report and the call's record, or no layout with the record's failure
    /// saying why.
    public var generated: GeneratedLayout
    /// What the solver returned; nil when it did not run.
    public var output: SolverOutput?

    public init(generated: GeneratedLayout, output: SolverOutput?) {
        self.generated = generated
        self.output = output
    }
}

extension GeneratedIntent {
    /// This intent placed in `room` (validated) by `LayoutSolver.solve`, with `seed`, `options`, `createdAt` the call's
    /// start and `model` the record's model, keeping the kept items.
    ///
    /// The solver works within `profile`, and the best layout is scored with `RuleCatalog.standard` under it (with no
    /// profile, as before profiles existed); the record's `solverSeconds` is the solve's
    /// time. Whenever the solver ran, what it reported is added to the record's issues: each unplaced item's reason at
    /// `/items/<item ID>` and each note at `/solver`, so a layout that left optional items out says why. A solve the
    /// task's cancellation stopped is a `transport` failure with no layout, like any call a canceled run stopped. When
    /// the call failed, the record is kept as it is and no solver runs. When the solver returns no layout, the result
    /// has no layout and its failure is `answer`, with a message giving the solver's reasons (the room's problem, the
    /// intent's problems, what was unplaced and which relations failed); `solverSeconds` is set whenever the solver
    /// ran. Coverings or finishes that would make the best layout invalid are left out, with an issue at `/coverings` or
    /// `/finishes`.
    public func solved(room: Room, options: SolverOptions = SolverOptions(), seed: UInt64 = 1) async -> SolvedIntent {
        var record = self.record
        func result(_ layout: Layout?, _ report: RuleReport?, dropped: [String]?) -> GeneratedLayout {
            GeneratedLayout(
                layout: layout, report: report, record: record, droppedItemIDs: droppedItemIDs,
                droppedRelations: droppedRelations, solverDroppedItemIDs: dropped)
        }
        guard let intent, record.failure == nil else {
            return SolvedIntent(generated: result(nil, nil, dropped: nil), output: nil)
        }
        let prepared: PreparedRoom
        do {
            prepared = try PreparedRoom(room)
        } catch {
            record.failure = GenerationRecord.Failure(kind: .setup, message: "The room cannot be prepared: \(error)")
            return SolvedIntent(generated: result(nil, nil, dropped: nil), output: nil)
        }
        let input = SolverInput(
            room: prepared, intent: intent, keptItems: keptItems, seed: seed, createdAt: record.startedAt,
            model: record.model, options: options, profile: profile)
        let clock = ContinuousClock()
        let start = clock.now
        let output = await LayoutSolver.solve(input)
        record.solverSeconds = durationSeconds(clock.now - start)
        if Task.isCancelled {
            record.failure = GenerationRecord.Failure(kind: .transport, message: LayoutSolver.canceledNote)
            return SolvedIntent(generated: result(nil, nil, dropped: nil), output: output)
        }
        record.issues += output.unplaced.map { ValidationIssue(path: "/items/\($0.itemID)", problem: $0.reason) }
        record.issues += output.notes.map { ValidationIssue(path: "/solver", problem: $0) }
        guard let best = output.layouts.first else {
            record.failure = GenerationRecord.Failure(
                kind: .answer, message: "The solver placed no layout: \(Self.reasons(output, intent: intent))")
            return SolvedIntent(generated: result(nil, nil, dropped: nil), output: output)
        }
        var finalLayout = best.layout
        // The proposals join a layout the solver has judged, so each is validated with it, as the direct path validates
        // its whole answer. One that does not hold is left out, and the furniture kept (decision 1503).
        func add(_ proposed: Layout?, at path: String) {
            guard let proposed, proposed != finalLayout else { return }
            do {
                finalLayout = try proposed.validated(in: room)
            } catch {
                record.issues.append(
                    ValidationIssue(path: path, problem: "The proposal was left out, since it is invalid: \(error)"))
            }
        }
        add(convertedCoverings?.applying(to: finalLayout), at: "/coverings")
        add(convertedFinishes?.applying(to: finalLayout), at: "/finishes")
        let report = RuleCatalog.standard.evaluate(room: room, layout: finalLayout, profile: profile)
        return SolvedIntent(generated: result(finalLayout, report, dropped: best.droppedItemIDs), output: output)
    }

    /// Why the solver returned no layout, in one line. A failed relation is named by its kind and items, since its
    /// index counts the converted intent's relations, not the proposal's.
    public static func reasons(_ output: SolverOutput, intent: DesignIntent) -> String {
        var parts: [String] = []
        if let problem = output.roomProblem { parts.append(problem) }
        parts += output.intentProblems.map { "intent: \($0)" }
        parts += output.unplaced.map { "unplaced \($0.itemID): \($0.reason)" }
        parts += output.failedRelationships.map { failed in
            let relation =
                intent.relationships.indices.contains(failed.index) ? intent.relationships[failed.index] : nil
            let name = relation.map { "\($0.tag.rawValue) on \($0.subjects.joined(separator: ", "))" } ?? "a relation"
            return "\(name): \(failed.reason)"
        }
        parts += output.notes
        return parts.isEmpty ? "no reason was given" : parts.joined(separator: "; ")
    }
}
