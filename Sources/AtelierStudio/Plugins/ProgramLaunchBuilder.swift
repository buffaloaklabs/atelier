import AtelierCore
import Foundation

/// Everything a program run needs before it starts (decisions 960 and 963), shared by `PluginRunner` and `PluginCheck`:
/// the sandbox probed, the program's files and signature checked, a run folder made for its scratch space, the profile
/// and the environment built. Starts no process: the caller hands the launch to the seam.
public struct PreparedProgram: Sendable {
    public var launch: ProgramLaunch
    /// The folder holding the scratch folder, which `cleanUp` removes.
    public var runFolder: URL

    public func cleanUp() { try? FileManager.default.removeItem(at: runFolder) }
}

public enum ProgramLaunchBuilder {
    /// The launch for the program of `manifest` in `folder` (the plugin's read-only copy, or a folder being checked). Never
    /// unconfined: an unavailable sandbox, a file the program lacks or a compiled program with no valid signature throws.
    public static func make(
        manifest: PluginManifest, folder: URL, host: any PluginProgramHosting
    ) async throws(PluginRunError) -> PreparedProgram {
        guard let program = manifest.program else { throw .programRefused("the manifest names no program") }
        if case .unavailable(let why) = await host.probeSandbox() { throw .sandboxUnavailable(why) }
        let problems = ProgramFiles.findings(for: manifest, in: folder).filter { $0.severity == .error }
        if !problems.isEmpty { throw .programRefused(problems.map(\.description).joined(separator: "; ")) }
        let install = ProgramFiles.realPath(of: folder)
        // Resolved once: this value is judged, granted and executed (decision 977).
        let interpreter = program.interpreter.map { ProgramFiles.realPath(of: URL(fileURLWithPath: $0)).path }
        if let interpreter, !ProgramSandboxProfile.isAllowedRealInterpreter(interpreter) {
            throw .programRefused("\(interpreter) is not in /bin, /usr/bin or a Homebrew keg")
        }
        let executable = install.appending(path: program.executable)
        if program.interpreter == nil {
            switch await host.signature(of: executable) {
            case .valid: break
            case .unsigned: throw .programRefused("the compiled program is not signed, not even ad hoc")
            case .invalid(let why): throw .programRefused("the compiled program's signature is not valid: \(why)")
            }
        }
        let runFolder = FileManager.default.temporaryDirectory
            .appending(path: "drawing-room-run-\(UUID().uuidString)", directoryHint: .isDirectory)
        let scratch: URL
        do {
            try FileManager.default.createDirectory(
                at: runFolder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            scratch = ProgramFiles.realPath(of: runFolder).appending(path: "scratch", directoryHint: .isDirectory)
            try FileManager.default.createDirectory(
                at: scratch, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        } catch {
            try? FileManager.default.removeItem(at: runFolder)
            throw .storeFailed("the program's scratch folder could not be made")
        }
        do {
            let profile = try ProgramSandboxProfile.make(
                installFolder: install.path, scratchFolder: scratch.path,
                interpreterPrefix: interpreter.flatMap(ProgramSandboxProfile.interpreterPrefix(for:)))
            let launch = ProgramLaunch(
                executable: interpreter ?? executable.path,
                arguments: program.interpreter == nil ? [] : [executable.path], installFolder: install.path,
                scratchFolder: scratch.path, profile: profile,
                environment: ProgramSandboxProfile.environment(scratchFolder: scratch.path), limits: ProgramLimits())
            return PreparedProgram(launch: launch, runFolder: runFolder)
        } catch {
            try? FileManager.default.removeItem(at: runFolder)
            throw .programRefused(error.description)
        }
    }
}
