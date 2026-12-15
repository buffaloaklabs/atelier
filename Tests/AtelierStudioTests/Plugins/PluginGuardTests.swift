import Foundation
import Testing

/// Nothing under `Sources/AtelierStudio/Plugins/` reaches the network, spawns a process or touches the Keychain
/// (decisions 912, 915 and 916): fetching, secrets and git live in `AtelierListing` behind the seams, and this folder
/// is pure over them. The guard grows with each phase.
@Suite("PluginGuard")
struct PluginGuardTests {
    static var pluginSources: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appending(path: "Sources/AtelierStudio/Plugins", directoryHint: .isDirectory)
    }

    static func files() throws -> [(name: String, text: String)] {
        let names = try FileManager.default.contentsOfDirectory(atPath: pluginSources.path)
            .filter { $0.hasSuffix(".swift") }.sorted()
        return try names.map { ($0, try String(contentsOf: pluginSources.appending(path: $0), encoding: .utf8)) }
    }

    @Test func noPluginCodeNamesTheNetworkOrAProcess() throws {
        let files = try Self.files()
        #expect(!files.isEmpty)
        // Spelled in pieces so this file does not name them itself.
        let forbidden = [
            "URL" + "Session", "Pro" + "cess(", "posix_" + "spawn", "Sec" + "urity", "Key" + "chain", "Web" + "Kit",
            "import Net" + "work", "NW" + "Connection", "NW" + "Listener", "/usr/bin/" + "git", "Sec" + "Item",
            "NS" + "Task", "dlo" + "pen",
        ]
        var found: [String] = []
        for (name, text) in files {
            for word in forbidden where text.contains(word) { found.append("\(name): \(word)") }
        }
        #expect(found.isEmpty, "\(found)")
    }

    @Test func pluginCodeImportsOnlyFoundationAndCore() throws {
        let allowed: Set = ["Foundation", "AtelierCore", "Synchronization"]
        var found: [String] = []
        for (name, text) in try Self.files() {
            for line in text.split(separator: "\n") where line.hasPrefix("import ") {
                let module = line.dropFirst("import ".count).trimmingCharacters(in: .whitespaces)
                if !allowed.contains(module) { found.append("\(name): import \(module)") }
            }
        }
        #expect(found.isEmpty, "\(found)")
    }
}
