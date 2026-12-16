import Foundation

/// The sandbox profile and environment of a program run, generated per run with absolute paths (decisions 960 and 963).
/// Pure text: nothing here starts a process. Deny by default; read and execute the plugin's folder and the system's;
/// write the scratch folder alone; no network at all.
public enum ProgramSandboxProfile {
    public enum ProfileError: Error, Sendable, Equatable, CustomStringConvertible {
        case notAbsolute(String)
        case unprintable(String)

        public var description: String {
            switch self {
            case .notAbsolute(let path): "\(path) is not an absolute path."
            case .unprintable(let path): "\(path) holds a control character the profile cannot carry."
            }
        }
    }

    /// The system folders a program may execute from and read.
    static let systemExecutable = ["/bin", "/usr/bin", "/usr/lib", "/usr/libexec"]
    static let systemReadable = [
        "/usr", "/bin", "/System", "/Library/Developer/CommandLineTools", "/private/var/db/timezone",
        "/private/var/select", "/private/etc/ssl",
    ]
    static let literalReadable = ["/dev/null", "/dev/urandom", "/"]

    /// The profile's text. `interpreterPrefix` is `interpreterPrefix(for:)` of the manifest's interpreter.
    public static func make(
        installFolder: String, scratchFolder: String, interpreterPrefix: String?
    ) throws(ProfileError) -> String {
        let install = try quoted(installFolder)
        let scratch = try quoted(scratchFolder)
        var executable = ["(subpath \(install))"] + systemExecutable.map { "(subpath \"\($0)\")" }
        var readable = ["(subpath \(install))", "(subpath \(scratch))"] + systemReadable.map { "(subpath \"\($0)\")" }
        readable += literalReadable.map { "(literal \"\($0)\")" }
        var prefixes = [installFolder, scratchFolder]
        if let prefix = interpreterPrefix {
            let quotedPrefix = try quoted(prefix)
            executable.append("(subpath \(quotedPrefix))")
            readable.append("(subpath \(quotedPrefix))")
            prefixes.append(prefix)
        }
        // The ancestors of each folder are readable by name alone, which `realpath` and `getcwd` need.
        var ancestors: [String] = []
        for path in prefixes {
            var current = ""
            for part in path.split(separator: "/").dropLast() {
                current += "/" + part
                if !ancestors.contains(current) { ancestors.append(current) }
            }
        }
        var ancestorTerms: [String] = []
        for ancestor in ancestors { ancestorTerms.append("(literal \(try quoted(ancestor)))") }
        var lines = [
            "(version 1)", "(deny default)", "(import \"system.sb\")",
            "(allow process-exec* \(executable.joined(separator: " ")))", "(allow process-fork)",
            "(allow file-read* \(readable.joined(separator: " ")))",
        ]
        if !ancestorTerms.isEmpty { lines.append("(allow file-read* \(ancestorTerms.joined(separator: " ")))") }
        lines += [
            "(allow file-write* (subpath \(scratch)) (literal \"/dev/null\"))",
            "(deny network*)", "",
        ]
        return lines.joined(separator: "\n")
    }

    /// The profile `sandbox-exec` is probed with: it allows what `/usr/bin/true` needs and nothing else.
    public static let probeProfile =
        "(version 1)\n(deny default)\n(import \"system.sb\")\n(allow process-exec* (literal \"/usr/bin/true\"))\n(deny network*)\n"

    /// The folder the profile grants beside the install folder for an interpreter outside the system's folders: the
    /// folder above its `bin`, else its own folder, and for the Command Line Tools their whole folder, whose
    /// interpreters keep their libraries beside `usr`. `nil` for an interpreter the system folders already cover, and for
    /// a path whose folder would be too broad (fewer than two parts), which is granted as the file alone.
    public static func interpreterPrefix(for interpreter: String) -> String? {
        let parts = interpreter.split(separator: "/").map(String.init)
        guard parts.count >= 2 else { return nil }
        if systemExecutable.contains(where: { interpreter.hasPrefix($0 + "/") }) { return nil }
        let clt = "/Library/Developer/CommandLineTools"
        if interpreter.hasPrefix(clt + "/") { return clt }
        let folder = Array(parts.dropLast())
        let candidate = folder.last == "bin" ? Array(folder.dropLast()) : folder
        guard candidate.count >= 2 else { return folder.count >= 2 ? "/" + folder.joined(separator: "/") : nil }
        return "/" + candidate.joined(separator: "/")
    }

    /// The program's environment: a short path, a language, the scratch folder as the temporary folder and a marker.
    /// No `HOME`, no user name, nothing inherited (decision 963).
    public static func environment(scratchFolder: String) -> [String: String] {
        ["PATH": "/usr/bin:/bin", "LANG": "en_US.UTF-8", "TMPDIR": scratchFolder, "DRAWING_ROOM_PLUGIN": "1"]
    }

    /// `path` as a profile string: absolute, no control character, `\` and `"` escaped.
    static func quoted(_ path: String) throws(ProfileError) -> String {
        guard path.hasPrefix("/") else { throw .notAbsolute(path) }
        guard !path.unicodeScalars.contains(where: { $0.value < 32 || $0.value == 127 }) else {
            throw .unprintable(path)
        }
        let escaped = path.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        return "\"\(escaped)\""
    }
}
