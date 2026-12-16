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
    /// Never `/usr` whole, which holds `/usr/local` (decision 970).
    static let systemReadable = [
        "/usr/bin", "/usr/lib", "/usr/libexec", "/bin", "/System", "/private/var/db/timezone", "/private/var/select",
        "/private/etc/ssl",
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
        // The ancestors of each folder may be looked at, not listed or read: their metadata is what `realpath` and `getcwd`
        // need (decision 970).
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
        if !ancestorTerms.isEmpty {
            lines.append("(allow file-read-metadata \(ancestorTerms.joined(separator: " ")))")
        }
        lines += [
            "(allow file-write* (subpath \(scratch)) (literal \"/dev/null\"))",
            "(deny network*)", "",
        ]
        return lines.joined(separator: "\n")
    }

    /// The profile `sandbox-exec` is probed with: it allows what `/usr/bin/true` needs and nothing else.
    public static let probeProfile =
        "(version 1)\n(deny default)\n(import \"system.sb\")\n(allow process-exec* (literal \"/usr/bin/true\"))\n(deny network*)\n"

    /// The Homebrew keg an interpreter's real path lies in: `/opt/homebrew/Cellar/<formula>/<version>` or the same under
    /// `/usr/local`.
    static func keg(of realPath: String) -> String? {
        for root in ["/opt/homebrew/Cellar/", "/usr/local/Cellar/"] where realPath.hasPrefix(root) {
            let parts = realPath.dropFirst(root.count).split(separator: "/", omittingEmptySubsequences: false)
            guard parts.count >= 3, !parts[0].isEmpty, !parts[1].isEmpty, !parts[2].isEmpty else { return nil }
            return root + parts[0] + "/" + parts[1]
        }
        return nil
    }

    /// Whether an interpreter whose real path is `realPath` may be granted at all (decision 970): in `/bin` or `/usr/bin`,
    /// or in a Homebrew keg. Anything else, the home folder included, is refused.
    public static func isAllowedRealInterpreter(_ realPath: String) -> Bool {
        realPath.hasPrefix("/bin/") || realPath.hasPrefix("/usr/bin/") || keg(of: realPath) != nil
    }

    /// Whether a manifest may write `path` as its interpreter: an allowed real path, or a link Homebrew makes to one
    /// (`/opt/homebrew/bin`, `/opt/homebrew/opt`, and the same under `/usr/local`). Where the link leads is judged apart.
    public static func isAllowedInterpreterName(_ path: String) -> Bool {
        isAllowedRealInterpreter(path)
            || ["/opt/homebrew/bin/", "/opt/homebrew/opt/", "/usr/local/bin/", "/usr/local/opt/"].contains {
                path.hasPrefix($0)
            }
    }

    /// The one folder the profile grants beside the install folder for an interpreter whose real path is `realPath`: its
    /// Homebrew keg, and for one in `/bin` or `/usr/bin` nothing, since those are granted already.
    public static func interpreterPrefix(for realPath: String) -> String? { keg(of: realPath) }

    /// Every place a program may read beyond its own folder, for the install and check prompts (decision 970).
    public static func readableSummary(interpreterPrefix: String?) -> [String] {
        var places = [
            "/bin", "/usr/bin", "/usr/lib", "/usr/libexec", "/System", "system timezone and certificate files",
        ]
        if let interpreterPrefix {
            places.append("\(interpreterPrefix) (its interpreter's Homebrew folder, which it may also run)")
        }
        return places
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
