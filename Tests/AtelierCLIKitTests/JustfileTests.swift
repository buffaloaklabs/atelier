#if os(macOS)
    import AtelierUSD
    import Foundation
    import Testing

    /// The `eval` and `eval-release` recipes, run by `just` against stand-ins for `swift`, `just signed-cli` and the
    /// `atelier` executable, so nothing is built and no model is called.
    struct JustfileTests {
        /// The repo's root, which holds the `justfile`.
        private static let root = fixturesRoot.deletingLastPathComponent()

        /// `just`, from this process's PATH (`just test` runs the tests through it), or nil when it is not installed.
        static let just: URL? = {
            let path = ProcessInfo.processInfo.environment["PATH"] ?? ""
            return path.split(separator: ":").map { URL(fileURLWithPath: String($0)).appending(path: "just") }
                .first { FileManager.default.isExecutableFile(atPath: $0.path) }
        }()

        /// A directory of stand-ins: `swift`, whose `--show-bin-path` names `bin/`; `just`, whose `signed-cli` prints
        /// `bin/atelier`; and `bin/atelier`, which prints `ATELIER_PLAYBOOK_DIR` and then each argument on a line.
        private func standIns() throws -> URL {
            let directory = try temporaryDirectory()
            let bin = directory.appending(path: "bin")
            try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
            let scripts = [
                "swift": """
                #!/bin/sh
                for argument in "$@"; do
                  if [ "$argument" = --show-bin-path ]; then echo "\(bin.path)"; fi
                done
                """,
                "just": """
                #!/bin/sh
                [ "$1" = signed-cli ] && echo "\(bin.path)/atelier"
                """,
                "bin/atelier": """
                #!/bin/sh
                echo "playbook=${ATELIER_PLAYBOOK_DIR-unset}"
                for argument in "$@"; do echo "argument=$argument"; done
                """,
            ]
            for (name, text) in scripts {
                let file = directory.appending(path: name)
                try Data((text + "\n").utf8).write(to: file)
                try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path)
            }
            return directory
        }

        /// Runs `just <recipe> <arguments>` in the repo with the stand-ins first on PATH and returns what it printed.
        private func run(
            _ recipe: String, _ arguments: [String], playbook: String? = nil
        ) throws -> (output: String, status: Int32) {
            let standIns = try standIns()
            defer { try? FileManager.default.removeItem(at: standIns) }
            let process = Process()
            process.executableURL = try #require(Self.just)
            process.arguments =
                ["--justfile", Self.root.appending(path: "justfile").path, "--working-directory", Self.root.path]
                + [recipe] + arguments
            var environment = ["PATH": "\(standIns.path):/usr/bin:/bin", "HOME": standIns.path]
            if let playbook { environment["ATELIER_PLAYBOOK_DIR"] = playbook }
            process.environment = environment
            let output = Pipe()
            process.standardOutput = output
            process.standardError = FileHandle.nullDevice
            try process.run()
            let data = output.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            return (String(decoding: data, as: UTF8.self), process.terminationStatus)
        }

        @Test(
            .enabled(if: JustfileTests.just != nil, "just is not on the path"),
            arguments: ["eval", "eval-release"])
        func evalReleasePassesAPathWithASpace(recipe: String) throws {
            let result = try run(recipe, ["report", "/tmp/a b", "--name", "two  spaces"])
            #expect(result.status == 0, "\(result.output)")
            let arguments = result.output.split(separator: "\n").filter { $0.hasPrefix("argument=") }
            #expect(
                arguments == [
                    "argument=eval", "argument=report", "argument=/tmp/a b", "argument=--name", "argument=two  spaces",
                ])
        }

        /// `just suggestions` runs the signed CLI's `suggestions` with each argument as given and the repo's playbook.
        @Test(.enabled(if: JustfileTests.just != nil, "just is not on the path"))
        func suggestionsRunsTheSignedCLI() throws {
            let result = try run("suggestions", ["bakeoff", "judge", "--name", "a b"])
            #expect(result.status == 0, "\(result.output)")
            #expect(
                result.output.hasPrefix("playbook=\(Self.root.appending(path: "Playbook").path)\n"), "\(result.output)")
            let arguments = result.output.split(separator: "\n").filter { $0.hasPrefix("argument=") }
            #expect(
                arguments == [
                    "argument=suggestions", "argument=bakeoff", "argument=judge", "argument=--name", "argument=a b",
                ])
        }

        /// `just edit` runs the signed CLI's `edit`, a request with spaces as one argument (decision 1215).
        @Test(.enabled(if: JustfileTests.just != nil, "just is not on the path"))
        func editRunsTheSignedCLI() throws {
            let result = try run("edit", ["living-rect", "good", "--request", "swap this"])
            #expect(result.status == 0, "\(result.output)")
            #expect(
                result.output.hasPrefix("playbook=\(Self.root.appending(path: "Playbook").path)\n"), "\(result.output)")
            let arguments = result.output.split(separator: "\n").filter { $0.hasPrefix("argument=") }
            #expect(
                arguments == [
                    "argument=edit", "argument=living-rect", "argument=good", "argument=--request",
                    "argument=swap this",
                ])
        }

        /// `just mac-app` generates the app's project from `Apps/AtelierMac/project.yml`; printed, not run.
        @Test(.enabled(if: JustfileTests.just != nil, "just is not on the path"))
        func macAppGeneratesTheProject() throws {
            let process = Process()
            process.executableURL = try #require(Self.just)
            process.arguments = [
                "--justfile", Self.root.appending(path: "justfile").path, "--working-directory", Self.root.path,
                "--dry-run", "mac-app",
            ]
            let output = Pipe()
            process.standardOutput = output
            process.standardError = output
            // USD may be starting in another test, and its start writes the environment a launch reads (decision 651).
            USDEnvironment.prepare()
            try process.run()
            let data = output.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            let text = String(decoding: data, as: UTF8.self)
            #expect(process.terminationStatus == 0, "\(text)")
            #expect(text.contains("xcodegen generate --spec Apps/AtelierMac/project.yml"), "\(text)")
        }

        /// Every launch of `just mac-app-shots` gets a data directory under `build/`, whether its line names one or not
        /// and whatever the shell had, so none reaches the owner's (decision 1802). The whole recipe runs, in a
        /// temporary folder, against a stand-in app that only notes how it was launched.
        @Test(.enabled(if: JustfileTests.just != nil, "just is not on the path"))
        func everyScreenshotLaunchHasADataDirectoryUnderBuild() throws {
            let standIns = try standIns()
            defer { try? FileManager.default.removeItem(at: standIns) }
            let work = standIns.appending(path: "work")
            let app = standIns.appending(path: "Stand-In.app/Contents/MacOS")
            for folder in [work, app] {
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            }
            try FileManager.default.createSymbolicLink(
                at: work.appending(path: "Fixtures"), withDestinationURL: fixturesRoot)
            let notes = standIns.appending(path: "launches.txt")
            let scripts = [
                "just": "#!/bin/sh\n[ \"$1\" = mac-app ] && echo '\(standIns.path)/Stand-In.app'\n",
                "Stand-In.app/Contents/MacOS/Drawing Room": """
                #!/bin/sh
                for last in "$@"; do :; done
                [ -d "$ATELIER_DATA_DIR" ] && kind=folder || kind=missing
                echo "$kind|${ATELIER_DATA_DIR-unset}|$last" >> '\(notes.path)'

                """,
            ]
            for (name, text) in scripts {
                let file = standIns.appending(path: name)
                try Data(text.utf8).write(to: file)
                try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path)
            }
            let process = Process()
            process.executableURL = try #require(Self.just)
            process.arguments = [
                "--justfile", Self.root.appending(path: "justfile").path, "--working-directory", work.path,
                "mac-app-shots",
            ]
            process.environment = [
                "PATH": "\(standIns.path):/usr/bin:/bin", "HOME": standIns.path,
                "ATELIER_DATA_DIR": standIns.appending(path: "owner").path,
            ]
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            try process.run()
            process.waitUntilExit()
            #expect(process.terminationStatus == 0)

            let launches = try String(contentsOf: notes, encoding: .utf8).split(separator: "\n")
                .map { $0.split(separator: "|").map(String.init) }
            let shots = Set(launches.compactMap(\.last))
            #expect(shots.count == launches.count, "Two launches write one file.")
            for name in ["light/living-rect", "dark/living-rect-3d", "accessibility/dark-reduced-transparency"] {
                #expect(shots.contains { $0.hasSuffix("/build/screenshots/\(name).png") }, "\(name)")
            }
            let outside = launches.filter {
                $0.count != 3 || $0[0] != "folder" || !$0[1].contains("/work/build/") || $0[1].contains("..")
            }
            #expect(outside == [])
        }

        @Test(
            .enabled(if: JustfileTests.just != nil, "just is not on the path"),
            arguments: ["eval", "eval-release"])
        func evalRecipesPointThePlaybookAtTheRepo(recipe: String) throws {
            let result = try run(recipe, ["ledger"])
            #expect(
                result.output.hasPrefix("playbook=\(Self.root.appending(path: "Playbook").path)\n"), "\(result.output)")
            // One the person set is kept.
            let kept = try run(recipe, ["ledger"], playbook: "/tmp/elsewhere")
            #expect(kept.output.hasPrefix("playbook=/tmp/elsewhere\n"), "\(kept.output)")
        }
    }
#endif
