import AtelierCore
import Foundation

/// New items a person adds by hand (decision 257).
public enum ItemFactory {
    /// The kinds a person may add by hand in M4: every kind placed on the floor (not `tv`, `tableLamp`,
    /// `ceilingLight`, `wallArt` or `mirror`, which need a support, the ceiling or a wall chosen).
    public static let addableKinds: [FurnitureKind] = FurnitureKind.allCases.filter {
        ![.tv, .tableLamp, .ceilingLight, .wallArt, .mirror].contains($0)
    }

    /// A new item of `kind` at `position`: the middle of `kind.typicalSize`, yaw 0, floor-mounted, unlocked,
    /// `placedBy: .user`, ID `<kebab kind>-<n>` with the lowest free n (`coffee-table-2`), name the kind in words.
    public static func item(kind: FurnitureKind, at position: Vec2, in layout: Layout) -> PlacedItem {
        let size = kind.typicalSize
        let stem = kebab(kind)
        let taken = Set(layout.items.map(\.id))
        var number = 1
        while taken.contains("\(stem)-\(number)") { number += 1 }
        return PlacedItem(
            id: "\(stem)-\(number)", kind: kind, name: words(kind),
            size: ItemSize(width: middle(size.width), depth: middle(size.depth), height: middle(size.height)),
            position: position, yawDegrees: 0, elevation: 0, mount: .floor, locked: false, placedBy: .user)
    }

    /// `coffeeTable` → `coffee-table`.
    public static func kebab(_ kind: FurnitureKind) -> String {
        split(kind).joined(separator: "-")
    }

    /// `coffeeTable` → "Coffee table".
    public static func words(_ kind: FurnitureKind) -> String {
        let text = split(kind).joined(separator: " ")
        return text.prefix(1).uppercased() + text.dropFirst()
    }

    private static func split(_ kind: FurnitureKind) -> [String] {
        var words: [String] = []
        for character in kind.rawValue {
            if character.isUppercase || words.isEmpty {
                words.append(character.lowercased())
            } else {
                words[words.count - 1].append(character)
            }
        }
        return words
    }

    private static func middle(_ range: ClosedRange<Double>) -> Double {
        (range.lowerBound + range.upperBound) / 2
    }
}
