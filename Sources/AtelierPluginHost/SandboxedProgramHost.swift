#if os(macOS)
    import AtelierStudio
    import Darwin
    import Foundation

    /// The live host of tier-2 programs (decisions 960, 963 and 965): `sandbox-exec` over a profile the host generated,
    /// under `ulimit` caps set by a fixed `/bin/bash` trampoline, in its own process group, with an environment of its own
    /// and no inherited descriptor. This is the only code that starts a plugin's program; it starts nothing else, and no
    /// test names it except the owner's gated `OwnersSandboxTests`.
    public struct SandboxedProgramHost: PluginProgramHosting {
        static let sandboxExec = "/usr/bin/sandbox-exec"
        static let shell = "/bin/bash"
        /// `ulimit -f` counts 1,024-byte blocks in `/bin/bash`, which the trampoline names itself (decision 970).
        static func fileBlocks(_ bytes: Int64) -> Int64 { max(bytes / 1024, 1) }

        /// The trampoline: the limits as positional parameters, then the command, `exec`ed, so the program is the
        /// process the limits and the group belong to. Nothing the plugin supplies is ever part of this text.
        static let trampoline =
            "ulimit -t \"$1\" || exit 126; ulimit -f \"$2\" || exit 126; ulimit -n \"$3\" || exit 126; shift 3; exec \"$@\""

        public init() {}

        // MARK: The sandbox

        public func probeSandbox() async -> SandboxProbe {
            guard FileManager.default.isExecutableFile(atPath: Self.sandboxExec) else {
                return .unavailable("\(Self.sandboxExec) is not here")
            }
            let folder = FileManager.default.temporaryDirectory
                .appending(path: "drawing-room-probe-\(UUID().uuidString)", directoryHint: .isDirectory)
            do {
                try FileManager.default.createDirectory(
                    at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
                defer { try? FileManager.default.removeItem(at: folder) }
                let profile = folder.appending(path: "probe.sb")
                try Data(ProgramSandboxProfile.probeProfile.utf8).write(to: profile)
                let result = Self.run(Self.sandboxExec, ["-f", profile.path, "/usr/bin/true"], timeout: 10)
                if result.status == 0 { return .available }
                return .unavailable(
                    "sandbox-exec exited with \(result.status.map(String.init) ?? "no status") on a probe")
            } catch {
                return .unavailable("the probe could not be set up")
            }
        }

        // MARK: Quarantine and signature

        public func clearQuarantine(in folder: URL) throws(PluginInstallError) {
            do { try QuarantineClearing.clear(in: folder) } catch {
                throw .unwritable(path: folder.lastPathComponent, reason: "the quarantine mark could not be cleared")
            }
        }

        public func signature(of file: URL) async -> ProgramSignature {
            let result = Self.run("/usr/bin/codesign", ["--verify", "--strict", "--", file.path], timeout: 30)
            if result.status == 0 { return .valid }
            let text = result.errorText
            if text.contains("not signed at all") { return .unsigned }
            return .invalid(
                String(text.split(whereSeparator: \.isNewline).first.map(String.init) ?? "codesign failed").prefix(200)
                    .description)
        }

        // MARK: Starting a program

        public func launch(_ launch: ProgramLaunch) async throws(ProgramLaunchError) -> any ProgramProcess {
            let scratch = URL(fileURLWithPath: launch.scratchFolder)
            let profile = scratch.deletingLastPathComponent().appending(path: "profile.sb")
            do {
                try Data(launch.profile.utf8).write(to: profile)
                try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: profile.path)
            } catch {
                throw .failed("the sandbox profile could not be written")
            }
            let limits = launch.limits
            let arguments =
                [
                    "bash", "-c", Self.trampoline, "bash", String(limits.cpuSeconds),
                    String(Self.fileBlocks(limits.fileBytes)),
                    String(limits.openFiles), Self.sandboxExec, "-f", profile.path, launch.executable,
                ] + launch.arguments
            var input: [Int32] = [0, 0]
            var output: [Int32] = [0, 0]
            var errors: [Int32] = [0, 0]
            guard pipe(&input) == 0 else { throw .failed("the program's pipes could not be made") }
            guard pipe(&output) == 0 else {
                for descriptor in input { Darwin.close(descriptor) }
                throw .failed("the program's pipes could not be made")
            }
            guard pipe(&errors) == 0 else {
                for descriptor in input + output { Darwin.close(descriptor) }
                throw .failed("the program's pipes could not be made")
            }
            var actions: posix_spawn_file_actions_t?
            var attributes: posix_spawnattr_t?
            posix_spawn_file_actions_init(&actions)
            posix_spawnattr_init(&attributes)
            defer {
                posix_spawn_file_actions_destroy(&actions)
                posix_spawnattr_destroy(&attributes)
            }
            posix_spawn_file_actions_adddup2(&actions, input[0], 0)
            posix_spawn_file_actions_adddup2(&actions, output[1], 1)
            posix_spawn_file_actions_adddup2(&actions, errors[1], 2)
            posix_spawn_file_actions_addchdir(&actions, launch.scratchFolder)
            // Every signal back to its default and none blocked: an ignored signal or a blocked one is inherited across
            // `exec`, and a program that cannot be terminated is not one the host can end (decision 963).
            var defaults = sigset_t()
            sigfillset(&defaults)
            var none = sigset_t()
            sigemptyset(&none)
            posix_spawnattr_setsigdefault(&attributes, &defaults)
            posix_spawnattr_setsigmask(&attributes, &none)
            posix_spawnattr_setflags(
                &attributes,
                Int16(
                    POSIX_SPAWN_SETPGROUP | POSIX_SPAWN_CLOEXEC_DEFAULT | POSIX_SPAWN_SETSIGDEF | POSIX_SPAWN_SETSIGMASK
                ))
            posix_spawnattr_setpgroup(&attributes, 0)
            let environment = launch.environment.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }
            var pid: pid_t = 0
            let cArguments = arguments.map { strdup($0) } + [nil]
            let cEnvironment = environment.map { strdup($0) } + [nil]
            defer {
                for pointer in cArguments { free(pointer) }
                for pointer in cEnvironment { free(pointer) }
            }
            let status = posix_spawn(&pid, Self.shell, &actions, &attributes, cArguments, cEnvironment)
            for descriptor in [input[0], output[1], errors[1]] { Darwin.close(descriptor) }
            guard status == 0 else {
                for descriptor in [input[1], output[0], errors[0]] { Darwin.close(descriptor) }
                throw .failed("the program could not be started (\(String(cString: strerror(status))))")
            }
            return RunningProgram(
                pid: pid, input: input[1], output: output[0], errors: errors[0], limits: limits,
                scratch: launch.scratchFolder)
        }

        // MARK: A short command

        struct Result {
            var status: Int32?
            var errorText: String
        }

        /// Runs a short host command (the probe's, `codesign`'s) with its output captured and a time limit. These are
        /// the host's own commands with fixed arguments, never a plugin's.
        static func run(_ path: String, _ arguments: [String], timeout: TimeInterval) -> Result {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: path)
            process.arguments = arguments
            process.environment = ["PATH": "/usr/bin:/bin", "LC_ALL": "C"]
            let errors = Pipe()
            process.standardError = errors
            process.standardOutput = FileHandle.nullDevice
            process.standardInput = FileHandle.nullDevice
            do { try process.run() } catch { return Result(status: nil, errorText: "could not start") }
            let timer = DispatchWorkItem { if process.isRunning { process.terminate() } }
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: timer)
            let data = errors.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            timer.cancel()
            return Result(
                status: process.terminationReason == .exit ? process.terminationStatus : nil,
                errorText: String(decoding: data.prefix(4096), as: UTF8.self))
        }
    }

    /// Removes `com.apple.quarantine` from a folder's files and folders (decision 964). A file that is read-only is made
    /// writable for the moment and put back, since setting an attribute needs write access.
    enum QuarantineClearing {
        static let attribute = "com.apple.quarantine"

        static func clear(in folder: URL) throws {
            var paths = [folder.path]
            if let enumerator = FileManager.default.enumerator(atPath: folder.path) {
                for case let relative as String in enumerator { paths.append(folder.appending(path: relative).path) }
            }
            for path in paths { try remove(from: path) }
        }

        private static func remove(from path: String) throws {
            if removexattr(path, attribute, XATTR_NOFOLLOW) == 0 || errno == ENOATTR { return }
            guard errno == EACCES || errno == EPERM else { throw CocoaError(.fileWriteNoPermission) }
            var info = stat()
            guard lstat(path, &info) == 0 else { throw CocoaError(.fileReadNoSuchFile) }
            let mode = info.st_mode & 0o7777
            guard chmod(path, mode | 0o200) == 0 else { throw CocoaError(.fileWriteNoPermission) }
            defer { _ = chmod(path, mode) }
            if removexattr(path, attribute, XATTR_NOFOLLOW) != 0, errno != ENOATTR {
                throw CocoaError(.fileWriteNoPermission)
            }
        }
    }
#endif
