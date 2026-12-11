#if os(macOS)
    import AtelierUSD
    import Foundation
    import Testing

    /// No tracked file names someone's home folder: a `/Users/<name>` or `/home/<name>` path, or a `~/` path into a
    /// folder of the owner's own rather than one every Mac has (decision 482). The repo may become public, and a path
    /// like that names the owner and how their disk is laid out.
    struct HomeFolderPathTests {
        /// The repo's root, which holds `Package.swift`.
        private static let root = fixturesRoot.deletingLastPathComponent()

        /// Names under `/Users/` and `/home/` that are made up for tests and examples.
        static let allowedUserNames: Set<String> = ["made-up", "tester", "Shared", "<name>"]

        /// Folders under `~/` that every Mac has, or that a tool installs for everyone, so naming one says nothing
        /// about the owner.
        static let allowedHomeFolders: Set<String> = [
            "Library", "Desktop", "Documents", "Downloads", "Movies", "Music", "Pictures", "Public", ".local",
            ".config",
        ]

        /// A user's folder after `/Users/` or `/home/`, at the start of a path rather than inside a URL.
        private static let userPath = try! NSRegularExpression(
            pattern: #"(?:^|[\s"'`(=:\[])/(?:Users|home)/([A-Za-z0-9._<>-]+)"#)
        /// The first folder after `~/`.
        private static let homePath = try! NSRegularExpression(pattern: #"(?:^|[\s"'`(=:\[])~/([A-Za-z0-9._-]+)"#)

        /// Every home-folder path in `text` that the allowlists do not cover, as `line: path`.
        static func homeFolderPaths(in text: String) -> [String] {
            var found: [String] = []
            for (index, line) in text.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
                let line = String(line)
                let range = NSRange(line.startIndex..., in: line)
                for match in userPath.matches(in: line, range: range) {
                    let name = String(line[Range(match.range(at: 1), in: line)!])
                    if !allowedUserNames.contains(name) { found.append("\(index + 1): /…/\(name)") }
                }
                for match in homePath.matches(in: line, range: range) {
                    let folder = String(line[Range(match.range(at: 1), in: line)!])
                    if !allowedHomeFolders.contains(folder) { found.append("\(index + 1): ~/\(folder)") }
                }
            }
            return found
        }

        /// The repo's tracked files, from `git ls-files`, or nil when git cannot list them (a copy without `.git`).
        private static func trackedFiles() -> [URL]? {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/git")
            process.arguments = ["-C", root.path, "ls-files", "-z"]
            let output = Pipe()
            process.standardOutput = output
            process.standardError = FileHandle.nullDevice
            // USD may be starting in another test, and its start writes the environment a launch reads (decision 651).
            USDEnvironment.prepare()
            guard (try? process.run()) != nil else { return nil }
            let data = output.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            guard process.terminationStatus == 0 else { return nil }
            return data.split(separator: 0).map { root.appending(path: String(decoding: $0, as: UTF8.self)) }
        }

        @Test func noTrackedFileNamesAHomeFolder() throws {
            let files = try #require(Self.trackedFiles(), "git could not list the repo's tracked files")
            #expect(files.count > 100)
            var found: [String] = []
            for file in files {
                // A binary file, or one deleted but not yet staged, has no text to search.
                guard let data = try? Data(contentsOf: file), let text = String(data: data, encoding: .utf8) else {
                    continue
                }
                let relative = String(file.path.dropFirst(Self.root.path.count + 1))
                found += Self.homeFolderPaths(in: text).map { "\(relative):\($0)" }
            }
            #expect(found.isEmpty, "Home-folder paths in tracked files:\n\(found.joined(separator: "\n"))")
        }

        @Test func findsAHomeFolderAndAllowsTheGenericOnes() {
            let user = "/" + "Users/someone/code"
            let linux = "/" + "home/someone/x"
            let own = "~" + "/code/atelier"
            #expect(Self.homeFolderPaths(in: "cd \(user)") == ["1: /…/someone"])
            #expect(Self.homeFolderPaths(in: "a\n`\(linux)`") == ["2: /…/someone"])
            #expect(Self.homeFolderPaths(in: "cd \(own)") == ["1: ~" + "/code"])
            #expect(Self.homeFolderPaths(in: "open ~" + "/Desktop/room.usdz") == [])
            #expect(Self.homeFolderPaths(in: "\"/" + "Users/made-up/Library\"") == [])
            #expect(Self.homeFolderPaths(in: "https://example.com/" + "home/someone") == [])
        }
    }
#endif
