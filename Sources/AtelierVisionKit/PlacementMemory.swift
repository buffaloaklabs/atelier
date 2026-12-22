import AtelierCore
import Foundation

/// What the headset recorded of one item's placement (decision 1298): whether it was placed or skipped, who
/// confirmed it, the pose measured and how, and the design's pose when it was confirmed, so a later edit from the Mac
/// can be held against the recorded pose.
public struct PlacementRecord: Codable, Sendable, Equatable {
    public enum Status: String, Codable, Sendable { case placed, skipped }
    /// Phase 1 writes only `owner`; `tracker` exists so a later phase's file reads now.
    public enum ConfirmedBy: String, Codable, Sendable { case owner, tracker }
    /// Phase 1 writes only `touch` and `none`; the others exist so a later phase's file reads now.
    public enum Source: String, Codable, Sendable { case objectTracking, roomGeometry, touch, none }

    public var itemID: String
    public var status: Status
    public var confirmedBy: ConfirmedBy
    /// In the room's frame; nil when nothing was measured.
    public var measured: PlacementPose?
    public var source: Source
    /// Meters; 0 with no measurement.
    public var precision: Double
    public var at: Date
    /// The design's pose when the record was confirmed.
    public var designed: PlacementPose
    /// Placed with no reading, or with one outside tolerance ("Place here anyway").
    public var anyway: Bool

    public init(
        itemID: String, status: Status, confirmedBy: ConfirmedBy, measured: PlacementPose?, source: Source,
        precision: Double, at: Date, designed: PlacementPose, anyway: Bool
    ) {
        self.itemID = itemID
        self.status = status
        self.confirmedBy = confirmedBy
        self.measured = measured
        self.source = source
        self.precision = precision
        self.at = at
        self.designed = designed
        self.anyway = anyway
    }
}

public enum PlacementMemoryError: Error, Sendable, Equatable {
    /// The file was written by a later version; it is left as it is.
    case newerFile
}

/// Each layout's placement records, in `placements.json` in the headset's support folder, keyed
/// `<roomID>/<layoutID>` (decision 1298). A file that does not parse reads as empty and the next save replaces it;
/// a file of a later version reads as empty and is never overwritten. Each record decodes on its own, so one bad
/// record costs that record alone.
public struct PlacementMemory: Sendable {
    /// The file's version.
    public static let version = 1
    /// The most layouts kept; past it, the entries saved longest ago are dropped. Interpretation.
    public static let maximumLayouts = 50

    public let file: URL

    public init(folder: URL) {
        file = folder.appending(path: "placements.json")
    }

    public func records(forRoom roomID: String, layout layoutID: String) -> [PlacementRecord] {
        guard case .current(let layouts) = read() else { return [] }
        return layouts[Self.key(roomID, layoutID)]?.records ?? []
    }

    /// The room's anchor the layout's records were measured under; nil when the entry does not say.
    public func anchorID(forRoom roomID: String, layout layoutID: String) -> UUID? {
        guard case .current(let layouts) = read() else { return nil }
        return layouts[Self.key(roomID, layoutID)]?.anchorID
    }

    /// Replaces the layout's records, measured while the room stood on `anchorID`; an empty list removes its entry.
    /// Past `maximumLayouts` the entries saved longest ago are dropped. Throws `newerFile` when the file's version is
    /// above `version`.
    public func save(
        _ records: [PlacementRecord], forRoom roomID: String, layout layoutID: String, at: Date, anchorID: UUID? = nil
    ) throws {
        var layouts: [String: LayoutEntry]
        switch read() {
        case .newer: throw PlacementMemoryError.newerFile
        case .current(let stored): layouts = stored
        }
        let key = Self.key(roomID, layoutID)
        if records.isEmpty {
            layouts.removeValue(forKey: key)
        } else {
            layouts[key] = LayoutEntry(savedAt: at, anchorID: anchorID, records: records)
        }
        if layouts.count > Self.maximumLayouts {
            let oldest = layouts.sorted { ($0.value.savedAt, $0.key) < ($1.value.savedAt, $1.key) }
                .prefix(layouts.count - Self.maximumLayouts)
            for (key, _) in oldest { layouts.removeValue(forKey: key) }
        }
        try FileManager.default.createDirectory(
            at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(StoredFile(version: Self.version, layouts: layouts)).write(to: file, options: .atomic)
    }

    static func key(_ roomID: String, _ layoutID: String) -> String {
        "\(roomID)/\(layoutID)"
    }

    private enum Contents {
        case current([String: LayoutEntry])
        case newer
    }

    /// The stored layouts: none for a missing or damaged file, `newer` for a later version's.
    private func read() -> Contents {
        guard let data = try? Data(contentsOf: file),
            let header = try? Self.decoder.decode(VersionHeader.self, from: data)
        else { return .current([:]) }
        guard header.version <= Self.version else { return .newer }
        guard let stored = try? Self.decoder.decode(StoredFile.self, from: data) else { return .current([:]) }
        return .current(stored.layouts)
    }

    private static let decoder: JSONDecoder = {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }()
}

private struct VersionHeader: Decodable {
    var version: Int
}

private struct StoredFile: Codable {
    var version: Int
    var layouts: [String: LayoutEntry]

    init(version: Int, layouts: [String: LayoutEntry]) {
        self.version = version
        self.layouts = layouts
    }

    private enum CodingKeys: String, CodingKey { case version, layouts }

    /// Each layout's entry decodes on its own too; one that does not is dropped.
    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        version = try container.decode(Int.self, forKey: .version)
        layouts = try container.decode([String: LossyEntry].self, forKey: .layouts).compactMapValues(\.entry)
    }
}

private struct LossyEntry: Decodable {
    var entry: LayoutEntry?

    init(from decoder: any Decoder) throws {
        entry = try? LayoutEntry(from: decoder)
    }
}

private struct LayoutEntry: Codable {
    var savedAt: Date
    var anchorID: UUID?
    var records: [PlacementRecord]

    init(savedAt: Date, anchorID: UUID?, records: [PlacementRecord]) {
        self.savedAt = savedAt
        self.anchorID = anchorID
        self.records = records
    }

    private enum CodingKeys: String, CodingKey { case savedAt, anchorID, records }

    /// Each record decodes on its own; one that does not is dropped. An anchor that does not decode is not known.
    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        savedAt = try container.decode(Date.self, forKey: .savedAt)
        anchorID = try? container.decodeIfPresent(UUID.self, forKey: .anchorID)
        records = try container.decode([LossyRecord].self, forKey: .records).compactMap(\.record)
    }
}

private struct LossyRecord: Decodable {
    var record: PlacementRecord?

    init(from decoder: any Decoder) throws {
        record = try? PlacementRecord(from: decoder)
    }
}
