import Foundation

/// The headset's Finishes switch and paint depth, remembered across launches in `paint.json` in the support folder
/// (decision 845). A missing or unreadable file is the defaults; a depth outside the range is clamped.
public struct PaintSettings: Codable, Sendable, Equatable {
    public var showsFinishes = true
    public var paintDepth = ScenePaint.defaultPaintDepth

    public init(showsFinishes: Bool = true, paintDepth: Double = ScenePaint.defaultPaintDepth) {
        self.showsFinishes = showsFinishes
        self.paintDepth = Self.clamped(paintDepth)
    }

    private enum CodingKeys: String, CodingKey {
        case showsFinishes, paintDepth
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        showsFinishes = try container.decodeIfPresent(Bool.self, forKey: .showsFinishes) ?? true
        paintDepth = Self.clamped(
            try container.decodeIfPresent(Double.self, forKey: .paintDepth) ?? ScenePaint.defaultPaintDepth)
    }

    /// `depth` within `ScenePaint.paintDepthRange`, rounded to the centimeter; the default when not finite.
    public static func clamped(_ depth: Double) -> Double {
        guard depth.isFinite else { return ScenePaint.defaultPaintDepth }
        let range = ScenePaint.paintDepthRange
        // Whole centimeters, divided last so 7 cm is the literal 0.07.
        let rounded = (depth * 100).rounded() / 100
        return min(range.upperBound, max(range.lowerBound, rounded))
    }

    static func file(in folder: URL) -> URL {
        folder.appending(path: "paint.json")
    }

    public static func load(from folder: URL) -> PaintSettings {
        guard let data = try? Data(contentsOf: file(in: folder)),
            let settings = try? JSONDecoder().decode(PaintSettings.self, from: data)
        else { return PaintSettings() }
        return settings
    }

    /// Writes the settings through a temporary file and a rename.
    public func save(to folder: URL) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        try encoder.encode(self).write(to: Self.file(in: folder), options: .atomic)
    }
}
