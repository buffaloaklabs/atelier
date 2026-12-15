#if os(macOS)
    import AtelierStudio
    import Foundation
    import Synchronization

    /// Checks a plugin out of a git repository (decision 915): `git clone --depth 1 --no-recurse-submodules --quiet --
    /// <address> <folder>`, then `git rev-parse HEAD`, then the `.git` folder removed, so what is left is the plugin's
    /// files and the commit they were at. The address follows `--`, so it can never be read as an option. Git runs with a
    /// scrubbed environment: no prompt, no system or global configuration, only the `https` protocol (`file` for a local
    /// repository, which only tests use), a 60 second limit. This is the only code that runs git, and it runs nothing a
    /// plugin supplies. No test names a live remote (`ListingGuardTests`).
    public struct GitCheckout: PluginSourceFetching {
        /// The longest a git command may run.
        public static let timeout: TimeInterval = 60

        private let executable: URL

        public init(executable: URL = URL(fileURLWithPath: "/usr/bin/git")) {
            self.executable = executable
        }

        public func fetch(_ remote: GitRemote, into folder: URL) async throws(PluginInstallError) -> GitCheckoutResult {
            let address: String
            let protocolName: String
            switch remote {
            case .https(let url):
                address = url.absoluteString
                protocolName = "https"
            case .localRepository(let url):
                address = URL(fileURLWithPath: url.path).absoluteString
                protocolName = "file"
            }
            let environment = [
                "PATH": "/usr/bin:/bin", "GIT_TERMINAL_PROMPT": "0", "GIT_CONFIG_NOSYSTEM": "1",
                "GIT_CONFIG_GLOBAL": "/dev/null", "GIT_ALLOW_PROTOCOL": protocolName, "LC_ALL": "C",
            ]
            _ = try await run(
                [
                    "-c", "http.followRedirects=false", "clone", "--depth", "1", "--no-recurse-submodules", "--quiet",
                    "--", address,
                    folder.path,
                ],
                environment: environment, directory: nil)
            let head = try await run(["rev-parse", "HEAD"], environment: environment, directory: folder)
            let commit = head.trimmingCharacters(in: .whitespacesAndNewlines)
            guard commit.count >= 7, commit.allSatisfy(\.isHexDigit) else {
                try? FileManager.default.removeItem(at: folder)
                throw .checkoutFailed("git did not name a commit")
            }
            do {
                try FileManager.default.removeItem(at: folder.appending(path: ".git"))
            } catch {
                try? FileManager.default.removeItem(at: folder)
                throw .checkoutFailed("the .git folder could not be removed")
            }
            return GitCheckoutResult(folder: folder, commit: commit)
        }

        /// Runs git with `arguments`, returning its standard output; a nonzero status or the time limit is a failure
        /// whose text is git's first error line, cut short, and never a prompt.
        private func run(
            _ arguments: [String], environment: [String: String], directory: URL?
        ) async throws(PluginInstallError) -> String {
            let process = Process()
            process.executableURL = executable
            process.arguments = arguments
            process.environment = environment
            process.currentDirectoryURL = directory
            process.standardInput = FileHandle.nullDevice
            // Output goes to files, not pipes: a full pipe would stall git until the time limit while nothing reads it.
            let scratch = FileManager.default.temporaryDirectory.appending(path: "git-\(UUID().uuidString)")
            let outputFile = scratch.appending(path: "out")
            let errorFile = scratch.appending(path: "err")
            defer { try? FileManager.default.removeItem(at: scratch) }
            let output: FileHandle
            let errors: FileHandle
            do {
                try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
                guard FileManager.default.createFile(atPath: outputFile.path, contents: nil),
                    FileManager.default.createFile(atPath: errorFile.path, contents: nil)
                else { throw CocoaError(.fileWriteUnknown) }
                output = try FileHandle(forWritingTo: outputFile)
                errors = try FileHandle(forWritingTo: errorFile)
            } catch {
                throw .checkoutFailed("git could not be started")
            }
            defer {
                try? output.close()
                try? errors.close()
            }
            process.standardOutput = output
            process.standardError = errors
            let outcome = Mutex<(status: Int32, timedOut: Bool)?>(nil)
            do {
                try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
                    process.terminationHandler = { finished in
                        outcome.withLock { state in
                            state = (finished.terminationStatus, state?.timedOut ?? false)
                        }
                        continuation.resume()
                    }
                    do {
                        try process.run()
                    } catch {
                        continuation.resume(throwing: error)
                        return
                    }
                    DispatchQueue.global().asyncAfter(deadline: .now() + Self.timeout) {
                        if process.isRunning {
                            outcome.withLock { $0 = (0, true) }
                            process.terminate()
                        }
                    }
                }
            } catch {
                throw .checkoutFailed("git could not be started")
            }
            let out = (try? Data(contentsOf: outputFile)) ?? Data()
            let err = (try? Data(contentsOf: errorFile)) ?? Data()
            let finished = outcome.withLock { $0 }
            if finished?.timedOut == true { throw .checkoutFailed("git took longer than \(Int(Self.timeout)) seconds") }
            guard finished?.status == 0 else {
                let line = String(decoding: err, as: UTF8.self).split(whereSeparator: \.isNewline).first.map(
                    String.init)
                throw .checkoutFailed(Self.shown(line ?? "git failed with status \(finished?.status ?? -1)"))
            }
            return String(decoding: out, as: UTF8.self)
        }

        private static func shown(_ text: String) -> String {
            String(
                text.unicodeScalars.filter { $0.isASCII && $0.value >= 32 && $0.value < 127 }.map(Character.init)
                    .prefix(200))
        }
    }
#endif
