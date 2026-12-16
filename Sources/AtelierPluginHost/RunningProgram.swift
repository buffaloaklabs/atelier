#if os(macOS)
    import AtelierStudio
    import Darwin
    import Foundation
    import Synchronization

    /// Every program group the host has started and not reaped, so the CLI can end them all when it is told to quit
    /// at once (decision 970).
    public enum ProgramGroups {
        private static let groups = Mutex<Set<pid_t>>([])

        static func add(_ pid: pid_t) { groups.withLock { _ = $0.insert(pid) } }
        static func remove(_ pid: pid_t) { groups.withLock { _ = $0.remove(pid) } }

        /// SIGKILL to every group still running.
        public static func killAll() {
            for pid in groups.withLock({ $0 }) { _ = Darwin.kill(-pid, SIGKILL) }
        }
    }

    /// One program the host started (decisions 963, 965 and 970): its three pipes, its process group, a thread for each
    /// output, one that waits for its exit and one that watches its memory and scratch folder and remembers every
    /// process in its tree. Every method is safe from any task; the program is ended by group signals and then by the
    /// pids the monitor saw, so a child that left the group (`setsid`) goes with it if it lived a tick.
    final class RunningProgram: ProgramProcess, Sendable {
        /// A process the monitor saw, with its start time so a reused pid is not mistaken for it.
        struct Seen: Hashable {
            var pid: pid_t
            var seconds: UInt64
            var microseconds: UInt64
        }

        private struct State {
            var exit: ProgramExit?
            var exitedAt: ContinuousClock.Instant?
            var limitHit: ProgramLimitHit?
            var standardError = Data()
            var finishedReading = false
            var readersDone = 0
            var abandoned = false
            var reaped = false
            var seen: Set<Seen> = []
        }

        /// How long the host waits for the output pipes to close after the leader exits.
        static let pipeGraceSeconds = 1.0

        private let pid: pid_t
        private let input: Int32
        private let events = EventQueue()
        private let state = Mutex(State())
        private let writes = DispatchQueue(label: "drawing-room.program.stdin")
        private let limits: ProgramLimits
        private let scratch: String

        init(pid: pid_t, input: Int32, output: Int32, errors: Int32, limits: ProgramLimits, scratch: String) {
            self.pid = pid
            self.input = input
            self.limits = limits
            self.scratch = scratch
            _ = fcntl(input, F_SETNOSIGPIPE, 1)
            _ = fcntl(input, F_SETFL, fcntl(input, F_GETFL) | O_NONBLOCK)
            ProgramGroups.add(pid)
            startReaders(output: output, errors: errors)
            startWaiter()
            startMonitor()
        }

        deinit {
            // Closed here and nowhere else, so a late write can never reach a descriptor number another file reused.
            Darwin.close(input)
        }

        // MARK: ProgramProcess

        func write(_ line: Data, within seconds: Double, ignoringCancellation: Bool) async -> Bool {
            let canceled = Mutex(false)
            return await withTaskCancellationHandler {
                await withCheckedContinuation { continuation in
                    writes.async { [input] in
                        let deadline = ContinuousClock.now + .milliseconds(Int(max(seconds, 0) * 1000))
                        var offset = 0
                        let ok = line.withUnsafeBytes { buffer -> Bool in
                            while offset < buffer.count {
                                if canceled.withLock({ $0 }) || ContinuousClock.now >= deadline { return false }
                                let wrote = Darwin.write(input, buffer.baseAddress! + offset, buffer.count - offset)
                                if wrote >= 0 {
                                    offset += wrote
                                } else if errno == EAGAIN || errno == EINTR {
                                    var descriptor = pollfd(fd: input, events: Int16(POLLOUT), revents: 0)
                                    _ = poll(&descriptor, 1, 50)
                                } else {
                                    return false
                                }
                            }
                            return true
                        }
                        continuation.resume(returning: ok)
                    }
                }
            } onCancel: {
                if !ignoringCancellation { canceled.withLock { $0 = true } }
            }
        }

        func nextEvent(within seconds: Double) async -> ProgramEvent { await events.next(within: seconds) }

        func waitForExit(within seconds: Double) async -> ProgramExit? {
            let deadline = ContinuousClock.now + .milliseconds(Int(max(seconds, 0) * 1000))
            while true {
                let done = state.withLock { state -> ProgramExit? in
                    guard var exit = state.exit else { return nil }
                    if !state.finishedReading {
                        // A straggler that holds the pipes cannot keep the run from ending: after a short grace the
                        // readers are told to let go (decision 970).
                        guard let at = state.exitedAt,
                            at.duration(to: .now) > .milliseconds(Int(Self.pipeGraceSeconds * 1000))
                        else { return nil }
                        state.abandoned = true
                    }
                    exit.standardError = state.standardError
                    return exit
                }
                if let done { return done }
                if ContinuousClock.now >= deadline { return nil }
                // Not `Task.sleep`, which throws at once in a canceled task and would make this a hot loop.
                await withCheckedContinuation { continuation in
                    DispatchQueue.global().asyncAfter(deadline: .now() + .milliseconds(20)) { continuation.resume() }
                }
            }
        }

        func terminate() { signalGroup(SIGTERM) }
        func kill() { signalGroup(SIGKILL) }

        /// A signal to the program's process group, unless the leader is already reaped: its pid may belong to
        /// another group by then. `ESRCH` and `EPERM` (a zombie group) are not errors.
        private func signalGroup(_ signal: Int32) {
            guard !state.withLock({ $0.reaped }) else { return }
            _ = Darwin.kill(-pid, signal)
        }

        // MARK: Threads

        private func startReaders(output: Int32, errors: Int32) {
            let events = events
            let maximum = ProgramProtocol.maximumLine
            Thread.detachNewThread { [self] in
                var buffer = LineBuffer(maximumLine: maximum)
                var chunk = [UInt8](repeating: 0, count: 64 * 1024)
                reading: while let count = readChunk(output, &chunk) {
                    for item in buffer.append(Data(chunk[0..<count])) {
                        switch item {
                        case .line(let data):
                            // A full queue makes the reader wait, the pipe fills and the program blocks in its write.
                            while !events.hasRoom(for: data.count) {
                                if state.withLock({ $0.abandoned }) { break reading }
                                Thread.sleep(forTimeInterval: 0.005)
                            }
                            events.push(.line(data))
                        case .tooLong: events.push(.lineTooLong)
                        }
                    }
                }
                Darwin.close(output)
                events.push(.closed)
                readerFinished()
            }
            Thread.detachNewThread { [self] in
                var chunk = [UInt8](repeating: 0, count: 16 * 1024)
                while let count = readChunk(errors, &chunk) {
                    state.withLock { state in
                        let room = PluginCeilings.programErrorBytes - state.standardError.count
                        if room > 0 { state.standardError.append(contentsOf: chunk[0..<min(count, room)]) }
                    }
                }
                Darwin.close(errors)
                readerFinished()
            }
        }

        /// The next chunk of `descriptor`, polling so the read can be abandoned; `nil` at the end, on an error or when the
        /// program has exited and its pipes are being let go.
        private func readChunk(_ descriptor: Int32, _ chunk: inout [UInt8]) -> Int? {
            while true {
                if state.withLock({ $0.abandoned }) { return nil }
                var wait = pollfd(fd: descriptor, events: Int16(POLLIN), revents: 0)
                let ready = poll(&wait, 1, 100)
                if ready < 0 {
                    if errno == EINTR { continue }
                    return nil
                }
                if ready == 0 { continue }
                let count = Darwin.read(descriptor, &chunk, chunk.count)
                if count < 0 {
                    if errno == EINTR || errno == EAGAIN { continue }
                    return nil
                }
                return count > 0 ? count : nil
            }
        }

        /// One of the two output readers reached its end; when both have, standard error is complete.
        private func readerFinished() {
            state.withLock { state in
                state.readersDone += 1
                if state.readersDone == 2 { state.finishedReading = true }
            }
        }

        private func startWaiter() {
            Thread.detachNewThread { [self] in
                // Wait for the leader without reaping it, so its pid stays ours while the group is signaled (decision 970).
                var info = siginfo_t()
                while waitid(P_PID, id_t(pid), &info, WEXITED | WNOWAIT) < 0 {
                    if errno != EINTR { break }
                }
                _ = Darwin.kill(-pid, SIGKILL)
                for seen in state.withLock({ $0.seen }) where Self.isStillThe(seen) {
                    _ = Darwin.kill(seen.pid, SIGKILL)
                }
                var status: Int32 = 0
                while waitpid(pid, &status, 0) < 0 {
                    if errno != EINTR { break }
                }
                ProgramGroups.remove(pid)
                let exited = (status & 0x7F) == 0
                let signal = (status & 0x7F) != 0 && (status & 0x7F) != 0x7F ? (status & 0x7F) : nil
                state.withLock { state in
                    state.reaped = true
                    state.exitedAt = .now
                    state.exit = ProgramExit(
                        status: exited ? (status >> 8) & 0xFF : nil, signal: signal, limitHit: state.limitHit)
                }
            }
        }

        private func startMonitor() {
            Thread.detachNewThread { [self] in
                let started = ContinuousClock.now
                let wall = Duration.seconds(limits.wallSeconds)
                var tick = 0
                while !state.withLock({ $0.reaped }) {
                    Thread.sleep(forTimeInterval: 0.25)
                    tick += 1
                    let tree = Self.descendants(of: pid)
                    state.withLock { $0.seen.formUnion(tree) }
                    var hit: ProgramLimitHit?
                    let known = state.withLock { $0.seen }.filter(Self.isStillThe).map(\.pid)
                    if Self.residentBytes(of: known + tree.map(\.pid) + Self.groupMembers(pid)) > limits.memoryBytes {
                        hit = .memory
                    } else if tick % 4 == 0,
                        Self.measure(folder: scratch, stopAfterBytes: limits.scratchBytes).exceeds(
                            bytes: limits.scratchBytes, entries: PluginCeilings.programScratchEntries)
                    {
                        hit = .scratch
                    }
                    if let hit {
                        state.withLock { $0.limitHit = hit }
                        signalGroup(SIGKILL)
                        for seen in tree { _ = Darwin.kill(seen.pid, SIGKILL) }
                    } else if ContinuousClock.now - started > wall {
                        signalGroup(SIGKILL)
                        for seen in tree { _ = Darwin.kill(seen.pid, SIGKILL) }
                    }
                }
            }
        }

        // MARK: Measuring

        /// Every process below `root`, however deep, with its start time.
        static func descendants(of root: pid_t) -> Set<Seen> {
            var found: Set<Seen> = []
            var queue = [root]
            while let parent = queue.popLast() {
                // Unlike `proc_listpids`, `proc_listchildpids` answers with a count of pids, not bytes, and only a buffer
                // gives a true answer.
                var pids = [pid_t](repeating: 0, count: 1024)
                let count = proc_listchildpids(parent, &pids, Int32(pids.count * MemoryLayout<pid_t>.size))
                guard count > 0 else { continue }
                for child in pids.prefix(Int(min(count, 1024))) where child > 0 {
                    guard let seen = identify(child), found.insert(seen).inserted else { continue }
                    queue.append(child)
                }
            }
            return found
        }

        /// The pid with its start time, or `nil` when it is gone.
        static func identify(_ pid: pid_t) -> Seen? {
            var info = proc_bsdinfo()
            let got = proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, Int32(MemoryLayout<proc_bsdinfo>.size))
            guard got == Int32(MemoryLayout<proc_bsdinfo>.size) else { return nil }
            return Seen(pid: pid, seconds: info.pbi_start_tvsec, microseconds: info.pbi_start_tvusec)
        }

        /// Whether `seen` is still the process it was: the pid exists and started at the same time.
        static func isStillThe(_ seen: Seen) -> Bool { identify(seen.pid) == seen }

        static func groupMembers(_ group: pid_t) -> [pid_t] {
            let size = proc_listpids(UInt32(PROC_PGRP_ONLY), UInt32(group), nil, 0)
            guard size > 0 else { return [] }
            var pids = [pid_t](repeating: 0, count: Int(size) / MemoryLayout<pid_t>.size + 8)
            let written = proc_listpids(
                UInt32(PROC_PGRP_ONLY), UInt32(group), &pids, Int32(pids.count * MemoryLayout<pid_t>.size))
            guard written > 0 else { return [] }
            return pids.prefix(Int(written) / MemoryLayout<pid_t>.size).filter { $0 > 0 }
        }

        /// The resident memory of `pids` together, each counted once, in bytes.
        static func residentBytes(of pids: [pid_t]) -> Int64 {
            var total: Int64 = 0
            for pid in Set(pids) {
                var info = proc_taskinfo()
                let got = proc_pidinfo(pid, PROC_PIDTASKINFO, 0, &info, Int32(MemoryLayout<proc_taskinfo>.size))
                if got == Int32(MemoryLayout<proc_taskinfo>.size) { total += Int64(info.pti_resident_size) }
            }
            return total
        }

        /// The resident memory of every process in group `group`, in bytes.
        static func residentBytes(ofGroup group: pid_t) -> Int64 { residentBytes(of: groupMembers(group)) }

        struct Measure {
            var bytes: Int64
            var entries: Int
            func exceeds(bytes limit: Int64, entries entryLimit: Int) -> Bool { bytes > limit || entries > entryLimit }
        }

        /// The bytes of the files and the number of entries under `folder`, counted without following links, stopping
        /// early once a limit is passed so a huge tree is not walked to the end every second.
        static func measure(
            folder: String, stopAfterBytes: Int64 = .max, stopAfterEntries: Int = PluginCeilings.programScratchEntries
        ) -> Measure {
            guard
                let enumerator = FileManager.default.enumerator(
                    at: URL(fileURLWithPath: folder), includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey])
            else { return Measure(bytes: 0, entries: 0) }
            var measure = Measure(bytes: 0, entries: 0)
            for case let url as URL in enumerator {
                measure.entries += 1
                if let values = try? url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey]),
                    values.isRegularFile == true
                {
                    measure.bytes += Int64(values.fileSize ?? 0)
                }
                if measure.bytes > stopAfterBytes || measure.entries > stopAfterEntries { break }
            }
            return measure
        }

        /// The bytes of every file under `folder`.
        static func bytes(in folder: String) -> Int64 { measure(folder: folder).bytes }
    }
#endif
