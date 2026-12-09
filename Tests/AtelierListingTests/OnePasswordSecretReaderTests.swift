#if os(macOS)
    import AtelierDevModels
    import AtelierStudio
    import Foundation
    import Synchronization
    import Testing

    @testable import AtelierListing

    /// `OnePasswordSecretReader` over a stand-in `op` script: no test reaches 1Password (decision 442).
    @Suite(.serialized)
    struct OnePasswordSecretReaderTests {
        private static let reference = "op://Made-Up/Tripo/credential"

        /// A stand-in `op` that answers `body`, in a new temporary folder.
        private func script(_ body: String) throws -> URL {
            let folder = try temporaryDirectory()
            let url = folder.appending(path: "op")
            try ("#!/bin/sh\n" + body + "\n").write(to: url, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
            return url
        }

        private func reader(_ executable: URL) -> OnePasswordSecretReader {
            OnePasswordSecretReader(
                runner: SystemSubprocess(timeout: .seconds(30)), executable: executable.path,
                environment: ["PATH": "/usr/bin:/bin", "HOME": FileManager.default.temporaryDirectory.path])
        }

        @Test func readsTheSecret() async throws {
            let op = try script(
                """
                [ "$1" = read ] || exit 3
                [ "$2" = "\(Self.reference)" ] || exit 4
                printf 'made-up-secret\\n'
                """)
            defer { try? FileManager.default.removeItem(at: op.deletingLastPathComponent()) }
            #expect(try await reader(op).secret(at: Self.reference) == "made-up-secret")
        }

        @Test func passesSkipSA() async throws {
            let op = try script(
                """
                [ "$OP_SKIP_SA" = 1 ] || { echo "no skip" >&2; exit 5; }
                printf 'made-up-secret\\n'
                """)
            defer { try? FileManager.default.removeItem(at: op.deletingLastPathComponent()) }
            #expect(try await reader(op).secret(at: Self.reference) == "made-up-secret")
        }

        @Test func timeoutIsLocked() async throws {
            let op = try script(
                """
                echo "[ERROR] 2026/12/09 authorization timeout" >&2
                exit 1
                """)
            defer { try? FileManager.default.removeItem(at: op.deletingLastPathComponent()) }
            await #expect(throws: SecretError.locked) { try await reader(op).secret(at: Self.reference) }
            #expect(SecretError.locked.description == "1Password did not answer. Unlock 1Password and try again.")
        }

        @Test func missingCLI() async throws {
            let missing = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString)/op")
            await #expect(throws: SecretError.cliMissing) { try await reader(missing).secret(at: Self.reference) }
        }

        @Test func anErrorNeverEchoesTheSecret() async throws {
            let op = try script(
                """
                printf 'made-up-secret\\n'
                echo "could not finish after printing made-up-secret" >&2
                exit 1
                """)
            defer { try? FileManager.default.removeItem(at: op.deletingLastPathComponent()) }
            do {
                _ = try await reader(op).secret(at: Self.reference)
                Issue.record("a failed read returned a secret")
            } catch {
                #expect(!error.description.contains("made-up-secret"))
            }
        }

        /// Records every run, so a test can see that none started.
        private final class Recording: SubprocessRunning {
            let runs = Mutex(0)
            func run(
                executable: String, arguments: [String], stdin: Data, workingDirectory: URL?,
                environment: [String: String]
            ) async throws -> SubprocessOutput {
                runs.withLock { $0 += 1 }
                return SubprocessOutput(stdout: Data(), stderr: Data(), status: 0)
            }
        }

        @Test(arguments: ["", "tsk_made-up", "op://Made-Up"])
        func refusesANonReference(_ reference: String) async throws {
            let runner = Recording()
            let reader = OnePasswordSecretReader(runner: runner, executable: "/nonexistent/op", environment: [:])
            await #expect(throws: SecretError.self) { try await reader.secret(at: reference) }
            #expect(runner.runs.withLock { $0 } == 0)
        }
    }
#endif
