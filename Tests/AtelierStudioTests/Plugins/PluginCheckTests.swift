import AtelierCore
import Foundation
import Testing

@testable import AtelierStudio

@Suite("PluginCheck")
struct PluginCheckTests {
    static let feed = """
        id,title,link,image_link,extra_image_link,price,notes
        A1,Example Sofa 1,https://shop.example.com/p/1,https://img.example.com/1.jpg,,1001.00 USD,keep
        A2,Example Sofa 2,https://shop.example.com/p/2,https://img.example.com/2.jpg,,1002.00 USD,keep
        """

    /// A plugin folder with one test case, `tests/basic`, holding `feed` and optionally an expected file.
    static func plugin(feed: String = feed, expected: String? = nil) throws -> URL {
        let parent = try pluginTestFolder()
        let folder = try writeMadeUpPlugin(
            in: parent, manifest: PluginManifestValidatorTests.manifest { $0.id = "example-feed" },
            extra: ["tests/basic/feed.csv": feed])
        if let expected { try Data(expected.utf8).write(to: folder.appending(path: "tests/basic/expected.jsonl")) }
        return folder
    }

    static func expected(for folder: URL) throws -> [String] {
        let manifest = try PluginManifest.read(Data(contentsOf: folder.appending(path: "plugin.json")))
        let data = try Data(contentsOf: folder.appending(path: "tests/basic/feed.csv"))
        return try PluginCheck.expectedLines(feedData: data, manifest: manifest, feed: try #require(manifest.feed))
    }

    @Test func mappedAndUnmappedColumnsAreListed() throws {
        let folder = try Self.plugin()
        defer { try? FileManager.default.removeItem(at: folder.deletingLastPathComponent()) }
        let report = PluginCheck.run(folder: folder)
        let item = try #require(report.cases.first)
        #expect(item.name == "basic" && item.rows == 2 && item.products == 2 && item.invalidRows == 0)
        #expect(item.mappedColumns == ["id", "title", "link", "image_link", "extra_image_link", "price"])
        #expect(item.unmappedColumns == ["notes"])
        #expect(!item.compared && item.difference == nil)
        #expect(report.findings.isEmpty && report.isClean)
    }

    @Test func aCaseWithoutExpectedOnlyReports() throws {
        let folder = try Self.plugin()
        defer { try? FileManager.default.removeItem(at: folder.deletingLastPathComponent()) }
        #expect(PluginCheck.run(folder: folder).isClean)
    }

    @Test func anExpectedFileThatMatchesIsClean() throws {
        let folder = try Self.plugin()
        defer { try? FileManager.default.removeItem(at: folder.deletingLastPathComponent()) }
        let lines = try Self.expected(for: folder)
        try Data((lines.joined(separator: "\n") + "\n").utf8).write(
            to: folder.appending(path: "tests/basic/expected.jsonl"))
        let item = try #require(PluginCheck.run(folder: folder).cases.first)
        #expect(item.compared && item.difference == nil)
        #expect(lines.count == 2 && lines[0].hasPrefix("{\"category\"") == false)
    }

    @Test func anExpectedFileDifferenceNamesTheLine() throws {
        let folder = try Self.plugin()
        defer { try? FileManager.default.removeItem(at: folder.deletingLastPathComponent()) }
        var lines = try Self.expected(for: folder)
        lines[1] = lines[1].replacingOccurrences(of: "Example Sofa 2", with: "Example Sofa Two")
        try Data(lines.joined(separator: "\n").utf8).write(to: folder.appending(path: "tests/basic/expected.jsonl"))
        let report = PluginCheck.run(folder: folder)
        let difference = try #require(report.cases.first?.difference)
        #expect(difference.contains("line 2") && !report.isClean)
        // A missing and an extra line are named too.
        try Data(lines.prefix(1).joined(separator: "\n").utf8).write(
            to: folder.appending(path: "tests/basic/expected.jsonl"))
        #expect(PluginCheck.run(folder: folder).cases.first?.difference?.contains("line 2") == true)
        let original = try Self.expected(for: folder)
        try Data((original + ["{}"]).joined(separator: "\n").utf8).write(
            to: folder.appending(path: "tests/basic/expected.jsonl"))
        #expect(PluginCheck.run(folder: folder).cases.first?.difference?.contains("line 3") == true)
    }

    @Test func aTierTwoManifestIsAFinding() throws {
        let parent = try pluginTestFolder()
        defer { try? FileManager.default.removeItem(at: parent) }
        let folder = try writeMadeUpPlugin(in: parent, manifest: PluginManifestValidatorTests.manifest { $0.tier = 2 })
        let report = PluginCheck.run(folder: folder)
        #expect(report.findings.contains { $0.path == "/program" && $0.severity == .error } && !report.isClean)
        #expect(report.cases.isEmpty)
    }

    @Test func aBadManifestIsReportedWithoutThrowing() throws {
        let parent = try pluginTestFolder()
        defer { try? FileManager.default.removeItem(at: parent) }
        let folder = parent.appending(path: "bad")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("{\"extra\": 1}".utf8).write(to: folder.appending(path: "plugin.json"))
        let report = PluginCheck.run(folder: folder)
        #expect(report.manifestError != nil && !report.isClean)
        #expect(PluginCheck.run(folder: parent.appending(path: "nowhere")).manifestError != nil)
    }

    @Test func fixturesReplaceTheTestsFolder() throws {
        let folder = try Self.plugin()
        defer { try? FileManager.default.removeItem(at: folder.deletingLastPathComponent()) }
        let other = folder.deletingLastPathComponent().appending(path: "fixtures/second")
        try FileManager.default.createDirectory(at: other, withIntermediateDirectories: true)
        try Data("id,title,link\nB1,Example,https://shop.example.com/p/b1\n".utf8).write(
            to: other.appending(path: "feed.csv"))
        let report = PluginCheck.run(
            folder: folder, cases: folder.deletingLastPathComponent().appending(path: "fixtures"))
        #expect(report.cases.map(\.name) == ["second"] && report.cases[0].products == 1)
    }
}
