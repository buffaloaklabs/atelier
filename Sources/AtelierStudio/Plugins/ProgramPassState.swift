import AtelierCore
import Foundation

/// Where a program plugin's pass got to, kept between runs (decision 1151): the cursor of the program's last `state`
/// message, handed back in the next run's `read`, and when the pass began. It lives in the source's folder,
/// `suggestions/sources/<id>/program-state.json`, beside the catalog files, so removing the plugin deletes it. It is
/// cleared when a run ends the pass (the program's `done` with `complete: true`), when an update swaps the plugin's copy
/// and when the terms stop products being kept. A file larger than `PluginCeilings.programStateFileBytes`, one that does
/// not read, or one written for another copy of the plugin is ignored, and the next run starts a new pass.
public struct ProgramPassState: Codable, Sendable, Equatable {
    public static let fileName = "program-state.json"
    public static let currentSchemaVersion = 1

    public var schemaVersion: Int
    /// The program's cursor, at most `ProgramProtocol.maximumCursorBytes`.
    public var cursor: String
    /// When the pass's first run fetched: at the pass's end, products fetched before it and not sent again are dropped.
    public var passStartedAt: Date
    /// When the cursor was saved.
    public var savedAt: Date
    /// The tree hash of the copy that wrote it.
    public var treeSHA256: String
    /// Whether every catalog file the pass wrote kept each product's fetch time; when one could not (its header would
    /// pass the line limit), the pass's end cannot tell its products from older ones, and drops nothing.
    public var fetchTimesKept: Bool

    public init(
        cursor: String, passStartedAt: Date, savedAt: Date, treeSHA256: String, fetchTimesKept: Bool = true
    ) {
        self.schemaVersion = Self.currentSchemaVersion
        self.cursor = cursor
        self.passStartedAt = passStartedAt
        self.savedAt = savedAt
        self.treeSHA256 = treeSHA256
        self.fetchTimesKept = fetchTimesKept
    }

    static func file(in folder: URL) -> URL { folder.appending(path: fileName) }

    /// The state in `folder` for the copy whose tree hash is `treeSHA256`, or `nil`.
    public static func read(in folder: URL, treeSHA256: String) -> ProgramPassState? {
        let file = file(in: folder)
        guard let size = (try? FileManager.default.attributesOfItem(atPath: file.path))?[.size] as? Int,
            size <= PluginCeilings.programStateFileBytes, let data = try? Data(contentsOf: file),
            let state = try? ContractCoding.decoder.decode(ProgramPassState.self, from: data),
            state.schemaVersion == currentSchemaVersion, state.treeSHA256 == treeSHA256,
            state.cursor.utf8.count <= ProgramProtocol.maximumCursorBytes
        else { return nil }
        return state
    }

    /// Whether `folder` holds a state file at all, readable or not.
    public static func exists(in folder: URL) -> Bool {
        FileManager.default.fileExists(atPath: file(in: folder).path)
    }

    /// Writes the state through a temporary file and a rename.
    public func write(in folder: URL) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try ContractCoding.encoder.encode(self).write(to: Self.file(in: folder), options: .atomic)
    }

    /// Deletes the state; nothing to delete is no failure.
    public static func clear(in folder: URL) {
        try? FileManager.default.removeItem(at: file(in: folder))
    }
}
