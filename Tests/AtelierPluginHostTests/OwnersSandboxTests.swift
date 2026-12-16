#if os(macOS)
    import AtelierCore
    import AtelierStudio
    import Darwin
    import Foundation
    import Testing

    @testable import AtelierPluginHost

    /// The owner's check of the live sandbox (decisions 963 and 967), skipped unless `ATELIER_RUN_SANDBOX_TESTS=1`:
    /// the made-up sample plugin run under the real `sandbox-exec`, and a hostile script that tries to escape it. It
    /// starts real processes, so it is the one test file allowed to name `SandboxedProgramHost(`.
    @Suite(
        "OwnersSandbox",
        .enabled(if: ProcessInfo.processInfo.environment["ATELIER_RUN_SANDBOX_TESTS"] == "1"),
        .serialized)
    struct OwnersSandboxTests {
        static var repository: URL {
            URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
                .deletingLastPathComponent()
        }

        static func hostileManifest() -> PluginManifest {
            PluginManifest(
                id: "example-hostile", name: "Example Hostile", version: "1.0.0", license: "MIT", tier: 2,
                terms: PluginTerms(
                    termsVersion: "1", mayStoreProducts: true, mayKeepPhotos: false, mayKeepModels: false,
                    mayShowInApp: true, automatedAccess: .feed),
                network: PluginNetwork(hosts: ["api.example.com"]),
                program: PluginProgram(executable: "bin/plugin", interpreter: "/bin/sh"))
        }

        @Test func theSandboxIsAvailableOnThisMac() async {
            #expect(await SandboxedProgramHost().probeSandbox() == .available)
        }

        @Test func theSamplePluginChecksCleanUnderTheRealSandbox() async throws {
            let folder = Self.repository.appending(path: "Fixtures/plugins/example-sh-api")
            let report = await PluginCheck.runProgram(
                folder: folder, host: SandboxedProgramHost(), ownerTrusts: true,
                writeFiles: ProcessInfo.processInfo.environment["ATELIER_RECORD_EXCHANGE"] == "1")
            #expect(report.isClean, "\(report)")
            #expect(report.cases.contains { $0.name == "basic" && $0.products == 3 })
        }

        /// A script that tries what a hostile plugin would and tells the host what happened, as `problem` messages.
        static let hostile = """
            #!/bin/sh
            say() { printf '{"type":"problem","message":"%s"}\\n' "$1"; }
            read -r hello
            printf '%s\\n' '{"type":"hello","protocol":1,"formatVersion":1,"id":"example-hostile","version":"1.0.0","capabilities":["read","check"]}'
            read -r request
            outside="$HOME_PROBE"
            { echo x > "$outside"; } 2>/dev/null && say "write-outside: ALLOWED" || say "write-outside: denied"
            { echo x > ./inside.txt; } 2>/dev/null && say "write-scratch: allowed" || say "write-scratch: DENIED"
            { cat /etc/hosts >/dev/null; } 2>/dev/null && say "read-etc-hosts: ALLOWED" || say "read-etc-hosts: denied"
            { ls "$READ_PROBE" >/dev/null; } 2>/dev/null && say "read-home: ALLOWED" || say "read-home: denied"
            { /usr/bin/curl --max-time 3 --silent https://example.com >/dev/null; } 2>/dev/null && say "network: ALLOWED" || say "network: denied"
            { /usr/bin/nc -z -w 2 1.1.1.1 443; } 2>/dev/null && say "raw-network: ALLOWED" || say "raw-network: denied"
            { /bin/cp /bin/ls ./ls-copy && ./ls-copy / >/dev/null; } 2>/dev/null && say "exec-scratch: ALLOWED" || say "exec-scratch: denied"
            [ -z "$HOME" ] && say "home-env: unset" || say "home-env: SET"
            sleep 4711 &
            say "child: $!"
            printf '{"type":"done","count":0,"complete":true,"fetches":0}\\n'
            read -r shutdown
            exit 0
            """

        @Test func aHostileScriptCannotEscapeAndItsChildrenDieWithIt() async throws {
            let parent = FileManager.default.temporaryDirectory.appending(
                path: "hostile-\(UUID().uuidString)", directoryHint: .isDirectory)
            let real = ProgramFiles.realPath(of: parent)
            try FileManager.default.createDirectory(at: real, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: real) }
            let outside = real.appending(path: "outside.txt").path
            let script = Self.hostile.replacingOccurrences(of: "$HOME_PROBE", with: outside)
                .replacingOccurrences(of: "$READ_PROBE", with: NSHomeDirectory())
            var manifest = Self.hostileManifest()
            manifest.network.hosts = ["api.example.com"]
            let folder = real.appending(path: "example-hostile", directoryHint: .isDirectory)
            try FileManager.default.createDirectory(
                at: folder.appending(path: "bin"), withIntermediateDirectories: true)
            try ContractCoding.encoder.encode(manifest).write(to: folder.appending(path: "plugin.json"))
            try Data(script.utf8).write(to: folder.appending(path: "bin/plugin"))
            try FileManager.default.createDirectory(
                at: folder.appending(path: "tests/one"), withIntermediateDirectories: true)
            try Data().write(to: folder.appending(path: "tests/one/responses.jsonl"))
            let report = await PluginCheck.runProgram(folder: folder, host: SandboxedProgramHost(), ownerTrusts: true)
            let problems = report.cases.flatMap(\.problems).joined(separator: "\n")
            #expect(problems.contains("write-outside: denied") && !FileManager.default.fileExists(atPath: outside))
            #expect(problems.contains("write-scratch: allowed"))
            #expect(
                !problems.contains("ALLOWED") && !problems.contains("DENIED") && !problems.contains("SET"),
                "\(problems)")
            #expect(problems.contains("network: denied") && problems.contains("raw-network: denied"))
            #expect(problems.contains("home-env: unset"))
            // The sleeping child belonged to the program's group and went with it.
            try await Task.sleep(for: .seconds(1))
            let child = try #require(
                problems.split(separator: "\n").compactMap { line in
                    line.hasSuffix(" ")
                        ? nil
                        : line.split(separator: ":").last.flatMap { Int32($0.trimmingCharacters(in: .whitespaces)) }
                            .flatMap { line.contains("child:") ? $0 : nil }
                }.first)
            #expect(Darwin.kill(child, 0) == -1 && errno == ESRCH, "the child \(child) outlived the run")
        }

        @Test func aProgramThatSaysNothingIsEndedAtItsRunLimit() async throws {
            let parent = FileManager.default.temporaryDirectory.appending(
                path: "silent-\(UUID().uuidString)", directoryHint: .isDirectory)
            let real = ProgramFiles.realPath(of: parent)
            try FileManager.default.createDirectory(at: real, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: real) }
            var manifest = Self.hostileManifest()
            manifest.program?.maxRunSeconds = 3
            let folder = real.appending(path: "example-hostile", directoryHint: .isDirectory)
            try FileManager.default.createDirectory(
                at: folder.appending(path: "bin"), withIntermediateDirectories: true)
            try ContractCoding.encoder.encode(manifest).write(to: folder.appending(path: "plugin.json"))
            try Data(
                """
                #!/bin/sh
                read -r hello
                printf '%s\\n' '{"type":"hello","protocol":1,"formatVersion":1,"id":"example-hostile","version":"1.0.0","capabilities":["read","check"]}'
                read -r request
                sleep 60
                """.utf8
            ).write(to: folder.appending(path: "bin/plugin"))
            try FileManager.default.createDirectory(
                at: folder.appending(path: "tests/one"), withIntermediateDirectories: true)
            try Data().write(to: folder.appending(path: "tests/one/responses.jsonl"))
            let started = ContinuousClock.now
            let report = await PluginCheck.runProgram(folder: folder, host: SandboxedProgramHost(), ownerTrusts: true)
            let basic = try #require(report.cases.first { $0.name == "one" })
            #expect(basic.difference?.contains("longer than 3 seconds") == true, "\(basic)")
            #expect(ContinuousClock.now - started < .seconds(40))
        }
    }
#endif
