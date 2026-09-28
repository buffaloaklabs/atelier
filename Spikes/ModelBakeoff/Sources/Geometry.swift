import Foundation

/// Floor-plan conventions shared by every case: meters, x west→east, z south→north,
/// yaw is the direction an item's front faces (0 north, 90 east, 180 south, 270 west).
let conventions = """
    Coordinates are meters. x runs west to east, from 0 at the west wall to the room width at \
    the east wall. z runs south to north, from 0 at the south wall to the room depth at the north \
    wall. yawDegrees is the direction an item's front faces: 0 = north (+z), 90 = east (+x), \
    180 = south (−z), 270 = west (−x). An item's width is measured along its left-right axis and \
    its depth along its front-back axis, so at yaw 0 or 180 the footprint spans width in x and \
    depth in z, and at yaw 90 or 270 the reverse. Positions are footprint centers.
    """

enum Wall: String, CaseIterable, Codable, Sendable {
    case north, east, south, west

    /// Yaw of an item whose front faces this wall.
    var facingYaw: Double {
        switch self {
        case .north: 0
        case .east: 90
        case .south: 180
        case .west: 270
        }
    }
    var isNorthSouth: Bool { self == .north || self == .south }
}

struct Rect: Sendable {
    var minX, maxX, minZ, maxZ: Double
    func intersects(_ other: Rect) -> Bool {
        minX < other.maxX && maxX > other.minX && minZ < other.maxZ && maxZ > other.minZ
    }
    func inside(width: Double, depth: Double, tolerance: Double = 0.005) -> Bool {
        minX >= -tolerance && minZ >= -tolerance && maxX <= width + tolerance && maxZ <= depth + tolerance
    }
}

/// Footprint of an item, snapping yaw to the nearest multiple of 90°.
func footprint(centerX: Double, centerZ: Double, width: Double, depth: Double, yaw: Double) -> Rect {
    let quarter = Int((yaw / 90).rounded()) & 3
    let (spanX, spanZ) = quarter % 2 == 0 ? (width, depth) : (depth, width)
    return Rect(minX: centerX - spanX / 2, maxX: centerX + spanX / 2, minZ: centerZ - spanZ / 2, maxZ: centerZ + spanZ / 2)
}

func angleDifference(_ a: Double, _ b: Double) -> Double {
    let d = abs((a - b).truncatingRemainder(dividingBy: 360))
    return min(d, 360 - d)
}

/// A door opening on a wall, `start` measured along the wall from its west or south end.
struct Door: Sendable {
    var wall: Wall
    var start: Double
    var width: Double = 0.9

    /// The 0.9 m deep area in front of the opening that must stay clear.
    func clearanceZone(roomWidth: Double, roomDepth: Double, depth: Double = 0.9) -> Rect {
        switch wall {
        case .south: Rect(minX: start, maxX: start + width, minZ: 0, maxZ: depth)
        case .north: Rect(minX: start, maxX: start + width, minZ: roomDepth - depth, maxZ: roomDepth)
        case .west: Rect(minX: 0, maxX: depth, minZ: start, maxZ: start + width)
        case .east: Rect(minX: roomWidth - depth, maxX: roomWidth, minZ: start, maxZ: start + width)
        }
    }

    var description: String {
        let axis = wall.isNorthSouth ? "x" : "z"
        return "Door on the \(wall.rawValue) wall, opening from \(axis) = \(fmt(start)) to \(axis) = \(fmt(start + width))"
    }
}

func fmt(_ value: Double) -> String { String(format: "%.2f", value) }

/// SplitMix64: deterministic, so every contender sees identical inputs for a given case and trial.
struct SeededRNG: RandomNumberGenerator {
    private var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
    mutating func meters(_ range: ClosedRange<Double>) -> Double {
        (Double.random(in: range, using: &self) * 100).rounded() / 100
    }
}
