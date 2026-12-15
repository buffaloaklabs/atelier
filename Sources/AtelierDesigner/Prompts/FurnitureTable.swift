import AtelierCore
import Foundation

/// Typical furniture sizes for prompts, from `FurnitureKind.typicalSize`, until real products arrive.
public enum FurnitureTable {
    /// One line per kind, in the order given: width, depth and height ranges in meters, and how the kind is usually
    /// mounted when that is not the floor.
    public static func text(kinds: [FurnitureKind]) -> String {
        kinds.map { kind in
            let size = kind.typicalSize
            var line =
                "- \(kind.rawValue): width \(range(size.width)), depth \(range(size.depth)), height "
                + range(size.height)
            if let mount = usualMount[kind] { line += "; \(mount)" }
            return line
        }
        .joined(separator: "\n")
    }

    private static func range(_ range: ClosedRange<Double>) -> String {
        "\(PromptFormat.number(range.lowerBound))–\(PromptFormat.number(range.upperBound)) m"
    }

    /// How kinds that do not usually stand on the floor are mounted.
    private static let usualMount: [FurnitureKind: String] = [
        .tv: "mount wall, or mount surface on a TV stand with elevation at the stand's height",
        .wallArt: "mount wall",
        .mirror: "mount wall",
        .tableLamp: "mount surface, with elevation at the height of the table it stands on",
        .wallLamp: "mount wall, with elevation putting its center above eye level, as a sconce hangs",
        .ceilingLight: "mount surface, with elevation just below the ceiling",
    ]
}
