import ArgumentParser
import AtelierCore
import AtelierDesigner
import AtelierEvals
import Foundation
import Synchronization

#if os(macOS)
    import AtelierDevModels
#endif

/// Where an async command writes, a line at a time, from any task.
public struct Console: Sendable {
    let writeOutput: @Sendable (String) -> Void
    let writeError: @Sendable (String) -> Void

    public init(output: @escaping @Sendable (String) -> Void, errors: @escaping @Sendable (String) -> Void) {
        writeOutput = output
        writeError = errors
    }

    /// Standard output and standard error. A control character in a line, which may come from a feed, is written as a
    /// space, since a terminal would obey it (decision 1980).
    public static let standard = Console(
        output: { FileHandle.standardOutput.write(Self.written($0)) },
        errors: { FileHandle.standardError.write(Self.written($0)) })

    /// What a stream is given for `line`.
    static func written(_ line: String) -> Data { Data((PlainText.forTerminal(line) + "\n").utf8) }

    func output(_ line: String) { writeOutput(line) }
    func error(_ line: String) { writeError(line) }
}

/// What the model-facing commands read from outside the process: its environment variables, and how a model name
/// becomes a model. The executable binds the live one (`AtelierCommand.withLiveParts`); tests bind their own with
/// `CommandEnvironment.$current.withValue(_:operation:)`, so a command runs against a scripted model in a temporary data
/// directory. With neither, a command gets `unbound`, which reaches no model and not the owner's data (decision 2050).
///
/// Variables: `ATELIER_DATA_DIR` (default `~/Library/Application Support/Atelier`), `ATELIER_EVAL_CALL_CAP` (the
/// subscription call cap; default 100), `ATELIER_FIXTURES_DIR` (default: found by walking up from the current
/// directory) and `ATELIER_EVALS_DIR` (default: `Evals/` beside the fixtures).
public struct CommandEnvironment: Sendable {
    public var variables: [String: String]
    /// The model names `atelier models list` shows.
    public var knownModels: [String]
    public var resolveModel: @Sendable (String) throws -> ModelDescriptor

    public init(
        variables: [String: String],
        knownModels: [String],
        resolveModel: @escaping @Sendable (String) throws -> ModelDescriptor
    ) {
        self.variables = variables
        self.knownModels = knownModels
        self.resolveModel = resolveModel
    }

    /// The process's environment and `ModelRegistry`.
    public static let live: CommandEnvironment = {
        #if os(macOS)
            CommandEnvironment(
                variables: ProcessInfo.processInfo.environment, knownModels: ModelRegistry.knownNames,
                resolveModel: { name in try ModelRegistry.descriptor(named: name) })
        #else
            CommandEnvironment(
                variables: ProcessInfo.processInfo.environment, knownModels: [],
                resolveModel: { _ in throw ArgumentParser.ValidationError("Models run only on macOS.") })
        #endif
    }()

    /// What a command gets when nothing is bound: the process's variables with a data directory that does not exist and
    /// cannot be made, so reading finds nothing and writing fails with a path that says why, and no model by any name.
    static let unbound: CommandEnvironment = {
        var variables = ProcessInfo.processInfo.environment
        variables["ATELIER_DATA_DIR"] = "/var/empty/no-atelier-data-directory-is-bound"
        return CommandEnvironment(
            variables: variables, knownModels: [],
            resolveModel: { name in
                throw ArgumentParser.ValidationError("No models are bound, so \(name) cannot be used.")
            })
    }()

    @TaskLocal public static var current: CommandEnvironment = .unbound

    /// The subscription call cap when a command has no `--cap`.
    public static let defaultCap = 100

    /// Where eval runs, the ledger and summaries go.
    var dataDirectory: URL { DataDirectory.url(environment: variables) }

    /// The ledger every model command counts its calls in, capped at `option` when given, else at
    /// `ATELIER_EVAL_CALL_CAP`, else at `defaultCap`.
    func ledger(cap option: Int?) throws -> BudgetLedger {
        let cap: Int
        if let option {
            cap = option
        } else if let text = variables["ATELIER_EVAL_CALL_CAP"], !text.isEmpty {
            guard let value = Int(text), value >= 0 else {
                throw ArgumentParser.ValidationError("ATELIER_EVAL_CALL_CAP must be a whole number, not '\(text)'.")
            }
            cap = value
        } else {
            cap = Self.defaultCap
        }
        return BudgetLedger(url: dataDirectory.appending(path: "evals/ledger.json"), cap: cap)
    }

    /// The fixtures directory: `ATELIER_FIXTURES_DIR`, else found from the current directory.
    var fixturesRoot: URL? {
        variables["ATELIER_FIXTURES_DIR"].flatMap { $0.isEmpty ? nil : URL(fileURLWithPath: $0) }
    }

    func fixtures() throws -> FixtureCatalog {
        if let fixturesRoot { return FixtureCatalog(root: fixturesRoot) }
        do {
            return try FixtureCatalog()
        } catch {
            throw ArgumentParser.ValidationError(error.description)
        }
    }

    /// The evals directory, holding `cases/` and `reference/`.
    func evalsDirectory(fixtures: FixtureCatalog) -> URL {
        if let path = variables["ATELIER_EVALS_DIR"], !path.isEmpty { return URL(fileURLWithPath: path) }
        return fixtures.root.deletingLastPathComponent().appending(path: "Evals")
    }

    /// The descriptor for `name`, or a usage error that says what is wrong with it.
    func descriptor(_ name: String) throws -> ModelDescriptor {
        do {
            return try resolveModel(name)
        } catch {
            throw ArgumentParser.ValidationError(String(describing: error))
        }
    }
}

/// What `Interrupt.cancelingOnSignal` shares with its signal handler.
private struct InterruptState {
    /// Cancels the work, once it has started.
    var cancelWork: (@Sendable () -> Void)?
    /// How many signals have arrived.
    var signals = 0
}

/// Cancels work when the process receives a signal, and ends the process on the second.
public enum Interrupt {
    /// Runs `work` in a task and cancels that task when the process receives `signalNumber` (SIGINT, Ctrl-C, by
    /// default), calling `onSignal` first. A second signal while `work` is still winding down calls `onRepeat`, which
    /// by default ends the process at once with status 128 + `signalNumber` (130 for Ctrl-C). While `work` runs the
    /// signal's default action is off, so the process does not die of it; the previous action is restored afterwards.
    /// The default `onRepeat` is `quit(status:)`.
    ///
    /// Canceling `work` cancels its child tasks, and a CLI-backed model call terminates its CLI's whole process group
    /// when canceled (`SystemSubprocess`). The terminal's Ctrl-C does not reach those CLIs itself: each leads its own
    /// process group. Before this returns, every process group the work started is gone: SIGTERM, up to five seconds,
    /// then SIGKILL (`ProcessGroups.terminateAll`). A second signal kills them all at once and exits.
    public static func cancelingOnSignal<Value: Sendable>(
        _ signalNumber: Int32 = SIGINT,
        onSignal: @escaping @Sendable () -> Void = {},
        onRepeat: (@Sendable () -> Void)? = nil,
        _ work: @escaping @Sendable () async throws -> Value
    ) async throws -> Value {
        // The source is registered before the work starts, so a signal that arrives at once is not lost, and a signal
        // that arrives before the task exists cancels it as soon as it does.
        let state = Mutex(InterruptState())
        let previous = signal(signalNumber, SIG_IGN)
        let source = DispatchSource.makeSignalSource(signal: signalNumber, queue: .global())
        let repeatAction = onRepeat ?? { quit(status: 128 + signalNumber) }
        source.setEventHandler {
            // One event may stand for several signals that arrived together.
            let received = Int(source.data)
            let (first, count) = state.withLock { state in
                state.signals += received
                return (state.signals == received, state.signals)
            }
            if first {
                onSignal()
                state.withLock { $0.cancelWork?() }
                if count > 1 { repeatAction() }
            } else {
                repeatAction()
            }
        }
        source.resume()
        defer {
            source.cancel()
            signal(signalNumber, previous)
        }
        // Before the work's result is returned, every process group it started is ended and gone, whether the work
        // finished, failed or was canceled, so no CLI or helper outlives the command.
        // The work runs in a process-group scope of its own, so ending its child processes reaches only the CLIs it
        // started, never those of other work in the same process, such as another test's.
        let task = Task {
            try await inOwnScope {
                let result: Result<Value, any Error>
                do {
                    result = .success(try await work())
                } catch {
                    result = .failure(error)
                }
                await endChildProcesses()
                return try result.get()
            }
        }
        state.withLock { state in
            state.cancelWork = { task.cancel() }
            if state.signals > 0 { task.cancel() }
        }
        return try await withTaskCancellationHandler {
            try await task.value
        } onCancel: {
            task.cancel()
        }
    }

    /// Kills every CLI this process started that has anything left in its process group, helpers included, and exits
    /// with `status` at once.
    public static func quit(status: Int32) -> Never {
        #if os(macOS)
            ProcessGroups.killEveryGroup()
        #endif
        exit(status)
    }

    /// Runs `body` in a new process-group scope (`ProcessGroups.withNewScope`), where the platform has one.
    private static func inOwnScope<Value: Sendable>(_ body: () async throws -> Value) async throws -> Value {
        #if os(macOS)
            try await ProcessGroups.withNewScope(body)
        #else
            try await body()
        #endif
    }

    /// Ends every process group the current scope started and waits until none is left
    /// (`ProcessGroups.terminateAll`).
    static func endChildProcesses() async {
        #if os(macOS)
            await ProcessGroups.terminateAll()
        #endif
    }
}
