import AtelierCore
import Foundation

/// The planes ARKit has found that are walls or floors now, each under its anchor's ID. ARKit may name a plane
/// otherwise later, a wall turning out to be a door or a floor a table, and it then counts only as what it was last
/// named (decision 1635).
public struct SeenPlanes: Sendable {
    public enum Kind: Sendable {
        /// A wall, with the line its points lie along; `nil` when they lie along none.
        case wall(DetectedWall?)
        /// A floor's area in square meters, and its height in the world.
        case floor(area: Double, height: Double)
        case other
    }

    private var wallsByID: [UUID: DetectedWall] = [:]
    private var floorsByID: [UUID: (area: Double, height: Double)] = [:]

    public init() {}

    public mutating func saw(_ id: UUID, as kind: Kind) {
        removed(id)
        switch kind {
        case .wall(let wall): wallsByID[id] = wall
        case .floor(let area, let height): floorsByID[id] = (area, height)
        case .other: break
        }
    }

    public mutating func removed(_ id: UUID) {
        wallsByID[id] = nil
        floorsByID[id] = nil
    }

    public var walls: [DetectedWall] { Array(wallsByID.values) }

    /// The largest floor's height; `nil` while none is seen.
    public var floorHeight: Double? { floorsByID.values.max { $0.area < $1.area }?.height }
}
