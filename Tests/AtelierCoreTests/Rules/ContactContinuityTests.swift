import Foundation
import Testing

@testable import AtelierCore

/// A sweep's reading moves continuously as an item moves or turns near a barrier, and never reads longer than the
/// floor (ruling of 2026-09-28 on the M0 re-review's F1, refined on 2026-09-29): it is the distance at which a barrier
/// reaches the end inset into the side of the strip the edge sweeps, or `containmentTolerance` past its start
/// (`SweepReference`).
struct ContactContinuityTests {
    /// The 5 × 4 m room of `WallContactTests`, with a sliding door in its top wall (`wall-4`, z = 0).
    static func room() throws -> Room {
        try makeRoom(
            outline: [Vec2(x: 0, z: 0), Vec2(x: 0, z: 4), Vec2(x: 5, z: 4), Vec2(x: 5, z: 0)],
            openings: [
                Opening(
                    id: "door-1", kind: .door, wallID: "wall-4", offset: 2.0, width: 0.9, sillHeight: 0,
                    height: 2.03, swing: DoorSwing(style: .sliding, hinge: .nearStart, direction: .inward))
            ]
        ).validated()
    }

    /// The re-review's J1 edge: 0.6 m long, its near end `gap` from the left wall at z = 1, swept down the page and
    /// turned `degrees` toward that wall, with about 3 m of floor beyond.
    static func j1Reading(_ context: RuleContext, gap: Double, degrees: Double) -> Double {
        let angle = degrees * .pi / 180
        let near = Vec2(x: gap, z: 1)
        let edge = Segment(a: near, b: near + Vec2(x: cos(angle), z: sin(angle)) * 0.6)
        return context.wallDistance(from: edge, direction: Vec2(x: -sin(angle), z: cos(angle)))
    }

    @Test func theReferenceAgreesWithItsClosedForm() throws {
        let room = try Self.room()
        let barriers = SweepReference.barriers(room: room, layout: makeLayout(roomID: room.id), ignoring: [])
        for gap in [-0.01, -0.005, 0, 0.005, 0.0099, 0.0101, 0.02, 0.04] {
            for degrees in [0.0, 0.2, 0.5, 1, 3, 4.9, 5, 5.1, 10] {
                let angle = degrees * .pi / 180
                let near = Vec2(x: gap, z: 1)
                let edge = Segment(a: near, b: near + Vec2(x: cos(angle), z: sin(angle)) * 0.6)
                let brute = SweepReference.reading(
                    from: edge, direction: Vec2(x: -sin(angle), z: cos(angle)), barriers: barriers)
                let closed = SweepReference.straightWall(gap: gap, degrees: degrees)
                #expect(isClose(brute, closed, within: 1e-5), "gap \(gap), \(degrees)°: \(brute) and \(closed)")
            }
        }
    }

    /// J1 over a grid of gaps (−1 to +4 cm in 0.1 mm steps) and angles (0° to 10° in 0.05° steps): every reading is
    /// within 1 mm of the reference, and between neighbors along either axis it changes by at most the reference's
    /// own change plus 2 cm.
    @Test func sweepReadingIsContinuousAcrossTheBand() throws {
        let room = try Self.room()
        let context = RuleContext(room: room, layout: makeLayout(roomID: room.id))
        let gaps = (0...500).map { -0.01 + Double($0) * 0.0001 }
        let angles = (0...200).map { Double($0) * 0.05 }
        let readings = gaps.map { gap in angles.map { Self.j1Reading(context, gap: gap, degrees: $0) } }
        let references = gaps.map { gap in angles.map { SweepReference.straightWall(gap: gap, degrees: $0) } }
        var problems: [String] = []
        for i in gaps.indices {
            for j in angles.indices {
                let reading = readings[i][j]
                let reference = references[i][j]
                let at = "gap \(gaps[i]), \(angles[j])°"
                if !reading.isFinite || abs(reading - reference) > 0.001 {
                    problems.append("\(at): reads \(reading), reference \(reference)")
                }
                for (k, l) in [(i - 1, j), (i, j - 1)] where k >= 0 && l >= 0 {
                    let change = abs(reading - readings[k][l])
                    let allowed = abs(reference - references[k][l]) + 0.02
                    if change > allowed {
                        problems.append(
                            "\(at): changes \(change) from gap \(gaps[k]), \(angles[l])°, reference changes \(allowed - 0.02)"
                        )
                    }
                }
            }
        }
        #expect(
            problems.isEmpty, "\(problems.count) problems; the first: \(problems.prefix(12).joined(separator: "; "))")
    }

    /// `piece` facing up the page and turned `degrees` toward `wall` (yaw 180 + `degrees`), its deepest corner `gap`
    /// from that wall (negative past it). Against the side wall its back also touches the bottom wall.
    static func layout(
        _ piece: WallContactTests.Piece, against wall: WallContactTests.Wall, gap: Double, degrees: Double
    )
        -> Layout
    {
        var item = makeItem(
            id: "\(piece.kind.rawValue)-1", kind: piece.kind, size: piece.size, position: .zero,
            yawDegrees: Angle.normalized(180 + degrees))
        let corners = item.footprint.corners
        let maxZ = corners.map(\.z).max() ?? 0
        switch wall {
        case .behind: item.position = Vec2(x: 2.5, z: 4 - gap - maxZ)
        case .side: item.position = Vec2(x: gap - (corners.map(\.x).min() ?? 0), z: 4 - maxZ)
        }
        return makeLayout(items: [item])
    }

    /// Each rule's measurements in meters, keyed by rule, finding and measurement name.
    static func meterReadings(_ report: RuleReport) -> [String: Double] {
        var readings: [String: Double] = [:]
        var counts: [RuleID: Int] = [:]
        for finding in report.findings {
            let index = counts[finding.ruleID, default: 0]
            counts[finding.ruleID] = index + 1
            for measurement in finding.measurements where measurement.unit == .meters {
                readings["\(finding.ruleID) #\(index) \(measurement.name)"] = measurement.value
            }
        }
        return readings
    }

    /// The steps in `series` that exceed 0.05 m and four times each neighboring step: a steep but continuous reading
    /// changes by similar amounts on neighboring steps, and a jump does not.
    static func jumps(in series: [[String: Double]], labels: [String]) -> [String] {
        let keys = Set(series.flatMap(\.keys)).sorted()
        var found: [String] = []
        for key in keys {
            let values = series.map { $0[key] }
            let steps: [Double?] = values.indices.dropLast().map { index in
                guard let a = values[index], let b = values[index + 1], a.isFinite, b.isFinite else { return nil }
                return abs(b - a)
            }
            for (index, step) in steps.enumerated() {
                guard let step, step > 0.05 else { continue }
                let before = index > 0 ? steps[index - 1] : nil
                let after = index + 1 < steps.count ? steps[index + 1] : nil
                if (before.map { step > 4 * $0 } ?? true) && (after.map { step > 4 * $0 } ?? true) {
                    let from = values[index].map { String(format: "%.4f", $0) } ?? "-"
                    let to = values[index + 1].map { String(format: "%.4f", $0) } ?? "-"
                    found.append("\(key): \(from) at \(labels[index]) to \(to) at \(labels[index + 1])")
                }
            }
        }
        return found
    }

    /// Every piece of `WallContactTests`, against the wall behind it and the wall beside it: the gap swept from −1 to
    /// +4 cm in 0.5 mm steps at six turns toward the wall, and the turn swept from square to 10° in 0.02° steps at six
    /// gaps. No reading of the rules that measure from an edge to a wall jumps between neighboring poses.
    ///
    /// `passageConnectivity` reads a sweep only to choose a narrow bed's side; its widths come from the clearance
    /// field, which no sweep touches, and building that field for all 36,120 poses would take the test many minutes.
    /// So its side choice is checked here as the clear distance beside the side it chooses, and its widths are not.
    @Test(arguments: WallContactTests.pieces, WallContactTests.Wall.allCases)
    func wallReadingsDoNotJumpAsAnItemMoves(piece: WallContactTests.Piece, wall: WallContactTests.Wall) throws {
        let room = try Self.room()
        let catalog = RuleCatalog(
            rules: RuleCatalog.standard.rules.filter {
                WallContactTests.wallRules.contains($0.id) && $0.id != "passageConnectivity"
            })
        var poses: [[(gap: Double, degrees: Double)]] = []
        for degrees in [0.3, 1, 3, 4.9, 5.1, 7] {
            poses.append((0...100).map { (gap: -0.01 + Double($0) * 0.0005, degrees: degrees) })
        }
        for gap in [0, 0.005, 0.0099, 0.0101, 0.02, 0.035] {
            poses.append((0...500).map { (gap: gap, degrees: Double($0) * 0.02) })
        }
        var problems: [String] = []
        for series in poses {
            var readings: [[String: Double]] = []
            var labels: [String] = []
            for pose in series {
                let layout = Self.layout(piece, against: wall, gap: pose.gap, degrees: pose.degrees)
                let report = catalog.evaluate(room: room, layout: layout)
                let label = String(format: "gap %.4f, %.2f°", pose.gap, pose.degrees)
                for finding in report.findings where finding.message.contains("Could not measure") {
                    problems.append("\(label): \(finding.message)")
                }
                var meters = Self.meterReadings(report)
                let context = RuleContext(room: room, layout: layout)
                let item = layout.items[0]
                let box = item.footprint
                for point in context.accessPoints where point.side == .left || point.side == .right {
                    let (edge, direction) =
                        point.side == .left ? (box.leftEdge, -box.right) : (box.rightEdge, box.right)
                    meters["passageConnectivity access side"] = context.clearDistance(
                        from: edge, direction: direction, ignoring: [item.id])
                }
                readings.append(meters)
                labels.append(label)
            }
            problems += Self.jumps(in: readings, labels: labels)
        }
        #expect(
            problems.isEmpty, "\(problems.count) problems; the first: \(problems.prefix(12).joined(separator: "; "))")
    }

    // MARK: - Random poses

    /// A seeded SplitMix64 generator, so the poses are the same on every run and machine.
    struct SeededGenerator: RandomNumberGenerator {
        var state: UInt64

        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
    }

    /// `room` turned `degrees` about the origin, its fixed features with it.
    static func turned(_ room: Room, by degrees: Double) throws -> Room {
        guard degrees != 0 else { return room }
        func turn(_ point: Vec2) -> Vec2 { point.rotated(byDegrees: degrees) }
        var turned = room
        turned.outline = room.outline.map(turn)
        turned.walls = room.walls.map { Wall(id: $0.id, start: turn($0.start), end: turn($0.end), height: $0.height) }
        turned.fixedFeatures = room.fixedFeatures.map { feature in
            var feature = feature
            feature.footprint.center = turn(feature.footprint.center)
            feature.footprint.yawDegrees = Angle.normalized(feature.footprint.yawDegrees + degrees)
            return feature
        }
        return try turned.validated()
    }

    /// A sliding door in `wallID`, so routes can be checked.
    static func door(in wallID: String, offset: Double) -> Opening {
        Opening(
            id: "door-1", kind: .door, wallID: wallID, offset: offset, width: 0.9, sillHeight: 0, height: 2.03,
            swing: DoorSwing(style: .sliding, hinge: .nearStart, direction: .inward))
    }

    /// The eight fixture rooms, each square and turned 0.2° and −0.3°, and three synthetic rooms: an L shape, a room
    /// with a 10 cm tongue of wall reaching 2 m into it, and a rectangle with a column and a built-in.
    static func poseRooms() throws -> [(name: String, room: Room)] {
        var rooms: [(name: String, room: Room)] = []
        for name in fixtureCatalog.rooms() {
            let room = try fixtureCatalog.room(name)
            for degrees in [0.0, 0.2, -0.3] {
                rooms.append(("\(name) at \(degrees)°", try turned(room, by: degrees)))
            }
        }
        rooms.append(
            (
                "L shape",
                try makeRoom(outline: lShapedOutline.vertices, openings: [door(in: "wall-1", offset: 2)]).validated()
            ))
        rooms.append(
            (
                "tongue",
                try makeRoom(
                    outline: [
                        Vec2(x: 0, z: 0), Vec2(x: 0, z: 4), Vec2(x: 5, z: 4), Vec2(x: 5, z: 0), Vec2(x: 2.55, z: 0),
                        Vec2(x: 2.55, z: 2), Vec2(x: 2.45, z: 2), Vec2(x: 2.45, z: 0),
                    ],
                    openings: [door(in: "wall-1", offset: 1.5)]
                ).validated()
            ))
        rooms.append(
            (
                "column and built-in",
                try makeRoom(
                    outline: rectangle(width: 5, depth: 4).vertices, openings: [door(in: "wall-1", offset: 1.5)],
                    fixedFeatures: [
                        FixedFeature(
                            id: "column-1", kind: .column,
                            footprint: OrientedBox(center: Vec2(x: 3.5, z: 1.5), width: 0.4, depth: 0.4, yawDegrees: 0),
                            height: 2.44, blocksFloor: true),
                        FixedFeature(
                            id: "built-in-1", kind: .builtIn,
                            footprint: OrientedBox(
                                center: Vec2(x: 4.8, z: 3.0), width: 1.2, depth: 0.4, yawDegrees: 270),
                            height: 2.0, blocksFloor: true),
                    ]
                ).validated()
            ))
        return rooms
    }

    /// The pieces the random poses place: those of `WallContactTests` and an armchair.
    static let posePieces =
        WallContactTests.pieces + [
            WallContactTests.Piece(kind: .armchair, size: ItemSize(width: 0.8, depth: 0.8, height: 0.8))
        ]

    /// A random pose of one piece in `room`: most against a wall (back or side to it, turned up to 8° either way, its
    /// back from 1.2 cm into the wall to 5 cm off it), the rest anywhere at any yaw.
    static func randomPose(in room: Room, using generator: inout SeededGenerator) -> PlacedItem {
        let piece = posePieces.randomElement(using: &generator)!
        var item = makeItem(id: "item", kind: piece.kind, size: piece.size, position: .zero)
        if Double.random(in: 0..<1, using: &generator) < 0.6, let wall = room.walls.randomElement(using: &generator) {
            let sideways = Bool.random(using: &generator)
            let inward = wall.inwardNormal
            let facing = atan2(inward.x, inward.z) * 180 / .pi
            let turn = Double.random(in: -8...8, using: &generator)
            item.yawDegrees = Angle.normalized(facing + (sideways ? 90 : 0) + turn)
            let reach = (sideways ? piece.size.width : piece.size.depth) / 2
            let gap = Double.random(in: -0.012...0.05, using: &generator)
            let along = Double.random(in: 0.05...0.95, using: &generator)
            item.position = wall.segment.point(at: along * wall.length) + inward * (reach + gap)
        } else {
            let bounds = room.outlinePolygon.boundingBox
            item.position = Vec2(
                x: Double.random(in: bounds.min.x...bounds.max.x, using: &generator),
                z: Double.random(in: bounds.min.z...bounds.max.z, using: &generator))
            item.yawDegrees = Double.random(in: 0..<360, using: &generator)
        }
        return item
    }

    struct PoseStatistics: Sendable {
        var poses = 0
        var sweeps = 0
        var largestOverRead = -Double.infinity
        var shortByMoreThanAnInch = 0
        var problems: [String] = []
    }

    /// How many of `count` random poses each of the `poseRooms()` gets: the count spread evenly, rounded up.
    static func posesPerRoom(count: Int) throws -> Int {
        let rooms = try poseRooms().count
        return (count + rooms - 1) / rooms
    }

    /// Random single-item poses that every hard rule accepts, `perRoom` of them in the pose room at `index` of
    /// `poseRooms()`: each sweep from the item's four edges outward is finite and within 1 mm of `SweepReference`.
    static func checkRandomPoses(perRoom: Int, roomAt index: Int) throws -> (name: String, statistics: PoseStatistics) {
        let entry = try poseRooms()[index]
        // The hard rules other than `passageConnectivity` are cheap and reject most poses; it builds a clearance field.
        let cheapHardRules = RuleCatalog(
            rules: RuleCatalog.standard.rules.filter { $0.severity == .hard && $0.id != "passageConnectivity" })
        let routes = RuleCatalog(rules: RuleCatalog.standard.rules.filter { $0.id == "passageConnectivity" })
        var generator = SeededGenerator(state: 0x5EED_0000 + UInt64(index))
        var statistics = PoseStatistics()
        var attempts = 0
        while statistics.poses < perRoom && attempts < perRoom * 40 {
            attempts += 1
            let item = randomPose(in: entry.room, using: &generator)
            let layout = makeLayout(items: [item], roomID: entry.room.id)
            guard cheapHardRules.evaluate(room: entry.room, layout: layout).isValid,
                routes.evaluate(room: entry.room, layout: layout).isValid
            else { continue }
            statistics.poses += 1
            let context = RuleContext(room: entry.room, layout: layout)
            let barriers = SweepReference.barriers(room: entry.room, layout: layout, ignoring: [item.id])
            let box = item.footprint
            let sweeps = [
                ("front", box.frontEdge, box.forward), ("back", box.backEdge, -box.forward),
                ("left", box.leftEdge, -box.right), ("right", box.rightEdge, box.right),
            ]
            for (name, edge, direction) in sweeps {
                statistics.sweeps += 1
                let reading = context.clearDistance(from: edge, direction: direction, ignoring: [item.id])
                let reference = SweepReference.reading(from: edge, direction: direction, barriers: barriers)
                statistics.largestOverRead = max(statistics.largestOverRead, reading - reference)
                if reading < reference - 0.025 { statistics.shortByMoreThanAnInch += 1 }
                if !reading.isFinite || !(abs(reading - reference) <= 0.001) {
                    statistics.problems.append(
                        "\(entry.name), \(item.kind) at \(item.position) yaw \(item.yawDegrees), \(name): "
                            + "reads \(reading), reference \(reference)")
                }
            }
        }
        return (entry.name, statistics)
    }

    /// R2 and R4: at least 1,000 random poses the hard rules accept, in fixture rooms square and turned and in three
    /// synthetic rooms, one test case per room so that the rooms run side by side within the test run's width.
    /// `ATELIER_SWEEP_POSES` sets another count, such as the re-review's 3,750 in a release build.
    @Test(arguments: try ContactContinuityTests.poseRooms().indices)
    func noAcceptedPoseReadsLongerThanTheFloor(room index: Int) throws {
        let count = ProcessInfo.processInfo.environment["ATELIER_SWEEP_POSES"].flatMap(Int.init) ?? 1000
        let perRoom = try Self.posesPerRoom(count: count)
        let (name, statistics) = try Self.checkRandomPoses(perRoom: perRoom, roomAt: index)
        print(
            "noAcceptedPoseReadsLongerThanTheFloor: \(name): \(statistics.poses) poses, \(statistics.sweeps) sweeps, "
                + "largest over-read \(statistics.largestOverRead) m, \(statistics.shortByMoreThanAnInch) more than "
                + "2.5 cm short, \(statistics.problems.count) problems")
        // Every room reaching its share is what makes the whole at least `count`.
        #expect(statistics.poses >= perRoom, "\(name)")
        #expect(
            statistics.problems.isEmpty,
            "\(name): \(statistics.problems.count) problems; the first: \(statistics.problems.prefix(12).joined(separator: "; "))"
        )
    }
}
