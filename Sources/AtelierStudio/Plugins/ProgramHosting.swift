import Foundation

/// What a tier-2 program may use (decision 963). The host enforces each; the manifest may only ask for a shorter run.
public struct ProgramLimits: Sendable, Equatable {
    public var cpuSeconds: Int
    public var fileBytes: Int64
    public var openFiles: Int
    /// The resident memory of the program and its children together.
    public var memoryBytes: Int64
    /// The bytes the scratch folder may hold.
    public var scratchBytes: Int64
    /// The longest the program may live, in seconds: the session's own timers come first, and this is the host's backstop
    /// for a program the session cannot reach (a write that never returns).
    public var wallSeconds: Int

    public init(
        cpuSeconds: Int = PluginCeilings.programCPUSeconds, fileBytes: Int64 = PluginCeilings.programFileBytes,
        openFiles: Int = PluginCeilings.programOpenFiles, memoryBytes: Int64 = PluginCeilings.programMemoryBytes,
        scratchBytes: Int64 = PluginCeilings.programScratchBytes,
        wallSeconds: Int = Int(PluginCeilings.maxRunSeconds) + 60
    ) {
        self.wallSeconds = wallSeconds
        self.cpuSeconds = cpuSeconds
        self.fileBytes = fileBytes
        self.openFiles = openFiles
        self.memoryBytes = memoryBytes
        self.scratchBytes = scratchBytes
    }
}

/// Everything the live host needs to start one program (decision 963): what to execute, under which profile, with which
/// environment, in which folders. The host starts nothing else.
public struct ProgramLaunch: Sendable, Equatable {
    /// The file executed: the interpreter, or the program itself.
    public var executable: String
    /// The program's own arguments: the script's path for an interpreter, none for a binary.
    public var arguments: [String]
    /// The plugin's read-only copy, symlinks resolved.
    public var installFolder: String
    /// A fresh folder the program may write, which is its working directory and is removed after the run.
    public var scratchFolder: String
    /// The sandbox profile, generated for this run.
    public var profile: String
    public var environment: [String: String]
    public var limits: ProgramLimits

    public init(
        executable: String, arguments: [String], installFolder: String, scratchFolder: String, profile: String,
        environment: [String: String], limits: ProgramLimits
    ) {
        self.executable = executable
        self.arguments = arguments
        self.installFolder = installFolder
        self.scratchFolder = scratchFolder
        self.profile = profile
        self.environment = environment
        self.limits = limits
    }
}

/// Whether the sandbox can run a program here. There is no unconfined fallback (decision 960).
public enum SandboxProbe: Sendable, Equatable {
    case available
    case unavailable(String)
}

/// Whether a compiled program carries a signature the system accepts, at least an ad hoc one.
public enum ProgramSignature: Sendable, Equatable {
    case valid
    case unsigned
    case invalid(String)
}

/// Why a program could not be started.
public enum ProgramLaunchError: Error, Sendable, Equatable, CustomStringConvertible {
    case sandboxUnavailable(String)
    case failed(String)

    public var description: String {
        switch self {
        case .sandboxUnavailable(let why): "The sandbox is not available, so a program plugin cannot run: \(why)"
        case .failed(let why): "The program could not be started: \(why)"
        }
    }
}

/// What a program's standard output did.
public enum ProgramEvent: Sendable, Equatable {
    /// One line, without its line feed, at most `ProgramProtocol.maximumLine` bytes.
    case line(Data)
    /// A line longer than the limit: the rest of it was discarded.
    case lineTooLong
    /// Standard output ended.
    case closed
    /// The program wrote faster than the host reads and its output was cut off: the run ends incomplete.
    case overflow
    /// Nothing came within the time asked for.
    case silent
}

/// A limit the host's monitor ended the program for.
public enum ProgramLimitHit: String, Sendable, Equatable {
    case memory, scratch
}

/// How a program ended, with what it said on standard error (bounded, unredacted: the session redacts it).
public struct ProgramExit: Sendable, Equatable {
    public var status: Int32?
    public var signal: Int32?
    public var limitHit: ProgramLimitHit?
    public var standardError: Data

    public init(
        status: Int32? = 0, signal: Int32? = nil, limitHit: ProgramLimitHit? = nil, standardError: Data = Data()
    ) {
        self.status = status
        self.signal = signal
        self.limitHit = limitHit
        self.standardError = standardError
    }

    public var exitedCleanly: Bool { status == 0 && signal == nil && limitHit == nil }
}

/// A running program (decision 965).
public protocol ProgramProcess: Sendable {
    /// Writes `line`, which already ends in a line feed, to the program's standard input within `seconds`; false when it
    /// is closed, the time passes (the program does not read) or the task is canceled (decision 970), unless `ignoringCancellation`, which the last `cancel` or
    /// `shutdown` line is written with so an interrupted run still tells the program (decision 977).
    func write(_ line: Data, within seconds: Double, ignoringCancellation: Bool) async -> Bool
    /// The next thing the program wrote, or `.silent` when nothing came in `seconds`, and at once when the task is
    /// canceled.
    func nextEvent(within seconds: Double) async -> ProgramEvent
    /// The exit, or `nil` when the program is still running after `seconds`.
    func waitForExit(within seconds: Double) async -> ProgramExit?
    /// SIGTERM to the program's process group.
    func terminate()
    /// SIGKILL to the program's process group.
    func kill()
}

/// The seam every program runs behind (decision 965): `SandboxedProgramHost` in `AtelierPluginHost` is the only live one,
/// and every test binds `StandInProgramHost`. Nothing in `AtelierStudio` starts a process.
public protocol PluginProgramHosting: Sendable {
    /// Whether `sandbox-exec` can confine a program here, by running it over a minimal profile. Runs no plugin.
    func probeSandbox() async -> SandboxProbe
    /// Removes `com.apple.quarantine` from every file of `folder`, the host's own copy, which the owner accepted.
    func clearQuarantine(in folder: URL) throws(PluginInstallError)
    /// Whether `file` carries a valid signature.
    func signature(of file: URL) async -> ProgramSignature
    /// Starts the program under the sandbox and the limits.
    func launch(_ launch: ProgramLaunch) async throws(ProgramLaunchError) -> any ProgramProcess
}
