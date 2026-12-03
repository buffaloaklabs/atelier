import AtelierCore
import Foundation
import Synchronization

/// Checks a dragged layout off the main actor, the newest layout first (decision 250).
///
/// One worker runs at a time. It takes the newest layout submitted, runs `.hardOnly` and delivers a `Check`; then, when
/// a newer layout is already waiting, it skips the soft pass and takes that one, and otherwise runs `policy.softMode`
/// (when `policy.softWhileDragging`) and delivers the check again with `soft` filled in. A layout still waiting when a
/// newer one arrives is dropped unchecked, so the checks keep up with the drag and the last check is always for the
/// last layout submitted. The caller tells a check's layout by its `generation`, and ignores one older than the newest
/// it has shown.
///
/// During a drag the canvas moves the dragged item's existing drawing on every frame (`PlanCanvas.Drag`), and rebuilds
/// the plan scene with a check's overlays as `SceneRebuildSchedule` says: at most every 100 ms, and always on release,
/// when the session's full check runs (decision 256).
public final class LiveChecker: Sendable {
    public struct Check: Sendable {
        public var generation: Int
        public var layout: Layout
        /// `.hardOnly`.
        public var hard: RuleReport
        /// The soft pass, `nil` until it has run or when the policy skips it.
        public var soft: RuleReport?
    }

    /// The checks in order; a check is delivered after its hard pass and again after its soft pass. Only the newest
    /// check waits for a reader, so a reader that falls behind skips to it.
    public let checks: AsyncStream<Check>

    private let policy: LivePolicy
    private let evaluate: @Sendable (Layout, EvaluationMode) -> RuleReport
    private let continuation: AsyncStream<Check>.Continuation
    private let state = Mutex(State())

    private struct Job: Sendable {
        var layout: Layout
        var generation: Int
    }

    private struct State: Sendable {
        /// The newest layout not yet taken by the worker.
        var pending: Job?
        var working = false
        var finished = false
    }

    public convenience init(room: PreparedRoom, profile: DesignProfile?, policy: LivePolicy = .standard) {
        self.init(policy: policy) { layout, mode in
            RuleCatalog.standard.evaluate(prepared: room, layout: layout, mode: mode, profile: profile)
        }
    }

    /// For tests: every evaluation goes through `evaluate`.
    init(policy: LivePolicy, evaluate: @escaping @Sendable (Layout, EvaluationMode) -> RuleReport) {
        self.policy = policy
        self.evaluate = evaluate
        // Only the newest check waits for a reader: one the reader has not taken yet is already out of date.
        (checks, continuation) = AsyncStream.makeStream(of: Check.self, bufferingPolicy: .bufferingNewest(1))
    }

    deinit {
        continuation.finish()
    }

    /// Asks for `layout` to be checked. Returns at once. A layout still waiting when a newer one arrives is dropped.
    /// Ignored after `finish()`.
    public func submit(_ layout: Layout, generation: Int) {
        let job = Job(layout: layout, generation: generation)
        let start = state.withLock { state -> Bool in
            guard !state.finished else { return false }
            guard !state.working else {
                state.pending = job
                return false
            }
            state.working = true
            return true
        }
        // The first layout goes straight to a new worker, so it is never dropped before the worker starts.
        if start { Task.detached(priority: .userInitiated) { self.work(from: job) } }
    }

    /// Ends `checks` after the work in progress and the layout waiting, if any.
    public func finish() {
        let idle = state.withLock { state -> Bool in
            state.finished = true
            return !state.working
        }
        if idle { continuation.finish() }
    }

    private func work(from first: Job) {
        var job = first
        while true {
            let hard = evaluate(job.layout, .hardOnly)
            var check = Check(generation: job.generation, layout: job.layout, hard: hard, soft: nil)
            continuation.yield(check)
            if policy.softWhileDragging && !state.withLock({ $0.pending != nil }) {
                check.soft = evaluate(job.layout, policy.softMode)
                continuation.yield(check)
            }
            let next = state.withLock { state -> Job? in
                defer { state.pending = nil }
                if state.pending == nil { state.working = false }
                return state.pending
            }
            guard let next else { break }
            job = next
        }
        if state.withLock({ $0.finished && !$0.working }) { continuation.finish() }
    }
}
