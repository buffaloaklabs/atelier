import Foundation
import Testing

/// The program host is the one place a plugin's program starts (decisions 960 and 965): it imports only what it needs,
/// reaches no network, Keychain or web view, and nothing else under `Sources/` names the sandbox's launcher or spawns
/// with `posix_spawn`.
@Suite("PluginHostGuard")
struct PluginHostGuardTests {
    static var sources: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appending(path: "Sources", directoryHint: .isDirectory)
    }

    static func files(under folder: String? = nil) throws -> [(path: String, text: String)] {
        let root = folder.map { sources.appending(path: $0, directoryHint: .isDirectory) } ?? sources
        var found: [(String, String)] = []
        let enumerator = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil)
        while let url = enumerator?.nextObject() as? URL {
            guard url.pathExtension == "swift" else { continue }
            let relative = String(url.path.dropFirst(sources.path.count + 1))
            found.append((relative, try String(contentsOf: url, encoding: .utf8)))
        }
        return found
    }

    @Test func theHostImportsOnlyWhatItNeedsAndReachesNoNetwork() throws {
        let allowed: Set = ["AtelierStudio", "Darwin", "Foundation", "Synchronization"]
        let forbidden = ["URL" + "Session", "import Net" + "work", "Sec" + "Item", "Web" + "Kit", "Key" + "chain"]
        var found: [String] = []
        let files = try Self.files(under: "AtelierPluginHost")
        #expect(!files.isEmpty)
        for (path, text) in files {
            for line in text.split(separator: "\n") {
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                guard trimmed.hasPrefix("import ") else { continue }
                let module = String(trimmed.dropFirst("import ".count))
                if !allowed.contains(module) { found.append("\(path): import \(module)") }
            }
            for word in forbidden where text.contains(word) { found.append("\(path): \(word)") }
        }
        #expect(found.isEmpty, "\(found)")
    }

    @Test func nothingElseNamesTheSandboxLauncherOrSpawnsAProgram() throws {
        let launcher = "/usr/bin/sand" + "box-exec"
        let spawn = "posix" + "_spawn("
        var found: [String] = []
        for (path, text) in try Self.files() where !path.hasPrefix("AtelierPluginHost/") {
            if text.contains(launcher) { found.append("\(path): the sandbox launcher") }
            if text.contains(spawn) { found.append("\(path): posix_spawn") }
        }
        #expect(found.isEmpty, "\(found)")
    }

    @Test func theLauncherIsNamedOnceAndNoPluginTextIsEverPartOfTheTrampoline() throws {
        let text = try String(
            contentsOf: Self.sources.appending(path: "AtelierPluginHost/SandboxedProgramHost.swift"), encoding: .utf8)
        // The trampoline is one fixed string; the program's arguments are positional parameters after it.
        let start = try #require(text.range(of: "static let trampoline"))
        let end = try #require(text.range(of: "public init()", range: start.upperBound..<text.endIndex))
        let declaration = String(text[start.lowerBound..<end.lowerBound])
        #expect(declaration.contains("ulimit") && declaration.contains("exec"))
        #expect(!declaration.contains("\\(") && !declaration.contains("launch."))
    }

    @Test func aBareProcessIsUsedOnlyForTheHostsOwnShortCommands() throws {
        var count = 0
        for (_, text) in try Self.files(under: "AtelierPluginHost") {
            count += text.components(separatedBy: "Process" + "()").count - 1
        }
        // One: `SandboxedProgramHost.run`, which the probe and `codesign` use with fixed arguments.
        #expect(count == 1)
    }
}
