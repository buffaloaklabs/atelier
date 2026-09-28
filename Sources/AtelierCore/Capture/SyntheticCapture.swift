import Foundation

/// Made-up captures of a known room, for testing extraction without a device.
///
/// A synthetic capture places the room in a world frame with `worldFromRoom` and describes it the way the device
/// would, with seeded noise: planes nudged and turned, walls stopping short of corners, and walls split into two
/// planes.
public enum SyntheticCapture {
    public struct Noise: Sendable, Equatable {
        /// Standard deviation, in meters, of each plane's position along each axis.
        public var positionSigma: Double
        /// Standard deviation, in degrees, of each vertical plane's turn about its own center.
        public var angleSigmaDegrees: Double
        /// How far each wall stops short of each of its corners, drawn uniformly; negative values overshoot.
        public var wallShortfall: ClosedRange<Double>
        /// The chance that a wall at least 1.5 m long arrives as two planes, split somewhere in its middle with a gap
        /// between −5 and 15 cm.
        public var splitWallProbability: Double
        /// Leaves out the ceiling plane.
        public var dropCeiling: Bool

        public init(
            positionSigma: Double = 0,
            angleSigmaDegrees: Double = 0,
            wallShortfall: ClosedRange<Double> = 0...0,
            splitWallProbability: Double = 0,
            dropCeiling: Bool = false
        ) {
            self.positionSigma = positionSigma
            self.angleSigmaDegrees = angleSigmaDegrees
            self.wallShortfall = wallShortfall
            self.splitWallProbability = splitWallProbability
            self.dropCeiling = dropCeiling
        }

        /// No noise at all: every plane exactly where the room says.
        public static let clean = Noise()
        /// 1 cm position noise, 0.5° angle noise, walls 5–30 cm short of each corner, a 30% chance of a split wall.
        public static let standard = Noise(
            positionSigma: 0.01, angleSigmaDegrees: 0.5, wallShortfall: 0.05...0.30, splitWallProbability: 0.3)

        /// The presets by name, for the command line.
        public static let presets: [String: Noise] = ["clean": .clean, "standard": .standard]
    }

    /// A world placement like a real capture's: turned 33° and moved 40 m along x, −12 m along z and 1.1 m up.
    public static let examplePlacement = RoomFrame(yawDegrees: 33, origin: Vec2(x: 40, z: -12), floorY: 1.1)
        .worldFromRoom

    /// A Vision Pro bundle of `room`: one plane per wall piece, door (doors, passages and closet doors all look like
    /// door planes), window, floor and ceiling, all listed by one current room anchor that also carries the walls as
    /// classified geometry.
    ///
    /// Plane IDs are the room's wall and opening IDs (a split wall's planes add `a` and `b`), plus `floor` and
    /// `ceiling`. Each vertical plane's extent has its width along local x, its height along local y and its normal
    /// along local z; its anchor sits at the plane's start and `anchorFromExtent` moves to its center.
    ///
    /// - Precondition: `worldFromRoom` holds sixteen finite values.
    public static func visionBundle(
        from room: Room,
        worldFromRoom: [Double],
        noise: Noise,
        seed: UInt64
    ) -> VisionCaptureBundle {
        guard let world = Transform4(worldFromRoom) else {
            preconditionFailure("worldFromRoom must hold sixteen finite values")
        }
        var random = SeededGenerator(seed: seed)
        var planes: [VisionCaptureBundle.PlaneRecord] = []

        for wall in room.walls {
            for piece in wallPieces(wall, noise: noise, random: &random) {
                planes.append(
                    verticalPlane(
                        id: piece.id, classification: "wall", on: wall, from: piece.start, to: piece.end, bottom: 0,
                        top: room.ceilingHeight, world: world, noise: noise, random: &random))
            }
        }
        for opening in room.openings {
            guard let wall = room.wall(opening.wallID) else { continue }
            planes.append(
                verticalPlane(
                    id: opening.id, classification: opening.kind == .window ? "window" : "door", on: wall,
                    from: opening.offset, to: opening.offset + opening.width, bottom: opening.sillHeight,
                    top: opening.sillHeight + opening.height, world: world, noise: noise, random: &random))
        }
        planes.append(horizontalPlane(id: "floor", of: room, at: 0, world: world, noise: noise, random: &random))
        if !noise.dropCeiling {
            planes.append(
                horizontalPlane(
                    id: "ceiling", of: room, at: room.ceilingHeight, world: world, noise: noise, random: &random))
        }

        let centroid = room.outlinePolygon.centroid
        let anchorOrigin: Point3 = (centroid.x, 0, centroid.z)
        let roomFromAnchor = Transform4(xAxis: (1, 0, 0), yAxis: (0, 1, 0), origin: anchorOrigin)
        let anchor = VisionCaptureBundle.RoomAnchorRecord(
            id: "room-anchor", worldFromAnchor: world.concatenating(roomFromAnchor).values, isCurrentRoom: true,
            planeAnchorIDs: planes.map(\.id), meshAnchorIDs: [],
            classifiedGeometries: [wallGeometry(room, anchorOrigin: anchorOrigin)])

        return VisionCaptureBundle(
            capturedAt: room.provenance.capturedAt, deviceModel: "Synthetic", roomAnchors: [anchor], planes: planes)
    }

    /// A RoomPlan capture of `room`: one wall surface per wall piece, a door surface per door and closet door, a
    /// window surface per window, an opening surface per passage, and one floor surface. Every door, window and
    /// opening names the wall piece it sits in as its parent. Identifiers are UUIDs derived from the room's IDs.
    ///
    /// Each surface's transform puts its center at the translation, its width along local x and its height along
    /// local y. The encoded JSON has the shape `CapturedRoom` itself decodes. The noise comes from a different random
    /// stream than `visionBundle`'s for the same seed, as two devices' captures would.
    ///
    /// - Precondition: `worldFromRoom` holds sixteen finite values.
    public static func roomPlan(
        from room: Room,
        worldFromRoom: [Double],
        noise: Noise,
        seed: UInt64
    ) -> RoomPlanCapture {
        guard let world = Transform4(worldFromRoom) else {
            preconditionFailure("worldFromRoom must hold sixteen finite values")
        }
        var random = SeededGenerator(seed: seed ^ 0x526F_6F6D_506C_616E)

        var walls: [RoomPlanCapture.Surface] = []
        var piecesByWall: [String: [(id: String, start: Double, end: Double)]] = [:]
        for wall in room.walls {
            let pieces = wallPieces(wall, noise: noise, random: &random)
            piecesByWall[wall.id] = pieces
            for piece in pieces {
                walls.append(
                    surface(
                        id: piece.id, category: .wall, parent: nil, on: wall, from: piece.start, to: piece.end,
                        bottom: 0, top: room.ceilingHeight, world: world, noise: noise, random: &random))
            }
        }

        var doors: [RoomPlanCapture.Surface] = []
        var windows: [RoomPlanCapture.Surface] = []
        var openings: [RoomPlanCapture.Surface] = []
        for opening in room.openings {
            guard let wall = room.wall(opening.wallID) else { continue }
            let middle = opening.offset + opening.width / 2
            let pieces = piecesByWall[wall.id] ?? []
            let parent = pieces.min { distance(middle, to: $0) < distance(middle, to: $1) }?.id
            let category: RoomPlanCapture.Category =
                switch opening.kind {
                case .door, .closetDoor: .door(isOpen: false)
                case .window: .window
                case .passage: .opening
                }
            let made = surface(
                id: opening.id, category: category, parent: parent, on: wall, from: opening.offset,
                to: opening.offset + opening.width, bottom: opening.sillHeight,
                top: opening.sillHeight + opening.height, world: world, noise: noise, random: &random)
            switch opening.kind {
            case .door, .closetDoor: doors.append(made)
            case .window: windows.append(made)
            case .passage: openings.append(made)
            }
        }

        let box = room.outlinePolygon.boundingBox
        let center: Point3 = (
            (box.min.x + box.max.x) / 2, random.gaussian(noise.positionSigma), (box.min.z + box.max.z) / 2
        )
        let roomFromFloor = Transform4(xAxis: (1, 0, 0), yAxis: (0, 0, -1), origin: center)
        let floor = RoomPlanCapture.Surface(
            identifier: uuid("floor"), category: .floor, dimensions: [box.max.x - box.min.x, box.max.z - box.min.z, 0],
            transform: world.concatenating(roomFromFloor).values,
            polygonCorners: room.outline.map { [$0.x - center.x, center.z - $0.z, 0] })

        return RoomPlanCapture(
            walls: walls, doors: doors, windows: windows, openings: openings, floors: [floor],
            referenceOriginTransform: Transform4.identity.values)
    }

    /// How far `offset` lies outside `piece`, zero when inside.
    private static func distance(_ offset: Double, to piece: (id: String, start: Double, end: Double)) -> Double {
        max(piece.start - offset, offset - piece.end, 0)
    }

    /// A RoomPlan surface on `wall` from `from` to `to` meters along it, `bottom` to `top` above the floor.
    private static func surface(
        id: String,
        category: RoomPlanCapture.Category,
        parent: String?,
        on wall: Wall,
        from: Double,
        to: Double,
        bottom: Double,
        top: Double,
        world: Transform4,
        noise: Noise,
        random: inout SeededGenerator
    ) -> RoomPlanCapture.Surface {
        let direction = wall.segment.direction.rotated(byDegrees: random.gaussian(noise.angleSigmaDegrees))
        let middle =
            wall.segment.point(at: (from + to) / 2)
            + Vec2(x: random.gaussian(noise.positionSigma), z: random.gaussian(noise.positionSigma))
        let middleY = (bottom + top) / 2 + random.gaussian(noise.positionSigma)
        let roomFromSurface = Transform4(
            xAxis: (direction.x, 0, direction.z), yAxis: (0, 1, 0), origin: (middle.x, middleY, middle.z))
        return RoomPlanCapture.Surface(
            identifier: uuid(id), parentIdentifier: parent.map(uuid), category: category,
            dimensions: [to - from, top - bottom, 0], transform: world.concatenating(roomFromSurface).values)
    }

    /// A UUID string that depends only on `name` (two 64-bit FNV-1a hashes).
    static func uuid(_ name: String) -> String {
        func hash(_ seed: UInt64) -> UInt64 {
            var value = seed
            for byte in name.utf8 {
                value = (value ^ UInt64(byte)) &* 0x100_0000_01B3
            }
            return value
        }
        let high = hash(0xCBF2_9CE4_8422_2325)
        let low = hash(0x8422_2325_CBF2_9CE4)
        let bytes =
            (0..<8).map { UInt8(truncatingIfNeeded: high >> (8 * $0)) }
            + (0..<8).map { UInt8(truncatingIfNeeded: low >> (8 * $0)) }
        let uuid = UUID(
            uuid: (
                bytes[0], bytes[1], bytes[2], bytes[3], bytes[4], bytes[5], bytes[6], bytes[7], bytes[8], bytes[9],
                bytes[10], bytes[11], bytes[12], bytes[13], bytes[14], bytes[15]
            ))
        return uuid.uuidString
    }

    // MARK: Pieces

    /// The stretches of `wall` (meters from its start) that arrive as planes, after shortfall and splitting.
    static func wallPieces(
        _ wall: Wall,
        noise: Noise,
        random: inout SeededGenerator
    ) -> [(id: String, start: Double, end: Double)] {
        var pieces: [(id: String, start: Double, end: Double)]
        if wall.length >= 1.5, random.uniform(0...1) < noise.splitWallProbability {
            let split = wall.length * random.uniform(0.3...0.7)
            let gap = random.uniform(-0.05...0.15)
            pieces = [(wall.id + "a", 0, split - gap / 2), (wall.id + "b", split + gap / 2, wall.length)]
        } else {
            pieces = [(wall.id, 0, wall.length)]
        }
        pieces[0].start += random.uniform(noise.wallShortfall)
        pieces[pieces.count - 1].end -= random.uniform(noise.wallShortfall)
        return pieces.filter { $0.end - $0.start >= 0.1 }
    }

    /// A vertical plane on `wall` from `from` to `to` meters along it, `bottom` to `top` above the floor.
    private static func verticalPlane(
        id: String,
        classification: String,
        on wall: Wall,
        from: Double,
        to: Double,
        bottom: Double,
        top: Double,
        world: Transform4,
        noise: Noise,
        random: inout SeededGenerator
    ) -> VisionCaptureBundle.PlaneRecord {
        let length = to - from
        let height = top - bottom
        let direction = wall.segment.direction.rotated(byDegrees: random.gaussian(noise.angleSigmaDegrees))
        let middle =
            wall.segment.point(at: (from + to) / 2)
            + Vec2(x: random.gaussian(noise.positionSigma), z: random.gaussian(noise.positionSigma))
        let middleY = (bottom + top) / 2 + random.gaussian(noise.positionSigma)
        let start = middle - direction * (length / 2)
        let roomFromAnchor = Transform4(
            xAxis: (direction.x, 0, direction.z), yAxis: (0, 1, 0), origin: (start.x, middleY, start.z))
        let anchorFromExtent = Transform4(
            columns: (1, 0, 0), (0, 1, 0), (0, 0, 1), translation: (length / 2, 0, 0))
        return VisionCaptureBundle.PlaneRecord(
            id: id, worldFromAnchor: world.concatenating(roomFromAnchor).values, classification: classification,
            alignment: "vertical", extentWidth: length, extentHeight: height,
            anchorFromExtent: anchorFromExtent.values,
            boundaryVertices: [
                [0, -height / 2, 0], [length, -height / 2, 0], [length, height / 2, 0], [0, height / 2, 0],
            ])
    }

    /// A horizontal plane covering the room's bounding box at height `y`, its normal on local z (pointing up).
    private static func horizontalPlane(
        id: String,
        of room: Room,
        at y: Double,
        world: Transform4,
        noise: Noise,
        random: inout SeededGenerator
    ) -> VisionCaptureBundle.PlaneRecord {
        let box = room.outlinePolygon.boundingBox
        let width = box.max.x - box.min.x
        let depth = box.max.z - box.min.z
        let center: Point3 = (
            (box.min.x + box.max.x) / 2, y + random.gaussian(noise.positionSigma), (box.min.z + box.max.z) / 2
        )
        let roomFromAnchor = Transform4(xAxis: (1, 0, 0), yAxis: (0, 0, -1), origin: center)
        return VisionCaptureBundle.PlaneRecord(
            id: id, worldFromAnchor: world.concatenating(roomFromAnchor).values,
            classification: id == "floor" ? "floor" : "ceiling", alignment: "horizontal", extentWidth: width,
            extentHeight: depth, anchorFromExtent: Transform4.identity.values,
            boundaryVertices: [
                [-width / 2, -depth / 2, 0], [width / 2, -depth / 2, 0], [width / 2, depth / 2, 0],
                [-width / 2, depth / 2, 0],
            ])
    }

    /// Every wall as two triangles, floor to ceiling, in the room anchor's space.
    private static func wallGeometry(_ room: Room, anchorOrigin: Point3) -> VisionCaptureBundle.ClassifiedGeometry {
        var vertices: [[Double]] = []
        var indices: [UInt32] = []
        for wall in room.walls {
            let base = UInt32(vertices.count)
            for (point, y) in [
                (wall.start, 0.0), (wall.end, 0.0), (wall.end, room.ceilingHeight),
                (wall.start, room.ceilingHeight),
            ] {
                vertices.append([point.x - anchorOrigin.x, y - anchorOrigin.y, point.z - anchorOrigin.z])
            }
            indices += [base, base + 1, base + 2, base, base + 2, base + 3]
        }
        return VisionCaptureBundle.ClassifiedGeometry(
            classification: "wall", vertices: vertices, triangleIndices: indices)
    }
}

/// SplitMix64: a small, fast generator whose output depends only on its seed, so synthetic captures are reproducible.
struct SeededGenerator: RandomNumberGenerator {
    private var state: UInt64

    init(seed: UInt64) {
        state = seed
    }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }

    /// A uniform draw from `range`, which may be a single value.
    mutating func uniform(_ range: ClosedRange<Double>) -> Double {
        let unit = Double(next() >> 11) / Double(1 << 53)
        return range.lowerBound + (range.upperBound - range.lowerBound) * unit
    }

    /// A normal draw with mean zero and standard deviation `sigma` (Box–Muller); exactly zero when `sigma` is zero.
    mutating func gaussian(_ sigma: Double) -> Double {
        let u1 = 1 - uniform(0...1)
        let u2 = uniform(0...1)
        guard sigma > 0 else { return 0 }
        return sigma * (-2 * log(u1)).squareRoot() * cos(2 * .pi * u2)
    }
}
