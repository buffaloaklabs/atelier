import Foundation

/// The readings of where a layout keeps its storage. A case piece is a floor-mounted bookshelf, shelving unit, dresser,
/// sideboard, console table, TV stand or wardrobe (`caseKinds`).
///
/// - `storageWalls`: the walls the case pieces stand against (`RoomDirections.isAgainst`), plus one for each case piece
///   that stands against no wall; `nil` with fewer than two case pieces, since one piece always reads 1.
/// - `casesUnderWindows`: the case pieces that stand against a wall, overlap a window of that wall along it, and whose
///   stack's top is at or below that window's sill; `nil` with no case piece or no window. The stack is the case with
///   everything resting on it, directly or through other items, as `windowBlocking` reads it
///   (`WindowBlockingRule.stacks`, from `Resting.supports`), so a TV stand carrying a TV above the sill does not count
///   and the target never pulls toward a piece that rule marks down.
enum StorageTendencies {
    static let caseKinds: Set<FurnitureKind> = [
        .bookshelf, .shelvingUnit, .dresser, .sideboard, .consoleTable, .tvStand, .wardrobe,
    ]

    static func measure(_ input: TendencyInput) -> [(TendencyMeasure, Double?)] {
        let cases = input.floorItems.filter { caseKinds.contains($0.kind) }
        return [
            (.storageWalls, storageWalls(cases, input)),
            (.casesUnderWindows, casesUnderWindows(cases, input)),
        ]
    }

    /// The first wall, in the room's order, that `item` stands against.
    static func wallBehind(_ item: PlacedItem, _ input: TendencyInput) -> Wall? {
        input.room.room.walls.first { RoomDirections.isAgainst(item, $0, constants: input.constants) }
    }

    static func storageWalls(_ cases: [PlacedItem], _ input: TendencyInput) -> Double? {
        guard cases.count >= 2 else { return nil }
        var walls = Set<String>()
        var loose = 0
        for item in cases {
            if let wall = wallBehind(item, input) { walls.insert(wall.id) } else { loose += 1 }
        }
        return Double(walls.count + loose)
    }

    static func casesUnderWindows(_ cases: [PlacedItem], _ input: TendencyInput) -> Double? {
        let windows = input.room.room.openings.filter { $0.kind == .window }
        guard !cases.isEmpty, !windows.isEmpty else { return nil }
        let stacks = WindowBlockingRule.stacks(of: input.layout, tolerance: input.constants.restingTolerance)
        let under = cases.filter { item in
            guard let wall = wallBehind(item, input) else { return false }
            let direction = (wall.segment.b - wall.segment.a).normalized
            let along = item.footprint.corners.map { ($0 - wall.segment.a).dot(direction) }
            let low = along.min() ?? 0
            let high = along.max() ?? 0
            let top = stacks[item.id]?.top ?? item.elevation + item.size.height
            return windows.contains { window in
                window.wallID == wall.id && window.offset < high && window.offset + window.width > low
                    && top <= window.sillHeight + 1e-9
            }
        }
        return Double(under.count)
    }
}
