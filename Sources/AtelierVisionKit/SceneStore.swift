import DrawingRoomLink
import Foundation

/// The last complete scene, kept so a relaunch shows it without the Mac (ruling 14, decision 528).
public struct SavedScene: Codable, Sendable, Equatable {
    public static let currentVersion = 1

    public var version: Int
    public var message: SceneMessage

    public init(version: Int = SavedScene.currentVersion, message: SceneMessage) {
        self.version = version
        self.message = message
    }
}

/// `last-scene.json` in a folder of the app's Application Support.
public struct SceneStore: Sendable {
    public let file: URL

    public init(folder: URL) {
        file = folder.appending(path: "last-scene.json")
    }

    /// The saved scene; nil when there is none, it cannot be read, or it is of another version.
    public func load() -> SavedScene? {
        guard let data = try? Data(contentsOf: file),
            let saved = try? JSONDecoder().decode(SavedScene.self, from: data),
            saved.version == SavedScene.currentVersion
        else { return nil }
        return saved
    }

    /// Replaces the saved scene, through a temporary file and a rename.
    public func save(_ message: SceneMessage) throws {
        try FileManager.default.createDirectory(
            at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        try encoder.encode(SavedScene(message: message)).write(to: file, options: .atomic)
    }
}
