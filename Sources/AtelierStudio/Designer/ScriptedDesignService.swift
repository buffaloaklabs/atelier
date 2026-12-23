import AtelierCore
import Foundation

/// A made-up designer, critic and ledger for screenshots, replayed from a script such as
/// `Fixtures/studio/design-script.json`: no model call and no ledger entry (decision 377).
///
/// Each style's attempt is a fixture layout, which comes back with its items, provenance path `intent`, model
/// `made-up:script`, the attempt's style and, when the call asks for finishes, the script's (decision 1271); a failure;
/// or a hold, which waits until its task is canceled. The critic keeps every candidate in one round and chooses the
/// script's, which comes back with a `CritiqueNote`; every score it reports is Core's. The tally and the models are the
/// script's.
public struct ScriptedDesignService: DesignCalling, CritiqueCalling, CallLedgerReading {
    /// The script's file.
    public struct Script: Codable, Sendable, Equatable {
        public static let currentSchemaVersion = 1

        public struct Attempt: Codable, Sendable, Equatable {
            /// `<room>/<variant>` of the fixtures.
            public var layout: String?
            public var failure: DesignFailure?
            /// Waits until its task is canceled.
            public var hold: Bool?
            /// How long the made-up call takes.
            public var seconds: Double?
            /// The wall and floor finishes the layout proposes when the call asks for them (decision 1271).
            public var finishes: ScriptedFinishes?
        }

        public struct Critique: Codable, Sendable, Equatable {
            /// The candidate's variant it chooses.
            public var chooses: String
            public var rationale: String
            /// The words of each review.
            public var review: String
        }

        public var schemaVersion: Int
        public var models: [ModelChoice]
        public var tally: CallTally
        /// By profile ID, or `none`.
        public var attempts: [String: Attempt]
        public var critique: Critique
    }

    /// The model every made-up result names.
    public static let modelName = "made-up:script"

    public let script: Script
    private let layouts: [String: Layout]

    /// Reads the script at `url` and every fixture layout it names; throws when either cannot be read.
    public init(scriptAt url: URL, fixtures: FixtureCatalog) throws {
        let script = try ContractCoding.decoder.decode(Script.self, from: Data(contentsOf: url))
        guard script.schemaVersion == Script.currentSchemaVersion else {
            throw ScriptError("The design script's schemaVersion is \(script.schemaVersion); this build reads 1.")
        }
        var layouts: [String: Layout] = [:]
        for (key, attempt) in script.attempts {
            let given = [attempt.layout != nil, attempt.failure != nil, attempt.hold == true].filter { $0 }.count
            guard given == 1 else {
                throw ScriptError("The attempt '\(key)' needs exactly one of a layout, a failure or a hold.")
            }
            guard let reference = attempt.layout else { continue }
            let parts = reference.split(separator: "/", maxSplits: 1).map(String.init)
            guard parts.count == 2 else { throw ScriptError("'\(reference)' is not <room>/<variant>.") }
            layouts[reference] = try fixtures.layout(room: parts[0], variant: parts[1])
        }
        self.script = script
        self.layouts = layouts
    }

    struct ScriptError: Error, CustomStringConvertible {
        var description: String
        init(_ description: String) { self.description = description }
    }

    // MARK: CallLedgerReading

    public var modelChoices: [ModelChoice] { script.models }

    public func tally() async throws(CallTallyError) -> CallTally { script.tally }

    // MARK: DesignCalling

    public func concurrency(forModel modelName: String) -> Int {
        script.models.first { $0.name == modelName }?.concurrency ?? 3
    }

    public func design(_ call: DesignCall, progress: @escaping @Sendable (DesignStage) -> Void) async
        -> DesignCallResult
    {
        let key = call.brief.profileID ?? "none"
        guard let attempt = script.attempts[key] else {
            return DesignCallResult(
                failure: DesignFailure(kind: .setup, message: "The made-up script has no attempt for '\(key)'."),
                counted: false)
        }
        progress(.waitingForModel)
        if let seconds = attempt.seconds, seconds > 0 { try? await Task.sleep(for: .seconds(seconds)) }
        let record = DesignCallRecord(model: Self.modelName, startedAt: Date(), latencySeconds: attempt.seconds ?? 0)
        if attempt.hold == true {
            while !Task.isCancelled { try? await Task.sleep(for: .milliseconds(20)) }
            return DesignCallResult(failure: .stopped, counted: false, record: record)
        }
        if Task.isCancelled { return DesignCallResult(failure: .stopped, counted: false, record: record) }
        if let failure = attempt.failure {
            return DesignCallResult(failure: failure, counted: false, record: record)
        }
        guard let reference = attempt.layout, var layout = layouts[reference] else {
            return DesignCallResult(failure: .stopped, counted: false, record: record)
        }
        if call.path == .intent { progress(.solving) }
        layout.roomID = call.room.id
        layout.provenance = LayoutProvenance(
            path: .intent, model: Self.modelName, createdAt: Date(), profileID: call.brief.profileID)
        if call.suggestFinishes, let finishes = attempt.finishes {
            do {
                layout = try finishes.applied(to: layout, in: call.room)
            } catch {
                return DesignCallResult(
                    failure: DesignFailure(
                        kind: .setup, message: "The made-up script's finishes do not fit the room: \(error)"),
                    counted: false, record: record)
            }
        }
        return DesignCallResult(layout: layout, counted: false, record: record)
    }

    // MARK: CritiqueCalling

    public func critique(_ call: CritiqueCall, progress: @escaping @Sendable (CritiqueProgress) -> Void) async
        -> CritiqueSummary
    {
        let calls = call.candidates.count + 1
        let atMost = CritiqueCall.mostCalls(candidates: call.candidates.count, rounds: call.rounds)
        for number in 1...calls {
            if Task.isCancelled { return CritiqueSummary(calls: number - 1, stopped: "Stopped.") }
            progress(.call(number: number, ofAtMost: atMost))
        }
        let reviews = call.candidates.map { candidate in
            CritiqueSummary.Review(
                candidate: candidate.variant, keep: true, rationale: script.critique.review, proposed: 0, applied: 0,
                refused: [],
                plainScoreBefore: RuleCatalog.standard.evaluate(prepared: call.room, layout: candidate.layout)
                    .softScore,
                plainScoreAfter: nil, revisionKept: false)
        }
        guard var chosen = call.candidates.first(where: { $0.variant == script.critique.chooses })?.layout else {
            return CritiqueSummary(
                rounds: [.init(number: 1, reviews: reviews)], calls: calls,
                stopped: "The made-up critic chooses \(script.critique.chooses), which was not a candidate.")
        }
        chosen.provenance.critique = CritiqueNote(
            model: Self.modelName, rounds: 1, rationale: script.critique.rationale, revised: false)
        return CritiqueSummary(
            rounds: [.init(number: 1, reviews: reviews)], chosen: script.critique.chooses, chosenLayout: chosen,
            rationale: script.critique.rationale, calls: calls)
    }
}
