import Foundation

/// Extracts a room from a Vision Pro capture: wall, door, window, floor and ceiling planes, with the room anchor's
/// classified wall geometry as a fallback.
///
/// When the bundle has room anchors, only the planes of the current room (by `planeAnchorIDs`) are used; every other
/// plane is logged as discarded. Walls come from wall-classified vertical planes. When fewer than three exist and the
/// room anchor carries wall-classified geometry, vertical planes are fitted to that geometry instead (triangles grouped
/// by normal and offset), and the log says so.
///
/// ARKit's room anchor can leave out a partial plane of its own room, so a wall-classified plane it does not list is set
/// aside rather than dropped. Where the wall loop would infer a wall, it first tries those planes, then walls fitted to
/// the room anchor's wall geometry, and uses one that lies along the gap, with a warning (see `WallLoopBuilder`). An
/// unlisted wall plane that is not used is logged as a warning.
///
/// A plane's horizontal extent is read from its `boundaryVertices` when present: the wall segment is fitted to their
/// projection on the floor plane, the extent is not consulted, and a plane with vertices but a malformed extent is
/// still used. Without vertices it is read from the extent: `extentWidth` along the extent's local x, which must be
/// horizontal for a wall, door or window, and `extentHeight` along whichever of its local y and z is closer to
/// vertical. That makes extraction independent of whether ARKit puts a plane's normal on local y or local z.
///
/// ARKit has no classification for a passage. Doors and windows arrive as their own planes, but an open archway
/// arrives only as a gap between two wall planes on one line. The wall loop joins those planes into one wall across
/// the gap and logs the join at info level with the gap's width as its `value`; no opening is created, so the room
/// shows a solid wall there until the user adds the passage. RoomPlan, which reports archways as `opening` surfaces,
/// does not have this limitation.
public struct VisionCaptureExtractor: CaptureSource {
    public typealias Raw = VisionCaptureBundle

    public static let sourceKind = CaptureProvenance.Source.visionPro

    public var tolerances: WallLoopBuilder.Tolerances

    public init(tolerances: WallLoopBuilder.Tolerances = .standard) {
        self.tolerances = tolerances
    }

    public func extract(_ bundle: VisionCaptureBundle, name: String) throws(CaptureError) -> ExtractedRoom {
        var log: [ExtractionLog.Entry] = []
        let (planes, anchor, unlisted) = selectPlanes(bundle, log: &log)

        var walls: [(id: String, geometry: PlaneGeometry)] = []
        var openings: [(id: String, kind: Opening.Kind, geometry: PlaneGeometry)] = []
        var floors: [(id: String, geometry: PlaneGeometry)] = []
        var ceilings: [(id: String, geometry: PlaneGeometry)] = []
        for plane in planes {
            guard let geometry = PlaneGeometry(plane) else {
                log.append(.warning(plane.id, "plane has a malformed transform or extent; discarded"))
                continue
            }
            let classification = caseLabel(plane.classification)
            if let recorded = plane.boundaryVertices, !geometry.readFromVertices,
                ["wall", "door", "window", "floor", "ceiling"].contains(classification)
            {
                log.append(
                    .warning(
                        plane.id,
                        "\(classification) plane's recorded vertices are unusable (\(recorded.count) given, at least "
                            + "three [x, y, z] points needed); read from its extent, whose axis layout is unverified"))
            }
            switch (classification, geometry.isVertical) {
            case ("wall", true): walls.append((plane.id, geometry))
            case ("door", true): openings.append((plane.id, .door, geometry))
            case ("window", true): openings.append((plane.id, .window, geometry))
            case ("floor", false): floors.append((plane.id, geometry))
            case ("ceiling", false): ceilings.append((plane.id, geometry))
            case ("wall", false), ("door", false), ("window", false), ("floor", true), ("ceiling", true):
                log.append(
                    .warning(
                        plane.id,
                        "\(classification) plane is \(geometry.isVertical ? "vertical" : "not vertical"); discarded"))
            default:
                log.append(.info(plane.id, "\(classification) plane is not part of the room shell; not used"))
            }
        }

        checkConsistency(
            walls: walls.map(\.geometry), shell: (walls + floors + ceilings).map(\.geometry) + openings.map(\.geometry),
            log: &log)
        let (floorY, floorConsistent, floorSource) = chooseFloor(floors, walls: walls.map(\.geometry), log: &log)

        var wallObservations = walls.map { wall in
            WallObservation(
                segment: wall.geometry.segment, height: wall.geometry.top - floorY, sourceIDs: [wall.id])
        }
        var setAside: [SetAsideWall] = []
        for plane in unlisted {
            guard let geometry = PlaneGeometry(plane), geometry.isVertical else {
                log.append(
                    .warning(
                        plane.id, "wall plane is not in the current room and is malformed or not vertical; discarded"))
                continue
            }
            setAside.append(
                SetAsideWall(
                    observation: WallObservation(
                        segment: geometry.segment, height: geometry.top - floorY, sourceIDs: [plane.id]),
                    description: "a wall plane the room anchor does not list",
                    unusedMessage: "wall plane is not in the current room and does not lie along a gap in its outline; "
                        + "discarded"))
        }
        if let anchor {
            let fitted = MeshWallFitter.fit(anchor, floorY: floorY)
            if wallObservations.count < 3, !fitted.isEmpty {
                log.append(
                    .warning(
                        anchor.id,
                        "only \(wallObservations.count) wall plane(s) found; fitted \(fitted.count) wall(s) to the room "
                            + "anchor's wall geometry instead"))
                wallObservations = fitted
            } else {
                setAside += fitted.map {
                    SetAsideWall(
                        observation: $0, description: "the room anchor's classified wall geometry", unusedMessage: nil)
                }
            }
        }

        let (ceilingHeight, ceilingObserved) = chooseCeiling(
            ceilings, floorY: floorY, wallHeights: wallObservations.map(\.height), log: &log)

        let openingObservations = openings.map { opening in
            OpeningObservation(
                kind: opening.kind, center: opening.geometry.center, width: opening.geometry.width,
                height: opening.geometry.top - opening.geometry.bottom, normal: opening.geometry.normal,
                sourceID: opening.id)
        }

        return try CaptureAssembly(
            name: name, source: Self.sourceKind, capturedAt: bundle.capturedAt, floorY: floorY,
            ceilingHeight: ceilingHeight, ceilingObserved: ceilingObserved, walls: wallObservations,
            openings: openingObservations, log: log, tolerances: tolerances, floorConsistent: floorConsistent,
            floorSource: floorSource, setAsideWalls: setAside
        ).assemble()
    }

    /// The planes of the current room, its room anchor, and the wall planes the anchor does not list, which are set
    /// aside rather than logged; all planes and `nil` when the bundle has no room anchor.
    private func selectPlanes(
        _ bundle: VisionCaptureBundle,
        log: inout [ExtractionLog.Entry]
    ) -> (
        planes: [VisionCaptureBundle.PlaneRecord], anchor: VisionCaptureBundle.RoomAnchorRecord?,
        unlistedWalls: [VisionCaptureBundle.PlaneRecord]
    ) {
        guard !bundle.roomAnchors.isEmpty else {
            log.append(.info("planes", "the capture has no room anchor; used all \(bundle.planes.count) planes"))
            return (bundle.planes, nil, [])
        }
        let anchor: VisionCaptureBundle.RoomAnchorRecord
        if let current = bundle.roomAnchors.first(where: \.isCurrentRoom) {
            anchor = current
        } else {
            anchor = bundle.roomAnchors.max { $0.planeAnchorIDs.count < $1.planeAnchorIDs.count }!
            log.append(
                .warning(anchor.id, "no room anchor is marked current; used the one with the most planes"))
        }
        let ids = Set(anchor.planeAnchorIDs)
        guard !ids.isEmpty else {
            log.append(.warning(anchor.id, "the room anchor lists no planes; used all \(bundle.planes.count) planes"))
            return (bundle.planes, anchor, [])
        }
        var kept: [VisionCaptureBundle.PlaneRecord] = []
        var unlistedWalls: [VisionCaptureBundle.PlaneRecord] = []
        for plane in bundle.planes {
            if ids.contains(plane.id) {
                kept.append(plane)
            } else if caseLabel(plane.classification) == "wall" {
                unlistedWalls.append(plane)
            } else {
                log.append(
                    .info(plane.id, "\(caseLabel(plane.classification)) plane is not in the current room; discarded"))
            }
        }
        let outside = bundle.planes.count - kept.count
        if outside * 2 > bundle.planes.count {
            log.append(
                .warning(
                    anchor.id,
                    "\(outside) of \(bundle.planes.count) planes are not in the current room's planeAnchorIDs and were "
                        + "discarded; the capture may have left the room, or the room anchor may be the wrong one",
                    value: Double(outside)))
        }
        return (kept, anchor, unlistedWalls)
    }

    /// Warns when the planes' two descriptions disagree: when the median wall plane's vertices do not match its
    /// extent's bounds (see `PlaneGeometry.verticesMatchExtentBounds`), and when any plane's vertices do not fit
    /// inside its extent. Also counts the shell planes read from their extents.
    private func checkConsistency(walls: [PlaneGeometry], shell: [PlaneGeometry], log: inout [ExtractionLog.Entry]) {
        // The median wall plane does not match (taking "does not match" as 1 and "matches" as 0, and needing both
        // middle planes of an even count) exactly when more than half of the wall planes do not.
        let matches = walls.compactMap(\.verticesMatchExtentBounds)
        let mismatched = matches.filter { !$0 }.count
        if mismatched * 2 > matches.count {
            log.append(
                .warning(
                    "planes",
                    String(
                        format: "%d of %d wall planes have vertices whose bounds do not match their extent (the "
                            + "bounds' middle more than %.2f m from the extent's center, or their span more than %.2f m "
                            + "longer or %.0f%% shorter than the extent, along either of its axes); the vertices or the "
                            + "extent are not laid out as assumed, so check that the overlays sat on the walls",
                        mismatched, matches.count, PlaneGeometry.boundsCenterTolerance,
                        PlaneGeometry.boundsOverspanTolerance, (1 - PlaneGeometry.boundsMinimumSpanShare) * 100),
                    value: Double(mismatched)))
        }
        let checked = shell.compactMap(\.verticesFitExtent)
        let misfits = checked.filter { !$0 }.count
        if misfits > 0 {
            log.append(
                .warning(
                    "planes",
                    "\(misfits) of \(checked.count) planes with both vertices and an extent have vertices that do not "
                        + "fit inside the extent; the extent's axes may not be laid out as assumed",
                    value: Double(misfits)))
        }
        let fromExtents = shell.filter { !$0.readFromVertices }.count
        if fromExtents > 0 {
            log.append(
                .warning(
                    "planes",
                    "\(fromExtents) of \(shell.count) wall, door, window, floor and ceiling planes were read from their "
                        + "extents instead of their vertices; the extent's axis layout is unverified",
                    value: Double(fromExtents)))
        }
    }

    private func chooseFloor(
        _ floors: [(id: String, geometry: PlaneGeometry)],
        walls: [PlaneGeometry],
        log: inout [ExtractionLog.Entry]
    ) -> (y: Double, consistent: Bool, source: String) {
        guard let largest = floors.max(by: { $0.geometry.area < $1.geometry.area }) else {
            let bottom = walls.map(\.bottom).min() ?? 0
            log.append(
                .warning("floor", "no floor plane; took the floor from the lowest wall plane", value: bottom))
            return (bottom, true, "the bottom of the lowest wall plane (no floor plane was found)")
        }
        let check = CaptureAssembly.checkFloors(
            floors.map(\.geometry.center.y), kind: "floor planes", chosen: "the largest, \(largest.id)")
        if let entry = check.entry { log.append(entry) }
        return (largest.geometry.center.y, check.consistent, "the largest floor plane, \(largest.id)")
    }

    private func chooseCeiling(
        _ ceilings: [(id: String, geometry: PlaneGeometry)],
        floorY: Double,
        wallHeights: [Double],
        log: inout [ExtractionLog.Entry]
    ) -> (height: Double, observed: Bool) {
        guard let largest = ceilings.max(by: { $0.geometry.area < $1.geometry.area }) else {
            let height = wallHeights.max() ?? 0
            log.append(
                .warning(
                    "ceiling", String(format: "no ceiling plane; took %.3f m from the tallest wall", height),
                    value: height))
            return (height, false)
        }
        let heights = ceilings.map(\.geometry.center.y)
        if let low = heights.min(), let high = heights.max(), high - low > 0.02 {
            log.append(
                .warning(
                    "ceiling",
                    "\(ceilings.count) ceiling planes differ in height by \(String(format: "%.3f", high - low)) m; "
                        + "used the largest, \(largest.id)", value: high - low))
        }
        return (largest.geometry.center.y - floorY, true)
    }
}

// MARK: - Plane geometry

/// A plane's position and size in world coordinates.
private struct PlaneGeometry {
    var center: Point3
    /// Unit horizontal direction along the plane (for a vertical plane).
    var axis: Vec2
    /// Unit horizontal normal (for a vertical plane).
    var normal: Vec2
    /// Size along `axis`.
    var width: Double
    var bottom: Double
    var top: Double
    var isVertical: Bool
    var area: Double
    /// True when the plane was read from its `boundaryVertices`; false when from its extent.
    var readFromVertices: Bool
    /// With both vertices and an extent: whether the vertices' bounds match the extent along both of its in-plane
    /// axes (local x, and whichever of local y and z the vertices spread along more). Per axis, the middle of the
    /// bounds ((min + max) / 2) must lie within `boundsCenterTolerance` of the extent's center, and their span
    /// (max − min) must be at most the extent's size plus `boundsOverspanTolerance` and at least
    /// `boundsMinimumSpanShare` of it. Bounds, not the mean: an irregular outline moves the vertices' mean by tens of
    /// centimeters while its bounds still match.
    var verticesMatchExtentBounds: Bool?
    /// With both vertices and an extent: whether every vertex lies within the extent, allowing
    /// `extentFitTolerance`. The extent's width runs along its local x and its height along whichever of local y and
    /// z the vertices spread along more.
    var verticesFitExtent: Bool?

    static let extentFitTolerance = 0.05
    static let boundsCenterTolerance = 0.05
    static let boundsOverspanTolerance = 0.05
    static let boundsMinimumSpanShare = 0.9

    /// Whether bounds whose middle lies `middle` from the extent's center and which span `span` match an extent
    /// `size` long.
    static func boundsMatch(middle: Double, span: Double, size: Double) -> Bool {
        abs(middle) <= boundsCenterTolerance && span <= size + boundsOverspanTolerance
            && span >= boundsMinimumSpanShare * size
    }

    var segment: Segment {
        let middle = Vec2(x: center.x, z: center.z)
        return Segment(a: middle - axis * (width / 2), b: middle + axis * (width / 2))
    }

    /// A plane whose points lie within this distance of one line in plan view is vertical, when neither its alignment
    /// nor its extent says so.
    static let verticalThickness = 0.05

    init?(_ plane: VisionCaptureBundle.PlaneRecord) {
        guard let worldFromAnchor = Transform4(plane.worldFromAnchor) else { return nil }
        let alignment = caseLabel(plane.alignment)
        let vertices = (plane.boundaryVertices ?? []).compactMap { values -> Point3? in
            guard values.count == 3, values.allSatisfy(\.isFinite) else { return nil }
            return worldFromAnchor.apply((values[0], values[1], values[2]))
        }
        let extent = Transform4(plane.anchorFromExtent).flatMap { anchorFromExtent in
            plane.extentWidth.isFinite && plane.extentHeight.isFinite
                ? worldFromAnchor.concatenating(anchorFromExtent) : nil
        }

        if vertices.count >= 3, let extent {
            let center = extent.translation
            // Each vertex in the extent's own axes, relative to its center, and their bounds per axis.
            let axes = (0..<3).map { extent.column($0) }.map { axis -> Point3 in
                let length = max(norm3(axis), 1e-12)
                return (axis.0 / length, axis.1 / length, axis.2 / length)
            }
            let local = vertices.map { vertex -> [Double] in
                let relative = (vertex.x - center.0, vertex.y - center.1, vertex.z - center.2)
                return axes.map { dot3(relative, $0) }
            }
            let low = (0..<3).map { index in local.map { $0[index] }.min() ?? 0 }
            let high = (0..<3).map { index in local.map { $0[index] }.max() ?? 0 }
            let reach = (0..<3).map { max(-low[$0], high[$0]) }
            let tolerance = Self.extentFitTolerance
            verticesFitExtent =
                reach[0] <= plane.extentWidth / 2 + tolerance
                && max(reach[1], reach[2]) <= plane.extentHeight / 2 + tolerance
            // The extent's height axis is whichever of local y and z the vertices spread along more; the other is
            // its normal.
            let heightIndex = high[1] - low[1] >= high[2] - low[2] ? 1 : 2
            verticesMatchExtentBounds = [(0, plane.extentWidth), (heightIndex, plane.extentHeight)].allSatisfy {
                index, size in
                Self.boundsMatch(middle: (low[index] + high[index]) / 2, span: high[index] - low[index], size: size)
            }
        }

        // The vertices are the plane's own footprint, so they win over the extent: the wall segment is fitted to
        // their projection on the floor plane, and the extent is read only when there are no vertices.
        readFromVertices = vertices.count >= 3
        if readFromVertices {
            let points = vertices.map(planPoint)
            let mean = points.reduce(Vec2.zero, +) * (1 / Double(points.count))
            let axis = principalDirection(points, mean: mean)
            let across = Vec2(x: axis.z, z: -axis.x)
            let along = points.map { ($0 - mean).dot(axis) }
            let sideways = points.map { ($0 - mean).dot(across) }
            let low = along.min() ?? 0
            let high = along.max() ?? 0
            let thickness = (sideways.max() ?? 0) - (sideways.min() ?? 0)
            let heights = vertices.map(\.y)
            bottom = heights.min() ?? 0
            top = heights.max() ?? 0
            switch alignment {
            case "vertical": isVertical = true
            case "horizontal": isVertical = false
            default: isVertical = thickness <= Self.verticalThickness && top - bottom > thickness
            }
            let middle = mean + axis * ((low + high) / 2)
            center = (
                middle.x, isVertical ? (bottom + top) / 2 : heights.reduce(0, +) / Double(heights.count), middle.z
            )
            self.axis = axis
            normal = across
            width = high - low
            area = isVertical ? width * (top - bottom) : width * thickness
        } else {
            guard let transform = extent else { return nil }
            let xAxis = transform.column(0)
            let second = [transform.column(1), transform.column(2)]
            // The extent's other in-plane axis is the more vertical of local y and z for a vertical plane; the
            // remaining axis is the normal.
            let upIndex = abs(second[0].y) >= abs(second[1].y) ? 0 : 1
            let inPlane = second[upIndex]
            let normalAxis = second[1 - upIndex]
            isVertical = alignment == "vertical" || (alignment != "horizontal" && abs(normalAxis.y) < 0.3)
            area = plane.extentWidth * plane.extentHeight
            center = transform.translation
            axis = planPoint(xAxis).normalized
            normal = planPoint(normalAxis).normalized
            width = plane.extentWidth
            let halfHeight = plane.extentHeight / 2 * abs(inPlane.y) / max(norm3(inPlane), 1e-12)
            bottom = center.y - halfHeight
            top = center.y + halfHeight
        }
    }
}
