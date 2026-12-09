#if os(macOS)
    import AtelierDevModels
    import AtelierStudio
    import Foundation

    /// Reads a key from 1Password with `op read <reference>` (decision 442): `OP_SKIP_SA=1` added to the environment, so
    /// the desktop app's integration (and Touch ID) answers rather than a service account; stdin empty; at most 60 s.
    /// The secret is stdout less one trailing newline; it is never logged, and any echo of it is removed from an error.
    public struct OnePasswordSecretReader: SecretReading {
        public static let timeout: Duration = .seconds(60)

        private let runner: any SubprocessRunning
        private let executable: String
        private let environment: [String: String]

        public init(
            runner: any SubprocessRunning, executable: String,
            environment: [String: String] = ProcessInfo.processInfo.environment
        ) {
            self.runner = runner
            self.executable = executable
            self.environment = environment
        }

        /// `ATELIER_OP_PATH` when set, else `op` through the login shell, as the model CLIs are found.
        public static func live(environment: [String: String] = ProcessInfo.processInfo.environment)
            -> OnePasswordSecretReader
        {
            let override = environment["ATELIER_OP_PATH"].flatMap { $0.isEmpty ? nil : $0 }
            return OnePasswordSecretReader(
                runner: SystemSubprocess(timeout: timeout), executable: override ?? "op", environment: environment)
        }

        public func secret(at reference: String) async throws(SecretError) -> String {
            guard !reference.isEmpty else { throw .noReference }
            guard GenerationSettings.isReference(reference) else { throw .notAReference }
            var environment = environment
            environment["OP_SKIP_SA"] = "1"
            let output: SubprocessOutput
            do {
                output = try await runner.run(
                    executable: executable, arguments: ["read", reference], stdin: Data(), workingDirectory: nil,
                    environment: environment)
            } catch is CancellationError {
                throw .failed("the read was canceled")
            } catch let error as CLIModelError {
                if case .timedOut = error { throw .locked }
                throw .failed(Self.redacted(String(describing: error), secret: nil))
            } catch {
                throw .failed(Self.redacted(String(describing: error), secret: nil))
            }
            var secret = String(decoding: output.stdout, as: UTF8.self)
            if secret.hasSuffix("\n") { secret.removeLast() }
            if secret.hasSuffix("\r") { secret.removeLast() }
            guard output.status == 0 else {
                let stderr = String(decoding: output.stderr, as: UTF8.self)
                let lowered = stderr.lowercased()
                if output.status == 127 || output.status == 126 || lowered.contains("command not found") {
                    throw .cliMissing
                }
                if ["authorization timeout", "not signed in", "authorization prompt dismissed", "locked"].contains(
                    where: lowered.contains)
                {
                    throw .locked
                }
                let line =
                    stderr.split(whereSeparator: \.isNewline).last.map(String.init) ?? "op exited \(output.status)"
                throw .failed(Self.redacted(line, secret: secret.isEmpty ? nil : secret))
            }
            guard !secret.isEmpty else { throw .failed("the item's field is empty") }
            return secret
        }

        /// `text` with `secret` and the reader's stdout removed.
        static func redacted(_ text: String, secret: String?) -> String {
            guard let secret, secret.count >= 4 else { return text }
            return text.replacingOccurrences(of: secret, with: "[redacted]")
        }
    }
#endif
