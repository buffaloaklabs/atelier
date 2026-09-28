import AtelierCore
import AtelierDesigner
import Foundation
import FoundationModels

/// Draws a layout's plan with its rule report as SVG for the eval report. The plan renderer provides the real one;
/// tests use fakes.
public protocol PlanSVGProviding: Sendable {
    func svg(room: Room, layout: Layout, report: RuleReport) -> String
}

/// How a pass over a run ended.
public enum RunStatus: String, Codable, Sendable {
    /// Every outcome is in the store, and no call failed in this pass.
    case completed
    /// The budget ledger refused a call, so some cases were not run; a rerun with a higher cap resumes them.
    case stoppedAtBudget
    /// Every case was run, but some calls failed; a rerun retries them.
    case completedWithErrors
}

/// Runs every case against every model on the direct path, scores each layout, and stores the outcomes (spec
/// section 9).
public struct EvalRunner: Sendable {
    public var cases: [EvalCase]
    public var models: [ModelDescriptor]
    public var fixtures: FixtureCatalog
    public var store: EvalRunStore
    public var ledger: BudgetLedger
    public var attachPlanImage: Bool
    public var planImages: (any PlanImageProviding)?
    /// Draws each layout's plan for the report; nil stores no plan, and the report says the plan is unavailable.
    public var planSVG: (any PlanSVGProviding)?

    public init(
        cases: [EvalCase],
        models: [ModelDescriptor],
        fixtures: FixtureCatalog,
        store: EvalRunStore,
        ledger: BudgetLedger,
        attachPlanImage: Bool,
        planImages: (any PlanImageProviding)? = nil,
        planSVG: (any PlanSVGProviding)? = nil
    ) {
        self.cases = cases
        self.models = models
        self.fixtures = fixtures
        self.store = store
        self.ledger = ledger
        self.attachPlanImage = attachPlanImage
        self.planImages = planImages
        self.planSVG = planSVG
    }

    /// One case for one model, not yet run.
    private struct Work: Sendable {
        var evalCase: EvalCase
        var modelIndex: Int
    }

    /// A finished case: its outcome, and the layout and plan to store with it.
    private struct Finished: Sendable {
        var modelIndex: Int
        var outcome: CaseOutcome
        var layout: Layout?
        var svg: String?
    }

    /// Runs every case and model the store has no outcome for, and stores each outcome as it arrives, calling
    /// `progress` with it. An outcome whose call failed does not count as done, so a rerun retries it.
    ///
    /// Each model runs up to its descriptor's `concurrency` calls at once, and the models run side by side. Every call
    /// is reserved in the ledger before it starts. When the ledger refuses one, no further call to a model with that
    /// billing starts; the calls in flight finish and are stored, and the status is `stoppedAtBudget`. A call that
    /// fails, a model that cannot be made and a room that cannot be loaded each become an outcome with
    /// `record.error` set, and the run goes on. Layouts are scored inside the child tasks, off the caller's actor,
    /// once each. At the end, `report.html` is written from every outcome the store holds.
    public func run(progress: @Sendable (CaseOutcome) -> Void) async -> RunStatus {
        let done = Set(store.outcomes().filter { !$0.callFailed }.map(\.key))
        let previous = try? store.runInfo()
        var info = RunInfo(
            name: previous?.name ?? store.root.lastPathComponent, startedAt: previous?.startedAt ?? Date(),
            models: models.map(\.name), cases: cases, attachPlanImage: attachPlanImage)
        try? store.writeRunInfo(info)

        var queues = models.indices.map { index in
            cases.filter { evalCase in
                !done.contains(CaseOutcome.key(caseID: evalCase.id, model: models[index].name, path: "direct"))
            }
            .map { Work(evalCase: $0, modelIndex: index) }
        }
        let made = models.indices.map { index -> Result<any LanguageModel, any Error>? in
            queues[index].isEmpty ? nil : Result { try models[index].make() }
        }
        var rooms: [String: Result<Room, any Error>] = [:]
        for evalCase in cases where rooms[evalCase.room] == nil {
            rooms[evalCase.room] = Result { try fixtures.room(evalCase.room) }
        }

        var inFlight = Array(repeating: 0, count: models.count)
        var stoppedAtBudget = false
        var failedCalls = false
        func keep(_ finished: Finished) {
            if finished.outcome.callFailed { failedCalls = true }
            do {
                if let layout = finished.layout {
                    try store.write(layout: layout, svg: finished.svg, for: finished.outcome)
                }
                try store.append(finished.outcome)
            } catch {
                failedCalls = true
            }
            progress(finished.outcome)
        }

        await withTaskGroup(of: Finished.self) { group in
            while true {
                for index in models.indices {
                    let descriptor = models[index]
                    while inFlight[index] < max(1, descriptor.concurrency), !queues[index].isEmpty {
                        let work = queues[index].removeFirst()
                        let model: any LanguageModel
                        let room: Room
                        do {
                            model = try made[index]!.get()
                            room = try rooms[work.evalCase.room]!.get()
                        } catch {
                            keep(failure(work, descriptor: descriptor, error: error))
                            continue
                        }
                        let reservation: BudgetLedger.Reservation
                        do {
                            reservation = try await ledger.reserve(model: descriptor.name, billing: descriptor.billing)
                        } catch {
                            // The ledger refuses this billing from now on; an unusable ledger refuses everything.
                            stoppedAtBudget = true
                            var capReached = false
                            if case BudgetError.capReached = error { capReached = true }
                            for other in models.indices where !capReached || models[other].billing == descriptor.billing
                            {
                                queues[other].removeAll()
                            }
                            continue
                        }
                        inFlight[index] += 1
                        group.addTask {
                            await perform(
                                work, model: model, room: room, name: descriptor.name, reservation: reservation)
                        }
                    }
                }
                guard let finished = await group.next() else { break }
                inFlight[finished.modelIndex] -= 1
                keep(finished)
            }
        }

        let status: RunStatus = stoppedAtBudget ? .stoppedAtBudget : failedCalls ? .completedWithErrors : .completed
        info.status = status
        try? store.writeRunInfo(info)
        try? store.writeReport()
        return status
    }

    private func perform(
        _ work: Work,
        model: any LanguageModel,
        room: Room,
        name: String,
        reservation: BudgetLedger.Reservation
    ) async -> Finished {
        let generator = DirectLayoutGenerator(
            modelName: name, model: model, attachPlanImage: attachPlanImage, planImages: planImages)
        let generated = await generator.generate(room: room, brief: work.evalCase.brief)
        await ledger.settle(reservation, succeeded: generated.record.error == nil)
        let outcome = CaseOutcome(evalCase: work.evalCase, generated: generated)
        var svg: String?
        if let layout = generated.layout, let report = generated.report, let planSVG {
            svg = planSVG.svg(room: room, layout: layout, report: report)
        }
        return Finished(modelIndex: work.modelIndex, outcome: outcome, layout: generated.layout, svg: svg)
    }

    /// The outcome of a case that could not be run: its model could not be made or its room could not be loaded.
    private func failure(_ work: Work, descriptor: ModelDescriptor, error: any Error) -> Finished {
        let record = GenerationRecord(
            model: descriptor.name, path: "direct", startedAt: Date(), latencySeconds: 0,
            error: String(describing: error))
        let outcome = CaseOutcome(
            evalCase: work.evalCase, generated: GeneratedLayout(layout: nil, report: nil, record: record))
        return Finished(modelIndex: work.modelIndex, outcome: outcome, layout: nil, svg: nil)
    }
}

extension CaseOutcome {
    /// The `key` of an outcome for `caseID`, `model` and `path`.
    static func key(caseID: String, model: String, path: String) -> String {
        "\(caseID)|\(model)|\(path)"
    }
}
