import Foundation

/// The one turn every USD stage and layer is opened, changed and closed in, one at a time in the process (decision
/// 1720).
///
/// Closing a stage revokes its listeners from USD's one registry of notices while a change to any other stage sends
/// notices through it, and the two at once have crashed (`Tf_NoticeRegistry::_Revoke` under `UsdStage::_Close`). So
/// each function that opens a stage begins a turn first and ends it after the stage has closed:
///
///     USDWork.begin()
///     defer { USDWork.end() }
///     let stage = try USDStage.open(url)
///
/// The `defer` comes before the stage, so it runs after the stage is released. A turn nests on its own thread. None is
/// held while a child process runs. Model I/O, which SceneKit loads a USDZ through, uses the same USD, so its loads
/// take a turn too (`exclusively`).
///
/// A turn waits by blocking its thread, so async code runs this work on `executor`, whose threads are not the
/// concurrency pool's (decision 1721), and never on the main actor.
///
/// A process that exits takes the turn first and keeps it, so no stage is open while USD's registries go with the
/// process (decision 1907).
public enum USDWork {
    /// Runs a task's work on threads of its own, which may block for a turn or for Apple's USD tools without holding a
    /// thread of the concurrency pool: `Task.detached(executorPreference: USDWork.executor) { … }`.
    public static let executor = USDWorkExecutor()

    private static let turn = NSRecursiveLock()

    /// How long an exiting process waits for the turn; past it the process ends as it is.
    private static let exitBound: TimeInterval = 10

    /// Registered once a first turn has ended: exit handlers run newest first, so this one runs before those USD
    /// registered as it started.
    private static let holdsTurnAtExit: Void = {
        atexit { _ = USDWork.turn.lock(before: Date(timeIntervalSinceNow: USDWork.exitBound)) }
    }()

    /// Runs `body` in a turn. What it opens must be closed when it returns.
    public static func exclusively<Value, Failure: Error>(
        _ body: () throws(Failure) -> Value
    ) throws(Failure) -> Value {
        begin()
        defer { end() }
        return try body()
    }

    /// Waits for a turn and takes it; every `begin` is matched by an `end` on the same thread.
    static func begin() {
        turn.lock()
    }

    static func end() {
        _ = holdsTurnAtExit
        turn.unlock()
    }

    /// Whether a turn could be taken on this thread now, for tests.
    static func isFree() -> Bool {
        guard turn.try() else { return false }
        turn.unlock()
        return true
    }
}

/// `USDWork.executor`: a concurrent dispatch queue as a task executor.
public final class USDWorkExecutor: TaskExecutor {
    private let queue = DispatchQueue(label: "com.buffaloak.Atelier.usd", attributes: .concurrent)

    public func enqueue(_ job: consuming ExecutorJob) {
        let job = UnownedJob(job)
        queue.async { job.runSynchronously(on: self.asUnownedTaskExecutor()) }
    }
}
