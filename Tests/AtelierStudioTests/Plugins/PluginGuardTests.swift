import AtelierTestSupport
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

    /// Every Swift file in the folder, at any depth, by its path from there.
    static func files() throws -> [(path: String, text: String)] { try SwiftSource.files(under: pluginSources) }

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
            for module in SwiftSource.importedModules(in: text) where !allowed.contains(module) {
                found.append("\(name): import \(module)")
            }
        }
        #expect(found.isEmpty, "\(found)")
    }

    /// The guard reads files in subfolders, so moving one there does not take it out of the guard.
    @Test func aFileInASubfolderIsRead() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "plugin-guard-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let nested = folder.appending(path: "Nested/Deeper")
        try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: true)
        try Data("@preconcurrency import CFNetwork\n".utf8).write(to: nested.appending(path: "Hidden.swift"))
        let files = try SwiftSource.files(under: folder)
        #expect(files.map(\.path) == ["Nested/Deeper/Hidden.swift"])
        #expect(files.flatMap { SwiftSource.importedModules(in: $0.text) } == ["CFNetwork"])
    }
}
