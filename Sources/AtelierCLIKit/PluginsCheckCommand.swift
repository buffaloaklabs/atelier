import ArgumentParser
import AtelierCore
import AtelierStudio
import Foundation

extension PluginsCommand {
    /// `atelier plugins check`.
    public struct Check: AsyncParsableCommand {
        public static let configuration = CommandConfiguration(
            commandName: "check",
            abstract: "Check a plugin's manifest and run its test cases offline.",
            discussion: """
                Validates plugin.json against the host's rules (ids, hosts, ceilings, slots, patterns). Then, for each \
                tests/<case>/feed.csv (or feed.tsv, feed.json, feed.xml, or page.html, a saved product page), or each folder under --fixtures, translates the feed with the \
                manifest's mappings and reports the columns read and unread and the rows skipped; when an \
                expected.jsonl sits beside the feed, compares the products and names the first line that differs. \
                Makes no request and needs no install: name a folder or an installed id. Exit 0 when clean, 1 on a \
                finding or a difference, 2 on a usage error.
                """
        )

        @Argument(help: "A plugin folder, or the id of an installed plugin.")
        var target: String

        @Option(help: "A folder of test cases, in place of the plugin's tests/ folder.")
        var fixtures: String?

        @Flag(help: "Print JSON with sorted keys.")
        var json = false

        @Flag(help: "Write each case's expected.jsonl from what the translator makes now; a plugin folder only.")
        var writeExpected = false

        @Flag(help: "A program plugin: run its program in the sandbox without asking first.")
        var trust = false

        public init() {}

        public func run() async throws {
            nonisolated(unsafe) let command = self
            try await PluginsCommand.interruptible { try await command.execute(console: .standard) }
        }

        func execute(console: Console) async throws {
            let folder = try resolve(console: console)
            let cases = fixtures.map { URL(fileURLWithPath: $0) }
            if let manifest = try? PluginManifest.read(Data(contentsOf: folder.appending(path: "plugin.json"))),
                manifest.tier == 2
            {
                try await executeProgram(manifest: manifest, folder: folder, cases: cases, console: console)
                return
            }
            if writeExpected { try writeExpectedFiles(folder: folder, cases: cases, console: console) }
            let report = PluginCheck.run(folder: folder, cases: cases)
            if json {
                console.output(try Self.jsonText(report))
            } else {
                Self.print(report, console: console)
            }
            if !report.isClean { throw ExitCode(1) }
        }

        /// A tier-2 plugin: the program asked to check and to read offline over recorded responses, in the sandbox, once
        /// the owner has said yes (or it is installed and its copy is what they accepted). Nothing runs before that.
        private func executeProgram(manifest: PluginManifest, folder: URL, cases: URL?, console: Console) async throws {
            guard let host = PluginsCommand.programHost else {
                console.error("No program host is available (none on this platform, or none bound).")
                throw ExitCode(1)
            }
            let store = PluginsCommand.pluginStore
            let installed =
                ProgramFiles.realPath(of: folder).path == ProgramFiles.realPath(of: store.folder(manifest.id)).path
            var trusted = trust
            if installed {
                _ = try PluginsCommand.installedPlugin(manifest.id, store: store, console: console)
                trusted = true
                if writeExpected {
                    console.error("--write-expected needs the plugin's own folder, not its installed copy.")
                    throw ExitCode(2)
                }
            } else if !trusted {
                if case .unavailable(let why) = await host.probeSandbox() {
                    console.error("The sandbox is not available, so a program plugin cannot be checked: \(why)")
                    throw ExitCode(1)
                }
                console.output(
                    "\(manifest.name) is a program"
                        + (manifest.program?.interpreter.map { ", run by \($0)" } ?? ", a compiled one")
                        + " (\(manifest.program?.executable ?? "")). Checking it runs it in the sandbox on this Mac, with no "
                        + "network, over the recorded responses in its tests.")
                if let program = manifest.program {
                    for line in PluginInstallSummary.programReach(program) { console.output(line) }
                }
                guard let answer = PluginsCommand.confirm("Run it? [y/N]") else {
                    console.error("There is no terminal to ask on; pass --trust to run it.")
                    throw ExitCode(1)
                }
                guard answer else {
                    console.output("Not run.")
                    throw ExitCode(1)
                }
                trusted = true
            }
            let report = await PluginCheck.runProgram(
                folder: folder, cases: cases, host: host, ownerTrusts: trusted, writeFiles: writeExpected)
            if json {
                console.output(try Self.jsonText(report))
            } else {
                Self.print(report, console: console)
            }
            if !report.isClean { throw ExitCode(1) }
        }

        private func resolve(console: Console) throws -> URL {
            var isDirectory: ObjCBool = false
            let path = (target as NSString).expandingTildeInPath
            if FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory), isDirectory.boolValue {
                return URL(fileURLWithPath: path)
            }
            let store = PluginsCommand.pluginStore
            if CatalogHeader.isValidSource(target),
                FileManager.default.fileExists(atPath: store.folder(target).path)
            {
                return store.folder(target)
            }
            console.error("\(target) is neither a plugin folder nor an installed plugin.")
            throw ExitCode(2)
        }

        private func writeExpectedFiles(folder: URL, cases: URL?, console: Console) throws {
            guard let manifest = try? PluginManifest.read(Data(contentsOf: folder.appending(path: "plugin.json"))),
                let feed = manifest.feed
            else {
                console.error("plugin.json does not read, so no expected file is written.")
                throw ExitCode(1)
            }
            let root = cases ?? folder.appending(path: "tests")
            for name in PluginCheck.caseNames(in: root) {
                let caseFolder = root.appending(path: name)
                guard let file = PluginCheck.feedFile(in: caseFolder), let data = try? Data(contentsOf: file) else {
                    continue
                }
                do {
                    let lines = try PluginCheck.expectedLines(
                        feedData: data, manifest: manifest, feed: feed, isPage: file.lastPathComponent == "page.html")
                    try Data((lines.joined(separator: "\n") + "\n").utf8).write(
                        to: caseFolder.appending(path: "expected.jsonl"), options: .atomic)
                    console.output(
                        "Wrote \(name)/expected.jsonl: \(lines.count) products. Review it before you trust it.")
                } catch {
                    console.error("\(name)/expected.jsonl could not be written: \(error.localizedDescription)")
                    throw ExitCode(1)
                }
            }
        }

        static func print(_ report: PluginCheckReport, console: Console) {
            if let error = report.manifestError {
                console.output("plugin.json is refused: \(error)")
                return
            }
            if report.findings.isEmpty {
                console.output("Manifest: clean.")
            } else {
                console.output("Manifest: \(report.findings.count) findings.")
                for finding in report.findings { console.output("  \(finding)") }
            }
            for item in report.cases {
                console.output(
                    "Case \(item.name): \(item.rows) rows, \(item.products) products, \(item.invalidRows) rows skipped."
                )
                if !item.isProgram {
                    console.output(
                        "  columns read: \(item.mappedColumns.isEmpty ? "none" : item.mappedColumns.joined(separator: ", "))"
                    )
                }
                if !item.unmappedColumns.isEmpty {
                    console.output("  columns not read: \(item.unmappedColumns.joined(separator: ", "))")
                }
                for problem in item.problems.prefix(10) { console.output("  \(problem)") }
                if item.problems.count > 10 { console.output("  and \(item.problems.count - 10) more.") }
                if item.compared {
                    console.output(item.difference.map { "  expected.jsonl: \($0)" } ?? "  expected.jsonl: matches.")
                } else if let difference = item.difference {
                    console.output("  \(difference)")
                } else {
                    console.output("  no expected.jsonl to compare.")
                }
            }
            if report.cases.isEmpty {
                console.output(
                    "No test cases found (a feed.csv, feed.tsv, feed.json, feed.xml or page.html in tests/<case>).")
            }
            console.output(report.isClean ? "Clean." : "Not clean.")
        }

        static func jsonText(_ report: PluginCheckReport) throws -> String {
            let object: [String: Any] = [
                "clean": report.isClean, "manifestError": report.manifestError as Any? ?? NSNull(),
                "findings": report.findings.map {
                    ["severity": $0.severity.rawValue, "path": $0.path, "message": $0.message]
                },
                "cases": report.cases.map { item -> [String: Any] in
                    [
                        "name": item.name, "rows": item.rows, "products": item.products,
                        "invalidRows": item.invalidRows, "mappedColumns": item.mappedColumns,
                        "unmappedColumns": item.unmappedColumns, "problems": item.problems,
                        "compared": item.compared, "difference": item.difference as Any? ?? NSNull(),
                    ]
                },
            ]
            let data = try JSONSerialization.data(
                withJSONObject: object, options: [.sortedKeys, .prettyPrinted, .withoutEscapingSlashes])
            return String(decoding: data, as: UTF8.self)
        }
    }
}
