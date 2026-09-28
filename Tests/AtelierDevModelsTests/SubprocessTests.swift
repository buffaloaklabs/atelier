#if os(macOS)
    import Foundation
    import Testing

    @testable import AtelierDevModels

    struct SubprocessTests {
        @Test func systemSubprocessPassesArgumentsUntouchedThroughTheLoginShell() async throws {
            let output = try await SystemSubprocess().run(
                executable: "/usr/bin/printf", arguments: ["%s|", "a b", "", "$HOME", "*"], stdin: Data(),
                workingDirectory: FileManager.default.temporaryDirectory,
                environment: ProcessInfo.processInfo.environment)
            #expect(output.status == 0)
            #expect(String(decoding: output.stdout, as: UTF8.self) == "a b||$HOME|*|")
        }

        @Test func systemSubprocessFeedsStdinAndReportsTheExitStatus() async throws {
            let echoed = try await SystemSubprocess().run(
                executable: "/bin/cat", arguments: [], stdin: Data("hello".utf8), workingDirectory: nil,
                environment: ProcessInfo.processInfo.environment)
            #expect(echoed.stdout == Data("hello".utf8))

            let failed = try await SystemSubprocess().run(
                executable: "/usr/bin/false", arguments: [], stdin: Data(), workingDirectory: nil,
                environment: ProcessInfo.processInfo.environment)
            #expect(failed.status != 0)
            #expect(throws: CLIModelError.self) { try checkedOutput(failed) }
        }
    }
#endif
