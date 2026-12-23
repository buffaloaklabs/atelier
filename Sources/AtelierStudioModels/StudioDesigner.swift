#if os(macOS)
    import AtelierCore
    import AtelierDesigner
    import AtelierDevModels
    import AtelierEvals
    import AtelierStudio
    import Foundation

    /// One designer call as the studio makes it (decisions 373 and 374): the model looked up by name, the call counted
    /// against the launch's budget and in the ledger, the intent path's solve run one at a time across the process, and
    /// everything in a process-group scope of its own, so stopping the call ends its CLI and no other.
    public struct StudioDesigner: DesignCalling {
        private let budget: StudioCallBudget
        private let solverOptions: SolverOptions
        private let planImages: (any PlanImageProviding)?
        private let solveGate: SolveGate
        /// Called as a solve starts (`true`) and ends, inside the gate; for tests.
        private let onSolve: (@Sendable (Bool) -> Void)?

        /// The app's designer: the shared budget, the solver's standard options with two thirds of the cores, the
        /// rendered plan images, and the process's one solve gate.
        public init(budget: StudioCallBudget = .shared) {
            self.init(
                budget: budget, solverOptions: StudioDesigner.standardSolverOptions, planImages: RenderedPlanImages(),
                solveGate: .shared)
        }

        /// For tests: the solver's options (small in a debug build), the plan images (nil attaches none), and the gate.
        init(
            budget: StudioCallBudget, solverOptions: SolverOptions, planImages: (any PlanImageProviding)?,
            solveGate: SolveGate, onSolve: (@Sendable (Bool) -> Void)? = nil
        ) {
            self.budget = budget
            self.solverOptions = solverOptions
            self.planImages = planImages
            self.solveGate = solveGate
            self.onSolve = onSolve
        }

        /// `SolverOptions()` with `workers` at two thirds of the cores, at least 2: the share `just test` leaves the
        /// machine, so a solve leaves the window and the rest of the desktop room to run.
        static var standardSolverOptions: SolverOptions {
            var options = SolverOptions()
            options.workers = max(2, ProcessInfo.processInfo.activeProcessorCount * 2 / 3)
            return options
        }

        public func concurrency(forModel modelName: String) -> Int {
            (try? budget.descriptor(named: modelName))?.concurrency ?? 1
        }

        public func design(
            _ call: DesignCall, progress: @escaping @Sendable (DesignStage) -> Void
        ) async -> DesignCallResult {
            await ProcessGroups.withNewScope {
                let result = await perform(call, progress: progress)
                // However the call ended, no CLI it started outlives it; this finishes even when the task is canceled.
                await ProcessGroups.terminateAll()
                return result
            }
        }

        private func perform(
            _ call: DesignCall, progress: @escaping @Sendable (DesignStage) -> Void
        ) async -> DesignCallResult {
            func setup(_ message: String) -> DesignCallResult {
                DesignCallResult(failure: DesignFailure(kind: .setup, message: message), counted: false)
            }
            let descriptor: ModelDescriptor
            do {
                descriptor = try budget.descriptor(named: call.modelName)
            } catch {
                return setup("There is no model named \(call.modelName): \(error)")
            }
            let generate: @Sendable () async -> Generated
            do {
                switch call.path {
                case .direct:
                    var generator = try DirectLayoutGenerator(
                        descriptor: descriptor, attachPlanImage: call.attachPlanImage, planImages: planImages,
                        playbook: call.playbook, coverings: call.includeCoverings,
                        finishes: call.suggestFinishes)
                    generator.keptPieces = call.keptPieces
                    generator.appearance = call.appearance
                    let direct = generator
                    generate = { .direct(await direct.generate(room: call.room, brief: call.brief)) }
                case .intent:
                    var generator = try IntentGenerator(
                        descriptor: descriptor, attachPlanImage: call.attachPlanImage, planImages: planImages,
                        playbook: call.playbook, coverings: call.includeCoverings,
                        finishes: call.suggestFinishes)
                    generator.keptPieces = call.keptPieces
                    generator.appearance = call.appearance
                    let intent = generator
                    generate = { .intent(await intent.generate(room: call.room, brief: call.brief)) }
                }
            } catch {
                return setup("The model \(call.modelName) cannot be made: \(error)")
            }
            if Task.isCancelled { return DesignCallResult(failure: .stopped, counted: false) }
            let settle: CallAccounting.Settle
            do {
                settle = try await budget.accounting.begin(descriptor.name, descriptor.billing)
            } catch {
                return DesignCallResult(refusal: String(describing: error), counted: false)
            }
            if Task.isCancelled {
                // Stopped as the call was reserved: nothing was launched, so the reservation is released, as `eval
                // run` releases one.
                await settle(nil)
                return DesignCallResult(failure: .stopped, counted: false)
            }
            progress(.waitingForModel)
            let generated = await generate()
            let settlement = CallAccounting.settlement(of: generated.record)
            await settle(settlement)
            let counted = settlement != nil
            var record = Self.record(generated)
            if let failure = generated.record.failure {
                // A canceled call is classified `transport` by the generators, and stays counted as failed.
                let stopped = Task.isCancelled
                return DesignCallResult(
                    failure: stopped ? .stopped : Self.failure(failure), counted: counted, record: record)
            }
            switch generated {
            case .direct(let layout), .solved(let layout):
                return DesignCallResult(layout: layout.layout, counted: counted, record: record)
            case .intent(let intent):
                if Task.isCancelled { return DesignCallResult(failure: .stopped, counted: counted, record: record) }
                progress(.solving)
                let options = solverOptions
                let room = call.room
                let onSolve = onSolve
                let solved = await solveGate.run {
                    onSolve?(true)
                    defer { onSolve?(false) }
                    return await intent.solved(room: room, options: options, seed: 1)
                }
                record = Self.record(.solved(solved.generated))
                if let layout = solved.generated.layout {
                    return DesignCallResult(layout: layout, counted: counted, record: record)
                }
                let failure = solved.generated.record.failure
                if Task.isCancelled || failure?.message == LayoutSolver.canceledNote {
                    return DesignCallResult(failure: .stopped, counted: counted, record: record)
                }
                return DesignCallResult(
                    failure: failure.map(Self.failure)
                        ?? DesignFailure(kind: .answer, message: "The solver placed no layout."),
                    counted: counted, record: record)
            }
        }

        /// What a generator returned.
        private enum Generated: Sendable {
            case direct(GeneratedLayout)
            case intent(GeneratedIntent)
            case solved(GeneratedLayout)

            var record: GenerationRecord {
                switch self {
                case .direct(let generated), .solved(let generated): generated.record
                case .intent(let generated): generated.record
                }
            }
        }

        private static func failure(_ failure: GenerationRecord.Failure) -> DesignFailure {
            let kind: DesignFailure.Kind =
                switch failure.kind {
                case .answer: .answer
                case .setup: .setup
                case .transport: .transport
                case .timeout: .timeout
                case .limit: .limit
                }
            return DesignFailure(kind: kind, message: failure.message)
        }

        private static func record(_ generated: Generated) -> DesignCallRecord {
            let record = generated.record
            var droppedItemIDs: [String] = []
            var solverDropped: [String]?
            switch generated {
            case .direct(let layout):
                droppedItemIDs = layout.droppedItemIDs
            case .intent(let intent):
                droppedItemIDs = intent.droppedItemIDs
            case .solved(let layout):
                droppedItemIDs = layout.droppedItemIDs
                solverDropped = layout.solverDroppedItemIDs
            }
            return DesignCallRecord(
                model: record.model, startedAt: record.startedAt, latencySeconds: record.latencySeconds,
                inputTokens: record.inputTokens, outputTokens: record.outputTokens,
                solverSeconds: record.solverSeconds, issues: record.issues.map(\.description),
                droppedItemIDs: droppedItemIDs, solverDroppedItemIDs: solverDropped, rawAnswer: record.rawJSON)
        }
    }
#endif
