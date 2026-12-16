import AtelierCore
import Foundation

/// What a program's files must be (decision 960): the executable exists and is a plain file; a compiled one (no
/// interpreter) is Mach-O; an interpreter is a plain file that is its own real path. Reads files only.
public enum ProgramFiles {
    /// The findings for the program in `folder` (the plugin's folder, staged or installed).
    public static func findings(for manifest: PluginManifest, in folder: URL) -> [ManifestFinding] {
        guard manifest.tier == 2, let program = manifest.program,
            PluginManifestValidator.isInsideRelative(program.executable)
        else { return [] }
        var found: [ManifestFinding] = []
        func error(_ path: String, _ message: String) {
            found.append(ManifestFinding(severity: .error, path: path, message: message))
        }
        let file = folder.appending(path: program.executable)
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: file.path, isDirectory: &isDirectory), !isDirectory.boolValue
        else {
            error("/program/executable", "names no file in the plugin's folder")
            return found
        }
        if program.interpreter == nil, !isMachO(file) {
            error(
                "/program/executable", "has no interpreter and is not a compiled program (Mach-O); name an interpreter")
        }
        if let interpreter = program.interpreter, PluginManifestValidator.isNormalizedAbsolute(interpreter) {
            if let problem = interpreterProblem(interpreter) { error("/program/interpreter", problem) }
        }
        return found
    }

    /// Why `interpreter` may not run a program; `nil` when it may (decision 970). It must be written as an allowed name,
    /// be a regular file, and resolve (every link followed) to a real path in `/bin`, `/usr/bin` or a Homebrew keg.
    public static func interpreterProblem(_ interpreter: String) -> String? {
        guard ProgramSandboxProfile.isAllowedInterpreterName(interpreter) else {
            return "\(interpreter) is not in /bin, /usr/bin or a Homebrew folder, the only places an interpreter may be"
        }
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: interpreter, isDirectory: &isDirectory), !isDirectory.boolValue
        else { return "\(interpreter) is not a file on this Mac" }
        let real = realPath(of: URL(fileURLWithPath: interpreter)).path
        guard ProgramSandboxProfile.isAllowedRealInterpreter(real) else {
            return "\(interpreter) leads to \(real), which is not in /bin, /usr/bin or a Homebrew keg"
        }
        if PluginManifestValidator.shimInterpreters.contains(real) {
            return "\(real) is a shim that needs Xcode's tools"
        }
        return nil
    }

    /// `url` with every link resolved, as `realpath` does it: the profile's paths must be the real ones the sandbox
    /// matches, and `URL.resolvingSymlinksInPath` strips a leading `/private`, which would name a link instead. A path
    /// that does not exist is returned as written.
    public static func realPath(of url: URL) -> URL {
        guard let resolved = realpath(url.path, nil) else { return url }
        defer { free(resolved) }
        return URL(fileURLWithPath: String(cString: resolved))
    }

    /// Whether the first bytes of `file` are a Mach-O or universal binary's magic number.
    public static func isMachO(_ file: URL) -> Bool {
        guard let handle = try? FileHandle(forReadingFrom: file) else { return false }
        defer { try? handle.close() }
        guard let head = try? handle.read(upToCount: 4), head.count == 4 else { return false }
        let magic = [UInt8](head)
        let known: [[UInt8]] = [
            [0xFE, 0xED, 0xFA, 0xCE], [0xFE, 0xED, 0xFA, 0xCF], [0xCE, 0xFA, 0xED, 0xFE], [0xCF, 0xFA, 0xED, 0xFE],
            [0xCA, 0xFE, 0xBA, 0xBE], [0xBE, 0xBA, 0xFE, 0xCA],
        ]
        return known.contains(magic)
    }
}
