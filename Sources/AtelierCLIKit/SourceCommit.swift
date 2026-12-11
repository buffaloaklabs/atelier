import AtelierUSD
import Foundation

/// The commit the running CLI was built from, when that can be known, for an eval run to record with its prompt.
///
/// SwiftPM gives a build no way to carry its commit, so this asks `git` about the source tree the CLI was compiled from
/// (found from this file's compile-time path) and trusts the answer only when the tree cannot have changed since the
/// build: no uncommitted change to a tracked file, and no file under `Sources/`, nor `Package.swift` or
/// `Package.resolved`, modified after the executable. A revert or a checkout after the build writes files, so it makes
/// the commit unknown rather than wrong. A copy of the executable made after the tree changed can still fool it; the
/// run's stored prompt text is the record to trust.
enum SourceCommit {
    /// The commit, or nil when it cannot be known.
    static func current() -> String? {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent()
        guard FileManager.default.fileExists(atPath: root.appending(path: "Package.swift").path) else { return nil }
        let head = git(["rev-parse", "HEAD"], in: root)
        let status = git(["status", "--porcelain", "--untracked-files=no"], in: root)
        let executable = Bundle.main.executableURL
        let builtAt = executable.flatMap { modificationDate($0) }
        return resolve(
            head: head, treeClean: status?.isEmpty == true, newestSourceChange: newestChange(under: root),
            builtAt: builtAt)
    }

    /// `head` when the tree is clean and nothing in it changed after `builtAt`; otherwise nil.
    static func resolve(head: String?, treeClean: Bool, newestSourceChange: Date?, builtAt: Date?) -> String? {
        guard let head, !head.isEmpty, treeClean, let newestSourceChange, let builtAt,
            newestSourceChange <= builtAt
        else { return nil }
        return head
    }

    /// The latest modification of any file under `Sources/`, `Package.swift` and `Package.resolved` in `root`.
    private static func newestChange(under root: URL) -> Date? {
        var dates = [root.appending(path: "Package.swift"), root.appending(path: "Package.resolved")]
            .compactMap(modificationDate)
        let sources = root.appending(path: "Sources")
        let enumerator = FileManager.default.enumerator(
            at: sources, includingPropertiesForKeys: [.contentModificationDateKey])
        while let url = enumerator?.nextObject() as? URL {
            if let date = modificationDate(url) { dates.append(date) }
        }
        return dates.max()
    }

    private static func modificationDate(_ url: URL) -> Date? {
        try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
    }

    /// The trimmed standard output of `git` with `arguments` in `directory`, or nil when it fails.
    private static func git(_ arguments: [String], in directory: URL) -> String? {
        let process = Process()
        process.executableURL = URL(filePath: "/usr/bin/git")
        process.arguments = ["-C", directory.path] + arguments
        let output = Pipe()
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        // USD's start writes the environment a launch reads; it is finished first (decision 651).
        USDEnvironment.prepare()
        do {
            try process.run()
        } catch {
            return nil
        }
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { return nil }
        return String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
