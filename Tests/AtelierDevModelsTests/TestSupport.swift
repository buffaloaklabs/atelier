#if os(macOS)
    import AtelierDevModels
    import Foundation
    import Synchronization

    /// Recorded CLI output under `Recorded/`, captured once from the real tools and scrubbed of IDs and paths.
    func recording(_ name: String) throws -> Data {
        guard let url = Bundle.module.url(forResource: name, withExtension: "jsonl", subdirectory: "Recorded") else {
            throw CocoaError(.fileNoSuchFile)
        }
        return try Data(contentsOf: url)
    }

    /// One call a `FakeSubprocess` received, with the files its working directory held at the time.
    struct SubprocessCall: Sendable {
        var executable: String
        var arguments: [String]
        var stdin: Data
        var workingDirectory: URL?
        var environment: [String: String]
        /// File name to contents, read while the call was running.
        var files: [String: Data]
    }

    /// A `SubprocessRunning` that returns canned output and records what it was asked to run.
    final class FakeSubprocess: SubprocessRunning {
        private let output: SubprocessOutput
        private let log = Mutex<[SubprocessCall]>([])

        init(stdout: Data, stderr: Data = Data(), status: Int32 = 0) {
            output = SubprocessOutput(stdout: stdout, stderr: stderr, status: status)
        }

        var calls: [SubprocessCall] { log.withLock { $0 } }

        func run(
            executable: String, arguments: [String], stdin: Data, workingDirectory: URL?,
            environment: [String: String]
        ) async throws -> SubprocessOutput {
            var files: [String: Data] = [:]
            if let workingDirectory {
                let names = (try? FileManager.default.contentsOfDirectory(atPath: workingDirectory.path)) ?? []
                for name in names {
                    files[name] = try? Data(contentsOf: workingDirectory.appending(path: name))
                }
            }
            let call = SubprocessCall(
                executable: executable, arguments: arguments, stdin: stdin, workingDirectory: workingDirectory,
                environment: environment, files: files)
            log.withLock { $0.append(call) }
            return output
        }
    }

    extension Array where Element == String {
        /// The value that follows `flag`, if the flag is present.
        func value(after flag: String) -> String? {
            guard let index = firstIndex(of: flag), index + 1 < count else { return nil }
            return self[index + 1]
        }

        /// Every value that follows an occurrence of `flag`.
        func values(after flag: String) -> [String] {
            indices.filter { self[$0] == flag && $0 + 1 < count }.map { self[$0 + 1] }
        }
    }
#endif
