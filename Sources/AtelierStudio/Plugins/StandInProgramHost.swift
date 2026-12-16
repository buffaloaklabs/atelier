import Foundation
import Synchronization

/// A made-up program host for tests (decision 965): no process, no sandbox. A script answers each line the host writes
/// with what the program would say, and every launch, quarantine clearing and signature check is recorded.
public final class StandInProgramHost: PluginProgramHosting {
    /// One thing the made-up program does after a line it is written.
    public enum Reply: Sendable, Equatable {
        case line(String)
        case raw(Data)
        case tooLong
        /// The host's queue of unread output overflowed.
        case overflow
        /// The program says nothing: the next wait ends silent whatever its length.
        case silent
        /// Standard output ends.
        case close
    }

    /// What the program does after the host's `index`th line (counting from 0), given that line.
    public typealias Script = @Sendable (_ index: Int, _ line: String) -> [Reply]

    private struct State {
        var launches: [ProgramLaunch] = []
        var quarantine: [URL] = []
        var signatureChecks: [URL] = []
        var processes: [StandInRunningProgram] = []
        var onClearQuarantine: (@Sendable (URL) -> Void)?
    }

    private let state = Mutex(State())
    private let makeScript: @Sendable () -> Script
    private let probe: SandboxProbe
    private let signature: ProgramSignature
    private let exit: ProgramExit
    private let launchFailure: ProgramLaunchError?
    private let exitsOnlyAfter: Bool
    private let stalls: Set<Int>

    /// `ignoresShutdown`: the made-up program ignores `shutdown` and SIGTERM and stays running until killed.
    public init(
        probe: SandboxProbe = .available, signature: ProgramSignature = .valid, exit: ProgramExit = ProgramExit(),
        launchFailure: ProgramLaunchError? = nil, ignoresShutdown: Bool = false, stallsWrites: Set<Int> = [],
        script: @escaping Script = { _, _ in [] }
    ) {
        self.stalls = stallsWrites
        self.probe = probe
        self.signature = signature
        self.exit = exit
        self.launchFailure = launchFailure
        self.exitsOnlyAfter = ignoresShutdown
        self.makeScript = { script }
    }

    /// A host whose each program gets a script of its own, for one that remembers what it was asked.
    public init(
        probe: SandboxProbe = .available, signature: ProgramSignature = .valid, exit: ProgramExit = ProgramExit(),
        makeScript: @escaping @Sendable () -> Script
    ) {
        self.probe = probe
        self.signature = signature
        self.exit = exit
        self.launchFailure = nil
        self.exitsOnlyAfter = false
        self.stalls = []
        self.makeScript = makeScript
    }

    public var launches: [ProgramLaunch] { state.withLock { $0.launches } }
    public var quarantineCleared: [URL] { state.withLock { $0.quarantine } }
    public var signatureChecks: [URL] { state.withLock { $0.signatureChecks } }
    /// Every process started, for what it was written and how it was ended.
    public var processes: [StandInRunningProgram] { state.withLock { $0.processes } }

    public func probeSandbox() async -> SandboxProbe { probe }

    public func clearQuarantine(in folder: URL) throws(PluginInstallError) {
        let hook = state.withLock { state in
            state.quarantine.append(folder)
            return state.onClearQuarantine
        }
        hook?(folder)
    }

    /// Runs `body` on the folder each time quarantine is cleared: for a test whose clearing changes a file.
    public func whenClearingQuarantine(_ body: @escaping @Sendable (URL) -> Void) {
        state.withLock { $0.onClearQuarantine = body }
    }

    public func signature(of file: URL) async -> ProgramSignature {
        state.withLock { $0.signatureChecks.append(file) }
        return signature
    }

    public func launch(_ launch: ProgramLaunch) async throws(ProgramLaunchError) -> any ProgramProcess {
        if let launchFailure { throw launchFailure }
        let process = StandInRunningProgram(
            script: makeScript(), exit: exit, ignoresShutdown: exitsOnlyAfter, stalls: stalls)
        state.withLock {
            $0.launches.append(launch)
            $0.processes.append(process)
        }
        return process
    }

    /// A script that replays a recorded exchange (decision 967): `exchange` is the lines of an `exchange.jsonl`, each
    /// `>` then a host line or `<` then a program line. The program's lines after a host line are said when it is
    /// written, and a host line that differs from the recorded one ends the program's output, which the session reports
    /// as a closed pipe, and is kept in `mismatches`. A lenient replay (`strict: false`) does not compare host lines, for a
    /// run whose request differs from the recorded one in what the program does not read.
    public static func replaying(
        _ exchange: String, strict: Bool = true, mismatches: MismatchLog = MismatchLog()
    ) -> Script {
        var expected: [(host: String, replies: [Reply])] = []
        for raw in exchange.split(separator: "\n", omittingEmptySubsequences: true) {
            let line = String(raw)
            if line.hasPrefix(">") {
                expected.append((String(line.dropFirst()).trimmingCharacters(in: .whitespaces), []))
            } else if line.hasPrefix("<"), !expected.isEmpty {
                expected[expected.count - 1].replies.append(
                    .line(String(line.dropFirst()).trimmingCharacters(in: .whitespaces)))
            }
        }
        let steps = expected
        return { index, line in
            guard index < steps.count else {
                mismatches.add("the host wrote line \(index + 1), beyond the recorded exchange")
                return [.close]
            }
            guard !strict || steps[index].host == line.trimmingCharacters(in: .whitespacesAndNewlines) else {
                mismatches.add("host line \(index + 1) differs from the recording")
                return [.close]
            }
            return steps[index].replies
        }
    }

    /// The differences a replay found, for a test to read.
    public final class MismatchLog: Sendable {
        private let found = Mutex<[String]>([])
        public init() {}
        func add(_ text: String) { found.withLock { $0.append(text) } }
        public var all: [String] { found.withLock { $0 } }
    }
}

/// The made-up program a `StandInProgramHost` starts.
public final class StandInRunningProgram: ProgramProcess {
    private struct State {
        var written: [String] = []
        var queue: [Reply] = []
        var terminated = false
        var killed = false
        var stdinClosed = false
        var sentShutdown = false
        var closed = false
        var attempts = 0
    }
    public typealias Reply = StandInProgramHost.Reply

    private let state = Mutex(State())
    private let script: StandInProgramHost.Script
    private let exit: ProgramExit
    private let ignoresShutdown: Bool

    private let stalls: Set<Int>

    init(script: @escaping StandInProgramHost.Script, exit: ProgramExit, ignoresShutdown: Bool, stalls: Set<Int> = []) {
        self.stalls = stalls
        self.script = script
        self.exit = exit
        self.ignoresShutdown = ignoresShutdown
    }

    /// Every line the host wrote, without its line feed.
    public var written: [String] { state.withLock { $0.written } }
    public var wasTerminated: Bool { state.withLock { $0.terminated } }
    public var wasKilled: Bool { state.withLock { $0.killed } }

    public func write(_ line: Data, within seconds: Double, ignoringCancellation: Bool) async -> Bool {
        let text = String(decoding: line, as: UTF8.self).trimmingCharacters(in: .newlines)
        let index = state.withLock { state -> Int? in
            guard !state.stdinClosed else { return nil }
            state.attempts += 1
            if stalls.contains(state.attempts - 1) { return nil }
            state.written.append(text)
            return state.written.count - 1
        }
        guard let index else { return false }
        let replies = script(index, text)
        state.withLock { $0.queue.append(contentsOf: replies) }
        if text.contains("\"type\":\"shutdown\""), !ignoresShutdown {
            state.withLock {
                $0.sentShutdown = true
                $0.queue.append(.close)
            }
        }
        return true
    }

    public func nextEvent(within seconds: Double) async -> ProgramEvent {
        if Task.isCancelled { return .silent }
        let reply = state.withLock { state -> Reply? in
            state.queue.isEmpty ? nil : state.queue.removeFirst()
        }
        switch reply {
        case .line(let text)?: return .line(Data(text.utf8))
        case .raw(let data)?: return .line(data)
        case .tooLong?: return .lineTooLong
        case .overflow?: return .overflow
        case .close?:
            state.withLock { $0.closed = true }
            return .closed
        case .silent?, nil: return .silent
        }
    }

    public func waitForExit(within seconds: Double) async -> ProgramExit? {
        state.withLock { state in
            if state.killed { return ProgramExit(status: nil, signal: 9, standardError: exit.standardError) }
            if state.terminated, !ignoresShutdown {
                return ProgramExit(status: nil, signal: 15, standardError: exit.standardError)
            }
            if state.sentShutdown || state.closed { return exit }
            return nil
        }
    }

    public func terminate() { state.withLock { $0.terminated = true } }
    public func kill() { state.withLock { $0.killed = true } }
}
