import Foundation

/// The world anchor a room was last accepted at.
public struct AnchorRecord: Codable, Sendable, Equatable {
    public var anchorID: UUID
    public var savedAt: Date

    public init(anchorID: UUID, savedAt: Date) {
        self.anchorID = anchorID
        self.savedAt = savedAt
    }
}

/// Each room's anchor, by the room's ID, in `anchors.json` (decision 528). The anchor's transform is the headset's
/// to keep; this remembers only which anchor is the room's.
public struct AnchorMemory: Sendable {
    public let file: URL

    public init(folder: URL) {
        file = folder.appending(path: "anchors.json")
    }

    public func anchor(forRoom roomID: String) -> AnchorRecord? {
        all()[roomID]
    }

    /// Remembers `record` for the room, replacing any anchor before it.
    public func remember(_ record: AnchorRecord, forRoom roomID: String) throws {
        var records = all()
        records[roomID] = record
        try write(records)
    }

    public func forget(room roomID: String) throws {
        var records = all()
        guard records.removeValue(forKey: roomID) != nil else { return }
        try write(records)
    }

    private func all() -> [String: AnchorRecord] {
        guard let data = try? Data(contentsOf: file) else { return [:] }
        return (try? Self.decoder.decode([String: AnchorRecord].self, from: data)) ?? [:]
    }

    private func write(_ records: [String: AnchorRecord]) throws {
        try FileManager.default.createDirectory(
            at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(records).write(to: file, options: .atomic)
    }

    private static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }()
}
