import AtelierCore
import CoreGraphics
import Foundation
import FoundationModels
import ImageIO

/// One candidate layout the critique loop reviews: its ID, the layout, validated in the room, the design profile it
/// was made under, and the room's appearance as it would have it.
public struct CritiqueCandidate: Sendable {
    public var id: String
    public var layout: Layout
    public var profile: DesignProfile?
    /// The room's appearance in words with this candidate's proposals, which its own reviews carry and nothing else
    /// does (decision 1265); `nil` adds nothing. No revision changes a finish, a covering or a locked item, so the
    /// notes hold for every round.
    public var appearance: AppearanceNotes?

    public init(id: String, layout: Layout, profile: DesignProfile?, appearance: AppearanceNotes? = nil) {
        self.id = id
        self.layout = layout
        self.profile = profile
        self.appearance = appearance
    }
}

/// What one review of one candidate proposed, and what became of it.
public struct CandidateReviewRecord: Codable, Sendable, Equatable {
    public var candidateID: String
    public var keep: Bool
    public var rationale: String
    /// How many revisions the review proposed, whatever became of them; 0 when it answered `keep` true.
    public var proposed: Int
    /// The indices, among the proposed revisions, of those `EditApplier` applied.
    public var applied: [Int]
    /// The revisions `EditApplier` refused, each indexed among the proposed revisions, with its reason.
    public var refused: [RefusedEdit]
    /// What did not convert (a path into the review's `revisions`), and why the edited layout does not validate.
    public var issues: [ValidationIssue]
    /// Why repair rejected the edited layout; `nil` when it repaired it, or when nothing was applied.
    public var repairRejection: String?
    /// The ignored finding the revised layout makes worse than it was, which stops it from replacing the candidate, with
    /// how in `reason`, for a person; `nil` when none is.
    public var worsenedIgnore: RuleIgnore?
    /// The candidate's soft score without deferrals before the review: the plain score, which is the soft score with
    /// no profile, and the score the floor is judged on.
    public var softScoreBefore: Double
    /// The revised layout's plain score after repair and the full evaluation; `nil` when no revised layout was judged.
    public var softScoreAfter: Double?
    /// The candidate's plain score before its first review, which the floor is measured from in every round (decision
    /// 236); `nil` in a record written before the floor was measured from the start.
    public var softScoreAtStart: Double?
    /// Whether the revised layout replaced the candidate.
    public var revisionKept: Bool
    /// The layout the revisions and repair made, which the full evaluation judged, kept or not; `nil` when none was
    /// judged.
    public var revisedLayout: Layout?
    /// How many revisions a review that answered `keep` true gave, which the loop ignored; 0 otherwise.
    public var ignoredRevisions: Int
    /// Why the call produced no review; `nil` when it did. A failed review ends that candidate's reviews.
    public var failure: GenerationRecord.Failure?

    public init(
        candidateID: String, keep: Bool, rationale: String, proposed: Int, applied: [Int], refused: [RefusedEdit],
        issues: [ValidationIssue], repairRejection: String? = nil, softScoreBefore: Double, softScoreAfter: Double?,
        revisionKept: Bool, failure: GenerationRecord.Failure? = nil, revisedLayout: Layout? = nil,
        ignoredRevisions: Int = 0, softScoreAtStart: Double? = nil
    ) {
        self.softScoreAtStart = softScoreAtStart
        self.candidateID = candidateID
        self.keep = keep
        self.rationale = rationale
        self.proposed = proposed
        self.applied = applied
        self.refused = refused
        self.issues = issues
        self.repairRejection = repairRejection
        self.softScoreBefore = softScoreBefore
        self.softScoreAfter = softScoreAfter
        self.revisionKept = revisionKept
        self.failure = failure
        self.revisedLayout = revisedLayout
        self.ignoredRevisions = ignoredRevisions
    }
}

extension CandidateReviewRecord {
    /// Why an ignored finding kept the revised layout from replacing the candidate, for a person: "it makes the ignored
    /// coffeeTableGap (coffee-table-1, sofa-1) worse: it was 2′ 0″ and is now 2′ 4″"; `nil` when none did.
    public var worsenedIgnoreSentence: String? {
        worsenedIgnore.map { worse in
            let subject = worse.identity.subjectText.map { " (\($0))" } ?? ""
            return "it makes the ignored \(worse.identity.ruleID.rawValue)\(subject) worse"
                + (worse.reason.map { ": \($0)" } ?? "")
        }
    }
}

/// One round of reviews, in candidate order.
public struct CritiqueRound: Codable, Sendable, Equatable {
    /// 1 for the first round.
    public var number: Int
    public var reviews: [CandidateReviewRecord]

    public init(number: Int, reviews: [CandidateReviewRecord]) {
        self.number = number
        self.reviews = reviews
    }
}

/// What the critique loop made of its candidates.
public struct CritiqueOutcome: Sendable {
    /// The chosen candidate's ID; `nil` when the choice failed, named no candidate, or was never asked.
    public var chosenID: String?
    /// The chosen candidate as the loop left it, its provenance carrying the `CritiqueNote`.
    public var chosen: Layout?
    /// The critic's reason for its choice.
    public var rationale: String?
    public var rounds: [CritiqueRound]
    /// One per call made, reviews then the choice, in order, failed calls included.
    public var records: [GenerationRecord]
    /// How many calls reached the model, or may have: every call except one refused before it was made.
    public var calls: Int
    /// Every candidate as the loop left it, in the order given: revised where a revision was kept.
    public var candidates: [CritiqueCandidate]
    /// The comparison table of the candidates as the loop left them, the one the choice saw.
    public var comparison: String
    /// Why the loop stopped before the choice, in words; `nil` when it ran to the choice.
    public var stopped: String?
    /// What stopped the loop before the choice; `nil` when it ran to the choice.
    public var stopReason: CritiqueStopReason?

    public init(
        chosenID: String?, chosen: Layout?, rationale: String?, rounds: [CritiqueRound], records: [GenerationRecord],
        calls: Int, candidates: [CritiqueCandidate] = [], comparison: String = "", stopped: String? = nil,
        stopReason: CritiqueStopReason? = nil
    ) {
        self.chosenID = chosenID
        self.chosen = chosen
        self.rationale = rationale
        self.rounds = rounds
        self.records = records
        self.calls = calls
        self.candidates = candidates
        self.comparison = comparison
        self.stopped = stopped
        self.stopReason = stopReason
    }
}

/// What stopped the critique loop before its choice.
public enum CritiqueStopReason: String, Sendable, Equatable {
    /// `CallAccounting.begin` refused a call, as the ledger does when the budget is spent.
    case accountingRefused
    /// The task was canceled.
    case interrupted
    /// The model's vendor reported its usage limit, so no further call to it can do any work (decisions-log entry 72).
    case usageLimit
    /// The candidates cannot be reviewed: there are none, or two share an ID.
    case invalidCandidates
}

/// A critic reviews candidate layouts, revises them through the validator, and chooses one (spec section 8; Record
/// of decisions, point 7).
///
/// Round 1 reviews every candidate, one call each. A review's revisions go through `EditApplier` under the
/// candidate's profile, then `LayoutRepairer` (rugs not snapped under a profile that allows them off the room's
/// directions, furniture snapped to the profile's yaws under one that allows angled furniture), then the full
/// evaluation under the profile; the revised layout replaces the candidate only when it is valid and its soft score
/// without deferrals is at least `RepairOptions.standard.softScoreFloor` times the candidate's before its first review,
/// so the revisions of every round together cost at most that share (decision 236). Rounds 2 to
/// `maximumRounds` review only the candidates whose review in the round before proposed revisions, kept or refused,
/// each told what became of every revision. The loop stops after `maximumRounds` or after a round in which no review
/// proposed a revision. Then one choice call sees the comparison table, recomputed, and each candidate's last rationale,
/// and names one; an ID it does not know is an `answer` failure, and nothing is chosen. A failed review ends that
/// candidate's reviews, not the loop. At most `candidates.count × maximumRounds + 1` calls.
///
/// Each round's comparison table is computed once, before its first review, so every review in a round sees the same
/// table, and a revision kept in the round shows in the next round's table and in the choice's. A review that answers
/// `keep` true has its revisions ignored, counted in `CandidateReviewRecord.ignoredRevisions`, and is not reviewed
/// again.
///
/// With an `addPlacer`, a review may also add an item by its kind and zone (`CandidateReviewWithAdds`); the item is
/// placed in the layout the revisions before it left, and kept or not with them under the same rule (decision 1217).
///
/// The critic is shown each candidate as `ClosetItemsNote.shown` leaves it (decision 1317): its placement, its rule
/// report, measured on the items shown, and the table's item count. A revision naming an item the note names is refused
/// as `unknownItem`. Revisions apply to the full layout, and the table's scores, the floor and validity are the full
/// layout's, so every such item stays in every result.
///
/// Before each call the loop checks for cancellation and asks `accounting` to count the call; when the task is
/// canceled, or `accounting` refuses, it makes no further call and chooses nothing (`CritiqueOutcome.stopped` and
/// `stopReason`). A call is settled as `EvalRunner` settles one: released (`nil`) when it failed before reaching the
/// model or met the vendor's usage limit; failed (`false`) on a `transport` or `timeout` failure; succeeded otherwise,
/// an `answer` failure included, since the model did its work (decisions-log entries 69, 70, 72 and 153). A usage
/// limit also ends the loop, with no further review and no choice.
public struct CritiqueLoop: Sendable {
    /// The most rounds of reviews the loop runs.
    public static let roundLimit = 3

    public var modelName: String
    public var model: any LanguageModel
    public var billing: Billing
    public var reasoning: ContextOptions.ReasoningLevel?
    /// Whether a review attaches the candidate's plan when the model can see images and `planImages` is set.
    public var attachPlanImages: Bool
    public var planImages: (any PlanImageProviding)?
    /// The provider's own failure classifier, consulted before the general rules.
    public var classifyFailure: (@Sendable (any Error) -> GenerationRecord.Failure.Kind?)?
    /// How many rounds of reviews, from 1 to `roundLimit`.
    public var maximumRounds: Int
    public var accounting: CallAccounting
    /// By kept item ID, its piece's style in words, which every review and the choice list (decision 1065).
    public var keptPieces: [String: KeptPieceStyle] = [:]
    /// The room's own appearance in words, with no candidate's proposals, which the choice carries; each review carries
    /// its candidate's instead (`CritiqueCandidate.appearance`; decision 1265). `nil`, the default, adds nothing.
    public var appearance: AppearanceNotes?
    /// Places an item the critic adds (decision 1217). `nil`, the default, is a critic that may not add, and then every
    /// prompt and schema is byte for byte what it was before a critic could.
    public var addPlacer: (any CriticAddPlacing)?

    public init(
        modelName: String,
        model: any LanguageModel,
        billing: Billing,
        reasoning: ContextOptions.ReasoningLevel? = nil,
        attachPlanImages: Bool = true,
        planImages: (any PlanImageProviding)? = nil,
        classifyFailure: (@Sendable (any Error) -> GenerationRecord.Failure.Kind?)? = nil,
        maximumRounds: Int = CritiqueLoop.roundLimit,
        accounting: CallAccounting = .uncounted
    ) {
        self.modelName = modelName
        self.model = model
        self.billing = billing
        self.reasoning = reasoning
        self.attachPlanImages = attachPlanImages
        self.planImages = planImages
        self.classifyFailure = classifyFailure
        self.maximumRounds = min(max(maximumRounds, 1), Self.roundLimit)
        self.accounting = accounting
    }

    /// A loop for the model `descriptor` makes, named, billed and classified by the descriptor. Throws what making the
    /// model throws.
    public init(
        descriptor: ModelDescriptor,
        reasoning: ContextOptions.ReasoningLevel? = nil,
        attachPlanImages: Bool = true,
        planImages: (any PlanImageProviding)? = nil,
        maximumRounds: Int = CritiqueLoop.roundLimit,
        accounting: CallAccounting = .uncounted
    ) throws {
        self.init(
            modelName: descriptor.name, model: try descriptor.make(), billing: descriptor.billing,
            reasoning: reasoning, attachPlanImages: attachPlanImages, planImages: planImages,
            classifyFailure: descriptor.classifyFailure, maximumRounds: maximumRounds, accounting: accounting)
    }

    /// Reviews, revises and chooses among `candidates`, whose IDs must differ, in `room`, for `brief`, with the
    /// playbook's selection for the brief's room type and each candidate's profile in its review. Never throws: a
    /// failed call is recorded and the loop goes on as above.
    public func run(
        room: PreparedRoom, brief: DesignBrief, candidates: [CritiqueCandidate], playbook: Playbook?
    ) async -> CritiqueOutcome {
        var state = State(room: room, candidates: candidates)
        guard Set(candidates.map(\.id)).count == candidates.count else {
            return state.outcome(
                stopped: CritiqueHalt(
                    .invalidCandidates, "Two candidates share an ID; every candidate needs its own."))
        }
        guard !candidates.isEmpty else {
            return state.outcome(stopped: CritiqueHalt(.invalidCandidates, "There is no candidate to review."))
        }

        let unshown = Set(
            candidates.flatMap { ClosetItemsNote.shown($0.layout, in: room.room).closetItems.map(\.id) })
        let keptPieces = keptPieces.filter { !unshown.contains($0.key) }
        var active = candidates.map(\.id)
        var feedback: [String: [String]] = [:]
        for number in 1...maximumRounds where !active.isEmpty {
            let comparison = state.table()
            var reviews: [CandidateReviewRecord] = []
            var next: [String] = []
            for id in active {
                if let stop = state.stopReason() {
                    state.rounds.append(CritiqueRound(number: number, reviews: reviews))
                    return state.outcome(stopped: stop)
                }
                guard let index = state.index(of: id) else { continue }
                let candidate = state.candidates[index]
                let prompt = CritiquePrompt.review(
                    room: room.room, brief: brief,
                    candidate: CritiquePrompt.Candidate(
                        id: id, layout: candidate.layout, report: state.shownReport(index),
                        feedback: feedback[id] ?? []),
                    comparison: comparison,
                    selection: Self.selection(brief: brief, profile: candidate.profile, playbook: playbook),
                    keptPieces: keptPieces, allowAdds: addPlacer != nil, appearance: candidate.appearance)
                let image = planImage(room: room.room, layout: candidate.layout)
                guard let answer = await review(prompt: prompt, image: image, state: &state) else {
                    if let stop = state.halt {
                        state.rounds.append(CritiqueRound(number: number, reviews: reviews))
                        return state.outcome(stopped: stop)
                    }
                    reviews.append(
                        CandidateReviewRecord(
                            candidateID: id, keep: false, rationale: "", proposed: 0, applied: [], refused: [],
                            issues: [], softScoreBefore: state.plainScore(index), softScoreAfter: nil,
                            revisionKept: false, failure: state.records.last?.failure))
                    continue
                }
                let (record, rejection) = state.revise(index, with: answer)
                reviews.append(record)
                state.rationales[id] = answer.rationale
                if record.proposed > 0 {
                    next.append(id)
                    feedback[id] = Self.feedback(
                        on: record, rejection: rejection, report: state.reports[index], revisions: answer.revisions,
                        room: room.room)
                }
            }
            state.rounds.append(CritiqueRound(number: number, reviews: reviews))
            active = next
        }

        if let stop = state.stopReason() { return state.outcome(stopped: stop) }
        let comparison = state.table()
        let rationales = state.candidates.map { (id: $0.id, rationale: state.rationales[$0.id] ?? "") }
        let prompt = CritiquePrompt.choice(
            room: room.room, brief: brief, comparison: comparison, rationales: rationales,
            selection: Self.selection(brief: brief, profile: nil, playbook: playbook), keptPieces: keptPieces,
            allowAdds: addPlacer != nil, appearance: appearance)
        let ids = state.candidates.map(\.id)
        guard
            let choice = await call(
                CandidateChoice.self, prompt: prompt, image: nil, imageNote: "", path: "critique-choice",
                state: &state,
                validate: { choice in
                    ids.contains(choice.candidateID)
                        ? nil
                        : "The choice names '\(choice.candidateID)', which is not one of the candidates "
                            + "(\(ids.joined(separator: ", ")))."
                })
        else { return state.outcome(stopped: state.halt) }
        guard let index = state.index(of: choice.candidateID) else { return state.outcome(stopped: nil) }
        var chosen = state.candidates[index].layout
        chosen.provenance.critique = CritiqueNote(
            model: modelName, rounds: state.rounds.count, rationale: choice.rationale,
            revised: state.revised.contains(choice.candidateID))
        var outcome = state.outcome(stopped: nil)
        outcome.chosenID = choice.candidateID
        outcome.chosen = chosen
        outcome.rationale = choice.rationale
        return outcome
    }

    /// Whether a revised layout's plain score `after` keeps the floor: at least `RepairOptions.standard.softScoreFloor`
    /// times the candidate's plain score before its first review, `start`, so the revisions of every round together cost
    /// at most that share (decision 236).
    static func keepsFloor(_ after: Double, start: Double) -> Bool {
        after >= RepairOptions.standard.softScoreFloor * start - 1e-12
    }

    /// The playbook's part for `brief`'s room type under `profile`: from `playbook` when there is one; with none, the
    /// profile alone; `nil` when there is neither.
    static func selection(brief: DesignBrief, profile: DesignProfile?, playbook: Playbook?) -> PlaybookSelection? {
        guard let playbook else {
            return profile.map {
                PlaybookSelection(entries: [], profile: $0, personal: nil, estimatedTokens: 0, trimmed: 0)
            }
        }
        return PlaybookSelection.select(
            from: playbook, roomType: brief.roomType, profile: profile,
            render: { PromptSection.render(PlaybookSection.sections($0, constants: .standard, catalog: .standard)) })
    }

    /// What became of a review's revisions, one line each, for the candidate's next review. `rejection` is repair's
    /// rejection in words a critic may read (`rejectionText`), which can differ from the record's, written for a person.
    static func feedback(
        on record: CandidateReviewRecord, rejection: String?, report: RuleReport, revisions: [ReviewRevision],
        room: Room
    ) -> [String] {
        var lines: [String] = []
        for (index, revision) in revisions.enumerated() {
            let name = "Revision \(index) (\(revision.name))"
            if record.applied.contains(index) {
                lines.append("\(name) was applied.")
            } else if let refused = record.refused.first(where: { $0.index == index }) {
                lines.append("\(name) was refused (\(refused.reason.rawValue)): \(refused.message)")
            } else if let issue = record.issues.first(where: { $0.path.hasPrefix("/revisions/\(index)/") }) {
                let verdict = revision.isAdd ? "not applied" : "not understood"
                lines.append("\(name) was \(verdict): \(issue.path) \(issue.problem).")
            }
        }
        let plain = String(format: "%.2f", record.softScoreBefore)
        let edited = record.issues.filter { !$0.path.hasPrefix("/revisions/") }
        if !edited.isEmpty {
            lines.append(
                "The edited layout is invalid, so the candidate stays as it was: "
                    + edited.map(\.description).joined(separator: "; "))
        } else if let rejection {
            // A reason about items the critic is not shown is left out; the record's own words tell which it is.
            let about = record.repairRejection ?? rejection
            let reason = ClosetItemsNote.namesCloset(about, in: room) ? "." : ": \(rejection)"
            lines.append("Repair could not make the edited layout valid, so the candidate stays as it was" + reason)
        } else if let worse = record.worsenedIgnore?.identity {
            // The rule and items alone, without how it got worse (decision 1410); neither for items not shown.
            let items = worse.subjectIDs.joined(separator: ", ")
            let name = ", \(worse.ruleID.rawValue)\(items.isEmpty ? "" : " for \(items)")"
            lines.append(
                "The revised layout was not kept: it makes a finding the owner accepted worse"
                    + "\(ClosetItemsNote.isShown(worse) ? name : ""), so the candidate stays as it was.")
        } else if let after = record.softScoreAfter {
            let new = String(format: "%.2f", after)
            if record.revisionKept {
                let soft = String(format: "%.2f", report.softScore)
                // A failure left is one of the items the critic is not shown (decision 1502).
                let passes = report.isValid ? "it passes" : "the items shown pass"
                lines.append(
                    "The revised layout was kept: \(passes) every hard rule, its plain score went from \(plain) to "
                        + "\(new), and its soft score is now \(soft). The table above shows it as revised.")
            } else {
                let floor = String(format: "%.0f%%", RepairOptions.standard.softScoreFloor * 100)
                let start = String(format: "%.2f", record.softScoreAtStart ?? record.softScoreBefore)
                lines.append(
                    "The revised layout was not kept: its plain score of \(new) is under \(floor) of the candidate's "
                        + "plain score before its first review, \(start), so the candidate stays as it was.")
            }
        } else if record.applied.isEmpty {
            lines.append("No revision applied, so the candidate stays as it was.")
        }
        return lines
    }

    /// Repair's `rejection` of an edited `layout`, for the critic: its message; but when the layout holds ignored
    /// findings, a clause made of its reason, rule and items alone. The message may then say what an ignored finding
    /// was when the owner ignored it, and a model is told what the owner accepted by name alone (decision 1410).
    static func rejectionText(_ rejection: RepairResult.Rejection, of layout: Layout) -> String {
        guard layout.ignoredFindings != nil else { return rejection.message }
        let items = rejection.itemIDs.joined(separator: ", ")
        let rule = rejection.ruleID?.rawValue
        let why =
            switch rejection.reason {
            case .doorlessRoom: "the room has no door or passage"
            case .lockedItem:
                "\(items.isEmpty ? "the item in the way" : items) \(rejection.itemIDs.count > 1 ? "are" : "is") locked, "
                    + "and repair never moves a locked item"
            case .noMoveWithinLimit: "no move within repair's reach clears it without breaking another hard rule"
            case .softScoreFloor: "repairing it would lower the soft score too far"
            case .zeroedSoftFinding:
                "the nearest move that clears it takes a soft finding to 0 or makes a finding the owner accepted worse"
            case .passesExhausted: "it still fails after every move repair may make"
            case .evaluationBudget: "repair ran out of evaluations"
            }
        guard let rule else { return "\(why)." }
        // A locked item is named by the reason; the failure may be about others.
        let subject = items.isEmpty || rejection.reason == .lockedItem ? "" : " for \(items)"
        return "\(rule) fails\(subject), and \(why)."
    }

    /// One review call: a `CandidateReview`, or a `CandidateReviewWithAdds` with an `addPlacer`; `nil` when `call`
    /// gives no answer.
    private func review(
        prompt: (instructions: String, prompt: String), image: CGImage?, state: inout State
    ) async -> Review? {
        guard let addPlacer else {
            return await call(
                CandidateReview.self, prompt: prompt, image: image, imageNote: CritiquePrompt.imageNote,
                path: "critique-review", state: &state
            ).map { Review(keep: $0.keep, rationale: $0.rationale, revisions: $0.revisions.map(ReviewRevision.edit)) }
        }
        return await call(
            CandidateReviewWithAdds.self, prompt: prompt, image: image, imageNote: CritiquePrompt.imageNote,
            path: "critique-review", state: &state
        ).map {
            Review(
                keep: $0.keep, rationale: $0.rationale,
                revisions: $0.revisions.map { .editOrAdd($0, placer: addPlacer) })
        }
    }

    /// One call: counted, timed and recorded in `state`; the decoded answer, or `nil` when the call failed, the
    /// answer did not decode, `validate` refused it (an `answer` failure), or the accounting refused the call
    /// (`state.halt` set). A usage limit also sets `state.halt`.
    private func call<Answer: Generable & Sendable>(
        _ type: Answer.Type, prompt: (instructions: String, prompt: String), image: CGImage?, imageNote: String,
        path: String, state: inout State, validate: ((Answer) -> String?)? = nil
    ) async -> Answer? {
        let call = await accounting.call(
            Answer.self, modelName: modelName, model: model, billing: billing, reasoning: reasoning,
            classifyFailure: classifyFailure, path: path, instructions: prompt.instructions,
            text: image == nil ? prompt.prompt : prompt.prompt + "\n\n" + imageNote, images: image.map { [$0] } ?? [],
            validate: validate)
        if let refusal = call.refusal {
            state.halt = CritiqueHalt(.accountingRefused, refusal)
            return nil
        }
        if call.counted { state.calls += 1 }
        if call.hitUsageLimit, let failure = call.record.failure {
            state.halt = CritiqueHalt(
                .usageLimit, "The model's usage limit is reached, so no further call was made: \(failure.message)")
        }
        state.records.append(call.record)
        return call.answer
    }

    /// The plan of `layout`, when `attachPlanImages` is true, `planImages` is set and the model can see.
    private func planImage(room: Room, layout: Layout) -> CGImage? {
        guard attachPlanImages, let planImages, model.capabilities.contains(.vision),
            let data = planImages.png(room: room, layout: layout),
            let source = CGImageSourceCreateWithData(data as CFData, nil)
        else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }
}

/// A critic's review, read from whichever wire type the call asked for.
private struct Review {
    var keep: Bool
    var rationale: String
    var revisions: [ReviewRevision]
}

/// One revision of a review: one of a critic that may not add, or one of a critic that may, with what places its adds.
enum ReviewRevision {
    case edit(ProposedEdit)
    case editOrAdd(ProposedEditWithAdds, placer: any CriticAddPlacing)

    var isAdd: Bool {
        if case .editOrAdd(let revision, _) = self { return revision.operation == "add" }
        return false
    }

    /// The item a move, turn or removal names; `nil` for an add, which names none.
    var itemID: String? {
        switch self {
        case .edit(let revision): revision.itemID
        case .editOrAdd(let revision, _): isAdd ? nil : revision.itemID
        }
    }

    /// The revision in the critic's own words, for its next review: "move sofa-1", "add floorLamp to reading".
    var name: String {
        switch self {
        case .edit(let revision): "\(revision.operation) \(revision.itemID)"
        case .editOrAdd(let revision, _) where isAdd:
            "add \(revision.kind ?? "") to \(revision.zoneID ?? "")"
        case .editOrAdd(let revision, _): "\(revision.operation) \(revision.itemID ?? "")"
        }
    }

    /// The operation this revision states, or why it states none; only an add reads `layout`, the candidate as the
    /// revisions before it left it.
    func converted(
        in room: PreparedRoom, layout: Layout, profile: DesignProfile?
    ) -> (EditOperation?, ValidationIssue?) {
        switch self {
        case .edit(let revision): revision.converted()
        case .editOrAdd(let revision, let placer):
            revision.converted(placer: placer, layout: layout, room: room, profile: profile)
        }
    }
}

/// The loop's working state: every candidate as it stands, its report and fit, and what has happened so far.
private struct State {
    let room: PreparedRoom
    var candidates: [CritiqueCandidate]
    var reports: [RuleReport]
    var fits: [ProfileFit]
    /// Each candidate's plain score before its first review, which the floor is measured from in every round.
    let startingScores: [Double]
    var rounds: [CritiqueRound] = []
    var records: [GenerationRecord] = []
    var calls = 0
    var rationales: [String: String] = [:]
    /// The candidates a kept revision changed.
    var revised: Set<String> = []
    /// What stopped the loop, once something has: the accounting refused a call, or the model met its usage limit.
    var halt: CritiqueHalt?

    init(room: PreparedRoom, candidates: [CritiqueCandidate]) {
        self.room = room
        self.candidates = candidates
        reports = candidates.map {
            RuleCatalog.standard.evaluate(prepared: room, layout: $0.layout, mode: .full, profile: $0.profile)
        }
        fits = candidates.map { ProfileFit.measure($0.layout, in: room, profile: $0.profile) }
        startingScores = reports.map { $0.softScoreWithoutDeferrals ?? $0.softScore }
    }

    func index(of id: String) -> Int? {
        candidates.firstIndex { $0.id == id }
    }

    /// The candidate's plain score: its soft score without deferrals, which is its soft score with no profile.
    func plainScore(_ index: Int) -> Double {
        reports[index].softScoreWithoutDeferrals ?? reports[index].softScore
    }

    /// The report a review of the candidate carries: on the items the critic is shown, so no finding names another.
    func shownReport(_ index: Int) -> RuleReport {
        let shown = ClosetItemsNote.shown(candidates[index].layout, in: room.room)
        guard !shown.closetItems.isEmpty else { return reports[index] }
        return RuleCatalog.standard.evaluate(
            prepared: room, layout: shown.layout, mode: .full, profile: candidates[index].profile)
    }

    /// The comparison table of the candidates as they stand.
    func table() -> String {
        CandidateComparison.table(
            candidates.indices.map { index in
                CandidateComparison.Row(
                    id: candidates[index].id, profileTitle: candidates[index].profile?.title, report: reports[index],
                    fit: fits[index],
                    itemCount: ClosetItemsNote.shown(candidates[index].layout, in: room.room).layout.items.count)
            })
    }

    /// Why no further call may be made: the task is canceled, or the accounting refused one.
    func stopReason() -> CritiqueHalt? {
        if let halt { return halt }
        return Task.isCancelled ? CritiqueHalt(.interrupted, "Interrupted; no further call was made.") : nil
    }

    func outcome(stopped: CritiqueHalt?) -> CritiqueOutcome {
        CritiqueOutcome(
            chosenID: nil, chosen: nil, rationale: nil, rounds: rounds, records: records, calls: calls,
            candidates: candidates, comparison: table(), stopped: stopped?.message, stopReason: stopped?.reason)
    }

    /// Applies a review's revisions to the candidate at `index` through the validator and repair, keeps the result
    /// when it is valid as the critic is shown it (`ClosetItemsNote.isValidAsShown`), makes no finding the owner ignored
    /// worse and keeps the floor, measured from the candidate's plain score before its first review, and records what
    /// happened.
    mutating func revise(
        _ index: Int, with review: Review
    ) -> (record: CandidateReviewRecord, rejection: String?) {
        let candidate = candidates[index]
        let before = plainScore(index)
        var record = CandidateReviewRecord(
            candidateID: candidate.id, keep: review.keep, rationale: review.rationale,
            proposed: review.keep ? 0 : review.revisions.count, applied: [], refused: [], issues: [],
            softScoreBefore: before, softScoreAfter: nil, revisionKept: false,
            ignoredRevisions: review.keep ? review.revisions.count : 0, softScoreAtStart: startingScores[index])
        guard !review.keep, !review.revisions.isEmpty else { return (record, nil) }

        // Each converted operation's index among the revisions, so refusals are reported against what the critic wrote.
        var operations: [EditOperation] = []
        var revisionIndex: [Int] = []
        let unshownItems = ClosetItemsNote.shown(candidate.layout, in: room.room).closetItems
        let unshown = Set(unshownItems.map(\.id))
        var unknown: [RefusedEdit] = []
        for (position, revision) in review.revisions.enumerated() {
            // An add is placed in the layout the revisions so far leave, or in the candidate when that is not valid.
            let soFar =
                revision.isAdd
                ? EditApplier.apply(operations, to: candidate.layout, in: room, profile: candidate.profile).layout : nil
            let (operation, issue) = revision.converted(
                in: room, layout: soFar ?? candidate.layout, profile: candidate.profile)
            if operation != nil, let itemID = revision.itemID, unshown.contains(itemID) {
                unknown.append(
                    RefusedEdit(
                        index: position, reason: .unknownItem,
                        message: "Revision \(position) names '\(itemID)', which is not in the layout."))
            } else if let operation {
                operations.append(operation)
                revisionIndex.append(position)
            } else if let issue {
                record.issues.append(
                    ValidationIssue(path: "/revisions/\(position)\(issue.path)", problem: issue.problem))
            }
        }
        let edited = EditApplier.apply(operations, to: candidate.layout, in: room, profile: candidate.profile)
        record.applied = edited.applied.map { revisionIndex[$0] }
        record.refused = edited.refused.map { refusal in
            let revision = revisionIndex[refusal.index]
            let prefix = "Operation \(refusal.index) "
            let message =
                refusal.message.hasPrefix(prefix)
                ? "Revision \(revision) " + refusal.message.dropFirst(prefix.count) : refusal.message
            return RefusedEdit(index: revision, reason: refusal.reason, message: message)
        }
        if !unknown.isEmpty { record.refused = (record.refused + unknown).sorted { $0.index < $1.index } }
        guard !edited.applied.isEmpty else { return (record, nil) }
        guard let layout = edited.layout else {
            record.issues += edited.issues
            return (record, nil)
        }

        var options = RepairOptions.standard
        if let profile = candidate.profile {
            options.snapsRugs = !profile.allowsRugsOffDirections
            options.extraYaws = profile.allowsAngledFurniture
        }
        // The critic was not shown these items, so repair may not move them; each comes back as it was (decision 1317).
        options.heldItemIDs = Set(unshownItems.filter { !$0.locked }.map(\.id))
        let (repaired, whole) = ClosetItemsNote.repaired(
            layout, keeping: unshownItems, from: reports[index], in: room, options: options, profile: candidate.profile)
        guard let fixed = whole else {
            let none = "Repair rejected the edited layout."
            record.repairRejection = repaired.rejection?.message ?? none
            return (record, repaired.rejection.map { CritiqueLoop.rejectionText($0, of: layout) } ?? none)
        }
        let report = RuleCatalog.standard.evaluate(
            prepared: room, layout: fixed, mode: .full, profile: candidate.profile)
        let after = report.softScoreWithoutDeferrals ?? report.softScore
        record.softScoreAfter = after
        record.revisedLayout = fixed
        record.worsenedIgnore = IgnoredFindings.worsened(before: reports[index].ignores, after: report.ignores)
        guard record.worsenedIgnore == nil else { return (record, nil) }
        guard ClosetItemsNote.isValidAsShown(report, revisedFrom: reports[index], in: room.room),
            CritiqueLoop.keepsFloor(after, start: startingScores[index])
        else { return (record, nil) }

        record.revisionKept = true
        candidates[index].layout = fixed
        reports[index] = report
        fits[index] = ProfileFit.measure(fixed, in: room, profile: candidate.profile)
        revised.insert(candidate.id)
        return (record, nil)
    }
}

/// Why the loop stopped, and what it says.
private struct CritiqueHalt {
    var reason: CritiqueStopReason
    var message: String

    init(_ reason: CritiqueStopReason, _ message: String) {
        self.reason = reason
        self.message = message
    }
}
