import Foundation

/// The readings of how a layout uses the room's floor and walls.
///
/// - `openFloor`: 1 − the summed footprint area of the floor items (floor-mounted, rugs aside) over the outline's area,
///   as `furnitureScale` measures coverage. An empty layout reads 1.
/// - `floated`: the share of lounge seats (floor-mounted seating other than desk and dining chairs) whose footprint
///   stands at least `floatedWallClearance` from every wall segment; `nil` with no lounge seat.
/// - `tallPieces`: the number of floor items with a front (`FurnitureKind.hasFront`) whose top, elevation plus height,
///   is above `tallPieceHeight`.
/// - `tallPiecesAgainstWalls`: the share of those that stand against a wall (`RoomDirections.isAgainst` with any
///   wall); `nil` when there is none.
/// - `angledPieces`: the share of floor items with a front that stand against no wall and whose yaw is more than
///   `RoomDirections.mergeTolerance` from every wall group's four square yaws (`RoomDirections.squareYaws`), so a piece
///   on a 45° step, a 15° step or aimed at a focal point off the axes counts, and one squared to any wall does not;
///   `nil` with no floor item with a front. "Against no wall" is kept beside the yaw test because a group's square
///   yaws are its walls' length-weighted mean: a short wall can lie up to `RoomDirections.maximumGroupSpread` (2°) off
///   it, so a piece standing square against that wall can read more than `mergeTolerance` off every square yaw.
enum SpaceTendencies {
    static func measure(_ input: TendencyInput) -> [(TendencyMeasure, Double?)] {
        let constants = input.constants
        let walls = input.room.room.walls
        let covered = input.floorItems.reduce(0) { $0 + $1.footprint.shape.area }
        let openFloor = input.area > 1e-12 ? 1 - covered / input.area : nil

        let floated = input.loungeSeats.filter { isFloated($0, walls: walls, constants: constants) }

        func isAgainstAWall(_ item: PlacedItem) -> Bool {
            walls.contains { RoomDirections.isAgainst(item, $0, constants: constants) }
        }
        let fronted = input.floorItems.filter(\.kind.hasFront)
        let tall = fronted.filter { $0.elevation + $0.size.height > constants.tallPieceHeight + 1e-9 }
        let squareYaws = input.room.directions.squareYaws
        let angled = fronted.filter { item in
            !isAgainstAWall(item)
                && squareYaws.allSatisfy {
                    RoomDirections.difference($0, item.yawDegrees, period: 360) > RoomDirections.mergeTolerance + 1e-9
                }
        }

        return [
            (.openFloor, openFloor),
            (.floated, TendencyInput.share(floated.count, of: input.loungeSeats.count)),
            (.tallPieces, Double(tall.count)),
            (.tallPiecesAgainstWalls, TendencyInput.share(tall.filter(isAgainstAWall).count, of: tall.count)),
            (.angledPieces, TendencyInput.share(angled.count, of: fronted.count)),
        ]
    }

    /// Whether `item`'s footprint stands at least `floatedWallClearance` from every wall segment: what `floated`
    /// counts, and what defers a sofa's `wallAnchoring` finding (`Deferral`).
    static func isFloated(_ item: PlacedItem, walls: [Wall], constants: RuleConstants) -> Bool {
        let shape = item.footprint.shape
        return walls.allSatisfy { distance(from: shape, to: $0.segment) >= constants.floatedWallClearance - 1e-9 }
    }
}
