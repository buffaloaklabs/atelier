import Foundation

/// The source-independent last stage of extraction: world-frame walls and openings in, a validated `Room` out.
///
/// Both extractors end here, so nothing about the result depends on which device produced it except
/// `provenance.source`.
struct CaptureAssembly {
    var name: String
    var source: CaptureProvenance.Source
    var capturedAt: Date
    /// World y of the floor.
    var floorY: Double
    var ceilingHeight: Double
    /// False when the ceiling height is an estimate rather than a measured ceiling.
    var ceilingObserved: Bool
    /// Walls on the world floor plane.
    var walls: [WallObservation]
    /// Openings in world coordinates, with world `center.y`.
    var openings: [OpeningObservation]
    var log: [ExtractionLog.Entry]
    var tolerances: WallLoopBuilder.Tolerances
    /// False when the capture's floor planes or surfaces disagree by more than `floorDisagreementLimit`.
    var floorConsistent = true
    /// What set `floorY`, such as `the largest floor plane, <id>`.
    var floorSource: String? = nil
    /// Wall observations to use only where the loop would otherwise infer a wall, in order of preference.
    var setAsideWalls: [SetAsideWall] = []

    /// Floor planes further apart than this mean the capture saw more than one floor, and the room is incomplete.
    static let floorDisagreementLimit = 0.05
    /// Floor planes further apart than this are logged as a warning.
    static let floorWarningLimit = 0.02

    /// The warning for floor heights (world y) that disagree, and whether they are consistent enough for a complete
    /// room. `kind` names what was measured, such as `floor planes`; `chosen` names the one used.
    static func checkFloors(_ heights: [Double], kind: String, chosen: String) -> (
        entry: ExtractionLog.Entry?, consistent: Bool
    ) {
        guard let low = heights.min(), let high = heights.max(), high - low > floorWarningLimit else {
            return (nil, true)
        }
        let consistent = high - low <= floorDisagreementLimit
        let message =
            "\(heights.count) \(kind) lie between \(String(format: "%.3f m", low)) and \(String(format: "%.3f m", high)), "
            + "\(String(format: "%.3f m", high - low)) apart; used \(chosen)"
            + (consistent
                ? ""
                : "; more than \(String(format: "%.2f m", floorDisagreementLimit)) apart, so the room is incomplete")
        return (.warning("floor", message, value: high - low), consistent)
    }

    func assemble() throws(CaptureError) -> ExtractedRoom {
        let loop = try WallLoopBuilder.build(walls, setAside: setAsideWalls, tolerances: tolerances)
        try CaptureAssembly.requireCounterclockwise(loop.outline)
        let frame = RoomFrame.choose(outlineInWorld: loop.outline, floorY: floorY)
        let (outline, order) = frame.roomOutline(fromWorld: loop.outline)
        let count = outline.count
        let sourceIDs = CaptureAssembly.loopWallIndices(roomVertexOrder: order).map { loop.walls[$0].sourceIDs }
        // A wall built from observed planes or surfaces, including ones the room anchor does not list, was detected;
        // one that closes the outline where nothing was observed was inferred.
        let roomWalls = (0..<count).map { index in
            Wall(
                id: "wall-\(index + 1)", start: outline[index], end: outline[(index + 1) % count],
                height: ceilingHeight,
                origin: sourceIDs[index].isEmpty ? .inferred : .detected)
        }

        var entries = log + loop.log
        if let floorSource {
            entries.append(.info("floor", "floor height from \(floorSource)", value: floorY))
        }
        for (wall, ids) in zip(roomWalls, sourceIDs) {
            entries.append(
                ids.isEmpty
                    ? .warning(wall.id, "inferred: no plane or surface was observed along this wall")
                    : .info(wall.id, "built from \(ids.joined(separator: ", "))", value: wall.length))
        }

        let roomOpenings = openings.map { observation in
            var converted = observation
            converted.center = frame.toRoom(observation.center)
            converted.normal = frame.directionToRoom(observation.normal)
            return converted
        }
        let projected = OpeningProjector.project(roomOpenings, onto: roomWalls, wallSourceIDs: sourceIDs)
        entries += projected.log
        let passages = CaptureAssembly.possiblePassages(
            loop.gaps.map { (frame.toRoom($0.from), frame.toRoom($0.to)) }, walls: roomWalls,
            openings: projected.openings)
        entries += passages.log

        let room = Room(
            id: CaptureAssembly.identifier(from: name), name: name, roomType: .unspecified, outline: outline,
            ceilingHeight: ceilingHeight, walls: roomWalls, openings: projected.openings, fixedFeatures: [],
            provenance: CaptureProvenance(
                source: source, capturedAt: capturedAt, notes: nil, worldFromRoom: frame.worldFromRoom))
        let validated: Room
        do {
            validated = try room.validated()
        } catch {
            throw .invalidRoom(error)
        }
        let isComplete = ceilingObserved && floorConsistent && !sourceIDs.contains { $0.isEmpty }
        return ExtractedRoom(
            room: validated,
            log: ExtractionLog(
                entries: entries, isComplete: isComplete, squaring: loop.squaring, possiblePassages: passages.spans,
                floorSource: floorSource))
    }

    /// A joined gap this wide could be an open archway, which ARKit has no classification for.
    static let possiblePassageWidths = 0.60...2.50

    /// The joined gaps (room frame) wide enough to be a passage and not filled by an opening, as spans on their walls,
    /// with a warning for each and a note for each gap an opening fills.
    static func possiblePassages(
        _ gaps: [(from: Vec2, to: Vec2)],
        walls: [Wall],
        openings: [Opening]
    ) -> (spans: [PassageSpan], log: [ExtractionLog.Entry]) {
        var spans: [PassageSpan] = []
        var log: [ExtractionLog.Entry] = []
        for gap in gaps {
            let middle = (gap.from + gap.to) * 0.5
            guard
                let wall = walls.min(by: {
                    $0.segment.distance(to: middle) < $1.segment.distance(to: middle)
                })
            else { continue }
            let direction = wall.segment.direction
            let along = [gap.from, gap.to].map { ($0 - wall.start).dot(direction) }
            let low = max(0, along.min() ?? 0)
            let high = min(wall.length, along.max() ?? 0)
            let width = high - low
            guard possiblePassageWidths.contains(width) else { continue }
            let filler = openings.first { opening in
                opening.wallID == wall.id
                    && min(high, opening.offset + opening.width) - max(low, opening.offset) >= width / 2
            }
            let place = String(format: "%.3f m from its start, %.3f m wide", low, width)
            if let filler {
                log.append(.info(wall.id, "the joined gap \(place) holds \(filler.id); not a passage", value: width))
                continue
            }
            let span = PassageSpan(wallID: wall.id, offset: low, width: width)
            spans.append(span)
            log.append(
                .warning(
                    wall.id,
                    "possible passage: a gap between wall planes \(place) was closed as wall. If it is an open "
                        + "archway, add it by hand with:\n  --passage \(span.argument)", value: width))
        }
        return (spans, log)
    }

    /// For each room wall, the index of the loop wall it came from, given `order` from
    /// `RoomFrame.roomOutline(fromWorld:)` (room vertex `i` is loop vertex `order[i]`) and loop wall `k` running from
    /// loop vertex `k` to `k + 1`.
    ///
    /// Room wall `i` runs from loop vertex `order[i]` to `order[i + 1]`. When the room keeps the loop's winding that is
    /// loop wall `order[i]`; when it reverses it, it is the loop wall ending at `order[i]`, which starts at
    /// `order[i + 1]`.
    static func loopWallIndices(roomVertexOrder order: [Int]) -> [Int] {
        let count = order.count
        return order.indices.map { index in
            let from = order[index]
            let to = order[(index + 1) % count]
            return to == (from + 1) % count ? from : to
        }
    }

    /// Throws unless `outline` runs counterclockwise as seen from above (a negative shoelace sum), which
    /// `WallLoopBuilder` guarantees; a clockwise loop means the builder's walls and outline disagree.
    static func requireCounterclockwise(_ outline: [Vec2]) throws(CaptureError) {
        guard shoelaceSum(outline) < 0 else {
            throw .inconsistentOutline(
                "the wall loop runs clockwise as seen from above, so its walls cannot be matched to room wall IDs")
        }
    }

    /// A room ID from a display name: lowercase ASCII letters and digits, runs of anything else as one hyphen.
    static func identifier(from name: String) -> String {
        var result = ""
        for character in name.lowercased() {
            if character.isASCII && (character.isLetter || character.isNumber) {
                result.append(character)
            } else if !result.isEmpty && result.last != "-" {
                result.append("-")
            }
        }
        while result.last == "-" { result.removeLast() }
        return result.isEmpty ? "room" : result
    }
}

/// The last component of an ARKit or RoomPlan case name, lowercased: `SurfaceClassification.wall` and `Wall` are both
/// `wall`.
func caseLabel(_ text: String) -> String {
    (text.split(separator: ".").last.map(String.init) ?? text).lowercased()
}
