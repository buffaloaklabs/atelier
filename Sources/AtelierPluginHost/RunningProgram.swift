#if os(macOS)
    import AtelierStudio
    import Darwin
    import Foundation
    import Synchronization

    /// One program the host started (decisions 963 and 965): its three pipes, its process group, a thread for each
    /// output, one that waits for its exit and one that watches its memory and scratch folder. Every method is safe from
    /// any task; the program is ended by group signals, so its children go with it.
    final class RunningProgram: ProgramProcess, Sendable {
        private struct State {
            var exit: ProgramExit?
            var limitHit: ProgramLimitHit?
            var standardError = Data()
            var finishedReading = false
            var readersDone = 0
        }

        private let pid: pid_t
        private let input: Int32
        private let events = EventQueue()
        private let state = Mutex(State())
        private let writes = DispatchQueue(label: "drawing-room.program.stdin")
        private let limits: ProgramLimits
        private let scratch: String

        /// Starts the readers, the waiter and the monitor over a program already spawned.
        init(pid: pid_t, input: Int32, output: Int32, errors: Int32, limits: ProgramLimits, scratch: String) {
            self.pid = pid
            self.input = input
            self.limits = limits
            self.scratch = scratch
            _ = fcntl(input, F_SETNOSIGPIPE, 1)
            startReaders(output: output, errors: errors)
            startWaiter()
            startMonitor()
        }

        deinit {
            // Closed here and nowhere else, so a late write can never reach a descriptor number another file reused.
            Darwin.close(input)
        }

        // MARK: ProgramProcess

        func write(_ line: Data) async -> Bool {
            await withCheckedContinuation { continuation in
                writes.async { [input] in
                    var offset = 0
                    let ok = line.withUnsafeBytes { buffer -> Bool in
                        while offset < buffer.count {
                            let wrote = Darwin.write(input, buffer.baseAddress! + offset, buffer.count - offset)
                            if wrote < 0 {
                                if errno == EINTR { continue }
                                return false
                            }
                            offset += wrote
                        }
                        return true
                    }
                    continuation.resume(returning: ok)
                }
            }
        }

        func nextEvent(within seconds: Double) async -> ProgramEvent { await events.next(within: seconds) }

        func waitForExit(within seconds: Double) async -> ProgramExit? {
            let deadline = ContinuousClock.now + .seconds(max(seconds, 0))
            while true {
                let done = state.withLock { state -> ProgramExit? in
                    guard var exit = state.exit, state.finishedReading else { return nil }
                    exit.standardError = state.standardError
                    return exit
                }
                if let done { return done }
                if ContinuousClock.now >= deadline { return nil }
                try? await Task.sleep(for: .milliseconds(20))
            }
        }

        func terminate() { signalGroup(SIGTERM) }
        func kill() { signalGroup(SIGKILL) }

        /// A signal to the program's process group. `ESRCH` (gone) and `EPERM` (a zombie group) are not errors.
        private func signalGroup(_ signal: Int32) {
            _ = Darwin.kill(-pid, signal)
        }

        // MARK: Threads

        private func startReaders(output: Int32, errors: Int32) {
            let events = events
            let maximum = ProgramProtocol.maximumLine
            Thread.detachNewThread { [self] in
                var buffer = LineBuffer(maximumLine: maximum)
                var chunk = [UInt8](repeating: 0, count: 64 * 1024)
                while true {
                    let count = Darwin.read(output, &chunk, chunk.count)
                    if count < 0, errno == EINTR { continue }
                    if count <= 0 { break }
                    for item in buffer.append(Data(chunk[0..<count])) {
                        switch item {
                        case .line(let data): events.push(.line(data))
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
                while true {
                    let count = Darwin.read(errors, &chunk, chunk.count)
                    if count < 0, errno == EINTR { continue }
                    if count <= 0 { break }
                    state.withLock { state in
                        let room = PluginCeilings.programErrorBytes - state.standardError.count
                        if room > 0 { state.standardError.append(contentsOf: chunk[0..<min(count, room)]) }
                    }
                }
                Darwin.close(errors)
                readerFinished()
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
                var status: Int32 = 0
                while waitpid(pid, &status, 0) < 0 {
                    if errno != EINTR { break }
                }
                // Anything the program left running in its group goes with it.
                _ = Darwin.kill(-pid, SIGKILL)
                let exited = (status & 0x7F) == 0
                let signal = (status & 0x7F) != 0 && (status & 0x7F) != 0x7F ? (status & 0x7F) : nil
                state.withLock { state in
                    state.exit = ProgramExit(
                        status: exited ? (status >> 8) & 0xFF : nil, signal: signal, limitHit: state.limitHit)
                }
            }
        }

        private func startMonitor() {
            Thread.detachNewThread { [self] in
                let started = ContinuousClock.now
                let wall = Duration.seconds(limits.wallSeconds)
                while state.withLock({ $0.exit }) == nil {
                    Thread.sleep(forTimeInterval: 1)
                    var hit: ProgramLimitHit?
                    if Self.residentBytes(ofGroup: pid) > limits.memoryBytes {
                        hit = .memory
                    } else if Self.bytes(in: scratch) > limits.scratchBytes {
                        hit = .scratch
                    }
                    if let hit {
                        state.withLock { $0.limitHit = hit }
                        signalGroup(SIGKILL)
                    } else if ContinuousClock.now - started > wall {
                        signalGroup(SIGKILL)
                    }
                }
            }
        }

        // MARK: Measuring

        /// The resident memory of every process in group `group`, in bytes.
        static func residentBytes(ofGroup group: pid_t) -> Int64 {
            let size = proc_listpids(UInt32(PROC_PGRP_ONLY), UInt32(group), nil, 0)
            guard size > 0 else { return 0 }
            var pids = [pid_t](repeating: 0, count: Int(size) / MemoryLayout<pid_t>.size + 8)
            let written = proc_listpids(
                UInt32(PROC_PGRP_ONLY), UInt32(group), &pids, Int32(pids.count * MemoryLayout<pid_t>.size))
            guard written > 0 else { return 0 }
            var total: Int64 = 0
            for pid in pids.prefix(Int(written) / MemoryLayout<pid_t>.size) where pid > 0 {
                var info = proc_taskinfo()
                let got = proc_pidinfo(pid, PROC_PIDTASKINFO, 0, &info, Int32(MemoryLayout<proc_taskinfo>.size))
                if got == Int32(MemoryLayout<proc_taskinfo>.size) { total += Int64(info.pti_resident_size) }
            }
            return total
        }

        /// The bytes of every file under `folder`, counted without following links.
        static func bytes(in folder: String) -> Int64 {
            guard
                let enumerator = FileManager.default.enumerator(
                    at: URL(fileURLWithPath: folder), includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey])
            else { return 0 }
            var total: Int64 = 0
            for case let url as URL in enumerator {
                if let values = try? url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey]),
                    values.isRegularFile == true
                {
                    total += Int64(values.fileSize ?? 0)
                }
            }
            return total
        }
    }
#endif
