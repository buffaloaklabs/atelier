#if os(macOS)
    import AtelierStudio
    import Foundation
    import Testing

    @testable import AtelierListing

    /// `GitCheckout` over local repositories made in a temporary folder: no address is ever reached (decision 915).
    @Suite("GitCheckout")
    struct GitCheckoutTests {
        /// Runs git in `directory` with no configuration of the owner's; returns its output.
        @discardableResult
        static func git(_ arguments: [String], in directory: URL) throws -> String {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/git")
            process.arguments = arguments
            process.currentDirectoryURL = directory
            process.environment = [
                "PATH": "/usr/bin:/bin", "GIT_CONFIG_NOSYSTEM": "1", "GIT_CONFIG_GLOBAL": "/dev/null",
                "GIT_ALLOW_PROTOCOL": "file",
            ]
            let output = Pipe()
            process.standardOutput = output
            process.standardError = Pipe()
            try process.run()
            let data = output.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            return String(decoding: data, as: UTF8.self)
        }

        /// A repository holding a made-up plugin, committed once.
        static func repository(in parent: URL, name: String = "repository", files: [String: String]) throws -> URL {
            let folder = parent.appending(path: name, directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try git(["init", "--quiet", "--initial-branch", "main"], in: folder)
            for (path, text) in files {
                let file = folder.appending(path: path)
                try FileManager.default.createDirectory(
                    at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
                try Data(text.utf8).write(to: file)
            }
            try git(["add", "--all"], in: folder)
            try git(
                [
                    "-c", "user.name=Example", "-c", "user.email=example@example.com", "commit", "--quiet", "--message",
                    "Example",
                ],
                in: folder)
            return folder
        }

        @Test func aLocalRepositoryChecksOutWithItsCommit() async throws {
            let parent = try temporaryDirectory()
            defer { try? FileManager.default.removeItem(at: parent) }
            let source = try Self.repository(in: parent, files: ["plugin.json": "{}", "tests/a.txt": "a"])
            let head = try Self.git(["rev-parse", "HEAD"], in: source).trimmingCharacters(in: .whitespacesAndNewlines)
            let target = parent.appending(path: "checkout", directoryHint: .isDirectory)
            let result = try await GitCheckout().fetch(.localRepository(source), into: target)
            #expect(result.commit == head && result.folder == target)
            #expect(FileManager.default.fileExists(atPath: target.appending(path: "plugin.json").path))
            #expect(FileManager.default.fileExists(atPath: target.appending(path: "tests/a.txt").path))
            #expect(!FileManager.default.fileExists(atPath: target.appending(path: ".git").path))
        }

        @Test func submodulesAreNotFetched() async throws {
            let parent = try temporaryDirectory()
            defer { try? FileManager.default.removeItem(at: parent) }
            let other = try Self.repository(in: parent, name: "other", files: ["secret.txt": "x"])
            let source = try Self.repository(
                in: parent,
                files: [
                    "plugin.json": "{}",
                    ".gitmodules": "[submodule \"sub\"]\n\tpath = sub\n\turl = \(other.path)\n",
                ])
            let target = parent.appending(path: "checkout", directoryHint: .isDirectory)
            _ = try await GitCheckout().fetch(.localRepository(source), into: target)
            #expect(!FileManager.default.fileExists(atPath: target.appending(path: "sub/secret.txt").path))
        }

        @Test func aMissingRepositoryFailsWithoutAPrompt() async throws {
            let parent = try temporaryDirectory()
            defer { try? FileManager.default.removeItem(at: parent) }
            let target = parent.appending(path: "checkout", directoryHint: .isDirectory)
            await #expect(throws: PluginInstallError.self) {
                try await GitCheckout().fetch(.localRepository(parent.appending(path: "nowhere")), into: target)
            }
            #expect(!FileManager.default.fileExists(atPath: target.path))
        }

        @Test func anAddressNeverReadsAsAnOption() async throws {
            let parent = try temporaryDirectory()
            defer { try? FileManager.default.removeItem(at: parent) }
            // A repository whose folder name begins with a dash is a path after `--`, never a flag.
            let source = try Self.repository(in: parent, name: "-upload-pack=x", files: ["plugin.json": "{}"])
            let target = parent.appending(path: "checkout", directoryHint: .isDirectory)
            let result = try await GitCheckout().fetch(.localRepository(source), into: target)
            #expect(FileManager.default.fileExists(atPath: result.folder.appending(path: "plugin.json").path))
        }

        @Test func gitDoesNotFollowRedirectsAndLargeOutputDoesNotStallIt() async throws {
            let parent = try temporaryDirectory()
            defer { try? FileManager.default.removeItem(at: parent) }
            // A stand-in for git: it records its arguments, writes far more than a pipe holds to both streams, and
            // makes the folder it was asked to clone into.
            let record = parent.appending(path: "arguments.txt")
            let script = parent.appending(path: "git")
            try Data(
                """
                #!/bin/sh
                echo "$@" >> '\(record.path)'
                if [ "$3" = "clone" ]; then
                  for last; do :; done
                  mkdir -p "$last/.git"
                  head -c 400000 /dev/zero | tr '\\0' 'x' >&2
                  head -c 400000 /dev/zero | tr '\\0' 'y'
                else
                  echo 0123456789abcdef0123456789abcdef01234567
                fi
                """.utf8
            ).write(to: script)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
            let target = parent.appending(path: "checkout", directoryHint: .isDirectory)
            let started = Date()
            let result = try await GitCheckout(executable: script).fetch(
                .localRepository(parent.appending(path: "repository")), into: target)
            #expect(Date().timeIntervalSince(started) < 20)
            #expect(result.commit == "0123456789abcdef0123456789abcdef01234567")
            let arguments = try String(contentsOf: record, encoding: .utf8)
            #expect(arguments.contains("-c http.followRedirects=false clone"))
        }
    }
#endif
