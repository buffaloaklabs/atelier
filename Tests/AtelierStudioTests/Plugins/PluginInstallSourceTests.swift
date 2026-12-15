import Foundation
import Testing

@testable import AtelierStudio

@Suite("PluginInstallSource")
struct PluginInstallSourceTests {
    @Test func parseAcceptsHttpsAndFoldersOnly() throws {
        let folder = try pluginTestFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        for refused in [
            "http://git.example.com/owner/plugin.git", "git://git.example.com/owner/plugin.git",
            "ssh://git@git.example.com/owner/plugin.git", "file:///tmp/x", "git@git.example.com:owner/plugin.git",
            "-oProxyCommand=x", "--upload-pack=x", "https://user:pw@git.example.com/x", "https://10.0.0.1/x.git",
            "https://localhost/x", "https://", "", "   ", "\(folder.path)/nowhere",
            "https://git.example.com/x#frag", "https://git.example.com/x.git?ref=main", "https://git.example.com?x=1",
            "https://git.example.com:8443/x", "https://2130706433/x",
        ] {
            #expect(throws: PluginInstallError.self, "\(refused)") { try PluginInstallSource.parse(refused) }
        }
        let remote = try PluginInstallSource.parse("https://git.example.com/owner/plugin.git")
        #expect(remote == .git(URL(string: "https://git.example.com/owner/plugin.git")!))
        #expect(try PluginInstallSource.parse(folder.path) == .folder(folder.standardizedFileURL))
    }

    @Test func aDashLeadingNameCannotBeReadAsAnOption() throws {
        let base = try pluginTestFolder()
        defer { try? FileManager.default.removeItem(at: base) }
        try FileManager.default.createDirectory(
            at: base.appending(path: "-oProxyCommand=x"), withIntermediateDirectories: true)
        guard case .folder(let url) = try PluginInstallSource.parse("-oProxyCommand=x", baseDirectory: base) else {
            Issue.record("not a folder")
            return
        }
        #expect(url.path.hasPrefix("/"))
        #expect(url.lastPathComponent == "-oProxyCommand=x")
        // The same text with no such folder is refused, never read as an option.
        #expect(throws: PluginInstallError.self) {
            try PluginInstallSource.parse("--upload-pack=x", baseDirectory: base)
        }
    }

    @Test func aFileIsNotAFolder() throws {
        let base = try pluginTestFolder()
        defer { try? FileManager.default.removeItem(at: base) }
        try Data().write(to: base.appending(path: "plugin.json"))
        #expect(throws: PluginInstallError.self) { try PluginInstallSource.parse("plugin.json", baseDirectory: base) }
    }
}
